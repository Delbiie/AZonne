// Package dspad reads Sony controllers (DualSense, DualSense Edge,
// DUALSHOCK 4) straight from their raw HID input reports, over USB and
// Bluetooth. Layouts follow Linux drivers/hid/hid-playstation.c and SDL's
// HIDAPI PS4/PS5 drivers.
package dspad

import (
	"encoding/binary"
	"errors"
	"hash/crc32"
)

// Sony's USB vendor id and the product ids handled here.
const (
	VendorSony       = 0x054C
	PIDDualSense     = 0x0CE6
	PIDDualSenseEdge = 0x0DF2
	PIDDS4v1         = 0x05C4
	PIDDS4v2         = 0x09CC
	PIDDS4Dongle     = 0x0BA0
)

// Kind of controller.
type Kind uint8

const (
	KindUnknown Kind = iota
	KindDualSense
	KindDualSenseEdge
	KindDS4
)

func (k Kind) String() string {
	switch k {
	case KindDualSense:
		return "DualSense"
	case KindDualSenseEdge:
		return "DualSense Edge"
	case KindDS4:
		return "DUALSHOCK 4"
	}
	return "unknown"
}

// KindOf maps a vendor / product id to a Kind (KindUnknown: not ours).
func KindOf(vid, pid uint16) Kind {
	if vid != VendorSony {
		return KindUnknown
	}
	switch pid {
	case PIDDualSense:
		return KindDualSense
	case PIDDualSenseEdge:
		return KindDualSenseEdge
	case PIDDS4v1, PIDDS4v2, PIDDS4Dongle:
		return KindDS4
	}
	return KindUnknown
}

// Transport the controller is connected over.
type Transport uint8

const (
	TransportUnknown Transport = iota
	TransportUSB
	TransportBT
)

func (t Transport) String() string {
	switch t {
	case TransportUSB:
		return "USB"
	case TransportBT:
		return "Bluetooth"
	}
	return "?"
}

// Format of the last parsed report.
type Format uint8

const (
	FormatNone        Format = iota
	FormatUSB                // DualSense / DS4 USB report 0x01 (full)
	FormatBTSimple           // Bluetooth report 0x01 (simple: sticks, buttons, triggers)
	FormatBTExtended         // DualSense Bluetooth report 0x31 (CRC-checked)
	FormatDS4Extended        // DS4 Bluetooth report 0x11 (CRC-checked)
)

func (f Format) String() string {
	switch f {
	case FormatUSB:
		return "USB 0x01"
	case FormatBTSimple:
		return "BT simple 0x01"
	case FormatBTExtended:
		return "BT extended 0x31"
	case FormatDS4Extended:
		return "BT extended 0x11"
	}
	return "none"
}

// Button bits of State.Buttons.
const (
	BtnSquare uint32 = 1 << iota
	BtnCross
	BtnCircle
	BtnTriangle
	BtnL1
	BtnR1
	BtnL2
	BtnR2
	BtnCreate // Create (DualSense) / Share (DS4)
	BtnOptions
	BtnL3
	BtnR3
	BtnPS
	BtnTouchpad
	BtnMute
	BtnUp // the D-pad, decoded from the hat
	BtnDown
	BtnLeft
	BtnRight
)

// HatNone is the hat's released value.
const HatNone = 8

// State is one decoded input report.
type State struct {
	Buttons        uint32
	Hat            uint8 // 0 up, 1 up-right … 7 up-left, 8 none
	LX, LY, RX, RY uint8 // 0..255, 128 centre, y down
	L2, R2         uint8 // 0..255 analog triggers
}

// Neutral is the state with nothing pressed.
var Neutral = State{Hat: HatNone, LX: 128, LY: 128, RX: 128, RY: 128}

var (
	ErrShort  = errors.New("dspad: report too short")
	ErrCRC    = errors.New("dspad: bluetooth report CRC mismatch")
	ErrIgnore = errors.New("dspad: report id not an input state")
)

// Report sizes with the report id, CRC included.
const (
	sizeUSB      = 64
	sizeBT31     = 78
	sizeDS4BT11  = 78
	sizeSimple   = 10
	sizeUSBState = 11 // id + sticks, triggers, seq, 3 button bytes
)

// btCRCSeed is the Bluetooth HID header byte (DATA | INPUT) the CRC covers.
const btCRCSeed = 0xA1

// CheckCRC reports whether the last four bytes of a Bluetooth report of
// [size] bytes hold the CRC-32 of 0xA1 followed by the rest.
func CheckCRC(r []byte, size int) bool {
	if len(r) < size {
		return false
	}
	h := crc32.NewIEEE()
	h.Write([]byte{btCRCSeed})
	h.Write(r[:size-4])
	return h.Sum32() == binary.LittleEndian.Uint32(r[size-4:size])
}

// SetCRC writes the CRC CheckCRC expects (tests and fixtures).
func SetCRC(r []byte, size int) {
	h := crc32.NewIEEE()
	h.Write([]byte{btCRCSeed})
	h.Write(r[:size-4])
	binary.LittleEndian.PutUint32(r[size-4:size], h.Sum32())
}

