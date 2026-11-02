// Package fqtorrent is FlixQuest Pro's on-device torrent streaming engine:
// anacrolix/torrent behind a localhost HTTP server, like Stremio's local
// streaming server. The app starts it through two C functions (cgo.go) and
// drives it over HTTP on 127.0.0.1 with a per-run secret token.
package fqtorrent

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"mime"
	"net"
	"net/http"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/anacrolix/torrent"
	"github.com/anacrolix/torrent/bencode"
	"github.com/anacrolix/torrent/metainfo"
	"github.com/anacrolix/torrent/storage"
	"golang.org/x/time/rate"
)

// Config is what the app sets; zero values mean the defaults.
type Config struct {
	// Where torrent data goes; each torrent gets a folder named by infohash.
	CacheDir string `json:"cacheDir"`
	// Upper bound for CacheDir; the least recently used torrents not in use
	// are deleted to stay under it. 0: no bound.
	CacheMaxBytes int64 `json:"cacheMaxBytes"`
	// Upload bytes per second. 0: unlimited; negative: no upload at all.
	UploadLimit int64 `json:"uploadLimit"`
	// Download bytes per second. 0: unlimited.
	DownloadLimit int64 `json:"downloadLimit"`
	// Keep uploading once a file is complete (otherwise stop).
	SeedAfterComplete bool `json:"seedAfterComplete"`
	// Peer connections per torrent. 0: 55.
	MaxConnsPerTorrent int `json:"maxConnsPerTorrent"`
	// Half-open (connecting) peers overall. 0: 40.
	MaxHalfOpen int `json:"maxHalfOpen"`
	// The BitTorrent listen port. 0: any free port.
	ListenPort int `json:"listenPort"`
	// Bytes the player wants before it starts. 0: 6 MiB.
	StartBytes int64 `json:"startBytes"`
	// Turn DHT off (trackers and peer exchange only).
	NoDHT bool `json:"noDHT"`
	// NoUDP turns off uTP and the DHT (TCP peers, trackers and web seeds
	// only). For networks that block UDP, and for the windows tests under
	// wine, which lacks the UDP socket ioctl Go needs.
	NoUDP bool `json:"noUDP"`
	// Only the stream's own trackers (no public list); tests.
	NoDefaultTrackers bool `json:"noDefaultTrackers"`
	// Address the HTTP server binds; tests only. Default 127.0.0.1:0.
	HTTPAddr string `json:"httpAddr"`
	// Logs to stderr when set.
	Debug bool `json:"debug"`
}

// Engine is one running torrent client and its HTTP server.
type Engine struct {
	cfg    Config
	client *torrent.Client
	srv    *http.Server
	ln     net.Listener
	Token  string

	mu       sync.Mutex
	sessions map[string]*session
	// Long-term resume cache: never trimmed, cleared or deleted on stop.
	pinned map[string]bool
	pc     *filePieceCompletion
}

type session struct {
	id       string
	t        *torrent.Torrent
	fileIdx  int // -1: pick the largest video
	fileHint string
	file     *torrent.File
	added    time.Time
	lastUse  time.Time
	readers  int

	// Bytes the stream reader keeps ahead of the player (0: default).
	readahead int64

	// 4.7.5: metadata only until select; the per-torrent start target.
	hold       bool
	startBytes int64

	// A reader parked where an upgrade will start (POST /api/focus).
	focus      torrent.Reader
	focusAt    int64
	focusBytes int64

	// 4.7.6: prioritize generation; the whole file is wanted (the head
	// is complete).
	gen      int
	released bool

	// Speed sampling.
	lastBytes  int64
	lastUp     int64
	lastSample time.Time
	down, up   float64
}

func (c *Config) defaults() {
	if c.MaxConnsPerTorrent <= 0 {
		c.MaxConnsPerTorrent = 55
	}
	if c.MaxHalfOpen <= 0 {
		c.MaxHalfOpen = 40
	}
	if c.StartBytes <= 0 {
		c.StartBytes = 6 << 20
	}
	if c.HTTPAddr == "" {
		c.HTTPAddr = "127.0.0.1:0"
	}
	if c.CacheDir == "" {
		c.CacheDir = filepath.Join(os.TempDir(), "fqtorrent")
	}
}

