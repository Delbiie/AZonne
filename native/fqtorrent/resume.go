package fqtorrent

// FlixQuest Pro 4.5.0 item 6 (resume cache) and item 2 (torrent upgrade):
//   - piece completion that survives restarts (a bitmap file per torrent
//     folder), so a cached torrent resumes from disk without a re-check;
//   - pinned torrents (the app's long-term resume cache): never trimmed,
//     cleared or deleted on stop, listed in <cacheDir>/.fq-pinned.json;
//   - status ?at=<byte>: complete bytes in a row from that offset;
//   - POST /api/focus/{id} {"offset":n,"bytes":m}: download that window
//     first (a reader parked there), for an upgrade starting mid-film;
//   - POST /api/pause/{id} {"paused":b}: stop / resume payload download.

import (
	"encoding/json"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"

	"github.com/anacrolix/torrent"
	"github.com/anacrolix/torrent/metainfo"
	"github.com/anacrolix/torrent/storage"
)

const pieceFile = ".fq-pieces"
const pinFile = ".fq-pinned.json"
const infoFile = ".fq-info"

// filePieceCompletion keeps "piece i is complete" per torrent in memory
// and in <base>/<infohash>/.fq-pieces (one bit per piece). Unknown pieces
// report Ok=false, which the client treats as missing.
type filePieceCompletion struct {
	base string
	mu   sync.Mutex
	m    map[metainfo.Hash]*pcTorrent
}

type pcTorrent struct {
	bits   []byte
	loaded bool
}

func newFilePieceCompletion(base string) *filePieceCompletion {
	return &filePieceCompletion{base: base, m: map[metainfo.Hash]*pcTorrent{}}
}

func (p *filePieceCompletion) Persistent() bool { return true }

func (p *filePieceCompletion) path(ih metainfo.Hash) string {
	return filepath.Join(p.base, ih.HexString(), pieceFile)
}

func (p *filePieceCompletion) get(ih metainfo.Hash) *pcTorrent {
	t := p.m[ih]
	if t == nil {
		t = &pcTorrent{}
		p.m[ih] = t
	}
	if !t.loaded {
		t.loaded = true
		if b, err := os.ReadFile(p.path(ih)); err == nil {
			t.bits = b
		}
	}
	return t
}

func (p *filePieceCompletion) Get(pk metainfo.PieceKey) (storage.Completion, error) {
	p.mu.Lock()
	defer p.mu.Unlock()
	t := p.get(pk.InfoHash)
	i := pk.Index
	if i/8 < len(t.bits) && t.bits[i/8]&(1<<(i%8)) != 0 {
		return storage.Completion{Ok: true, Complete: true}, nil
	}
	return storage.Completion{}, nil
}

func (p *filePieceCompletion) Set(pk metainfo.PieceKey, complete bool) error {
	p.mu.Lock()
	defer p.mu.Unlock()
	t := p.get(pk.InfoHash)
	i := pk.Index
	for i/8 >= len(t.bits) {
		t.bits = append(t.bits, 0)
	}
	was := t.bits[i/8]&(1<<(i%8)) != 0
	if was == complete {
		return nil
	}
	if complete {
		t.bits[i/8] |= 1 << (i % 8)
	} else {
		t.bits[i/8] &^= 1 << (i % 8)
	}
	dst := p.path(pk.InfoHash)
	if err := os.MkdirAll(filepath.Dir(dst), 0o755); err != nil {
		return nil
	}
	tmp := dst + ".tmp"
	if os.WriteFile(tmp, t.bits, 0o644) == nil {
		_ = os.Rename(tmp, dst)
	}
	return nil
}

// forget drops the in-memory state (the folder was deleted).
func (p *filePieceCompletion) forget(id string) {
	var ih metainfo.Hash
	if ih.FromHexString(id) != nil {
		return
	}
	p.mu.Lock()
	delete(p.m, ih)
	p.mu.Unlock()
}

func (p *filePieceCompletion) forgetAll() {
	p.mu.Lock()
	p.m = map[metainfo.Hash]*pcTorrent{}
	p.mu.Unlock()
}

func (p *filePieceCompletion) Close() error { return nil }

