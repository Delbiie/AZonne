// 4.7.8: DualSense over Bluetooth on Windows, read as raw HID.
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flixquest/gamepad/pad_core.dart';
import 'package:flixquest/gamepad/pad_hid.dart';
import 'package:flixquest/gamepad/pad_windows.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../torrent/torrent_test_support.dart' show hostEngineLibrary;

GamepadInput get pad => GamepadInput.instance;

Uint8List unhex(String s) {
  s = s.replaceAll(' ', '');
  return Uint8List.fromList(<int>[
    for (var i = 0; i < s.length; i += 2)
      int.parse(s.substring(i, i + 2), radix: 16)
  ]);
}

Uint8List padTo(Uint8List b, int n) => Uint8List(n)..setAll(0, b);

/// Same bytes as dspad's TestEncodeSlot (the Go <-> Dart contract).
const String encodedSlot =
    '0101020307000000028000000400000000010203040506002c01000002000000';

/// A fake native reader: tests set the slots directly.
class FakeHid implements HidPadNative {
  final List<HidSlotBytes> slots =
      List<HidSlotBytes>.generate(4, (_) => HidSlotBytes());
  bool started = false, stopped = false;
  bool available = true;

  @override
  bool start({bool forceExtended = false}) => started = available;
  @override
  void stop() => stopped = true;
  @override
  String takeLog() => '';
  @override
  int poll(Uint8List out) {
    for (var i = 0; i < 4; i++) {
      out.setRange(i * 32, i * 32 + 32, slots[i].bytes);
      slots[i].latched = 0; // a snapshot clears the latch, as dspad does
    }
    return 4;
  }
}