// Start creates the client and serves HTTP until Stop.
func Start(cfg Config) (*Engine, error) {
	cfg.defaults()
	if err := os.MkdirAll(cfg.CacheDir, 0o755); err != nil {
		return nil, err
	}
	tc := torrent.NewDefaultClientConfig()
	tc.DataDir = cfg.CacheDir
	// Pieces are stored per torrent folder; completion is kept next to
	// them (.fq-pieces), so the resume cache plays from disk after a restart.
	pc := newFilePieceCompletion(cfg.CacheDir)
	tc.DefaultStorage = storage.NewFileOpts(storage.NewFileClientOpts{
		ClientBaseDir: cfg.CacheDir,
		TorrentDirMaker: func(base string, info *metainfo.Info, ih metainfo.Hash) string {
			return filepath.Join(base, ih.HexString())
		},
		PieceCompletion: pc,
	})
	tc.ListenPort = cfg.ListenPort
	tc.NoDHT = cfg.NoDHT || cfg.NoUDP
	if cfg.NoUDP {
		tc.DisableUTP = true
	}
	tc.Seed = cfg.SeedAfterComplete
	tc.EstablishedConnsPerTorrent = cfg.MaxConnsPerTorrent
	tc.HalfOpenConnsPerTorrent = cfg.MaxHalfOpen / 2
	if tc.HalfOpenConnsPerTorrent < 5 {
		tc.HalfOpenConnsPerTorrent = 5
	}
	tc.TotalHalfOpenConns = cfg.MaxHalfOpen
	applyLimits(tc, cfg)
	if !cfg.Debug {
		tc.Slogger = slog.New(slog.NewTextHandler(io.Discard, nil))
	}
	cl, err := torrent.NewClient(tc)
	if err != nil {
		// The port may be taken; any port will do.
		tc.ListenPort = 0
		cl, err = torrent.NewClient(tc)
		if err != nil {
			return nil, err
		}
	}
	ln, err := net.Listen("tcp", cfg.HTTPAddr)
	if err != nil {
		cl.Close()
		return nil, err
	}
	tok := make([]byte, 16)
	_, _ = rand.Read(tok)
	e := &Engine{cfg: cfg, client: cl, ln: ln, Token: hex.EncodeToString(tok), sessions: map[string]*session{}, pc: pc}
	e.loadPins()
	e.srv = &http.Server{Handler: e.routes(), ReadHeaderTimeout: 20 * time.Second}
	go func() { _ = e.srv.Serve(ln) }()
	go e.janitor()
	return e, nil
}

func applyLimits(tc *torrent.ClientConfig, cfg Config) {
	switch {
	case cfg.UploadLimit < 0:
		tc.NoUpload = true
	case cfg.UploadLimit > 0:
		tc.UploadRateLimiter = rate.NewLimiter(rate.Limit(cfg.UploadLimit), int(max(cfg.UploadLimit, 256<<10)))
	}
	if cfg.DownloadLimit > 0 {
		tc.DownloadRateLimiter = rate.NewLimiter(rate.Limit(cfg.DownloadLimit), int(max(cfg.DownloadLimit, 256<<10)))
	}
}

// Port the HTTP server listens on.
func (e *Engine) Port() int { return e.ln.Addr().(*net.TCPAddr).Port }

// Stop drops every torrent, deletes data not worth keeping and closes.
func (e *Engine) Stop() {
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	_ = e.srv.Shutdown(ctx)
	e.mu.Lock()
	for id, s := range e.sessions {
		s.t.Drop()
		delete(e.sessions, id)
	}
	e.mu.Unlock()
	e.client.Close()
	e.trimCache(nil)
}

// AddRequest is what /api/add takes: an infohash or magnet link, the
// stream's Stremio `sources` (tracker:…, dht:…), and which file.
type AddRequest struct {
	InfoHash string   `json:"infoHash"`
	Magnet   string   `json:"magnet"`
	Sources  []string `json:"sources"`
	Trackers []string `json:"trackers"`
	FileIdx  *int     `json:"fileIdx"`
	FileName string   `json:"fileName"`
	// An http(s) .torrent URL, used when no peer has the metadata.
	TorrentURL string `json:"torrentUrl"`
	// Known peers (host:port), e.g. a local seeder.
	Peers []string `json:"peers"`
	// Estimated video bitrate in kbit/s: sizes the read-ahead to about
	// 30 s of video (8-96 MiB) instead of a fixed 16 MiB.
	BitrateKbps int `json:"bitrateKbps"`
	// 4.7.5: fetch the metadata only. No payload piece is wanted until
	// POST /api/select picks the file, so the app can vet the file list
	// (failsafe) before a byte of video is downloaded.
	Hold bool `json:"hold"`
	// Per-torrent start target (bytes from the file's start that must be
	// complete before "ready"); 0 keeps the engine default.
	StartBytes int64 `json:"startBytes"`
}

// SelectRequest is POST /api/select/{id}: the file to stream and how
// much of its start to prebuffer.
type SelectRequest struct {
	FileIdx     int   `json:"fileIdx"`
	StartBytes  int64 `json:"startBytes"`
	BitrateKbps int   `json:"bitrateKbps"`
}