// --- pins ---

func (e *Engine) loadPins() {
	e.pinned = map[string]bool{}
	b, err := os.ReadFile(filepath.Join(e.cfg.CacheDir, pinFile))
	if err != nil {
		return
	}
	var ids []string
	if json.Unmarshal(b, &ids) == nil {
		for _, id := range ids {
			e.pinned[strings.ToLower(id)] = true
		}
	}
}

// setPins replaces the pinned set (caller holds no lock).
func (e *Engine) setPins(ids []string) {
	e.mu.Lock()
	e.pinned = map[string]bool{}
	list := []string{}
	for _, id := range ids {
		id = strings.ToLower(strings.TrimSpace(id))
		if len(id) == 40 && !e.pinned[id] {
			e.pinned[id] = true
			list = append(list, id)
		}
	}
	e.mu.Unlock()
	b, _ := json.Marshal(list)
	_ = os.WriteFile(filepath.Join(e.cfg.CacheDir, pinFile), b, 0o644)
}

func (e *Engine) isPinned(id string) bool {
	e.mu.Lock()
	defer e.mu.Unlock()
	return e.pinned[strings.ToLower(id)]
}

// purge deletes a torrent's folder, pinned or not: the app's resume cache
// evicting an entry. A torrent that is streaming right now (the title is
// playing, or another episode of the same pack is) is only unpinned: its
// stream keeps working and its data goes when it is removed without keep,
// as for any unpinned torrent. Returns the bytes freed now.
func (e *Engine) purge(id string) int64 {
	id = strings.ToLower(id)
	if len(id) != 40 || strings.ContainsAny(id, `/\.`) {
		return 0
	}
	e.mu.Lock()
	active := e.sessions[id] != nil
	delete(e.pinned, id)
	list := make([]string, 0, len(e.pinned))
	for p := range e.pinned {
		list = append(list, p)
	}
	e.mu.Unlock()
	b, _ := json.Marshal(list)
	_ = os.WriteFile(filepath.Join(e.cfg.CacheDir, pinFile), b, 0o644)
	if active {
		return 0
	}
	p := filepath.Join(e.cfg.CacheDir, id)
	n := dirSize(p)
	_ = os.RemoveAll(p)
	e.pc.forget(id)
	return n
}

// --- read position ---

// aheadBytes: complete bytes in a row in f from offset (whole pieces).
func aheadBytes(t *torrent.Torrent, f *torrent.File, offset int64) int64 {
	info := t.Info()
	if info == nil || offset < 0 || offset >= f.Length() {
		return 0
	}
	pl := info.PieceLength
	abs := f.Offset() + offset
	end := f.Offset() + f.Length()
	i := int(abs / pl)
	var n int64
	for pos := abs; pos < end; i++ {
		if !t.Piece(i).State().Complete {
			break
		}
		pieceEnd := min(int64(i+1)*pl, end)
		n += pieceEnd - pos
		pos = pieceEnd
	}
	return n
}

func (s *session) closeFocus() {
	if s.focus != nil {
		_ = s.focus.Close()
		s.focus = nil
	}
}

// focusAt parks a responsive reader at offset with a readahead of bytes,
// so those pieces download first.
func (e *Engine) focusAt(s *session, offset, bytes int64) bool {
	e.mu.Lock()
	f := s.file
	e.mu.Unlock()
	if f == nil {
		return false
	}
	if offset < 0 {
		offset = 0
	}
	if offset > f.Length() {
		offset = f.Length()
	}
	if bytes <= 0 {
		bytes = 64 << 20
	}
	rd := f.NewReader()
	rd.SetResponsive()
	rd.SetReadahead(bytes)
	if _, err := rd.Seek(offset, io.SeekStart); err != nil {
		_ = rd.Close()
		return false
	}
	e.mu.Lock()
	hadFocus, oldAt, oldN := s.focus != nil, s.focusAt, s.focusBytes
	s.closeFocus()
	s.focus = rd
	s.focusAt = offset
	s.focusBytes = bytes
	released := s.released
	want := s.startBytes
	e.mu.Unlock()
	if want <= 0 {
		want = e.cfg.StartBytes
	}
	want = min(want, f.Length())
	// 4.7.6: the window is urgent, and the rest of the file waits for it
	// like for the head (releaseWhenHead checks the window too).
	if hadFocus {
		e.unmarkFocus(s, f, oldAt, oldN)
	}
	e.markFocus(s, f)
	if released && !e.headDone(s, f, want) {
		e.mu.Lock()
		s.gen++
		gen := s.gen
		s.released = false
		e.mu.Unlock()
		f.SetPriority(torrent.PiecePriorityNone)
		go e.releaseWhenHead(s, f, want, gen)
	}
	return true
}

