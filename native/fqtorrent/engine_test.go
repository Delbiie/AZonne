package fqtorrent

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/anacrolix/torrent"
	"github.com/anacrolix/torrent/bencode"
	"github.com/anacrolix/torrent/metainfo"
)

type harness struct {
	t    *testing.T
	e    *Engine
	base string
}

func newHarness(t *testing.T, cfg Config) *harness {
	if cfg.CacheDir == "" {
		cfg.CacheDir = t.TempDir()
	}
	if os.Getenv("FQT_TEST_NOUDP") != "" {
		cfg.NoUDP = true
	}
	e, err := Start(cfg)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(e.Stop)
	return &harness{t, e, fmt.Sprintf("http://127.0.0.1:%d/%s", e.Port(), e.Token)}
}

func (h *harness) add(req AddRequest) Status {
	b, _ := json.Marshal(req)
	resp, err := http.Post(h.base+"/api/add", "application/json", bytes.NewReader(b))
	if err != nil {
		h.t.Fatal(err)
	}
	defer resp.Body.Close()
	var st Status
	body, _ := io.ReadAll(resp.Body)
	if resp.StatusCode != 200 {
		h.t.Fatalf("add: %d %s", resp.StatusCode, body)
	}
	_ = json.Unmarshal(body, &st)
	return st
}

func (h *harness) status(id string) Status {
	resp, err := http.Get(h.base + "/api/status/" + id + "?files=1")
	if err != nil {
		h.t.Fatal(err)
	}
	defer resp.Body.Close()
	var st Status
	_ = json.NewDecoder(resp.Body).Decode(&st)
	return st
}

func (h *harness) waitReady(id string, d time.Duration) Status {
	deadline := time.Now().Add(d)
	var st Status
	for time.Now().Before(deadline) {
		st = h.status(id)
		if st.Ready {
			return st
		}
		time.Sleep(250 * time.Millisecond)
	}
	h.t.Fatalf("not ready after %s: %+v", d, st)
	return st
}

func rangeGet(t *testing.T, url, rng string) (*http.Response, []byte) {
	req, _ := http.NewRequest("GET", url, nil)
	if rng != "" {
		req.Header.Set("Range", rng)
	}
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(resp.Body)
	if err != nil {
		t.Fatal(err)
	}
	return resp, b
}

// makeVideo encodes a short real MP4 (moov first) for the local seeder.
func makeVideo(t *testing.T, dir string) string {
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		t.Skip("ffmpeg not installed")
	}
	p := filepath.Join(dir, "clip.mp4")
	out, err := exec.Command("ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc2=size=640x360:rate=24",
		"-f", "lavfi", "-i", "sine=frequency=440", "-t", "20", "-c:v", "libx264", "-preset", "ultrafast",
		"-b:v", "3M", "-c:a", "aac", "-movflags", "+faststart", "-y", p).CombinedOutput()
	if err != nil {
		t.Fatalf("ffmpeg: %v %s", err, out)
	}
	// A second file so the test proves fileIdx picks the right one.
	_ = os.WriteFile(filepath.Join(dir, "readme.txt"), bytes.Repeat([]byte("x"), 300<<10), 0o644)
	return p
}

// seed shares dir/<name> from its own client on loopback.
func seed(t *testing.T, root, name string) (metainfo.Hash, string) {
	info := metainfo.Info{PieceLength: 256 << 10}
	if err := info.BuildFromFilePath(filepath.Join(root, name)); err != nil {
		t.Fatal(err)
	}
	mi := metainfo.MetaInfo{}
	var err error
	mi.InfoBytes, err = bencode.Marshal(info)
	if err != nil {
		t.Fatal(err)
	}
	cfg := torrent.NewDefaultClientConfig()
	cfg.DataDir = root
	cfg.Seed = true
	cfg.NoDHT = true
	cfg.ListenPort = 0
	cfg.DisableIPv6 = true
	cl, err := torrent.NewClient(cfg)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { cl.Close() })
	tt, err := cl.AddTorrent(&mi)
	if err != nil {
		t.Fatal(err)
	}
	if err := tt.VerifyDataContext(context.Background()); err != nil {
		t.Fatal(err)
	}
	if tt.BytesMissing() != 0 {
		t.Fatalf("seeder incomplete: %d", tt.BytesMissing())
	}
	port := cl.LocalPort()
	return mi.HashInfoBytes(), net.JoinHostPort("127.0.0.1", strconv.Itoa(port))
}

