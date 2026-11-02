//go:build windows

package dspad

import (
	"errors"
	"fmt"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

var (
	modSetupapi = syscall.NewLazyDLL("setupapi.dll")
	modHid      = syscall.NewLazyDLL("hid.dll")
	modKernel   = syscall.NewLazyDLL("kernel32.dll")

	pSetupDiGetClassDevsW             = modSetupapi.NewProc("SetupDiGetClassDevsW")
	pSetupDiEnumDeviceInterfaces      = modSetupapi.NewProc("SetupDiEnumDeviceInterfaces")
	pSetupDiGetDeviceInterfaceDetailW = modSetupapi.NewProc("SetupDiGetDeviceInterfaceDetailW")
	pSetupDiDestroyDeviceInfoList     = modSetupapi.NewProc("SetupDiDestroyDeviceInfoList")

	pHidDGetHidGuid        = modHid.NewProc("HidD_GetHidGuid")
	pHidDGetAttributes     = modHid.NewProc("HidD_GetAttributes")
	pHidDGetPreparsedData  = modHid.NewProc("HidD_GetPreparsedData")
	pHidDFreePreparsedData = modHid.NewProc("HidD_FreePreparsedData")
	pHidPGetCaps           = modHid.NewProc("HidP_GetCaps")
	pHidDFlushQueue        = modHid.NewProc("HidD_FlushQueue")
	pHidDGetProductString  = modHid.NewProc("HidD_GetProductString")

	pCancelIoEx          = modKernel.NewProc("CancelIoEx")
	pGetOverlappedResult = modKernel.NewProc("GetOverlappedResult")
	pDeviceIoControl     = modKernel.NewProc("DeviceIoControl")
	pCreateEventW        = modKernel.NewProc("CreateEventW")
)

const (
	digcfPresent         = 0x02
	digcfDeviceInterface = 0x10
	invalidHandle        = ^uintptr(0)
	errIOPending         = syscall.Errno(997)
	ioctlHidGetFeature   = 0xB0192
	hidpStatusSuccess    = 0x00110000
	waitObject0          = 0
	waitTimeout          = 0x102
)

type guid struct {
	Data1 uint32
	Data2 uint16
	Data3 uint16
	Data4 [8]byte
}

type spDeviceInterfaceData struct {
	CbSize   uint32
	Class    guid
	Flags    uint32
	Reserved uintptr
}

type hiddAttributes struct {
	Size          uint32
	VendorID      uint16
	ProductID     uint16
	VersionNumber uint16
}

type hidpCaps struct {
	Usage                     uint16
	UsagePage                 uint16
	InputReportByteLength     uint16
	OutputReportByteLength    uint16
	FeatureReportByteLength   uint16
	Reserved                  [17]uint16
	NumberLinkCollectionNodes uint16
	NumberInputButtonCaps     uint16
	NumberInputValueCaps      uint16
	NumberInputDataIndices    uint16
	NumberOutputButtonCaps    uint16
	NumberOutputValueCaps     uint16
	NumberOutputDataIndices   uint16
	NumberFeatureButtonCaps   uint16
	NumberFeatureValueCaps    uint16
	NumberFeatureDataIndices  uint16
}

// HIDDevice is any HID collection, for the diagnostic listing.
type HIDDevice struct {
	DeviceInfo
	Product string
	Err     error
}

// WindowsHID is the Windows backend: setupapi enumeration, hid.dll
// attributes / caps, overlapped ReadFile with timeouts.
type WindowsHID struct {
	notOurs map[string]bool       // paths already checked and not a Sony pad
	ours    map[string]DeviceInfo // Sony pads, probed once while present
}

// NewBackend returns the HID backend for this platform.
func NewBackend() (Backend, error) {
	if err := modHid.Load(); err != nil {
		return nil, err
	}
	if err := modSetupapi.Load(); err != nil {
		return nil, err
	}
	return &WindowsHID{notOurs: map[string]bool{}, ours: map[string]DeviceInfo{}}, nil
}

func hidPaths() ([]string, error) {
	var g guid
	pHidDGetHidGuid.Call(uintptr(unsafe.Pointer(&g)))
	set, _, e := pSetupDiGetClassDevsW.Call(uintptr(unsafe.Pointer(&g)), 0, 0, digcfPresent|digcfDeviceInterface)
	if set == invalidHandle {
		return nil, fmt.Errorf("SetupDiGetClassDevs: %v", e)
	}
	defer pSetupDiDestroyDeviceInfoList.Call(set)
	var paths []string
	for i := uint32(0); i < 1024; i++ {
		var d spDeviceInterfaceData
		d.CbSize = uint32(unsafe.Sizeof(d))
		ok, _, e := pSetupDiEnumDeviceInterfaces.Call(set, 0, uintptr(unsafe.Pointer(&g)), uintptr(i), uintptr(unsafe.Pointer(&d)))
		if ok == 0 {
			_ = e // ERROR_NO_MORE_ITEMS
			break
		}
		var need uint32
		pSetupDiGetDeviceInterfaceDetailW.Call(set, uintptr(unsafe.Pointer(&d)), 0, 0, uintptr(unsafe.Pointer(&need)), 0)
		if need < 8 || need > 4096 {
			continue
		}
		buf := make([]uint16, (need+1)/2+1)
		// SP_DEVICE_INTERFACE_DETAIL_DATA_W.cbSize: 8 on 64-bit, 6 on 32-bit.
		cb := uint32(8)
		if unsafe.Sizeof(uintptr(0)) == 4 {
			cb = 6
		}
		*(*uint32)(unsafe.Pointer(&buf[0])) = cb
		ok, _, _ = pSetupDiGetDeviceInterfaceDetailW.Call(set, uintptr(unsafe.Pointer(&d)),
			uintptr(unsafe.Pointer(&buf[0])), uintptr(need), 0, 0)
		if ok == 0 {
			continue
		}
		paths = append(paths, syscall.UTF16ToString(buf[2:]))
	}
	return paths, nil
}

func openPath(path string, access uint32, flags uint32) (syscall.Handle, error) {
	p, err := syscall.UTF16PtrFromString(path)
	if err != nil {
		return syscall.InvalidHandle, err
	}
	return syscall.CreateFile(p, access, syscall.FILE_SHARE_READ|syscall.FILE_SHARE_WRITE, nil,
		syscall.OPEN_EXISTING, flags, 0)
}

// probe reads a collection's ids and caps with a query-only handle.
func probe(path string, withName bool) (DeviceInfo, string, error) {
	d := DeviceInfo{Path: path}
	h, err := openPath(path, 0, 0)
	if err != nil {
		return d, "", err
	}
	defer syscall.CloseHandle(h)
	a := hiddAttributes{Size: uint32(unsafe.Sizeof(hiddAttributes{}))}
	if ok, _, e := pHidDGetAttributes.Call(uintptr(h), uintptr(unsafe.Pointer(&a))); ok == 0 {
		return d, "", fmt.Errorf("HidD_GetAttributes: %v", e)
	}
	d.VID, d.PID = a.VendorID, a.ProductID
	d.Kind = KindOf(d.VID, d.PID)
	if d.VID != VendorSony {
		return d, "", nil
	}
	var pp uintptr
	if ok, _, e := pHidDGetPreparsedData.Call(uintptr(h), uintptr(unsafe.Pointer(&pp))); ok == 0 {
		return d, "", fmt.Errorf("HidD_GetPreparsedData: %v", e)
	}
	var caps hidpCaps
	st, _, _ := pHidPGetCaps.Call(pp, uintptr(unsafe.Pointer(&caps)))
	pHidDFreePreparsedData.Call(pp)
	if uint32(st) != hidpStatusSuccess {
		return d, "", fmt.Errorf("HidP_GetCaps: 0x%x", st)
	}
	d.UsagePage, d.Usage = caps.UsagePage, caps.Usage
	d.InputLen, d.FeatureLen = int(caps.InputReportByteLength), int(caps.FeatureReportByteLength)
	d.Transport = transportOf(path, d.InputLen)
	var name [128]uint16
	product := ""
	if !withName {
		return d, "", nil
	}
	if ok, _, _ := pHidDGetProductString.Call(uintptr(h), uintptr(unsafe.Pointer(&name[0])), uintptr(len(name)*2)); ok != 0 {
		product = syscall.UTF16ToString(name[:])
	}
	return d, product, nil
}

// transportOf: Bluetooth Classic HID paths carry the HID service class
// {00001124-…}; DualSense / DS4 Bluetooth collections also declare reports
// longer than the 64-byte USB ones.
func transportOf(path string, inputLen int) Transport {
	p := strings.ToLower(path)
	if strings.Contains(p, "00001124-0000-1000-8000-00805f9b34fb") || strings.Contains(p, "bthenum") ||
		strings.Contains(p, "bthledevice") {
		return TransportBT
	}
	if inputLen > 64 {
		return TransportBT
	}
	return TransportUSB
}

// Enumerate lists the Sony gamepad collections that are present.
func (w *WindowsHID) Enumerate() ([]DeviceInfo, error) {
	paths, err := hidPaths()
	if err != nil {
		return nil, err
	}
	seen := map[string]bool{}
	var out []DeviceInfo
	for _, p := range paths {
		seen[p] = true
		if w.notOurs[p] {
			continue
		}
		if d, ok := w.ours[p]; ok {
			out = append(out, d)
			continue
		}
		d, _, err := probe(p, false)
		if err != nil {
			continue // e.g. just appearing; tried again next scan
		}
		if d.Kind == KindUnknown || d.UsagePage != 0x01 || (d.Usage != 0x05 && d.Usage != 0x04) {
			w.notOurs[p] = true
			continue
		}
		w.ours[p] = d
		out = append(out, d)
	}
	for p := range w.notOurs {
		if !seen[p] {
			delete(w.notOurs, p)
		}
	}
	for p := range w.ours {
		if !seen[p] {
			delete(w.ours, p)
		}
	}
	return out, nil
}

// EnumerateAll lists every HID collection with Sony's vendor id (dsdiag).
func EnumerateAll() ([]HIDDevice, int, error) {
	paths, err := hidPaths()
	if err != nil {
		return nil, 0, err
	}
	var out []HIDDevice
	for _, p := range paths {
		d, product, err := probe(p, true)
		if err != nil {
			if strings.Contains(strings.ToLower(p), "054c") {
				out = append(out, HIDDevice{DeviceInfo: d, Err: err})
			}
			continue
		}
		if d.VID == VendorSony {
			out = append(out, HIDDevice{DeviceInfo: d, Product: product})
		}
	}
	return out, len(paths), nil
}

type winConn struct {
	h       syscall.Handle
	ev      syscall.Handle
	ov      *syscall.Overlapped
	buf     []byte
	pending bool
}

// Open opens a pad for overlapped reads (read/write, else read-only).
func (w *WindowsHID) Open(d DeviceInfo) (Conn, error) {
	h, err := openPath(d.Path, syscall.GENERIC_READ|syscall.GENERIC_WRITE, syscall.FILE_FLAG_OVERLAPPED)
	if err != nil {
		h, err = openPath(d.Path, syscall.GENERIC_READ, syscall.FILE_FLAG_OVERLAPPED)
		if err != nil {
			return nil, err
		}
	}
	evh, _, e := pCreateEventW.Call(0, 1, 0, 0) // manual reset, not signalled
	if evh == 0 {
		syscall.CloseHandle(h)
		return nil, e
	}
	ev := syscall.Handle(evh)
	n := d.InputLen
	if n < 64 {
		n = 64
	}
	pHidDFlushQueue.Call(uintptr(h)) // no reports from before we opened
	return &winConn{h: h, ev: ev, ov: &syscall.Overlapped{HEvent: ev}, buf: make([]byte, n+16)}, nil
}

func (c *winConn) Read(timeout time.Duration) ([]byte, error) {
	if !c.pending {
		*c.ov = syscall.Overlapped{HEvent: c.ev}
		err := syscall.ReadFile(c.h, c.buf, nil, c.ov)
		if err != nil && err != errIOPending {
			return nil, err
		}
		c.pending = true
	}
	ms := uint32(timeout / time.Millisecond)
	r, err := syscall.WaitForSingleObject(c.ev, ms)
	switch r {
	case waitObject0:
	case waitTimeout:
		return nil, nil
	default:
		return nil, fmt.Errorf("WaitForSingleObject: %v", err)
	}
	var n uint32
	ok, _, e := pGetOverlappedResult.Call(uintptr(c.h), uintptr(unsafe.Pointer(c.ov)), uintptr(unsafe.Pointer(&n)), 0)
	c.pending = false
	if ok == 0 {
		return nil, e
	}
	if n == 0 {
		return nil, nil
	}
	return c.buf[:n], nil
}

func (c *winConn) Feature(id byte, n int) ([]byte, error) {
	if c.pending {
		return nil, errors.New("read pending")
	}
	b := make([]byte, n)
	b[0] = id
	ov := &syscall.Overlapped{HEvent: c.ev}
	var got uint32
	ok, _, e := pDeviceIoControl.Call(uintptr(c.h), ioctlHidGetFeature, uintptr(unsafe.Pointer(&b[0])), uintptr(n),
		uintptr(unsafe.Pointer(&b[0])), uintptr(n), uintptr(unsafe.Pointer(&got)), uintptr(unsafe.Pointer(ov)))
	if ok == 0 && e != errIOPending {
		return nil, e
	}
	r, _ := syscall.WaitForSingleObject(c.ev, 1000)
	if r != waitObject0 {
		pCancelIoEx.Call(uintptr(c.h), uintptr(unsafe.Pointer(ov)))
		pGetOverlappedResult.Call(uintptr(c.h), uintptr(unsafe.Pointer(ov)), uintptr(unsafe.Pointer(&got)), 1)
		return nil, errors.New("feature report timed out")
	}
	if ok, _, e := pGetOverlappedResult.Call(uintptr(c.h), uintptr(unsafe.Pointer(ov)), uintptr(unsafe.Pointer(&got)), 0); ok == 0 {
		return nil, e
	}
	return b[:got], nil
}

func (c *winConn) Close() error {
	if c.pending {
		pCancelIoEx.Call(uintptr(c.h), uintptr(unsafe.Pointer(c.ov)))
		var n uint32
		// Wait for the cancelled read so the kernel is done with our buffer.
		pGetOverlappedResult.Call(uintptr(c.h), uintptr(unsafe.Pointer(c.ov)), uintptr(unsafe.Pointer(&n)), 1)
		c.pending = false
	}
	syscall.CloseHandle(c.ev)
	return syscall.CloseHandle(c.h)
}
