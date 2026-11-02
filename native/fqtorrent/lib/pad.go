// The controller bridge (Windows raw HID; see package dspad):
//
//	int  fqp_start(int flags)          // 1: reading, 0: no HID here; flags&1: force extended mode
//	int  fqp_poll(uint8_t* buf, int n) // copies up to 4 slots of 32 bytes; never blocks on I/O
//	void fqp_stop(void)
//	char* fqp_log(void)                // recent log lines (free with fqt_free)
//	int  fqp_inject(int slot, int kind, int transport, const uint8_t* r, int n) // tests
package main

/*
#include <stdint.h>
*/
import "C"

import (
	"strings"
	"sync"
	"time"
	"unsafe"

	"fqtorrent/dspad"
)

var (
	padMu   sync.Mutex
	pad     *dspad.Manager
	padLive bool
	padLogs []string
)

func padLog(s string) {
	padMu.Lock()
	defer padMu.Unlock()
	padLogs = append(padLogs, time.Now().Format("15:04:05.000")+" "+s)
	if len(padLogs) > 64 {
		padLogs = padLogs[len(padLogs)-64:]
	}
}

func padManager() *dspad.Manager {
	if pad == nil {
		pad = dspad.NewManager(nil, dspad.Config{Log: padLog})
	}
	return pad
}

//export fqp_start
func fqp_start(flags C.int) C.int {
	padMu.Lock()
	if padLive {
		padMu.Unlock()
		return 1
	}
	padMu.Unlock()
	be, err := dspad.NewBackend()
	if err != nil {
		padLog("no HID backend: " + err.Error())
		return 0
	}
	m := dspad.NewManager(be, dspad.Config{ForceExtended: flags&1 != 0, Log: padLog})
	padMu.Lock()
	pad = m
	padLive = true
	padMu.Unlock()
	m.Start()
	return 1
}

//export fqp_stop
func fqp_stop() {
	padMu.Lock()
	m := pad
	live := padLive
	padLive = false
	padMu.Unlock()
	if m != nil && live {
		m.Stop()
	}
}

//export fqp_ready
func fqp_ready() C.int {
    padMu.Lock()
    m := pad
    padMu.Unlock()
    if m != nil && m.InitialScanComplete() { return 1 }
    return 0
}

//export fqp_poll
func fqp_poll(buf *C.uint8_t, n C.int) C.int {
	padMu.Lock()
	m := padManager()
	padMu.Unlock()
	slots := m.Snapshot()
	count := int(n) / dspad.SlotSize
	if count > dspad.MaxSlots {
		count = dspad.MaxSlots
	}
	if count <= 0 || buf == nil {
		return 0
	}
	out := unsafe.Slice((*byte)(unsafe.Pointer(buf)), count*dspad.SlotSize)
	for i := 0; i < count; i++ {
		dspad.EncodeSlot(slots[i], out[i*dspad.SlotSize:(i+1)*dspad.SlotSize])
	}
	return C.int(count)
}

//export fqp_log
func fqp_log() *C.char {
	padMu.Lock()
	s := strings.Join(padLogs, "\n")
	padLogs = nil
	padMu.Unlock()
	return C.CString(s)
}

//export fqp_inject
func fqp_inject(slot, kind, transport C.int, r *C.uint8_t, n C.int) C.int {
	padMu.Lock()
	m := padManager()
	padMu.Unlock()
	if slot < 0 {
		m.Disconnect(int(-slot - 1))
		return 1
	}
	b := C.GoBytes(unsafe.Pointer(r), n)
	if err := m.Inject(int(slot), dspad.Kind(kind), dspad.Transport(transport), b); err != nil {
		return 0
	}
	return 1
}