// readaheadFor is ~30 s of video at kbps, clamped to 8-96 MiB.
func readaheadFor(kbps int) int64 {
	if kbps <= 0 {
		return 16 << 20
	}
	b := int64(kbps) * 1000 / 8 * 30
	if b < 8<<20 {
		b = 8 << 20
	}
	if b > 96<<20 {
		b = 96 << 20
	}
	return b
}

// httpsWebSeeds adds https copies of plain-http web seeds on hosts known
// to serve both (the Internet Archive), for networks that block port 80.
func httpsWebSeeds(seeds []string) []string {
	out := append([]string{}, seeds...)
	for _, u := range seeds {
		if strings.HasPrefix(u, "http://") && (strings.Contains(u, "archive.org/")) {
			out = append(out, "https://"+strings.TrimPrefix(u, "http://"))
		}
	}
	return out
}

// Default public trackers, added to every torrent like Stremio does.
var defaultTrackers = []string{
	"udp://tracker.opentrackr.org:1337/announce",
	"udp://open.stealth.si:80/announce",
	"udp://tracker.torrent.eu.org:451/announce",
	"udp://exodus.desync.com:6969/announce",
	"udp://open.demonii.com:1337/announce",
	"udp://tracker.openbittorrent.com:6969/announce",
	"wss://tracker.openwebtorrent.com",
	"wss://tracker.btorrent.xyz",
}

func (e *Engine) add(req AddRequest) (*session, error) {
	var spec *torrent.TorrentSpec
	var err error
	if req.Magnet != "" {
		spec, err = torrent.TorrentSpecFromMagnetUri(req.Magnet)
		if err != nil {
			return nil, fmt.Errorf("bad magnet: %w", err)
		}
	} else {
		h := strings.ToLower(strings.TrimSpace(req.InfoHash))
		if len(h) != 40 {
			return nil, errors.New("infoHash must be 40 hex characters")
		}
		var ih metainfo.Hash
		if err := ih.FromHexString(h); err != nil {
			return nil, fmt.Errorf("bad infoHash: %w", err)
		}
		spec = &torrent.TorrentSpec{}
		spec.InfoHash = ih
	}
	trackers := append([]string{}, req.Trackers...)
	for _, s := range req.Sources {
		switch {
		case strings.HasPrefix(s, "tracker:"):
			trackers = append(trackers, strings.TrimPrefix(s, "tracker:"))
		case strings.HasPrefix(s, "dht:"):
			// DHT is on unless the settings turn it off.
		case strings.HasPrefix(s, "http://"), strings.HasPrefix(s, "https://"),
			strings.HasPrefix(s, "udp://"), strings.HasPrefix(s, "wss://"):
			trackers = append(trackers, s)
		}
	}
	if !e.cfg.NoDefaultTrackers {
		trackers = append(trackers, defaultTrackers...)
	}
	tiers := [][]string{}
	seen := map[string]bool{}
	for _, tr := range trackers {
		if tr == "" || seen[tr] {
			continue
		}
		seen[tr] = true
		tiers = append(tiers, []string{tr})
	}
	spec.Trackers = append(spec.Trackers, tiers...)
	spec.PeerAddrs = append(spec.PeerAddrs, req.Peers...)
	if req.TorrentURL != "" {
		spec.Sources = append(spec.Sources, req.TorrentURL)
		if strings.Contains(req.TorrentURL, "archive.org/") {
			spec.Webseeds = append(spec.Webseeds, "https://archive.org/download/")
		}
	}
	spec.Webseeds = httpsWebSeeds(spec.Webseeds)
	// Metadata saved by an earlier run: a cached torrent starts without peers.
	if len(spec.InfoBytes) == 0 {
		if b, err := os.ReadFile(filepath.Join(e.cfg.CacheDir, spec.InfoHash.HexString(), infoFile)); err == nil {
			var info metainfo.Info
			if bencode.Unmarshal(b, &info) == nil && metainfo.HashBytes(b) == spec.InfoHash {
				spec.InfoBytes = b
			}
		}
	}
	t, _, err := e.client.AddTorrentSpec(spec)
	if err != nil {
		return nil, err
	}
	id := t.InfoHash().HexString()
	e.mu.Lock()
	defer e.mu.Unlock()
	s := e.sessions[id]
	if s == nil {
		s = &session{id: id, t: t, fileIdx: -1, added: time.Now()}
		e.sessions[id] = s
	}
	if req.FileIdx != nil {
		s.fileIdx = *req.FileIdx
	}
	if req.FileName != "" {
		s.fileHint = req.FileName
	}
	if req.BitrateKbps > 0 {
		s.readahead = readaheadFor(req.BitrateKbps)
	}
	if s.file == nil {
		s.hold = req.Hold
	}
	if req.StartBytes > 0 {
		s.startBytes = req.StartBytes
	}
	s.lastUse = time.Now()
	go e.whenInfo(s)
	return s, nil
}

