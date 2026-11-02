package fqtorrent

import (
	"context"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"testing"
	"time"

	"github.com/anacrolix/torrent"
	"github.com/anacrolix/torrent/bencode"
	"github.com/anacrolix/torrent/metainfo"
	"golang.org/x/time/rate"
)

// swarmSeeders shares root/name from n loopback clients, each capped at
// upBps, with pieces of pieceLen (a large real-world torrent).
func swarmSeeders(t *testing.T, root, name string, pieceLen int64, n int, upBps int) (metainfo.Hash, []string) {
	return swarmSeedersMixed(t, root, name, pieceLen, n, upBps, 0, 0)
}

// swarmSeedersMixed adds nSlow seeders capped at slowBps (a real swarm's
// stragglers, which hold requested chunks for a long time).
func swarmSeedersMixed(t *testing.T, root, name string, pieceLen int64, n int, upBps int, nSlow int, slowBps int) (metainfo.Hash, []string) {
	info := metainfo.Info{PieceLength: pieceLen}
	if err := info.BuildFromFilePath(filepath.Join(root, name)); err != nil {
		t.Fatal(err)
	}
	mi := metainfo.MetaInfo{}
	var err error
	mi.InfoBytes, err = bencode.Marshal(info)
	if err != nil {
		t.Fatal(err)
	}
	var peers []string
	for i := 0; i < n+nSlow; i++ {
		lim := upBps
		if i >= n {
			lim = slowBps
		}
		cfg := torrent.NewDefaultClientConfig()
		cfg.DataDir = root
		cfg.Seed = true
		cfg.NoDHT = true
		cfg.DisableUTP = true
		cfg.ListenPort = 0
		cfg.DisableIPv6 = true
		cfg.DisablePEX = true
		if lim > 0 {
			cfg.UploadRateLimiter = rate.NewLimiter(rate.Limit(lim), 16<<10)
		}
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
		peers = append(peers, net.JoinHostPort("127.0.0.1", strconv.Itoa(cl.LocalPort())))
	}
	return mi.HashInfoBytes(), peers
}

// makeBigPack: a pack like a scene release (nfo, sample, the movie).
func makeBigPack(t *testing.T, root string, size int64) string {
	dir := filepath.Join(root, "Big.Pack")
	_ = os.MkdirAll(filepath.Join(dir, "Sample"), 0o755)
	_ = os.WriteFile(filepath.Join(dir, "a.nfo"), make([]byte, 5000), 0o644)
	mk := func(p string, n int64) {
		out, err := exec.Command("sh", "-c", fmt.Sprintf("head -c %d /dev/urandom > '%s'", n, p)).CombinedOutput()
		if err != nil {
			t.Fatalf("%v %s", err, out)
		}
	}
	mk(filepath.Join(dir, "Sample", "sample.mkv"), 30<<20+12345)
	mk(filepath.Join(dir, "Movie.2026.1080p.mkv"), size)
	return dir
}

// headRun selects the movie of a Big.Pack swarm with a want-byte start
// target and samples the status until the head is ready.
type headRun struct {
	readyAt       time.Duration
	usefulAtReady int64
	firstReceived time.Duration // StartReceived > 0
	firstReady    time.Duration // StartReady > 0
	st            Status
	h             *harness
}

