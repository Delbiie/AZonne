package dspad

import (
	"encoding/binary"
	"errors"
	"sync"
	"sync/atomic"
	"time"
)

// DeviceInfo describes one HID top-level collection of a Sony pad.
type DeviceInfo struct {
	Path       string
	VID, PID   uint16
	Kind       Kind
	Transport  Transport
	UsagePage  uint16
	Usage      uint16
	InputLen   int // HidP_GetCaps InputReportByteLength (with the report id)
	FeatureLen int
}

// Conn is an open controller. Only one goroutine (its reader) uses it.
type Conn interface {
	// Read waits up to timeout for the next input report. On timeout it
	// returns (nil, nil) and keeps the read pending. The slice is valid until
	// the next call.
	Read(timeout time.Duration) ([]byte, error)
	// Feature reads feature report id (n bytes with the id).
	Feature(id byte, n int) ([]byte, error)
	Close() error
}

// Backend finds and opens controllers (Windows HID; fakes in tests).
type Backend interface {
	Enumerate() ([]DeviceInfo, error)
	Open(DeviceInfo) (Conn, error)
}

// ErrUnsupported: no HID backend on this platform.
var ErrUnsupported = errors.New("dspad: not supported on this platform")

// MaxSlots is how many controllers are tracked at once.
const MaxSlots = 4

// SlotSize is the encoded size of one Slot (see EncodeSlot).
const SlotSize = 32

// Slot is one controller as the app sees it.
type Slot struct {
	Connected bool
	Gen       uint32 // changes on every (re)connect
	Kind      Kind
	Transport Transport
	Format    Format
	State     State
	Latched   uint32 // buttons that went down since the last Snapshot
	Reports   uint32
	CRCErrors uint32
	Path      string
	last      time.Time
}

// Config tunes the Manager.
type Config struct {
	// ForceExtended reads the calibration feature report on Bluetooth
	// connects, which switches the pad to its full report (0x31 / 0x11).
	// Off by default: that switch confuses Windows' own game-controller
	// driver (and every app using it) until the pad reconnects.
	ForceExtended bool
	ScanEvery     time.Duration // default 2 s
	ReadTimeout   time.Duration // default 100 ms
	// StaleAfter: an extended-mode pad streams ~250 reports/s; when none
	// arrive for this long its buttons are released (default 1 s).
	StaleAfter time.Duration
	// CRCTolerance consecutive CRC failures switch that pad to accepting
	// reports without a valid CRC (default 25).
	CRCTolerance int
	Log          func(string)
	Now          func() time.Time
}

// Manager keeps controllers open: re-enumerates every ScanEvery, reads each
// pad in its own goroutine with timed reads, releases everything a pad held
// when it goes away.
type Manager struct {
	be  Backend
	cfg Config

	mu      sync.Mutex
	slots   [MaxSlots]Slot
	byPath  map[string]*reader
	gen     uint32
	failed  map[string]int
	stopped chan struct{}
	scanComplete atomic.Bool
	started bool
	wg      sync.WaitGroup
}

type reader struct {
	slot    int
	info    DeviceInfo
	conn    Conn
	kill    atomic.Bool
	skipCRC bool
	crcRun  int
}

// NewManager makes a manager on [be] (nil: injection only, for tests).
func NewManager(be Backend, cfg Config) *Manager {
	if cfg.ScanEvery <= 0 {
		cfg.ScanEvery = 2 * time.Second
	}
	if cfg.ReadTimeout <= 0 {
		cfg.ReadTimeout = 100 * time.Millisecond
	}
	if cfg.StaleAfter <= 0 {
		cfg.StaleAfter = time.Second
	}
	if cfg.CRCTolerance <= 0 {
		cfg.CRCTolerance = 25
	}
	if cfg.Now == nil {
		cfg.Now = time.Now
	}
	m := &Manager{be: be, cfg: cfg, byPath: map[string]*reader{}, failed: map[string]int{}}
	for i := range m.slots {
		m.slots[i].State = Neutral
	}
	return m
}

func (m *Manager) logf(s string) {
	if m.cfg.Log != nil {
		m.cfg.Log(s)
	}
}