var videoExt = map[string]bool{".mp4": true, ".mkv": true, ".avi": true, ".webm": true, ".mov": true, ".m4v": true, ".ts": true, ".mpg": true, ".mpeg": true, ".wmv": true, ".flv": true, ".3gp": true}

// pickFile: fileIdx when valid, else a file matching the hint, else the
// largest video file, else the largest file.
func pickFile(files []*torrent.File, idx int, hint string) *torrent.File {
	if idx >= 0 && idx < len(files) {
		return files[idx]
	}
	if hint != "" {
		for _, f := range files {
			if strings.EqualFold(path.Base(f.DisplayPath()), hint) {
				return f
			}
		}
	}
	var best *torrent.File
	for _, f := range files {
		if !videoExt[strings.ToLower(path.Ext(f.DisplayPath()))] {
			continue
		}
		if best == nil || f.Length() > best.Length() {
			best = f
		}
	}
	if best != nil {
		return best
	}
	for _, f := range files {
		if best == nil || f.Length() > best.Length() {
			best = f
		}
	}
	return best
}

// whenInfo picks the file once the metadata is in and downloads only it,
// first pieces and the last few (container indexes) first.
func (e *Engine) whenInfo(s *session) {
	select {
	case <-s.t.GotInfo():
	case <-s.t.Closed():
		return
	}
	if mi := s.t.Metainfo(); len(mi.InfoBytes) > 0 {
		dir := filepath.Join(e.cfg.CacheDir, s.id)
		if os.MkdirAll(dir, 0o755) == nil {
			_ = os.WriteFile(filepath.Join(dir, infoFile), mi.InfoBytes, 0o644)
		}
	}
	e.mu.Lock()
	if s.file != nil || s.hold {
		e.mu.Unlock()
		return
	}
	files := s.t.Files()
	f := pickFile(files, s.fileIdx, s.fileHint)
	s.file = f
	want := s.startBytes
	e.mu.Unlock()
	if f == nil {
		return
	}
	if want <= 0 {
		want = e.cfg.StartBytes
	}
	e.prioritize(s, f, want)
}

// prioritize downloads only f, head first (4.7.6): until the start target
// (want bytes from the file's start) is complete, ONLY those pieces and
// the last 2 MiB (container indexes) are wanted, all of them urgent. With
// the whole file wanted as well (4.7.5), every peer also filled its
// request queue with rarest-first pieces from all over the 10 GB file, a
// straggler kept the few chunks of the head it had been given, and the
// prebuffer sat at 0 % while 20 MB/s arrived elsewhere. Once the head
// (and a focused window, see focusAt) is complete, the rest of the file
// is released at normal priority (releaseWhenHead).
func (e *Engine) prioritize(s *session, f *torrent.File, want int64) {
	for _, other := range s.t.Files() {
		if other != f {
			other.SetPriority(torrent.PiecePriorityNone)
		}
	}
	info := s.t.Info()
	pl := info.PieceLength
	first := int(f.Offset() / pl)
	last := int((f.Offset() + f.Length() - 1) / pl)
	if want > f.Length() {
		want = f.Length()
	}
	headEnd := int((f.Offset() + max(want, 1) - 1) / pl) // last head piece
	tail := int((2<<20)/pl) + 1
	e.mu.Lock()
	s.gen++
	gen := s.gen
	s.released = false
	e.mu.Unlock()
	// The file itself is not wanted yet: only the head and tail pieces.
	f.SetPriority(torrent.PiecePriorityNone)
	for i := first; i <= last; i++ {
		p := s.t.Piece(i)
		switch {
		case i <= headEnd:
			p.SetPriority(torrent.PiecePriorityNow)
		case i > last-tail:
			p.SetPriority(torrent.PiecePriorityHigh)
		default:
			// Earlier, larger targets may have raised these.
			p.SetPriority(torrent.PiecePriorityNone)
		}
	}
	e.markFocus(s, f)
	if e.headDone(s, f, want) {
		e.release(s, f, gen)
		return
	}
	go e.releaseWhenHead(s, f, want, gen)
}

