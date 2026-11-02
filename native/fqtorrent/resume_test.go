package fqtorrent

import (
	"bytes"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

func (h *harness) post(path, body string) map[string]any {
	r, err := http.Post(h.base+path, "application/json", strings.NewReader(body))
	if err != nil {
		h.t.Fatal(err)
	}
	defer r.Body.Close()
	var out map[string]any
	_ = json.NewDecoder(r.Body).Decode(&out)
	return out
}

func (h *harness) statusAt(id string, at int64) Status {
	resp, err := http.Get(h.base + "/api/status/" + id + "?at=" + strconv.FormatInt(at, 10))
	if err != nil {
		h.t.Fatal(err)
	}
	defer resp.Body.Close()
	var st Status
	_ = json.NewDecoder(resp.Body).Decode(&st)
	return st
}

func (h *harness) del(path string) {
	req, _ := http.NewRequest("DELETE", h.base+path, nil)
	r, err := http.DefaultClient.Do(req)
	if err != nil || r.StatusCode != 200 {
		h.t.Fatalf("delete %s: %v", path, err)
	}
	r.Body.Close()
}

// A pinned (resume-cache) torrent survives stop, trim, clear and an engine
// restart, and plays again from disk with no peer at all.
func TestResumeCacheAcrossRestart(t *testing.T) {
	root := t.TempDir()
	dir := filepath.Join(root, "Clip Pack")
	_ = os.MkdirAll(dir, 0o755)
	video := makeVideo(t, dir)
	want, _ := os.ReadFile(video)
	ih, peer := seed(t, root, "Clip Pack")
	cache := t.TempDir()

	h := newHarness(t, Config{CacheDir: cache, NoDHT: true, NoDefaultTrackers: true, StartBytes: 1 << 20})
	idx := 0
	st := h.add(AddRequest{InfoHash: ih.HexString(), FileIdx: &idx, Peers: []string{peer}})
	st = h.waitReady(st.ID, 60*time.Second)
	url := "http://127.0.0.1:" + strconv.Itoa(h.e.Port()) + st.StreamPath
	if _, b := rangeGet(t, url, ""); sha256.Sum256(b) != sha256.Sum256(want) {
		t.Fatal("first play")
	}
	h.post("/api/pin", fmt.Sprintf(`{"ids":["%s"]}`, st.ID))
	if !h.status(st.ID).Pinned {
		t.Fatal("not pinned")
	}
	// Stop without keep: a pinned torrent keeps its data.
	h.del("/api/torrent/" + st.ID)
	if _, err := os.Stat(filepath.Join(cache, st.ID, pieceFile)); err != nil {
		t.Fatalf("piece file: %v", err)
	}
	h.post("/api/clear", "")
	h.e.cfg.CacheMaxBytes = 1
	h.e.trimCache(nil)
	if _, err := os.Stat(filepath.Join(cache, st.ID, infoFile)); err != nil {
		t.Fatalf("pinned data trimmed or cleared: %v", err)
	}
	h.e.Stop()

	// New engine, same cache, no peers, no trackers.
	h2 := newHarness(t, Config{CacheDir: cache, NoDHT: true, NoDefaultTrackers: true, StartBytes: 1 << 20})
	if !h2.e.isPinned(st.ID) {
		t.Fatal("pins not reloaded")
	}
	st2 := h2.add(AddRequest{InfoHash: ih.HexString(), FileIdx: &idx})
	st2 = h2.waitReady(st2.ID, 10*time.Second)
	// Ready comes with the start window; the rest of the pieces are still
	// being re-verified from disk in the background for a moment.
	for end := time.Now().Add(10 * time.Second); st2.Downloaded != int64(len(want)) && time.Now().Before(end); {
		time.Sleep(50 * time.Millisecond)
		st2 = h2.status(st2.ID)
	}
	if st2.Downloaded != int64(len(want)) || st2.Peers != 0 {
		t.Fatalf("not from disk: %+v", st2)
	}
	if a := h2.statusAt(st2.ID, int64(len(want)/2)); a.AheadBytes != int64(len(want)-len(want)/2) {
		t.Fatalf("ahead %d", a.AheadBytes)
	}
	url2 := "http://127.0.0.1:" + strconv.Itoa(h2.e.Port()) + st2.StreamPath
	mid := len(want) / 3
	if _, b := rangeGet(t, url2, fmt.Sprintf("bytes=%d-%d", mid, mid+65535)); !bytes.Equal(b, want[mid:mid+65536]) {
		t.Fatal("resume range")
	}
	// Eviction by the app while it streams (the title, or another episode
	// of the same pack, is playing): unpinned, the stream keeps working.
	h2.del("/api/cache/" + st2.ID)
	if h2.e.isPinned(st2.ID) {
		t.Fatal("purge kept pin")
	}
	if _, b := rangeGet(t, url2, fmt.Sprintf("bytes=%d-%d", mid, mid+65535)); !bytes.Equal(b, want[mid:mid+65536]) {
		t.Fatal("purge broke the live stream")
	}
	if _, err := os.Stat(filepath.Join(cache, st2.ID, infoFile)); err != nil {
		t.Fatalf("purge deleted data under a live stream: %v", err)
	}
	// Stopped without keep: unpinned now, so its data goes.
	h2.del("/api/torrent/" + st2.ID)
	if _, err := os.Stat(filepath.Join(cache, st2.ID)); !os.IsNotExist(err) {
		t.Fatalf("data kept after an evicted torrent stopped: %v", err)
	}
	// Eviction of a stopped torrent deletes it at once, pinned or not.
	st3 := h2.add(AddRequest{InfoHash: ih.HexString(), FileIdx: &idx, Peers: []string{peer}})
	h2.waitReady(st3.ID, 60*time.Second)
	h2.post("/api/pin", fmt.Sprintf(`{"ids":["%s"]}`, st3.ID))
	h2.del("/api/torrent/" + st3.ID)
	if _, err := os.Stat(filepath.Join(cache, st3.ID)); err != nil {
		t.Fatalf("pinned data gone on stop: %v", err)
	}
	h2.del("/api/cache/" + st3.ID)
	if _, err := os.Stat(filepath.Join(cache, st3.ID)); !os.IsNotExist(err) {
		t.Fatalf("purge kept data: %v", err)
	}
	if h2.e.isPinned(st3.ID) {
		t.Fatal("purge kept pin")
	}
}

// Focus downloads a window mid-file first; aheadBytes reports it.
func TestFocusAhead(t *testing.T) {
	root := t.TempDir()
	dir := filepath.Join(root, "Clip Pack")
	_ = os.MkdirAll(dir, 0o755)
	video := makeVideo(t, dir)
	want, _ := os.ReadFile(video)
	ih, peer := seed(t, root, "Clip Pack")
	h := newHarness(t, Config{NoDHT: true, NoDefaultTrackers: true, StartBytes: 1 << 20, DownloadLimit: 2 << 20})
	idx := 0
	st := h.add(AddRequest{InfoHash: ih.HexString(), FileIdx: &idx, Peers: []string{peer}})
	st = h.waitReady(st.ID, 60*time.Second)
	off := int64(len(want) * 6 / 10)
	if a := h.statusAt(st.ID, off); a.At != off {
		t.Fatalf("at %+v", a)
	}
	if out := h.post("/api/focus/"+st.ID, fmt.Sprintf(`{"offset":%d,"bytes":%d}`, off, 1<<20)); out["ok"] != true {
		t.Fatalf("focus %v", out)
	}
	deadline := time.Now().Add(30 * time.Second)
	for time.Now().Before(deadline) {
		if a := h.statusAt(st.ID, off); a.AheadBytes >= 1<<20 {
			return
		}
		time.Sleep(200 * time.Millisecond)
	}
	t.Fatalf("focus window not downloaded: %+v", h.statusAt(st.ID, off))
}

// 4.7.5: a paused torrent downloads nothing until resumed.
func TestPauseResume(t *testing.T) {
	root := t.TempDir()
	dir := filepath.Join(root, "Pause Pack")
	_ = os.MkdirAll(dir, 0o755)
	makeVideo(t, dir)
	ih, peer := seed(t, root, "Pause Pack")
	h := newHarness(t, Config{NoDHT: true, NoDefaultTrackers: true, StartBytes: 1 << 20})
	st := h.add(AddRequest{InfoHash: ih.HexString(), Peers: []string{peer}, Hold: true})
	deadline := time.Now().Add(30 * time.Second)
	for !st.HasInfo && time.Now().Before(deadline) {
		time.Sleep(100 * time.Millisecond)
		st = h.status(st.ID)
	}
	post := func(path, body string) int {
		r, err := http.Post(h.base+path, "application/json", strings.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		r.Body.Close()
		return r.StatusCode
	}
	if c := post("/api/pause/nope", `{"paused":true}`); c != 404 {
		t.Fatalf("unknown pause %d", c)
	}
	if c := post("/api/pause/"+st.ID, `{"paused":true}`); c != 200 {
		t.Fatalf("pause %d", c)
	}
	if c := post("/api/select/"+st.ID, `{"fileIdx":0}`); c != 200 {
		t.Fatalf("select %d", c)
	}
	time.Sleep(1500 * time.Millisecond)
	if st = h.status(st.ID); st.UsefulBytes != 0 || st.Ready {
		t.Fatalf("downloaded while paused: %+v", st)
	}
	if c := post("/api/pause/"+st.ID, `{"paused":false}`); c != 200 {
		t.Fatalf("resume %d", c)
	}
	if st = h.waitReady(st.ID, 60*time.Second); st.UsefulBytes == 0 {
		t.Fatalf("resumed %+v", st)
	}
}