func TestLocalSeederRangeStreaming(t *testing.T) {
	root := t.TempDir()
	dir := filepath.Join(root, "Clip Pack")
	_ = os.MkdirAll(dir, 0o755)
	video := makeVideo(t, dir)
	want, _ := os.ReadFile(video)
	ih, peer := seed(t, root, "Clip Pack")

	h := newHarness(t, Config{NoDHT: true, NoDefaultTrackers: true, StartBytes: 1 << 20})
	// Files are sorted by path: clip.mp4 = 0, readme.txt = 1. Ask for 0 and
	// pass the peer the way a Stremio stream's sources would carry trackers.
	idx := 0
	st := h.add(AddRequest{InfoHash: ih.HexString(), FileIdx: &idx, Peers: []string{peer},
		Sources: []string{"tracker:udp://127.0.0.1:1/announce", "dht:" + ih.HexString()}})
	if st.ID != ih.HexString() {
		t.Fatalf("id %q", st.ID)
	}
	st = h.waitReady(st.ID, 60*time.Second)
	if !strings.HasSuffix(st.File, "clip.mp4") || st.FileSize != int64(len(want)) || len(st.Files) != 2 {
		t.Fatalf("status %+v", st)
	}
	if st.BufferPercent < 100 || st.Peers < 1 {
		t.Fatalf("buffer/peers %+v", st)
	}
	url := "http://127.0.0.1:" + strconv.Itoa(h.e.Port()) + st.StreamPath

	// Open-ended first range, like ExoPlayer's first request.
	resp, b := rangeGet(t, url, "bytes=0-1023")
	if resp.StatusCode != 206 || resp.Header.Get("Content-Range") != fmt.Sprintf("bytes 0-1023/%d", len(want)) ||
		len(b) != 1024 || !bytes.Equal(b, want[:1024]) || string(b[4:8]) != "ftyp" {
		t.Fatalf("first range: %d %q %d", resp.StatusCode, resp.Header.Get("Content-Range"), len(b))
	}
	if resp.Header.Get("Content-Type") != "video/mp4" || resp.Header.Get("Accept-Ranges") != "bytes" {
		t.Fatalf("headers %v", resp.Header)
	}
	// A seek into the middle and the tail (moov/indexes live there for some files).
	mid := len(want) / 2
	resp, b = rangeGet(t, url, fmt.Sprintf("bytes=%d-%d", mid, mid+65535))
	if resp.StatusCode != 206 || !bytes.Equal(b, want[mid:mid+65536]) {
		t.Fatalf("middle range %d", resp.StatusCode)
	}
	resp, b = rangeGet(t, url, "bytes=-4096")
	if resp.StatusCode != 206 || !bytes.Equal(b, want[len(want)-4096:]) {
		t.Fatalf("suffix range %d", resp.StatusCode)
	}
	resp, b = rangeGet(t, url, fmt.Sprintf("bytes=%d-", len(want)+10))
	if resp.StatusCode != 416 {
		t.Fatalf("out of range: %d", resp.StatusCode)
	}
	// HEAD tells the size.
	hr, _ := http.Head(url)
	if hr.ContentLength != int64(len(want)) {
		t.Fatalf("HEAD length %d", hr.ContentLength)
	}
	// The whole file, byte for byte.
	resp, b = rangeGet(t, url, "")
	if resp.StatusCode != 200 || sha256.Sum256(b) != sha256.Sum256(want) {
		t.Fatalf("full body %d len %d", resp.StatusCode, len(b))
	}
	// A real demuxer can play it from the server.
	if out, err := exec.Command("ffprobe", "-v", "error", "-show_entries", "stream=codec_name", "-of", "csv=p=0", url).CombinedOutput(); err != nil ||
		!strings.Contains(string(out), "h264") || !strings.Contains(string(out), "aac") {
		t.Fatalf("ffprobe: %v %s", err, out)
	}
	// Wrong token: nothing.
	bad := strings.Replace(url, h.e.Token, strings.Repeat("0", 32), 1)
	if r, _ := http.Get(bad); r.StatusCode != 404 {
		t.Fatalf("bad token served: %d", r.StatusCode)
	}
	// The other file was never wanted.
	if st := h.status(st.ID); st.Downloaded != int64(len(want)) {
		t.Fatalf("downloaded %d", st.Downloaded)
	}
	cache := filepath.Join(h.e.cfg.CacheDir, st.ID)
	if _, err := os.Stat(cache); err != nil {
		t.Fatalf("cache dir: %v", err)
	}
	// Stop removes the data.
	req, _ := http.NewRequest("DELETE", h.base+"/api/torrent/"+st.ID, nil)
	if r, err := http.DefaultClient.Do(req); err != nil || r.StatusCode != 200 {
		t.Fatal("delete")
	}
	if _, err := os.Stat(cache); !os.IsNotExist(err) {
		t.Fatalf("cache kept after stop: %v", err)
	}
	if r, _ := http.Get(url); r.StatusCode != 404 {
		t.Fatalf("stream after stop: %d", r.StatusCode)
	}
}