// headDone: the start target and the focused window are complete.
func (e *Engine) headDone(s *session, f *torrent.File, want int64) bool {
	if startBytesReady(f, want) < want {
		return false
	}
	e.mu.Lock()
	focus, at, n := s.focus != nil, s.focusAt, s.focusBytes
	e.mu.Unlock()
	if focus {
		need := min(n, f.Length()-at)
		if aheadBytes(s.t, f, at) < need {
			return false
		}
	}
	return true
}

// release wants the whole file (normal priority) unless a newer
// prioritize call took over.
func (e *Engine) release(s *session, f *torrent.File, gen int) {
	e.mu.Lock()
	if s.gen != gen || s.released || s.file != f {
		e.mu.Unlock()
		return
	}
	s.released = true
	e.mu.Unlock()
	f.Download()
}

// releaseWhenHead waits for the head, then releases the file. A
// player reading before that (a fast start, the wait cap) is served by
// its reader's own urgent pieces; the rest comes after the head.
func (e *Engine) releaseWhenHead(s *session, f *torrent.File, want int64, gen int) {
	tick := time.NewTicker(150 * time.Millisecond)
	defer tick.Stop()
	for {
		select {
		case <-s.t.Closed():
			return
		case <-tick.C:
		}
		e.mu.Lock()
		stale := s.gen != gen || s.released
		e.mu.Unlock()
		if stale {
			return
		}
		if e.headDone(s, f, want) {
			e.release(s, f, gen)
			return
		}
	}
}

// markFocus makes the focused window (focusAt) urgent.
func (e *Engine) markFocus(s *session, f *torrent.File) {
	e.mu.Lock()
	focus, at, n := s.focus != nil, s.focusAt, s.focusBytes
	e.mu.Unlock()
	if !focus || n <= 0 || at >= f.Length() {
		return
	}
	pl := s.t.Info().PieceLength
	firstP := int((f.Offset() + at) / pl)
	lastP := int((f.Offset() + min(at+n, f.Length()) - 1) / pl)
	for i := firstP; i <= lastP; i++ {
		s.t.Piece(i).SetPriority(torrent.PiecePriorityNow)
	}
}

// unmarkFocus drops the old window's urgency (a new focus moved it).
func (e *Engine) unmarkFocus(s *session, f *torrent.File, at, n int64) {
	if n <= 0 || at >= f.Length() {
		return
	}
	pl := s.t.Info().PieceLength
	firstP := int((f.Offset() + at) / pl)
	lastP := int((f.Offset() + min(at+n, f.Length()) - 1) / pl)
	for i := firstP; i <= lastP; i++ {
		s.t.Piece(i).SetPriority(torrent.PiecePriorityNone)
	}
}

// selectFile is POST /api/select: streams file idx of a held (or
// running) torrent with a start target of startBytes. Calling it again
// for the same file only moves the target (the prebuffer grows or
// shrinks as the measured rate changes).
func (e *Engine) selectFile(s *session, req SelectRequest) error {
	if s.t.Info() == nil {
		return errors.New("no metadata yet")
	}
	files := s.t.Files()
	if req.FileIdx < 0 || req.FileIdx >= len(files) {
		return fmt.Errorf("fileIdx %d out of range (%d files)", req.FileIdx, len(files))
	}
	f := files[req.FileIdx]
	e.mu.Lock()
	s.hold = false
	s.file = f
	s.fileIdx = req.FileIdx
	if req.StartBytes > 0 {
		s.startBytes = req.StartBytes
	}
	if req.BitrateKbps > 0 {
		s.readahead = readaheadFor(req.BitrateKbps)
	}
	want := s.startBytes
	e.mu.Unlock()
	if want <= 0 {
		want = e.cfg.StartBytes
	}
	e.prioritize(s, f, want)
	return nil
}

// Status is what /api/status reports.
type Status struct {
	ID            string  `json:"id"`
	Name          string  `json:"name"`
	HasInfo       bool    `json:"hasInfo"`
	File          string  `json:"file"`
	FileIdx       int     `json:"fileIdx"`
	FileSize      int64   `json:"fileSize"`
	Downloaded    int64   `json:"downloaded"`
	Progress      float64 `json:"progress"`
	StartBytes    int64   `json:"startBytes"`
	StartReady    int64   `json:"startReady"`
	BufferPercent float64 `json:"bufferPercent"`
	Ready         bool    `json:"ready"`
	Peers         int     `json:"peers"`
	Seeds         int     `json:"seeds"`
	TotalPeers    int     `json:"totalPeers"`
	DownSpeed     float64 `json:"downSpeed"`
	UpSpeed       float64 `json:"upSpeed"`
	StreamPath    string  `json:"streamPath"`
	// With ?at=<byte>: that offset and the complete bytes in a row from it.
	At         int64 `json:"at,omitempty"`
	AheadBytes int64 `json:"aheadBytes"`
	Pinned     bool  `json:"pinned"`
	// 4.7.5: metadata only (waiting for /api/select), useful payload
	// bytes received so far (rate samples), the piece size.
	Hold        bool  `json:"hold"`
	UsefulBytes int64 `json:"usefulBytes"`
	PieceLength int64 `json:"pieceLength"`
	// 4.7.6: bytes of the start target (and with ?at= of the window
	// ahead) received so far, partial pieces included: the progress to
	// show while big pieces fill (StartReady counts verified whole
	// pieces only). Released: the whole file is wanted (the head is in).
	StartReceived int64      `json:"startReceived"`
	AheadReceived int64      `json:"aheadReceived,omitempty"`
	Released      bool       `json:"released"`
	Files         []FileInfo `json:"files,omitempty"`
}

