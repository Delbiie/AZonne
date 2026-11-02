// dsdiag: checks how Windows delivers a DualSense / DUALSHOCK 4 to apps.
// Lists every HID collection with Sony's vendor id, opens the gamepad ones,
// and for 15 s prints which report ids arrive, the report rate and the
// decoded buttons; alongside, what the old winmm joystick API sees.
//
//	dsdiag.exe              15 s, simple mode untouched
//	dsdiag.exe -t 30        30 s
//	dsdiag.exe -extended    also read feature report 0x05 (switches a
//	                        Bluetooth DualSense to report 0x31 until it reconnects)
//	dsdiag.exe -raw         hex dump of the first reports of each id
package main

import (
	"encoding/hex"
	"flag"
	"fmt"
	"os"
	"sort"
	"strings"
	"sync"
	"syscall"
	"time"
	"unsafe"

	"fqtorrent/dspad"
)

var (
	winmm          = syscall.NewLazyDLL("winmm.dll")
	pJoyGetNumDevs = winmm.NewProc("joyGetNumDevs")
	pJoyGetDevCaps = winmm.NewProc("joyGetDevCapsW")
	pJoyGetPosEx   = winmm.NewProc("joyGetPosEx")
)

type stats struct {
	mu       sync.Mutex
	ids      map[byte]int
	crcBad   int
	other    int
	first    time.Time
	last     time.Time
	buttons  uint32
	changes  int
	format   dspad.Format
	rawShown map[byte]int
}

func main() {
	secs := flag.Int("t", 15, "seconds to listen")
	extended := flag.Bool("extended", false, "read feature report 0x05 first (forces Bluetooth report 0x31)")
	raw := flag.Bool("raw", false, "hex dump the first 3 reports of each report id")
	flag.Parse()
	fmt.Printf("dsdiag 4.7.8 - FlixQuest Pro controller check (%s)\n\n", time.Now().Format("2006-01-02 15:04:05 MST"))

	all, total, err := dspad.EnumerateAll()
	if err != nil {
		fmt.Println("HID enumeration failed:", err)
		os.Exit(1)
	}
	fmt.Printf("HID collections present: %d, with Sony vendor id 054C: %d\n", total, len(all))
	var pads []dspad.DeviceInfo
	for i, d := range all {
		if d.Err != nil {
			fmt.Printf("  [%d] could not query: %v\n      %s\n", i, d.Err, d.Path)
			continue
		}
		fmt.Printf("  [%d] PID %04X %-15s %-9s usage %02X:%02X  input %d B  feature %d B  %q\n      %s\n",
			i, d.PID, d.Kind, d.Transport, d.UsagePage, d.Usage, d.InputLen, d.FeatureLen, d.Product, d.Path)
		if d.Kind != dspad.KindUnknown && d.UsagePage == 1 && (d.Usage == 5 || d.Usage == 4) {
			pads = append(pads, d.DeviceInfo)
		}
	}
	if len(pads) == 0 {
		fmt.Println("\nNo DualSense / DUALSHOCK 4 gamepad found. Is it paired and switched on (light bar lit)?")
		winmmList()
		os.Exit(2)
	}
	be, err := dspad.NewBackend()
	if err != nil {
		fmt.Println("HID backend:", err)
		os.Exit(1)
	}
	winmmList()
	fmt.Printf("\nListening %d s. Press every button, move both sticks and both triggers.\n\n", *secs)

	deadline := time.Now().Add(time.Duration(*secs) * time.Second)
	var wg sync.WaitGroup
	results := make([]*stats, len(pads))
	for i, d := range pads {
		st := &stats{ids: map[byte]int{}, rawShown: map[byte]int{}}
		results[i] = st
		c, err := be.Open(d)
		if err != nil {
			fmt.Printf("pad %d: open failed: %v (another program may hold it exclusively)\n", i, err)
			continue
		}
		wg.Add(1)
		go func(i int, d dspad.DeviceInfo, c dspad.Conn, st *stats) {
			defer wg.Done()
			defer c.Close()
			if *extended && d.Transport == dspad.TransportBT {
				id, n := byte(0x05), 41
				if d.Kind == dspad.KindDS4 {
					id, n = 0x02, 37
				}
				if d.FeatureLen > n {
					n = d.FeatureLen
				}
				b, err := c.Feature(id, n)
				fmt.Printf("pad %d: feature report 0x%02X: %d bytes, err=%v\n", i, id, len(b), err)
			}
			skip := false
			crcRun := 0
			for time.Now().Before(deadline) {
				b, err := c.Read(100 * time.Millisecond)
				if err != nil {
					fmt.Printf("pad %d: read error: %v (disconnected?)\n", i, err)
					return
				}
				if b == nil {
					continue
				}
				now := time.Now()
				st.mu.Lock()
				if st.first.IsZero() {
					st.first = now
				}
				st.last = now
				st.ids[b[0]]++
				if *raw && st.rawShown[b[0]] < 3 {
					st.rawShown[b[0]]++
					n := len(b)
					if n > 80 {
						n = 80
					}
					fmt.Printf("pad %d raw %02X (%d B): %s\n", i, b[0], len(b), hex.EncodeToString(b[:n]))
				}
				s, f, perr := dspad.Parse(d.Kind, d.Transport, b, dspad.Options{SkipCRC: skip})
				switch {
				case perr == dspad.ErrCRC:
					st.crcBad++
					crcRun++
					if crcRun == 25 {
						skip = true
						fmt.Printf("pad %d: 25 CRC failures in a row - accepting unchecked\n", i)
					}
				case perr != nil:
					st.other++
				default:
					crcRun = 0
					if st.format != f {
						fmt.Printf("pad %d: report format now %s\n", i, f)
						st.format = f
					}
					if s.Buttons != st.buttons {
						st.changes++
						st.buttons = s.Buttons
						fmt.Printf("%s pad %d  %-16s buttons [%s]  L(%3d,%3d) R(%3d,%3d) L2 %3d R2 %3d\n",
							now.Format("15:04:05.000"), i, f, strings.Join(dspad.ButtonNames(s.Buttons), " "),
							s.LX, s.LY, s.RX, s.RY, s.L2, s.R2)
					}
				}
				st.mu.Unlock()
			}
		}(i, d, c, st)
	}
	wmDone := make(chan string)
	go func() { wmDone <- winmmWatch(deadline) }()
	wg.Wait()
	wm := <-wmDone

	fmt.Println("\n=== summary ===")
	for i, st := range results {
		st.mu.Lock()
		d := pads[i]
		fmt.Printf("pad %d: %s over %s\n", i, d.Kind, d.Transport)
		var ids []int
		total := 0
		for id, n := range st.ids {
			ids = append(ids, int(id))
			total += n
		}
		sort.Ints(ids)
		for _, id := range ids {
			fmt.Printf("  report 0x%02X: %d\n", id, st.ids[byte(id)])
		}
		dur := st.last.Sub(st.first).Seconds()
		rate := 0.0
		if dur > 0 {
			rate = float64(total) / dur
		}
		fmt.Printf("  total %d reports, %.0f/s, CRC failures %d, other/ignored %d, button changes %d, last format %s\n",
			total, rate, st.crcBad, st.other, st.changes, st.format)
		if total == 0 {
			fmt.Println("  NO REPORTS - Windows lists the pad but delivers no input")
		}
		st.mu.Unlock()
	}
	fmt.Println(wm)
}