// Start scans now and then every ScanEvery until Stop.
func (m *Manager) Start() {
	m.mu.Lock()
	if m.started {
		m.mu.Unlock()
		return
	}
	m.started = true
	m.stopped = make(chan struct{})
	stop := m.stopped
	m.mu.Unlock()
	m.wg.Add(1)
	go func() {
		defer m.wg.Done()
		t := time.NewTicker(m.cfg.ScanEvery)
		defer t.Stop()
		for {
			m.Scan()
			select {
			case <-stop:
				return
			case <-t.C:
			}
		}
	}()
}

// Stop ends scanning and closes every pad (within ReadTimeout).
func (m *Manager) Stop() {
	m.mu.Lock()
	if !m.started {
		m.mu.Unlock()
		return
	}
	m.started = false
	close(m.stopped)
	for _, r := range m.byPath {
		r.kill.Store(true)
	}
	m.mu.Unlock()
	m.wg.Wait()
}

func (m *Manager) isStopped() bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	return !m.started
}

// Scan enumerates once: opens new pads, drops ones that are gone.
func (m *Manager) Scan() {
	if m.be == nil {
		return
	}
	list, err := m.be.Enumerate()
	if err != nil {
		m.logf("enumerate: " + err.Error())
		return
	}
	present := map[string]bool{}
	for _, d := range list {
		if d.Kind == KindUnknown {
			continue
		}
		present[d.Path] = true
	}
	m.mu.Lock()
	// Gone from the device list but the handle still reads nothing: close.
	for p, r := range m.byPath {
		if !present[p] {
			r.kill.Store(true)
		}
	}
	for p := range m.failed {
		if !present[p] {
			delete(m.failed, p)
		}
	}
	m.mu.Unlock()
	for _, d := range list {
		if d.Kind == KindUnknown {
			continue
		}
		m.mu.Lock()
		_, open := m.byPath[d.Path]
		stopped := !m.started
		fails := m.failed[d.Path]
		m.mu.Unlock()
		if open || stopped {
			continue
		}
		// A pad that fails to open (just connecting, or held exclusively)
		// is retried on every scan, logged only the first few times.
		c, err := m.be.Open(d)
		if err != nil {
			m.mu.Lock()
			m.failed[d.Path] = fails + 1
			m.mu.Unlock()
			if fails < 3 {
				m.logf("open " + d.Kind.String() + ": " + err.Error())
			}
			continue
		}
		if !m.attach(d, c) {
			c.Close()
		}
	}
	m.scanComplete.Store(true)
}

// InitialScanComplete distinguishes startup inventory from hot-plug.
func (m *Manager) InitialScanComplete() bool { return m.scanComplete.Load() }

func (m *Manager) attach(d DeviceInfo, c Conn) bool {
	m.mu.Lock()
	defer m.mu.Unlock()
	if !m.started {
		return false
	}
	idx := -1
	for i := range m.slots {
		if !m.slots[i].Connected {
			idx = i
			break
		}
	}
	if idx < 0 {
		return false
	}
	delete(m.failed, d.Path)
	m.gen++
	m.slots[idx] = Slot{Connected: true, Gen: m.gen, Kind: d.Kind, Transport: d.Transport,
		State: Neutral, Path: d.Path, last: m.cfg.Now()}
	r := &reader{slot: idx, info: d, conn: c}
	m.byPath[d.Path] = r
	m.logf("connected " + d.Kind.String() + " over " + d.Transport.String())
	m.wg.Add(1)
	go m.read(r)
	return true
}

func (m *Manager) read(r *reader) {
	defer m.wg.Done()
	defer m.detach(r)
	defer r.conn.Close()
	if m.cfg.ForceExtended && r.info.Transport == TransportBT {
		id, n := byte(0x05), 41
		if r.info.Kind == KindDS4 {
			id, n = 0x02, 37
		}
		if r.info.FeatureLen > n {
			n = r.info.FeatureLen
		}
		if _, err := r.conn.Feature(id, n); err != nil {
			m.logf("extended mode: " + err.Error())
		}
	}
	for !r.kill.Load() {
		b, err := r.conn.Read(m.cfg.ReadTimeout)
		if err != nil {
			m.logf("read " + r.info.Kind.String() + ": " + err.Error())
			return
		}
		if b == nil {
			m.idle(r)
			continue
		}
		_ = m.apply(r, b)
	}
}

