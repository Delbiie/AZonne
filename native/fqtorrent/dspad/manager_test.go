package dspad

import (
	"errors"
	"sync"
	"testing"
	"time"
)

// fakeConn replays queued reports; an error ends it like an unplugged pad.
type fakeConn struct {
	mu       sync.Mutex
	queue    [][]byte
	err      error
	closed   bool
	features []byte
}

func (c *fakeConn) push(r []byte)  { c.mu.Lock(); c.queue = append(c.queue, r); c.mu.Unlock() }
func (c *fakeConn) fail(err error) { c.mu.Lock(); c.err = err; c.mu.Unlock() }
func (c *fakeConn) Read(timeout time.Duration) ([]byte, error) {
	c.mu.Lock()
	if c.err != nil {
		e := c.err
		c.mu.Unlock()
		return nil, e
	}
	if len(c.queue) > 0 {
		r := c.queue[0]
		c.queue = c.queue[1:]
		c.mu.Unlock()
		return r, nil
	}
	c.mu.Unlock()
	time.Sleep(timeout)
	return nil, nil
}
func (c *fakeConn) Feature(id byte, n int) ([]byte, error) {
	c.mu.Lock()
	c.features = append(c.features, id)
	c.mu.Unlock()
	return make([]byte, n), nil
}
func (c *fakeConn) Close() error { c.mu.Lock(); c.closed = true; c.mu.Unlock(); return nil }

type fakeBackend struct {
	mu      sync.Mutex
	devices []DeviceInfo
	conns   map[string]*fakeConn
	opens   int
	openErr error
}

func (b *fakeBackend) Enumerate() ([]DeviceInfo, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	return append([]DeviceInfo(nil), b.devices...), nil
}
func (b *fakeBackend) Open(d DeviceInfo) (Conn, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	if b.openErr != nil {
		return nil, b.openErr
	}
	b.opens++
	c := &fakeConn{}
	b.conns[d.Path] = c
	return c, nil
}
func (b *fakeBackend) conn(p string) *fakeConn {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.conns[p]
}
func (b *fakeBackend) set(d ...DeviceInfo) { b.mu.Lock(); b.devices = d; b.mu.Unlock() }

var dsBT = DeviceInfo{Path: `\\?\hid#{00001124-0000-1000-8000-00805f9b34fb}_vid&0002054c_pid&0ce6#9&67df88d&0&0000#{4d1e55b2}`,
	VID: 0x054C, PID: 0x0CE6, Kind: KindDualSense, Transport: TransportBT, UsagePage: 1, Usage: 5, InputLen: 78}

func simple(b0, b1, b2 byte) []byte {
	return []byte{0x01, 0x80, 0x80, 0x80, 0x80, b0, b1, b2, 0, 0}
}

func waitFor(t *testing.T, what string, ok func() bool) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if ok() {
			return
		}
		time.Sleep(2 * time.Millisecond)
	}
	t.Fatalf("timed out waiting for %s", what)
}

func newTestManager(be Backend, cfg Config) *Manager {
	cfg.ScanEvery = time.Hour // scans by hand
	cfg.ReadTimeout = 5 * time.Millisecond
	m := NewManager(be, cfg)
	return m
}

func TestManagerHotPlugAndReleaseOnDisconnect(t *testing.T) {
	be := &fakeBackend{conns: map[string]*fakeConn{}}
	m := newTestManager(be, Config{})
	m.Start()
	defer m.Stop()
	waitFor(t, "first scan", func() bool { return true })
	if m.Snapshot()[0].Connected {
		t.Fatal("nothing plugged in yet")
	}
	be.set(dsBT)
	m.Scan()
	s := m.Snapshot()[0]
	if !s.Connected || s.Kind != KindDualSense || s.Transport != TransportBT {
		t.Fatalf("not connected: %+v", s)
	}
	gen1 := s.Gen
	c := be.conn(dsBT.Path)
	c.push(simple(0x28, 0, 0)) // Cross, hat released
	c.push(simple(0x24, 0, 0)) // Cross + hat down
	waitFor(t, "reports", func() bool { return m.slots0().Reports == 2 })
	s = m.Snapshot()[0]
	if s.State.Buttons != BtnCross|BtnDown || s.Latched&BtnCross == 0 || s.Format != FormatBTSimple {
		t.Fatalf("held %v latched %v", ButtonNames(s.State.Buttons), ButtonNames(s.Latched))
	}
	if m.Snapshot()[0].Latched != 0 {
		t.Fatal("latch not cleared by snapshot")
	}
	// Bluetooth drops (controller off / asleep): read fails.
	c.fail(errors.New("ERROR_DEVICE_NOT_CONNECTED"))
	waitFor(t, "disconnect", func() bool { return !m.slots0().Connected })
	s = m.Snapshot()[0]
	if s.State != Neutral || s.Latched != 0 {
		t.Fatalf("buttons stuck after disconnect: %+v", s)
	}
	// Still enumerated (Windows lags behind): reopened on the next scan with
	// a new generation, so the app sees a fresh connection.
	m.Scan()
	s = m.Snapshot()[0]
	if !s.Connected || s.Gen == gen1 {
		t.Fatalf("not reconnected: %+v", s)
	}
	// Removed from the device list while the handle stays silent: closed.
	be.set()
	m.Scan()
	waitFor(t, "closed when gone", func() bool { return !m.slots0().Connected })
	if !be.conn(dsBT.Path).closed {
		t.Fatal("handle not closed")
	}
}