func TestBadRequests(t *testing.T) {
	h := newHarness(t, Config{NoDHT: true, NoDefaultTrackers: true})
	for _, body := range []string{`{"infoHash":"abc"}`, `{"magnet":"http://x"}`, `nope`} {
		r, _ := http.Post(h.base+"/api/add", "application/json", strings.NewReader(body))
		if r.StatusCode != 400 {
			t.Fatalf("%s: %d", body, r.StatusCode)
		}
	}
	if r, _ := http.Get(h.base + "/api/status/" + strings.Repeat("a", 40)); r.StatusCode != 404 {
		t.Fatal("status of unknown")
	}
}

func TestCacheTrimAndClear(t *testing.T) {
	dir := t.TempDir()
	for i, age := range []time.Duration{3 * time.Hour, 2 * time.Hour, time.Hour} {
		p := filepath.Join(dir, fmt.Sprintf("%040d", i))
		_ = os.MkdirAll(p, 0o755)
		_ = os.WriteFile(filepath.Join(p, "f"), make([]byte, 1<<20), 0o644)
		_ = os.Chtimes(p, time.Now().Add(-age), time.Now().Add(-age))
	}
	h := newHarness(t, Config{CacheDir: dir, CacheMaxBytes: 2<<20 + 100, NoDHT: true})
	h.e.trimCache(nil)
	if _, err := os.Stat(filepath.Join(dir, fmt.Sprintf("%040d", 0))); !os.IsNotExist(err) {
		t.Fatal("oldest kept")
	}
	if _, err := os.Stat(filepath.Join(dir, fmt.Sprintf("%040d", 2))); err != nil {
		t.Fatal("newest dropped")
	}
	r, _ := http.Post(h.base+"/api/clear", "application/json", nil)
	var out map[string]int64
	_ = json.NewDecoder(r.Body).Decode(&out)
	if out["freed"] != 2<<20 {
		t.Fatalf("freed %v", out)
	}
}

func TestPickFileAndSources(t *testing.T) {
	if f := pickFile(nil, 3, ""); f != nil {
		t.Fatal("empty")
	}
}

