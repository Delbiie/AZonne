package dspad

import (
	"encoding/hex"
	"strings"
	"testing"
)

func unhex(t *testing.T, s string) []byte {
	t.Helper()
	b, err := hex.DecodeString(strings.ReplaceAll(strings.ReplaceAll(s, " ", ""), "\n", ""))
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func pad(b []byte, n int) []byte {
	out := make([]byte, n)
	copy(out, b)
	return out
}

// DualSense USB report 0x01 (64 bytes): x y rx ry z rz seq b0 b1 b2 b3 ...
// Cross + hat right, L1 + Options, PS; L2 half, left stick hard left.
func TestDualSenseUSB(t *testing.T) {
	r := pad(unhex(t, "01 00 80 c0 7f 80 00 2a 22 21 01 00"), 64)
	s, f, err := Parse(KindDualSense, TransportUSB, r, Options{})
	if err != nil || f != FormatUSB {
		t.Fatalf("err %v format %v", err, f)
	}
	want := BtnCross | BtnRight | BtnL1 | BtnOptions | BtnPS
	if s.Buttons != want {
		t.Fatalf("buttons %v want %v", ButtonNames(s.Buttons), ButtonNames(want))
	}
	if s.Hat != 2 || s.LX != 0 || s.LY != 0x80 || s.RX != 0xc0 || s.L2 != 0x80 || s.R2 != 0 {
		t.Fatalf("state %+v", s)
	}
}

// Bluetooth simple report 0x01 (what a freshly paired DualSense sends):
// x y rx ry b0 b1 b2(+counter) l2 r2. Circle + Triangle, hat up-left,
// R2 fully + its digital bit, touchpad click, counter in the upper bits.
func TestDualSenseBTSimple(t *testing.T) {
	r := unhex(t, "01 80 ff 80 80 c7 08 fe 00 ff")
	// Windows pads every report to the collection's longest input (78).
	for _, b := range [][]byte{r, pad(r, 78)} {
		s, f, err := Parse(KindDualSense, TransportBT, b, Options{})
		if err != nil || f != FormatBTSimple {
			t.Fatalf("err %v format %v", err, f)
		}
		want := BtnCircle | BtnTriangle | BtnUp | BtnLeft | BtnR2 | BtnTouchpad
		if s.Buttons != want {
			t.Fatalf("buttons %v want %v", ButtonNames(s.Buttons), ButtonNames(want))
		}
		if s.Hat != 7 || s.LY != 0xff || s.R2 != 0xff || s.L2 != 0 {
			t.Fatalf("state %+v", s)
		}
	}
}

// Bluetooth extended report 0x31 (78 bytes, after any app read feature
// report 0x05): 31 tag, then the USB layout, CRC-32 over A1 + bytes 0..73.
func TestDualSenseBTExtended(t *testing.T) {
	r := pad(unhex(t, "31 10 80 80 ff 80 00 00 07 18 c0 04 00"), 78)
	SetCRC(r, 78)
	s, f, err := Parse(KindDualSense, TransportBT, r, Options{})
	if err != nil || f != FormatBTExtended {
		t.Fatalf("err %v format %v", err, f)
	}
	// b0 0x18: square + hat 8 (none); b1 0xc0 L3 R3; b2 0x04 mute.
	want := BtnSquare | BtnL3 | BtnR3 | BtnMute
	if s.Buttons != want || s.Hat != HatNone || s.RX != 0xff {
		t.Fatalf("buttons %v state %+v", ButtonNames(s.Buttons), s)
	}
	// A corrupted byte: rejected, not misread.
	r[9] ^= 0x20
	if _, _, err := Parse(KindDualSense, TransportBT, r, Options{}); err != ErrCRC {
		t.Fatalf("want ErrCRC, got %v", err)
	}
	if _, _, err := Parse(KindDualSense, TransportBT, r, Options{SkipCRC: true}); err != nil {
		t.Fatalf("SkipCRC: %v", err)
	}
}

// The CRC agrees with an independent implementation (Python zlib.crc32 of
// b"\xa1" + report[:74] for this vector).
func TestCRCKnownValue(t *testing.T) {
	r := pad(unhex(t, "31 10 80 80 ff 80 00 00 07 18 c0 04 00"), 78)
	SetCRC(r, 78)
	if got := hex.EncodeToString(r[74:78]); got != knownCRC {
		t.Fatalf("crc bytes %s want %s", got, knownCRC)
	}
}

func TestDS4(t *testing.T) {
	// USB 0x01: x y rx ry b0 b1 b2 l2 r2 ... Cross, Share, PS.
	r := pad(unhex(t, "01 80 80 80 80 28 10 01 00 00"), 64)
	s, f, err := Parse(KindDS4, TransportUSB, r, Options{})
	if err != nil || f != FormatUSB || s.Buttons != BtnCross|BtnCreate|BtnPS {
		t.Fatalf("usb: %v %v %v", err, f, ButtonNames(s.Buttons))
	}
	// BT 0x11: 11 c0 00 then the same layout, CRC over 78.
	e := pad(unhex(t, "11 c0 00 80 80 80 80 44 02 00 00 00"), 78)
	SetCRC(e, 78)
	s, f, err = Parse(KindDS4, TransportBT, e, Options{})
	if err != nil || f != FormatDS4Extended || s.Buttons != BtnCircle|BtnDown|BtnR1 {
		t.Fatalf("bt: %v %v %v", err, f, ButtonNames(s.Buttons))
	}
}

func TestIgnoredAndShort(t *testing.T) {
	cases := []struct {
		k    Kind
		tr   Transport
		r    []byte
		want error
	}{
		{KindDualSense, TransportBT, nil, ErrShort},
		{KindDualSense, TransportBT, []byte{0x01, 0x80}, ErrShort},
		{KindDualSense, TransportUSB, []byte{0x01, 0, 0, 0, 0}, ErrShort},
		{KindDualSense, TransportBT, pad([]byte{0x31}, 40), ErrShort},
		{KindDualSense, TransportBT, pad([]byte{0x05}, 41), ErrIgnore},
		{KindDualSense, TransportBT, pad([]byte{0x11}, 78), ErrIgnore},
		{KindDS4, TransportBT, pad([]byte{0x31}, 78), ErrIgnore},
	}
	for i, c := range cases {
		if _, _, err := Parse(c.k, c.tr, c.r, Options{}); err != c.want {
			t.Errorf("%d: got %v want %v", i, err, c.want)
		}
	}
}

func TestHatAllDirections(t *testing.T) {
	want := []uint32{BtnUp, BtnUp | BtnRight, BtnRight, BtnDown | BtnRight, BtnDown,
		BtnDown | BtnLeft, BtnLeft, BtnUp | BtnLeft, 0, 0, 0, 0, 0, 0, 0, 0}
	for h := 0; h < 16; h++ {
		r := []byte{0x01, 0x80, 0x80, 0x80, 0x80, byte(h), 0, 0, 0, 0}
		s, _, _ := Parse(KindDualSense, TransportBT, r, Options{})
		if s.Buttons != want[h] {
			t.Errorf("hat %d: %v", h, ButtonNames(s.Buttons))
		}
	}
}

func TestKindOf(t *testing.T) {
	if KindOf(0x054C, 0x0CE6) != KindDualSense || KindOf(0x054C, 0x0DF2) != KindDualSenseEdge ||
		KindOf(0x054C, 0x05C4) != KindDS4 || KindOf(0x054C, 0x09CC) != KindDS4 ||
		KindOf(0x045E, 0x0CE6) != KindUnknown || KindOf(0x054C, 0x1234) != KindUnknown {
		t.Fatal("KindOf")
	}
}

func TestEncodeSlot(t *testing.T) {
	s := Slot{Connected: true, Gen: 7, Kind: KindDualSense, Transport: TransportBT, Format: FormatBTExtended,
		State:   State{Buttons: BtnCross | BtnUp, Hat: 0, LX: 1, LY: 2, RX: 3, RY: 4, L2: 5, R2: 6},
		Latched: BtnCircle, Reports: 300, CRCErrors: 2}
	b := make([]byte, SlotSize)
	EncodeSlot(s, b)
	if got := hex.EncodeToString(b); got != encodedSlot {
		t.Fatalf("got %s", got)
	}
}

// Shared with the Dart decoder test (test/pro478/hid_pad_test.dart).
const encodedSlot = "0101020307000000028000000400000000010203040506002c01000002000000"
const knownCRC = "1921ef0f"