type FileInfo struct {
	Index int    `json:"index"`
	Path  string `json:"path"`
	Size  int64  `json:"size"`
}

// startBytesReady: bytes done from the start of the file, counting whole
// complete pieces only, capped at the start target.
func startBytesReady(f *torrent.File, want int64) int64 {
	var done int64
	for _, ps := range f.State() {
		if !ps.Complete {
			break
		}
		done += ps.Bytes
		if done >= want {
			return want
		}
	}
	return done
}

func (e *Engine) status(s *session, withFiles bool) Status {
	st := Status{ID: s.id, FileIdx: -1, StreamPath: "/" + e.Token + "/stream/" + s.id}
	stats := s.t.Stats()
	st.Peers = stats.ActivePeers
	st.Seeds = stats.ConnectedSeeders
	st.TotalPeers = stats.TotalPeers
	now := time.Now()
	read := stats.BytesReadUsefulData.Int64()
	up := stats.BytesWrittenData.Int64()
	e.mu.Lock()
	if !s.lastSample.IsZero() {
		dt := now.Sub(s.lastSample).Seconds()
		if dt > .3 {
			s.down = .5*s.down + .5*float64(read-s.lastBytes)/dt
			s.up = .5*s.up + .5*float64(up-s.lastUp)/dt
			s.lastBytes, s.lastUp, s.lastSample = read, up, now
		}
	} else {
		s.lastBytes, s.lastUp, s.lastSample = read, up, now
	}
	st.DownSpeed, st.UpSpeed = s.down, s.up
	st.Pinned = e.pinned[s.id]
	st.Hold = s.hold
	st.UsefulBytes = read
	st.Released = s.released
	f := s.file
	target := s.startBytes
	e.mu.Unlock()
	if target <= 0 {
		target = e.cfg.StartBytes
	}
	if s.t.Info() == nil {
		return st
	}
	st.HasInfo = true
	st.PieceLength = s.t.Info().PieceLength
	st.Name = s.t.Name()
	if withFiles {
		for i, x := range s.t.Files() {
			st.Files = append(st.Files, FileInfo{i, x.DisplayPath(), x.Length()})
		}
	}
	if f == nil {
		return st
	}
	for i, x := range s.t.Files() {
		if x == f {
			st.FileIdx = i
		}
	}
	st.File = f.DisplayPath()
	st.FileSize = f.Length()
	st.Downloaded = f.BytesCompleted()
	if st.FileSize > 0 {
		st.Progress = float64(st.Downloaded) / float64(st.FileSize)
	}
	want := min(target, st.FileSize)
	st.StartBytes = want
	st.StartReady = startBytesReady(f, want)
	if want > 0 {
		st.BufferPercent = 100 * float64(st.StartReady) / float64(want)
	}
	st.Ready = st.StartReady >= want
	st.StartReceived = max(st.StartReady, receivedBytes(s.t, f, 0, want))
	return st
}

// receivedBytes: bytes of f in [offset, offset+n) received, verified or
// not (a partial piece counts pro rata).
func receivedBytes(t *torrent.Torrent, f *torrent.File, offset, n int64) int64 {
	info := t.Info()
	if info == nil || offset < 0 || offset >= f.Length() || n <= 0 {
		return 0
	}
	pl := info.PieceLength
	abs := f.Offset() + offset
	end := f.Offset() + min(offset+n, f.Length())
	var got float64
	for i := int(abs / pl); int64(i)*pl < end && i < t.NumPieces(); i++ {
		ps := int64(i) * pl
		pe := min(ps+pl, info.TotalLength())
		lo, hi := max(ps, abs), min(pe, end)
		if hi <= lo {
			continue
		}
		size := pe - ps
		have := size - t.PieceBytesMissing(i)
		if t.Piece(i).State().Complete {
			have = size
		}
		got += float64(have) * float64(hi-lo) / float64(size)
	}
	return int64(got)
}