// Sintel (CC BY, Blender Foundation) from the real swarm, the way the app
// gets a Torrentio-style stream: infoHash, fileIdx, sources. Peers need UDP
// or raw TCP; the .torrent (with its HTTPS web seed) is the default, override
// with FQT_TORRENT_URL (set it to "none" for infoHash + trackers only).
// FQT_LIVE=1 go test -run LiveSintel -v
func TestLiveSintel(t *testing.T) {
	if os.Getenv("FQT_LIVE") == "" {
		t.Skip("set FQT_LIVE=1")
	}
	h := newHarness(t, Config{StartBytes: 4 << 20, Debug: os.Getenv("FQT_DEBUG") != ""})
	const ih = "08ada5a7a6183aae1e09d831df6748d566095a10"
	sources := []string{
		"tracker:udp://explodie.org:6969", "tracker:udp://tracker.coppersurfer.tk:6969",
		"tracker:udp://tracker.empire-js.us:1337", "tracker:udp://tracker.leechers-paradise.org:6969",
		"tracker:udp://tracker.opentrackr.org:1337/announce",
		"tracker:wss://tracker.btorrent.xyz", "tracker:wss://tracker.fastcast.nz", "tracker:wss://tracker.openwebtorrent.com",
		"dht:" + ih,
	}
	req := AddRequest{InfoHash: ih, Sources: sources, FileName: "Sintel.mp4",
		TorrentURL: "https://webtorrent.io/torrents/sintel.torrent"}
	switch u := os.Getenv("FQT_TORRENT_URL"); u {
	case "":
	case "none":
		req.TorrentURL = ""
	default:
		req.TorrentURL = u
	}
	start := time.Now()
	st := h.add(req)
	var meta time.Duration
	for {
		st = h.status(st.ID)
		if st.HasInfo && meta == 0 {
			meta = time.Since(start)
			t.Logf("metadata after %s: %s, files %+v", meta.Round(time.Millisecond), st.Name, st.Files)
		}
		if st.Ready {
			break
		}
		if time.Since(start) > 6*time.Minute {
			t.Fatalf("not ready: %+v", st)
		}
		time.Sleep(time.Second)
		if int(time.Since(start).Seconds())%10 == 0 {
			t.Logf("t+%s peers %d/%d seeds %d %.0f KB/s buffer %.0f%%", time.Since(start).Round(time.Second),
				st.Peers, st.TotalPeers, st.Seeds, st.DownSpeed/1024, st.BufferPercent)
		}
	}
	t.Logf("ready after %s: %s %d bytes, peers %d seeds %d, %.0f KB/s", time.Since(start).Round(time.Millisecond),
		st.File, st.FileSize, st.Peers, st.Seeds, st.DownSpeed/1024)
	url := "http://127.0.0.1:" + strconv.Itoa(h.e.Port()) + st.StreamPath
	resp, b := rangeGet(t, url, "bytes=0-65535")
	if resp.StatusCode != 206 || resp.Header.Get("Content-Range") != fmt.Sprintf("bytes 0-65535/%d", st.FileSize) ||
		len(b) != 65536 || string(b[4:8]) != "ftyp" {
		t.Fatalf("first range: %d %q", resp.StatusCode, resp.Header.Get("Content-Range"))
	}
	t.Logf("range 0-65535: 206 %s, ftyp brand %q", resp.Header.Get("Content-Range"), b[8:12])
	// A seek to 40% (fetched on demand from the swarm).
	off := st.FileSize * 4 / 10
	s2 := time.Now()
	resp, b = rangeGet(t, url, fmt.Sprintf("bytes=%d-%d", off, off+262143))
	if resp.StatusCode != 206 || len(b) != 262144 {
		t.Fatalf("seek range %d %d", resp.StatusCode, len(b))
	}
	t.Logf("seek to %d: 206 %s in %s", off, resp.Header.Get("Content-Range"), time.Since(s2).Round(time.Millisecond))
	// ffprobe reads the container through the server (the moov atom may sit
	// at the end; it is fetched with a Range request too).
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Minute)
	defer cancel()
	out, err := exec.CommandContext(ctx, "ffprobe", "-v", "error", "-show_entries", "format=duration:stream=codec_name,width,height",
		"-of", "default=nw=1", url).CombinedOutput()
	if err != nil {
		t.Fatalf("ffprobe: %v %s", err, out)
	}
	t.Logf("ffprobe via localhost: %s", strings.ReplaceAll(strings.TrimSpace(string(out)), "\n", ", "))
	if !strings.Contains(string(out), "h264") {
		t.Fatalf("no h264 stream: %s", out)
	}
	// Decode 5 s of real frames from the seek point.
	ctx2, cancel2 := context.WithTimeout(context.Background(), 4*time.Minute)
	defer cancel2()
	out, err = exec.CommandContext(ctx2, "ffmpeg", "-v", "error", "-ss", "120", "-i", url, "-t", "5", "-f", "null", "-").CombinedOutput()
	if err != nil {
		t.Fatalf("decode: %v %s", err, out)
	}
	st = h.status(st.ID)
	t.Logf("decoded 5 s at 2:00 OK; downloaded %d of %d (%.1f%%)", st.Downloaded, st.FileSize, st.Progress*100)
}