func (e *Engine) resumeRoutes(mux *http.ServeMux, p string) {
	mux.HandleFunc("POST "+p+"/api/pin", func(w http.ResponseWriter, r *http.Request) {
		var body struct {
			IDs []string `json:"ids"`
		}
		if err := json.NewDecoder(io.LimitReader(r.Body, 1<<20)).Decode(&body); err != nil {
			writeJSON(w, 400, map[string]string{"error": err.Error()})
			return
		}
		e.setPins(body.IDs)
		writeJSON(w, 200, map[string]int{"pinned": len(body.IDs)})
	})
	mux.HandleFunc("DELETE "+p+"/api/cache/{id}", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, map[string]int64{"freed": e.purge(r.PathValue("id"))})
	})
	mux.HandleFunc("GET "+p+"/api/cache/{id}", func(w http.ResponseWriter, r *http.Request) {
		id := strings.ToLower(r.PathValue("id"))
		if len(id) != 40 || strings.ContainsAny(id, `/\.`) {
			writeJSON(w, 400, map[string]string{"error": "bad id"})
			return
		}
		writeJSON(w, 200, map[string]any{"bytes": dirSize(filepath.Join(e.cfg.CacheDir, id)), "pinned": e.isPinned(id)})
	})
	mux.HandleFunc("POST "+p+"/api/focus/{id}", func(w http.ResponseWriter, r *http.Request) {
		s := e.get(r.PathValue("id"))
		if s == nil {
			writeJSON(w, 404, map[string]string{"error": "no such torrent"})
			return
		}
		var body struct {
			Offset int64 `json:"offset"`
			Bytes  int64 `json:"bytes"`
		}
		_ = json.NewDecoder(io.LimitReader(r.Body, 1<<16)).Decode(&body)
		ok := e.focusAt(s, body.Offset, body.Bytes)
		writeJSON(w, 200, map[string]bool{"ok": ok})
	})
	// 4.7.5: POST /api/pause/{id} {"paused":true}: a background upgrade
	// stops downloading while the playing torrent is short of data.
	mux.HandleFunc("POST "+p+"/api/pause/{id}", func(w http.ResponseWriter, r *http.Request) {
		s := e.get(r.PathValue("id"))
		if s == nil {
			writeJSON(w, 404, map[string]string{"error": "no such torrent"})
			return
		}
		var body struct {
			Paused bool `json:"paused"`
		}
		_ = json.NewDecoder(io.LimitReader(r.Body, 1<<16)).Decode(&body)
		if body.Paused {
			s.t.DisallowDataDownload()
		} else {
			s.t.AllowDataDownload()
		}
		writeJSON(w, 200, map[string]bool{"ok": true, "paused": body.Paused})
	})
}

// statusAt adds the read-position fields to st.
func (e *Engine) statusAt(s *session, st *Status, at string) {
	if at == "" {
		return
	}
	off, err := strconv.ParseInt(at, 10, 64)
	if err != nil {
		return
	}
	e.mu.Lock()
	f := s.file
	e.mu.Unlock()
	if f == nil {
		return
	}
	st.At = off
	st.AheadBytes = aheadBytes(s.t, f, off)
	e.mu.Lock()
	n := s.focusBytes
	if s.focus == nil || s.focusAt != off || n <= 0 {
		n = s.startBytes
	}
	e.mu.Unlock()
	if n <= 0 {
		n = e.cfg.StartBytes
	}
	st.AheadReceived = max(min(st.AheadBytes, n), receivedBytes(s.t, f, off, n))
}