func (e *Engine) get(id string) *session {
	e.mu.Lock()
	defer e.mu.Unlock()
	s := e.sessions[strings.ToLower(id)]
	if s != nil {
		s.lastUse = time.Now()
	}
	return s
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func (e *Engine) routes() http.Handler {
	mux := http.NewServeMux()
	p := "/" + e.Token
	mux.HandleFunc("POST "+p+"/api/add", func(w http.ResponseWriter, r *http.Request) {
		var req AddRequest
		if err := json.NewDecoder(io.LimitReader(r.Body, 1<<20)).Decode(&req); err != nil {
			writeJSON(w, 400, map[string]string{"error": err.Error()})
			return
		}
		s, err := e.add(req)
		if err != nil {
			writeJSON(w, 400, map[string]string{"error": err.Error()})
			return
		}
		writeJSON(w, 200, e.status(s, false))
	})
	mux.HandleFunc("GET "+p+"/api/status/{id}", func(w http.ResponseWriter, r *http.Request) {
		s := e.get(r.PathValue("id"))
		if s == nil {
			writeJSON(w, 404, map[string]string{"error": "no such torrent"})
			return
		}
		st := e.status(s, r.URL.Query().Get("files") == "1")
		e.statusAt(s, &st, r.URL.Query().Get("at"))
		writeJSON(w, 200, st)
	})
	mux.HandleFunc("POST "+p+"/api/select/{id}", func(w http.ResponseWriter, r *http.Request) {
		s := e.get(r.PathValue("id"))
		if s == nil {
			writeJSON(w, 404, map[string]string{"error": "no such torrent"})
			return
		}
		var req SelectRequest
		if err := json.NewDecoder(io.LimitReader(r.Body, 1<<16)).Decode(&req); err != nil {
			writeJSON(w, 400, map[string]string{"error": err.Error()})
			return
		}
		if err := e.selectFile(s, req); err != nil {
			writeJSON(w, 409, map[string]string{"error": err.Error()})
			return
		}
		writeJSON(w, 200, e.status(s, false))
	})
	mux.HandleFunc("DELETE "+p+"/api/torrent/{id}", func(w http.ResponseWriter, r *http.Request) {
		keep := r.URL.Query().Get("keep") == "1"
		e.remove(r.PathValue("id"), keep)
		writeJSON(w, 200, map[string]bool{"ok": true})
	})
	mux.HandleFunc("POST "+p+"/api/clear", func(w http.ResponseWriter, r *http.Request) {
		n := e.clearCache()
		writeJSON(w, 200, map[string]int64{"freed": n})
	})
	mux.HandleFunc("GET "+p+"/api/cache", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, 200, map[string]int64{"bytes": dirSize(e.cfg.CacheDir)})
	})
	e.resumeRoutes(mux, p)
	mux.HandleFunc("GET "+p+"/stream/{id}", e.serveStream)
	mux.HandleFunc("HEAD "+p+"/stream/{id}", e.serveStream)
	return mux
}