func TestReadaheadFor(t *testing.T) {
	if got := readaheadFor(0); got != 16<<20 {
		t.Fatalf("default %d", got)
	}
	if got := readaheadFor(1000); got != 8<<20 {
		t.Fatalf("low bitrate clamps to 8 MiB, got %d", got)
	}
	if got := readaheadFor(8000); got != 30_000_000 {
		t.Fatalf("8 Mbit/s -> 30 MB, got %d", got)
	}
	if got := readaheadFor(80000); got != 96<<20 {
		t.Fatalf("high bitrate clamps to 96 MiB, got %d", got)
	}
}

func TestHttpsWebSeeds(t *testing.T) {
	got := httpsWebSeeds([]string{"http://archive.org/download/", "http://example.com/x/"})
	want := []string{"http://archive.org/download/", "http://example.com/x/", "https://archive.org/download/"}
	if strings.Join(got, ",") != strings.Join(want, ",") {
		t.Fatalf("got %v", got)
	}
}

// 4.7.5: hold fetches the metadata only; no payload until select, which
// then prebuffers exactly the asked start of the chosen file.
func TestHoldThenSelect(t *testing.T) {
	root := t.TempDir()
	dir := filepath.Join(root, "Clip Pack")
	_ = os.MkdirAll(dir, 0o755)
	video := makeVideo(t, dir)
	want, _ := os.ReadFile(video)
	ih, peer := seed(t, root, "Clip Pack")

	h := newHarness(t, Config{NoDHT: true, NoDefaultTrackers: true, StartBytes: 1 << 20})
	st := h.add(AddRequest{InfoHash: ih.HexString(), Peers: []string{peer}, Hold: true})
	deadline := time.Now().Add(30 * time.Second)
	for !st.HasInfo && time.Now().Before(deadline) {
		time.Sleep(100 * time.Millisecond)
		st = h.status(st.ID)
	}
	if !st.HasInfo || !st.Hold || len(st.Files) != 2 || st.FileIdx != -1 {
		t.Fatalf("held status %+v", st)
	}
	// Give the swarm time: still nothing of the payload may arrive.
	time.Sleep(1500 * time.Millisecond)
	st = h.status(st.ID)
	if st.UsefulBytes != 0 || st.Downloaded != 0 || st.Ready {
		t.Fatalf("payload before select: %+v", st)
	}
	// A stream request while held is refused, not served.
	url := "http://127.0.0.1:" + strconv.Itoa(h.e.Port()) + st.StreamPath
	if r, _ := http.Get(url); r.StatusCode != 404 {
		t.Fatalf("held stream served: %d", r.StatusCode)
	}
	// Out of range select is an error.
	post := func(body string) int {
		r, err := http.Post(h.base+"/api/select/"+st.ID, "application/json", strings.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		r.Body.Close()
		return r.StatusCode
	}
	if c := post(`{"fileIdx":7}`); c != 409 {
		t.Fatalf("bad select %d", c)
	}
	if c := post(fmt.Sprintf(`{"fileIdx":0,"startBytes":%d,"bitrateKbps":3000}`, 3<<20)); c != 200 {
		t.Fatalf("select %d", c)
	}
	st = h.waitReady(st.ID, 60*time.Second)
	if st.Hold || st.FileIdx != 0 || st.StartBytes != 3<<20 || st.StartReady != 3<<20 || st.UsefulBytes < 3<<20 {
		t.Fatalf("selected %+v", st)
	}
	resp, b := rangeGet(t, url, "bytes=0-1023")
	if resp.StatusCode != 206 || !bytes.Equal(b, want[:1024]) {
		t.Fatalf("range after select %d", resp.StatusCode)
	}
}