class HidSlotBytes {
  final Uint8List bytes = Uint8List(32)
    ..[16] = 8
    ..[17] = 128
    ..[18] = 128
    ..[19] = 128
    ..[20] = 128;
  ByteData get _d => ByteData.sublistView(bytes);
  set connected(bool v) => bytes[0] = v ? 1 : 0;
  set kind(int v) => bytes[1] = v;
  set gen(int v) => _d.setUint32(4, v, Endian.little);
  set buttons(int v) => _d.setUint32(8, v, Endian.little);
  set latched(int v) => _d.setUint32(12, v, Endian.little);
  set lx(int v) => bytes[17] = v;
  set ly(int v) => bytes[18] = v;
  set rx(int v) => bytes[19] = v;
  set l2(int v) => bytes[21] = v;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => pad.reset());

  group('slot', () {
    test('decodes the bytes dspad.EncodeSlot writes', () {
      final s = HidSlot.decode(unhex(encodedSlot));
      expect(s.connected, isTrue);
      expect(s.kind, 1);
      expect(s.transport, 2);
      expect(s.format, 3);
      expect(s.gen, 7);
      expect(s.buttons, HidBits.cross | HidBits.up);
      expect(s.latched, HidBits.circle);
      expect(s.hat, 0);
      expect(
          <int>[s.lx, s.ly, s.rx, s.ry, s.l2, s.r2], <int>[1, 2, 3, 4, 5, 6]);
      expect(s.reports, 300);
      expect(s.crcErrors, 2);
      expect(s.name, 'DualSense Wireless Controller');
    });
  });

  group('decoder', () {
    HidSlot slot(
            {int buttons = 0,
            int latched = 0,
            int lx = 128,
            int ly = 128,
            int l2 = 0,
            int r2 = 0}) =>
        HidSlot(
            connected: true,
            kind: 1,
            buttons: buttons,
            latched: latched,
            lx: lx,
            ly: ly,
            l2: l2,
            r2: r2);

    test('every button; mute ignored; 4.7.0 mapping', () {
      final d = HidPadDecoder();
      final all = d.heldIn(slot(
          buttons: HidBits.square |
              HidBits.cross |
              HidBits.circle |
              HidBits.triangle |
              HidBits.l1 |
              HidBits.r1 |
              HidBits.create |
              HidBits.options |
              HidBits.l3 |
              HidBits.r3 |
              HidBits.ps |
              HidBits.touchpad |
              HidBits.mute));
      expect(all, <PadButton>{
        PadButton.square,
        PadButton.cross,
        PadButton.circle,
        PadButton.triangle,
        PadButton.l1,
        PadButton.r1,
        PadButton.create,
        PadButton.options,
        PadButton.l3,
        PadButton.r3,
        PadButton.ps,
        PadButton.touchpad,
      });
      expect(padMapping[PadButton.cross], PadAction.select);
      expect(padMapping[PadButton.circle], PadAction.back);
      expect(padMapping[PadButton.options], PadAction.menu);
    });

    test('D-pad; a diagonal moves once (vertical part)', () {
      final d = HidPadDecoder();
      expect(d.heldIn(slot(buttons: HidBits.left)), {PadButton.left});
      expect(
          d.heldIn(slot(buttons: HidBits.up | HidBits.right)), {PadButton.up});
      expect(d.heldIn(slot(buttons: HidBits.down | HidBits.left)),
          {PadButton.down});
    });

    test('L2 / R2 analog with hysteresis, digital bit as a fallback', () {
      final d = HidPadDecoder();
      final ev = <String>[];
      void feed(int l2, {int bits = 0}) => d.feed(slot(l2: l2, buttons: bits),
          down: (b) => ev.add('+${b.name}'), up: (b) => ev.add('-${b.name}'));
      feed(30, bits: HidBits.l2); // light touch: bit set, not a press
      feed(120); // pressed
      feed(70); // still held
      feed(40); // released
      feed(0, bits: HidBits.l2); // no analog at all: the bit counts
      feed(0);
      expect(ev, ['+l2', '-l2', '+l2', '-l2']);
    });

    test('left stick with dead zone and hysteresis', () {
      final d = HidPadDecoder();
      final ev = <String>[];
      void feed(int lx) => d.feed(slot(lx: lx),
          down: (b) => ev.add('+${b.name}'), up: (b) => ev.add('-${b.name}'));
      feed(160); // 0.25: inside the dead zone
      feed(255); // right
      feed(190); // 0.49: still held
      feed(170); // 0.33: released
      expect(ev, ['+right', '-right']);
    });

    test('a tap shorter than a poll is still a press and release', () {
      final d = HidPadDecoder();
      final ev = <String>[];
      d.feed(slot(latched: HidBits.cross | HidBits.down),
          down: (b) => ev.add('+${b.name}'), up: (b) => ev.add('-${b.name}'));
      expect(ev, unorderedEquals(['+cross', '-cross', '+down', '-down']));
      expect(d.held, isEmpty);
    });
  });

  group('source', () {
    test('connect, press, disconnect releases everything', () {
      fakeAsync((async) {
        final hid = FakeHid();
        final got = <PadEvent>[];
        pad.register((e) {
          got.add(e);
          return true;
        });
        final src = WindowsPadSource(pad, hid: hid);
        // Only the HID half (no isolate under test).
        final h = HidPadSource(pad, hid,
            onNames: (n) => pad.setControllers(<String>[...n]));
        expect(h.start(), isTrue);
        expect(src.hidActive, isFalse);
        hid.slots[0]
          ..connected = true
          ..kind = 1
          ..gen = 1;
        async.elapse(const Duration(milliseconds: 260));
        expect(pad.controllers.value, ['DualSense Wireless Controller']);
        hid.slots[0].buttons = HidBits.down;
        async.elapse(const Duration(milliseconds: 10));
        expect(got.single.button, PadButton.down);
        async.elapse(const Duration(milliseconds: 500)); // repeating
        final n = got.length;
        expect(n, greaterThan(1));
        // Bluetooth drops (sleep, out of range): the native side marks the
        // slot disconnected; the held D-pad is released, nothing repeats.
        hid.slots[0].connected = false;
        async.elapse(const Duration(milliseconds: 10));
        async.elapse(const Duration(seconds: 2));
        expect(got.length, n);
        expect(pad.controllers.value, isEmpty);
        // Reconnect: a new gen, a fresh start.
        hid.slots[0]
          ..connected = true
          ..gen = 2
          ..buttons = 0;
        async.elapse(const Duration(milliseconds: 300));
        expect(pad.controllers.value, ['DualSense Wireless Controller']);
        hid.slots[0].buttons = HidBits.cross;
        async.elapse(const Duration(milliseconds: 10));
        expect(got.last.button, PadButton.cross);
        h.stop();
        expect(hid.stopped, isTrue);
      });
    });

    test('a reconnect between two polls (new gen) releases held buttons', () {
      fakeAsync((async) {
        final hid = FakeHid();
        final h = HidPadSource(pad, hid);
        final got = <PadEvent>[];
        pad.register((e) {
          got.add(e);
          return true;
        });
        h.start();
        hid.slots[1]
          ..connected = true
          ..kind = 3
          ..gen = 5
          ..buttons = HidBits.right;
        async.elapse(const Duration(milliseconds: 260));
        expect(h.names, ['DUALSHOCK 4 Wireless Controller']);
        hid.slots[1]
          ..gen = 6
          ..buttons = 0;
        async.elapse(const Duration(milliseconds: 10));
        final n = got.length;
        async.elapse(const Duration(seconds: 2));
        expect(got.length, n, reason: 'no repeat after the reconnect');
        h.stop();
      });
    });

    // 4.7.9: the right stick scrolls on frames (by elapsed time).
    testWidgets('right stick scrolls; centred stops', (t) async {
      final hid = FakeHid();
      final h = HidPadSource(pad, hid);
      final moves = <Offset>[];
      pad.defaults = _ScrollSpy(moves);
      h.start();
      hid.slots[0]
        ..connected = true
        ..gen = 1
        ..rx = 255;
      for (var i = 0; i < 25; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(moves, isNotEmpty);
      expect(moves.last.dx, greaterThan(0));
      hid.slots[0].rx = 128;
      for (var i = 0; i < 2; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      final n = moves.length;
      for (var i = 0; i < 12; i++) {
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(moves.length, n);
      h.stop();
    });

    test('no reader on this platform: start reports false', () {
      final hid = FakeHid()..available = false;
      expect(HidPadSource(pad, hid).start(), isFalse);
    });

    test('in the background presses neither act nor start repeating', () {
      fakeAsync((async) {
        final focused = ValueNotifier<bool>(false);
        pad.acceptInput = focused;
        var n = 0;
        pad.register((_) => ++n > 0);
        pad.press(PadButton.down);
        focused.value = true;
        async.elapse(const Duration(seconds: 1));
        expect(n, 0);
        pad.release(PadButton.down);
      });
    });
  });

  group('repeat', () {
    test('400 ms, then 120 ms, accelerating to 50 ms', () {
      expect(GamepadInput.repeatDelay, const Duration(milliseconds: 400));
      expect(GamepadInput.repeatGap(0), const Duration(milliseconds: 120));
      expect(GamepadInput.repeatGap(1), const Duration(milliseconds: 112));
      expect(GamepadInput.repeatGap(20), const Duration(milliseconds: 50));
      fakeAsync((async) {
        final times = <int>[];
        final sw = async.elapsed;
        pad.register((e) {
          times.add((async.elapsed - sw).inMilliseconds);
          return true;
        });
        pad.press(PadButton.right);
        async.elapse(const Duration(seconds: 3));
        pad.release(PadButton.right);
        expect(times.take(4), [0, 400, 520, 632]);
        final gaps = <int>[
          for (var i = 2; i < times.length; i++) times[i] - times[i - 1]
        ];
        for (var i = 1; i < gaps.length; i++) {
          expect(gaps[i], lessThanOrEqualTo(gaps[i - 1]));
        }
        expect(gaps.last, 50);
      });
    });
  });

  group('XInput fallback', () {
    test('XINPUT_STATE as the xinput layout', () {
      // A + DPAD_UP|RIGHT + full LT; left stick pushed up.
      final raw = xinputToRaw(0x1000 | 0x1 | 0x8, 255, 0, 0, 32767, 0, 0);
      final d = PadDecoder(PadProfile.xinput);
      final s = RawPadState(
          buttons: raw[0],
          pov: raw[1],
          x: raw[2],
          y: raw[3],
          z: raw[4],
          r: raw[5],
          u: raw[6]);
      expect(raw[1], 4500);
      expect(
          d.heldIn(s),
          containsAll(
              <PadButton>{PadButton.cross, PadButton.l2, PadButton.up}));
    });
  });

  group('native (host build of fqtorrent)', () {
    final path = hostEngineLibrary();
    test('parses injected USB 0x01, BT 0x01 and BT 0x31 reports', () {
      final lib = FfiHidPad(DynamicLibrary.open(path!));
      final out = Uint8List(128);
      // USB 0x01: cross + hat right, L1 + Options, PS.
      expect(
          lib.inject(
              0, 1, 1, padTo(unhex('01 00 80 c0 7f 80 00 2a 22 21 01 00'), 64)),
          isTrue);
      expect(lib.poll(out), 4);
      var s = HidSlot.decode(out);
      expect(s.connected, isTrue);
      expect(s.format, 1);
      expect(
          s.buttons,
          HidBits.cross |
              HidBits.right |
              HidBits.l1 |
              HidBits.options |
              HidBits.ps);
      // Bluetooth simple 0x01 (padded to 78 as Windows does).
      expect(
          lib.inject(
              1, 1, 2, padTo(unhex('01 80 ff 80 80 c7 08 fe 00 ff'), 78)),
          isTrue);
      lib.poll(out);
      s = HidSlot.decode(out, 32);
      expect(s.format, 2);
      expect(s.buttons & (HidBits.circle | HidBits.triangle | HidBits.r2),
          HidBits.circle | HidBits.triangle | HidBits.r2);
      // Bluetooth extended 0x31 with its CRC; then the same with a broken CRC.
      final ext = padTo(unhex('31 10 80 80 ff 80 00 00 07 18 c0 04 00'), 78)
        ..setAll(74, unhex('1921ef0f'));
      expect(lib.inject(1, 1, 2, ext), isTrue);
      lib.poll(out);
      s = HidSlot.decode(out, 32);
      expect(s.format, 3);
      expect(s.buttons & (HidBits.square | HidBits.l3 | HidBits.r3),
          HidBits.square | HidBits.l3 | HidBits.r3);
      final bad = Uint8List.fromList(ext)..[9] ^= 0x20;
      expect(lib.inject(1, 1, 2, bad), isFalse);
      lib.poll(out);
      expect(HidSlot.decode(out, 32).crcErrors, 1);
      // Disconnect: released.
      lib.disconnect(1);
      lib.disconnect(0);
      lib.poll(out);
      expect(HidSlot.decode(out).connected, isFalse);
      expect(HidSlot.decode(out, 32).buttons, 0);
      try {
        expect(lib.start(), Platform.isWindows,
            reason: 'native HID reader is available only on Windows');
      } finally {
        lib.stop();
      }
    }, skip: path == null ? 'build native/fqtorrent host first' : false);
  });
}

class _ScrollSpy extends PadDefaults {
  _ScrollSpy(this.moves);
  final List<Offset> moves;
  @override
  void scroll(Offset delta) => moves.add(delta);
}