// serveStream answers the player's (Range) requests from a responsive
// reader, which makes the engine fetch the pieces under the read position
// and a read-ahead window first.
func (e *Engine) serveStream(w http.ResponseWriter, r *http.Request) {
	s := e.get(r.PathValue("id"))
	if s == nil {
		http.Error(w, "no such torrent", 404)
		return
	}
	ctx := r.Context()
	select {
	case <-s.t.GotInfo():
	case <-ctx.Done():
		return
	case <-time.After(90 * time.Second):
		http.Error(w, "no metadata from peers", 504)
		return
	}
	var f *torrent.File
	for i := 0; i < 100; i++ {
		e.mu.Lock()
		f = s.file
		e.mu.Unlock()
		if f != nil {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	if f == nil {
		http.Error(w, "no file", 404)
		return
	}
	e.mu.Lock()
	s.readers++
	e.mu.Unlock()
	defer func() {
		e.mu.Lock()
		s.readers--
		s.lastUse = time.Now()
		e.mu.Unlock()
	}()
	rd := f.NewReader()
	defer rd.Close()
	rd.SetContext(ctx)
	rd.SetResponsive()
	// About 30 s of video ahead of the player (16 MiB when unknown).
	e.mu.Lock()
	ra := s.readahead
	e.mu.Unlock()
	if ra <= 0 {
		ra = 16 << 20
	}
	rd.SetReadahead(ra)
	ct := mime.TypeByExtension(strings.ToLower(path.Ext(f.DisplayPath())))
	switch strings.ToLower(path.Ext(f.DisplayPath())) {
	case ".mkv":
		ct = "video/x-matroska"
	case ".mp4", ".m4v":
		ct = "video/mp4"
	case ".avi":
		ct = "video/x-msvideo"
	}
	if ct == "" {
		ct = "application/octet-stream"
	}
	w.Header().Set("Content-Type", ct)
	w.Header().Set("Accept-Ranges", "bytes")
	http.ServeContent(w, r, path.Base(f.DisplayPath()), time.Time{}, rd)
}

func (e *Engine) remove(id string, keep bool) {
	id = strings.ToLower(id)
	e.mu.Lock()
	s := e.sessions[id]
	delete(e.sessions, id)
	pinned := e.pinned[id]
	e.mu.Unlock()
	if s == nil {
		return
	}
	s.closeFocus()
	s.t.Drop()
	if !keep && !pinned {
		_ = os.RemoveAll(filepath.Join(e.cfg.CacheDir, id))
		e.pc.forget(id)
	}
	e.trimCache(nil)
}

func (e *Engine) clearCache() int64 {
	e.mu.Lock()
	active := map[string]bool{}
	for id := range e.sessions {
		active[id] = true
	}
	for id := range e.pinned {
		active[id] = true
	}
	e.mu.Unlock()
	var freed int64
	entries, _ := os.ReadDir(e.cfg.CacheDir)
	for _, d := range entries {
		if active[d.Name()] || !d.IsDir() {
			continue
		}
		p := filepath.Join(e.cfg.CacheDir, d.Name())
		freed += dirSize(p)
		_ = os.RemoveAll(p)
		e.pc.forget(d.Name())
	}
	return freed
}

// trimCache deletes the least recently used torrent folders not in use
// until the cache fits CacheMaxBytes.
func (e *Engine) trimCache(_ *session) {
	if e.cfg.CacheMaxBytes <= 0 {
		return
	}
	e.mu.Lock()
	active := map[string]bool{}
	for id := range e.sessions {
		active[id] = true
	}
	pinned := map[string]bool{}
	for id := range e.pinned {
		pinned[id] = true
	}
	e.mu.Unlock()
	type entry struct {
		path string
		size int64
		mod  time.Time
	}
	var list []entry
	var total int64
	dirs, _ := os.ReadDir(e.cfg.CacheDir)
	for _, d := range dirs {
		// The resume cache has its own budget (the app's); files at the top
		// (pins) are not torrents.
		if pinned[d.Name()] || !d.IsDir() {
			continue
		}
		p := filepath.Join(e.cfg.CacheDir, d.Name())
		info, err := d.Info()
		if err != nil {
			continue
		}
		size := dirSize(p)
		total += size
		if !active[d.Name()] {
			list = append(list, entry{p, size, info.ModTime()})
		}
	}
	sort.Slice(list, func(i, j int) bool { return list[i].mod.Before(list[j].mod) })
	for _, x := range list {
		if total <= e.cfg.CacheMaxBytes {
			break
		}
		_ = os.RemoveAll(x.path)
		e.pc.forget(filepath.Base(x.path))
		total -= x.size
	}
}

// janitor drops torrents nobody has read for a while (the app crashed or
// forgot to stop them) and keeps the cache in bounds.
func (e *Engine) janitor() {
	tick := time.NewTicker(30 * time.Second)
	defer tick.Stop()
	for {
		select {
		case <-e.client.Closed():
			return
		case <-tick.C:
		}
		var idle []string
		e.mu.Lock()
		for id, s := range e.sessions {
			if s.readers == 0 && time.Since(s.lastUse) > 10*time.Minute {
				idle = append(idle, id)
			}
		}
		e.mu.Unlock()
		for _, id := range idle {
			e.remove(id, e.cfg.CacheMaxBytes > 0)
		}
		e.trimCache(nil)
	}
}

func dirSize(p string) int64 {
	var n int64
	_ = filepath.WalkDir(p, func(_ string, d os.DirEntry, err error) error {
		if err == nil && !d.IsDir() {
			if info, err := d.Info(); err == nil {
				n += info.Size()
			}
		}
		return nil
	})
	return n
}

// StartJSON is Start for the C bridge: config and result as JSON.
func StartJSON(cfgJSON string) (*Engine, string) {
	var cfg Config
	if cfgJSON != "" {
		if err := json.Unmarshal([]byte(cfgJSON), &cfg); err != nil {
			return nil, `{"error":` + strconv.Quote(err.Error()) + `}`
		}
	}
	e, err := Start(cfg)
	if err != nil {
		return nil, `{"error":` + strconv.Quote(err.Error()) + `}`
	}
	b, _ := json.Marshal(map[string]any{"port": e.Port(), "token": e.Token})
	return e, string(b)
}