// Options for Parse.
type Options struct {
	// SkipCRC accepts extended Bluetooth reports whose CRC does not match
	// (some Windows Bluetooth stacks hand reports over altered).
	SkipCRC bool
}

// Parse decodes one input report r (r[0] is the report id) of a [kind]
// controller connected over [tr].
func Parse(kind Kind, tr Transport, r []byte, o Options) (State, Format, error) {
	if len(r) < 1 {
		return State{}, FormatNone, ErrShort
	}
	switch r[0] {
	case 0x01:
		if tr == TransportUSB && kind != KindDS4 {
			if len(r) < sizeUSBState {
				return State{}, FormatNone, ErrShort
			}
			return dualSenseCommon(kind, r[1:]), FormatUSB, nil
		}
		if len(r) < sizeSimple {
			return State{}, FormatNone, ErrShort
		}
		f := FormatBTSimple
		if tr == TransportUSB {
			f = FormatUSB // DS4 over USB uses the simple layout at the start
		}
		return simpleLayout(kind, r[1:]), f, nil
	case 0x31:
		if kind == KindDS4 {
			return State{}, FormatNone, ErrIgnore
		}
		if len(r) < sizeBT31 {
			// Without the CRC the payload is still there; accept when asked.
			if !o.SkipCRC || len(r) < 2+10 {
				return State{}, FormatNone, ErrShort
			}
		} else if !o.SkipCRC && !CheckCRC(r, sizeBT31) {
			return State{}, FormatBTExtended, ErrCRC
		}
		return dualSenseCommon(kind, r[2:]), FormatBTExtended, nil
	case 0x11:
		if kind != KindDS4 {
			return State{}, FormatNone, ErrIgnore
		}
		if len(r) < sizeDS4BT11 {
			return State{}, FormatNone, ErrShort
		}
		if !o.SkipCRC && !CheckCRC(r, sizeDS4BT11) {
			return State{}, FormatDS4Extended, ErrCRC
		}
		return simpleLayout(kind, r[3:]), FormatDS4Extended, nil
	}
	return State{}, FormatNone, ErrIgnore
}

// dualSenseCommon: x y rx ry z rz seq buttons[4] (hid-playstation's
// struct dualsense_input_report).
func dualSenseCommon(kind Kind, d []byte) State {
	s := State{LX: d[0], LY: d[1], RX: d[2], RY: d[3], L2: d[4], R2: d[5]}
	s.Buttons, s.Hat = buttons(d[7], d[8], d[9], true)
	return s
}

// simpleLayout: x y rx ry buttons[3] z rz (DS4's common report and both
// pads' Bluetooth simple report 0x01). The third button byte carries a
// counter in its upper bits.
func simpleLayout(kind Kind, d []byte) State {
	s := State{LX: d[0], LY: d[1], RX: d[2], RY: d[3], L2: d[7], R2: d[8]}
	s.Buttons, s.Hat = buttons(d[4], d[5], d[6]&0x03, false)
	return s
}

func buttons(b0, b1, b2 byte, mute bool) (uint32, uint8) {
	var b uint32
	bit := func(v byte, m byte, out uint32) {
		if v&m != 0 {
			b |= out
		}
	}
	bit(b0, 0x10, BtnSquare)
	bit(b0, 0x20, BtnCross)
	bit(b0, 0x40, BtnCircle)
	bit(b0, 0x80, BtnTriangle)
	bit(b1, 0x01, BtnL1)
	bit(b1, 0x02, BtnR1)
	bit(b1, 0x04, BtnL2)
	bit(b1, 0x08, BtnR2)
	bit(b1, 0x10, BtnCreate)
	bit(b1, 0x20, BtnOptions)
	bit(b1, 0x40, BtnL3)
	bit(b1, 0x80, BtnR3)
	bit(b2, 0x01, BtnPS)
	bit(b2, 0x02, BtnTouchpad)
	if mute {
		bit(b2, 0x04, BtnMute)
	}
	hat := b0 & 0x0F
	if hat > 7 {
		hat = HatNone
	}
	switch hat {
	case 0:
		b |= BtnUp
	case 1:
		b |= BtnUp | BtnRight
	case 2:
		b |= BtnRight
	case 3:
		b |= BtnDown | BtnRight
	case 4:
		b |= BtnDown
	case 5:
		b |= BtnDown | BtnLeft
	case 6:
		b |= BtnLeft
	case 7:
		b |= BtnUp | BtnLeft
	}
	return b, hat
}

// ButtonNames lists the set buttons, for logs and the diagnostic tool.
func ButtonNames(b uint32) []string {
	names := []string{"Square", "Cross", "Circle", "Triangle", "L1", "R1", "L2", "R2",
		"Create", "Options", "L3", "R3", "PS", "Touchpad", "Mute", "Up", "Down", "Left", "Right"}
	var out []string
	for i, n := range names {
		if b&(1<<uint(i)) != 0 {
			out = append(out, n)
		}
	}
	return out
}