func (m *Manager) slots0() Slot {
	m.mu.Lock()
	defer m.mu.Unlock()
	return m.slots[0]
}

func TestManagerModeSwitchMidSession(t *testing.T) {
	be := &fakeBackend{conns: map[string]*fakeConn{}, devices: []DeviceInfo{dsBT}}
	m := newTestManager(be, Config{})
	m.Start()
	defer m.Stop()
	m.Scan()
	c := be.conn(dsBT.Path)
	c.push(simple(0x08, 0x01, 0)) // L1 in simple mode
	ext := pad([]byte{0x31, 0x10, 0x80, 0x80, 0x80, 0x80, 0, 0, 1, 0x48, 0x02, 0}, 78)
	SetCRC(ext, 78) // then another app switches the pad: circle + R1
	c.push(ext)
	waitFor(t, "both", func() bool { return m.slots0().Reports == 2 })
	s := m.Snapshot()[0]
	if s.Format != FormatBTExtended || s.State.Buttons != BtnCircle|BtnR1 {
		t.Fatalf("%v %v", s.Format, ButtonNames(s.State.Buttons))
	}
}

func TestManagerCRCFailuresAndStale(t *testing.T) {
	now := time.Unix(1000, 0)
	var nowMu sync.Mutex
	clock := func() time.Time { nowMu.Lock(); defer nowMu.Unlock(); return now }
	be := &fakeBackend{conns: map[string]*fakeConn{}, devices: []DeviceInfo{dsBT}}
	m := newTestManager(be, Config{CRCTolerance: 3, Now: clock})
	m.Start()
	defer m.Stop()
	m.Scan()
	c := be.conn(dsBT.Path)
	bad := pad([]byte{0x31, 0x10, 0x80, 0x80, 0x80, 0x80, 0, 0, 1, 0x28, 0, 0}, 78) // cross, CRC 0
	c.push(bad)
	c.push(bad)
	waitFor(t, "2 crc errors", func() bool { return m.slots0().CRCErrors == 2 })
	if m.slots0().State.Buttons != 0 {
		t.Fatal("a report failing its CRC was used")
	}
	c.push(bad) // third: tolerance reached
	c.push(bad) // accepted unchecked from now on
	waitFor(t, "accepted", func() bool { return m.slots0().Reports == 1 })
	if m.slots0().State.Buttons != BtnCross {
		t.Fatal("unchecked report not used")
	}
	// The stream stops (extended mode sends ~250/s): released after 1 s.
	nowMu.Lock()
	now = now.Add(1500 * time.Millisecond)
	nowMu.Unlock()
	waitFor(t, "stale release", func() bool { return m.slots0().State == Neutral })
	if !m.slots0().Connected {
		t.Fatal("stale pad must stay connected")
	}
}

func TestManagerForceExtendedReadsCalibration(t *testing.T) {
	be := &fakeBackend{conns: map[string]*fakeConn{}, devices: []DeviceInfo{dsBT}}
	m := newTestManager(be, Config{ForceExtended: true})
	m.Start()
	m.Scan()
	waitFor(t, "feature", func() bool {
		c := be.conn(dsBT.Path)
		c.mu.Lock()
		defer c.mu.Unlock()
		return len(c.features) == 1 && c.features[0] == 0x05
	})
	m.Stop()
	if !be.conn(dsBT.Path).closed {
		t.Fatal("Stop must close pads")
	}
	if m.Snapshot()[0].Connected {
		t.Fatal("still connected after Stop")
	}
}

func TestManagerOpenFailureRetried(t *testing.T) {
	be := &fakeBackend{conns: map[string]*fakeConn{}, devices: []DeviceInfo{dsBT}, openErr: errors.New("busy")}
	m := newTestManager(be, Config{})
	m.Start()
	defer m.Stop()
	m.Scan()
	m.Scan()
	if m.Snapshot()[0].Connected {
		t.Fatal("connected despite open error")
	}
	be.mu.Lock()
	be.openErr = nil
	be.mu.Unlock()
	m.Scan()
	if !m.Snapshot()[0].Connected {
		t.Fatal("not retried")
	}
	m.Scan() // already open: not opened twice
	if be.opens != 1 {
		t.Fatalf("opens %d", be.opens)
	}
}

func TestInject(t *testing.T) {
	m := NewManager(nil, Config{})
	if err := m.Inject(0, KindDualSense, TransportBT, simple(0x20, 0, 0)); err != nil {
		t.Fatal(err)
	}
	s := m.Snapshot()[0]
	if !s.Connected || s.State.Buttons != BtnCross|BtnUp {
		// 0x20 = cross, hat 0 = up
		t.Fatalf("%+v", s)
	}
	m.Disconnect(0)
	if m.Snapshot()[0].Connected {
		t.Fatal("disconnect")
	}
}