// detach: the pad went away; everything it held is released.
func (m *Manager) detach(r *reader) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if m.byPath[r.info.Path] == r {
		delete(m.byPath, r.info.Path)
	}
	s := &m.slots[r.slot]
	s.Connected = false
	s.State = Neutral
	s.Latched = 0
	m.logf("disconnected " + r.info.Kind.String())
}

func (m *Manager) idle(r *reader) {
	m.mu.Lock()
	defer m.mu.Unlock()
	s := &m.slots[r.slot]
	if s.Format != FormatBTExtended && s.Format != FormatDS4Extended && s.Format != FormatUSB {
		return // simple reports only come on change
	}
	if m.cfg.Now().Sub(s.last) > m.cfg.StaleAfter && s.State != Neutral {
		s.State = Neutral
		m.logf("no reports: released " + r.info.Kind.String())
	}
}

func (m *Manager) apply(r *reader, b []byte) error {
	st, f, err := Parse(r.info.Kind, r.info.Transport, b, Options{SkipCRC: r.skipCRC})
	m.mu.Lock()
	defer m.mu.Unlock()
	s := &m.slots[r.slot]
	if errors.Is(err, ErrCRC) {
		s.CRCErrors++
		r.crcRun++
		if r.crcRun >= m.cfg.CRCTolerance {
			r.skipCRC = true
			m.logf("CRC keeps failing: accepting reports unchecked")
		}
		return err
	}
	if err != nil {
		return err
	}
	r.crcRun = 0
	s.Latched |= st.Buttons &^ s.State.Buttons
	s.State = st
	s.Format = f
	s.Reports++
	s.last = m.cfg.Now()
	return nil
}

// Snapshot returns every slot and clears the latched presses.
func (m *Manager) Snapshot() [MaxSlots]Slot {
	m.mu.Lock()
	defer m.mu.Unlock()
	out := m.slots
	for i := range m.slots {
		m.slots[i].Latched = 0
	}
	return out
}

// Inject feeds a report to slot i as if a pad sent it, connecting the slot
// first (tests and the Dart FFI contract test).
func (m *Manager) Inject(i int, k Kind, tr Transport, report []byte) error {
	if i < 0 || i >= MaxSlots {
		return errors.New("dspad: bad slot")
	}
	m.mu.Lock()
	if !m.slots[i].Connected || m.slots[i].Kind != k || m.slots[i].Transport != tr {
		m.gen++
		m.slots[i] = Slot{Connected: true, Gen: m.gen, Kind: k, Transport: tr, State: Neutral, last: m.cfg.Now()}
	}
	m.mu.Unlock()
	r := &reader{slot: i, info: DeviceInfo{Kind: k, Transport: tr}}
	return m.apply(r, report)
}

// Disconnect drops slot i (tests).
func (m *Manager) Disconnect(i int) {
	if i < 0 || i >= MaxSlots {
		return
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	m.slots[i].Connected = false
	m.slots[i].State = Neutral
	m.slots[i].Latched = 0
}

// EncodeSlot writes s in the layout the app reads (SlotSize bytes, LE):
//
//	0 connected  1 kind  2 transport  3 format  4..7 gen
//	8..11 buttons  12..15 latched  16 hat  17 lx 18 ly 19 rx 20 ry 21 l2 22 r2
//	23 reserved  24..27 reports  28..31 crc errors
func EncodeSlot(s Slot, b []byte) {
	for i := 0; i < SlotSize; i++ {
		b[i] = 0
	}
	if s.Connected {
		b[0] = 1
	}
	b[1] = byte(s.Kind)
	b[2] = byte(s.Transport)
	b[3] = byte(s.Format)
	binary.LittleEndian.PutUint32(b[4:], s.Gen)
	binary.LittleEndian.PutUint32(b[8:], s.State.Buttons)
	binary.LittleEndian.PutUint32(b[12:], s.Latched)
	b[16] = s.State.Hat
	b[17], b[18], b[19], b[20] = s.State.LX, s.State.LY, s.State.RX, s.State.RY
	b[21], b[22] = s.State.L2, s.State.R2
	binary.LittleEndian.PutUint32(b[24:], s.Reports)
	binary.LittleEndian.PutUint32(b[28:], s.CRCErrors)
}