func runHead(t *testing.T, ih metainfo.Hash, peers []string, want int64, limit time.Duration) headRun {
	h := newHarness(t, Config{NoDHT: true, NoUDP: true, NoDefaultTrackers: true})
	st := h.add(AddRequest{InfoHash: ih.HexString(), Peers: peers, Hold: true})
	for i := 0; !st.HasInfo && i < 300; i++ {
		time.Sleep(100 * time.Millisecond)
		st = h.status(st.ID)
	}
	idx := -1
	for _, f := range st.Files {
		if filepath.Base(f.Path) == "Movie.2026.1080p.mkv" {
			idx = f.Index
		}
	}
	h.post("/api/select/"+st.ID, fmt.Sprintf(`{"fileIdx":%d,"startBytes":%d,"bitrateKbps":14000}`, idx, want))
	r := headRun{h: h}
	t0 := time.Now()
	for time.Since(t0) < limit {
		time.Sleep(250 * time.Millisecond)
		st = h.status(st.ID)
		el := time.Since(t0)
		t.Logf("%5.2fs useful %7.1f MB received %5.1f MB startReady %5.1f MB released %v",
			el.Seconds(), float64(st.UsefulBytes)/1e6, float64(st.StartReceived)/1e6, float64(st.StartReady)/1e6, st.Released)
		if st.StartReceived > 0 && r.firstReceived == 0 {
			r.firstReceived = el
		}
		if st.StartReady > 0 && r.firstReady == 0 {
			r.firstReady = el
		}
		if st.StartReceived < st.StartReady || st.StartReceived > st.StartBytes {
			t.Fatalf("startReceived %d outside [%d, %d]", st.StartReceived, st.StartReady, st.StartBytes)
		}
		if st.Ready {
			r.readyAt, r.usefulAtReady = el, st.UsefulBytes
			break
		}
		if st.Released {
			t.Fatalf("rest of the file released before the head: %+v", st)
		}
	}
	r.st = st
	if r.readyAt == 0 {
		t.Fatalf("head never ready; useful %d startReady %d", st.UsefulBytes, st.StartReady)
	}
	t.Logf("ready after %s with %.1f MB received", r.readyAt, float64(r.usefulAtReady)/1e6)
	return r
}

// The 4.7.6 report: 20 MB/s arriving, the prebuffer at 0 % of 21 MB.
// The head (and the 2 MiB tail) must come first: by the time the start
// target is ready, hardly more than its pieces may have been received,
// and only then the rest of the file. Light: a 160 MB movie, 1 MiB
// pieces, 3 fast seeders and 3 stragglers.
func TestHeadFirstThenRelease(t *testing.T) {
	root := t.TempDir()
	makeBigPack(t, root, 160<<20)
	pl := int64(1 << 20)
	ih, peers := swarmSeedersMixed(t, root, "Big.Pack", pl, 3, 4<<20, 3, 40<<10)
	want := int64(21 << 20)
	r := runHead(t, ih, peers, want, 60*time.Second)
	// head pieces + tail pieces + the in-flight slack of a few pieces.
	head := (want/pl + 1) * pl
	tail := (2<<20/pl + 1) * pl
	if lim := head + tail + 8*pl; r.usefulAtReady > lim {
		t.Fatalf("%d bytes received before the %d byte head was ready (limit %d): requests went elsewhere",
			r.usefulAtReady, want, lim)
	}
	// Then the rest of the file follows.
	deadline := time.Now().Add(60 * time.Second)
	st := r.st
	for time.Now().Before(deadline) && (!st.Released || st.Progress < .999) {
		time.Sleep(250 * time.Millisecond)
		st = r.h.status(st.ID)
	}
	if !st.Released || st.Progress < .999 {
		t.Fatalf("rest not downloaded after the head: %+v", st)
	}
}

// The real-world shape: 16 MiB pieces of a 1.5 GB movie, fast seeders
// and stragglers. FQT_SWARM=1 (heavy); FQT_SWARM_PL (MiB) and
// FQT_SWARM_SLOW (stragglers) vary it.
func TestSwarmHeadFirst(t *testing.T) {
	if os.Getenv("FQT_SWARM") == "" {
		t.Skip("FQT_SWARM=1")
	}
	root := t.TempDir()
	makeBigPack(t, root, 1536<<20)
	pl := int64(16 << 20)
	if v := os.Getenv("FQT_SWARM_PL"); v != "" {
		n, _ := strconv.Atoi(v)
		pl = int64(n) << 20
	}
	nSlow := 8
	if v := os.Getenv("FQT_SWARM_SLOW"); v != "" {
		nSlow, _ = strconv.Atoi(v)
	}
	ih, peers := swarmSeedersMixed(t, root, "Big.Pack", pl, 4, 5<<20, nSlow, 40<<10)
	want := int64(21 << 20)
	r := runHead(t, ih, peers, want, 40*time.Second)
	head := (want/pl + 1) * pl
	tail := (2<<20/pl + 1) * pl
	if lim := head + tail + 2*pl; r.usefulAtReady > lim {
		t.Fatalf("%d bytes received before the head was ready (limit %d)", r.usefulAtReady, lim)
	}
	if r.firstReceived == 0 || r.firstReceived > time.Second {
		t.Fatalf("no visible head progress within 1 s (first at %s)", r.firstReceived)
	}
}