type joyInfoEx struct {
	Size, Flags, X, Y, Z, R, U, V, Buttons, ButtonNumber, POV, Reserved1, Reserved2 uint32
}

func winmmIDs() []int {
	n, _, _ := pJoyGetNumDevs.Call()
	var out []int
	caps := make([]byte, 728)
	for id := 0; id < int(n) && id < 16; id++ {
		if r, _, _ := pJoyGetDevCaps.Call(uintptr(id), uintptr(unsafe.Pointer(&caps[0])), 728); r != 0 {
			continue
		}
		vid := int(caps[0]) | int(caps[1])<<8
		if vid != dspad.VendorSony {
			continue
		}
		var j joyInfoEx
		j.Size, j.Flags = uint32(unsafe.Sizeof(j)), 0xFF
		if r, _, _ := pJoyGetPosEx.Call(uintptr(id), uintptr(unsafe.Pointer(&j))); r == 0 {
			out = append(out, id)
		}
	}
	return out
}

func winmmList() {
	if err := winmm.Load(); err != nil {
		fmt.Println("winmm: not available")
		return
	}
	fmt.Printf("winmm (old API, 4.7.7 and earlier) sees Sony joystick ids: %v\n", winmmIDs())
}

// winmmWatch counts button changes the old winmm path would have seen.
func winmmWatch(deadline time.Time) string {
	if winmm.Load() != nil {
		return "winmm: not available"
	}
	ids := winmmIDs()
	if len(ids) == 0 {
		return "winmm: no Sony joystick visible (the old 4.7.7 input path would see nothing)"
	}
	changes := map[int]int{}
	fails := map[int]int{}
	last := map[int][2]uint32{}
	for time.Now().Before(deadline) {
		for _, id := range ids {
			var j joyInfoEx
			j.Size, j.Flags = uint32(unsafe.Sizeof(j)), 0xFF
			if r, _, _ := pJoyGetPosEx.Call(uintptr(id), uintptr(unsafe.Pointer(&j))); r != 0 {
				fails[id]++
				continue
			}
			now := [2]uint32{j.Buttons, j.POV}
			if p, ok := last[id]; ok && p != now {
				changes[id]++
			}
			last[id] = now
		}
		time.Sleep(16 * time.Millisecond)
	}
	var b strings.Builder
	for _, id := range ids {
		fmt.Fprintf(&b, "winmm joystick %d: %d button/D-pad changes seen, %d failed polls\n", id, changes[id], fails[id])
	}
	b.WriteString("(If raw HID shows many button changes but winmm few or none, the old input path was the problem.)")
	return b.String()
}
