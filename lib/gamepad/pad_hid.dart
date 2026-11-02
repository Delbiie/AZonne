// 4.7.8: DualSense / DUALSHOCK 4 read straight from the HID device on
// Windows (USB and Bluetooth, simple report 0x01 and extended 0x31), in the
// native library (fqtorrent.dll, package dspad). Windows' own game
// controller driver (winmm), which 4.7.0-4.7.7 relied on, loses or garbles a
// Bluetooth DualSense as soon as anything switches it to its extended
// report, and its joystick ids go stale when the pad sleeps or reconnects.
import 'dart:async';
import 'dart:ffi';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../desktop/diag_log.dart';
import 'pad_core.dart';

/// Button bits of a slot (same order as dspad.Btn*).
abstract final class HidBits {
  static const int square = 1 << 0;
  static const int cross = 1 << 1;
  static const int circle = 1 << 2;
  static const int triangle = 1 << 3;
  static const int l1 = 1 << 4;
  static const int r1 = 1 << 5;
  static const int l2 = 1 << 6;
  static const int r2 = 1 << 7;
  static const int create = 1 << 8;
  static const int options = 1 << 9;
  static const int l3 = 1 << 10;
  static const int r3 = 1 << 11;
  static const int ps = 1 << 12;
  static const int touchpad = 1 << 13;
  static const int mute = 1 << 14; // not used by the app
  static const int up = 1 << 15;
  static const int down = 1 << 16;
  static const int left = 1 << 17;
  static const int right = 1 << 18;
}

/// One controller slot as the native side reports it (32 bytes, see
/// dspad.EncodeSlot).
@immutable
class HidSlot {
  const HidSlot({
    this.connected = false,
    this.kind = 0,
    this.transport = 0,
    this.format = 0,
    this.gen = 0,
    this.buttons = 0,
    this.latched = 0,
    this.hat = 8,
    this.lx = 128,
    this.ly = 128,
    this.rx = 128,
    this.ry = 128,
    this.l2 = 0,
    this.r2 = 0,
    this.reports = 0,
    this.crcErrors = 0,
  });

  static const int size = 32;
  static const int maxSlots = 4;

  final bool connected;

  /// 1 DualSense, 2 DualSense Edge, 3 DUALSHOCK 4.
  final int kind;

  /// 1 USB, 2 Bluetooth.
  final int transport;

  /// 1 USB, 2 Bluetooth simple (0x01), 3 Bluetooth extended (0x31),
  /// 4 DS4 Bluetooth (0x11).
  final int format;

  /// Bumped on every (re)connect of this slot.
  final int gen;
  final int buttons;

  /// Buttons that went down since the last poll (catches taps shorter than
  /// the poll interval).
  final int latched;
  final int hat;
  final int lx, ly, rx, ry, l2, r2;
  final int reports, crcErrors;

  static HidSlot decode(Uint8List b, [int o = 0]) {
    final d = ByteData.sublistView(b, o, o + size);
    return HidSlot(
      connected: b[o] != 0,
      kind: b[o + 1],
      transport: b[o + 2],
      format: b[o + 3],
      gen: d.getUint32(4, Endian.little),
      buttons: d.getUint32(8, Endian.little),
      latched: d.getUint32(12, Endian.little),
      hat: b[o + 16],
      lx: b[o + 17],
      ly: b[o + 18],
      rx: b[o + 19],
      ry: b[o + 20],
      l2: b[o + 21],
      r2: b[o + 22],
      reports: d.getUint32(24, Endian.little),
      crcErrors: d.getUint32(28, Endian.little),
    );
  }

  String get name => switch (kind) {
        1 => 'DualSense Wireless Controller',
        2 => 'DualSense Edge Wireless Controller',
        3 => 'DUALSHOCK 4 Wireless Controller',
        _ => 'PlayStation controller',
      };
}

/// Turns successive [HidSlot]s of one pad into presses and releases.
class HidPadDecoder {
  Set<PadButton> _held = <PadButton>{};
  Set<PadButton> get held => _held;
  final StickGate _gate = StickGate();

  static const Map<int, PadButton> _bits = <int, PadButton>{
    HidBits.square: PadButton.square,
    HidBits.cross: PadButton.cross,
    HidBits.circle: PadButton.circle,
    HidBits.triangle: PadButton.triangle,
    HidBits.l1: PadButton.l1,
    HidBits.r1: PadButton.r1,
    HidBits.create: PadButton.create,
    HidBits.options: PadButton.options,
    HidBits.l3: PadButton.l3,
    HidBits.r3: PadButton.r3,
    HidBits.ps: PadButton.ps,
    HidBits.touchpad: PadButton.touchpad,
  };

  /// -1..1 from a 0..255 stick byte.
  static double axis(int v) => ((v - 127.5) / 127.5).clamp(-1.0, 1.0);

  /// The D-pad from button bits; a diagonal keeps only the vertical part, so
  /// focus moves once (as in 4.7.0).
  static Set<PadButton> dpad(int bits) {
    final up = bits & HidBits.up != 0, down = bits & HidBits.down != 0;
    if (up) return <PadButton>{PadButton.up};
    if (down) return <PadButton>{PadButton.down};
    if (bits & HidBits.left != 0) return <PadButton>{PadButton.left};
    if (bits & HidBits.right != 0) return <PadButton>{PadButton.right};
    return <PadButton>{};
  }

  bool _trigger(PadButton b, int analog, bool bit) {
    // Analog with hysteresis, so a resting finger does not chatter; the
    // digital bit only counts when the analog value is missing.
    if (analog >= 100) return true;
    if (analog >= 50 && _held.contains(b)) return true;
    return analog == 0 && bit;
  }

  Set<PadButton> heldIn(HidSlot s) {
    final held = <PadButton>{};
    if (!s.connected) return held;
    _bits.forEach((bit, b) {
      if (s.buttons & bit != 0) held.add(b);
    });
    if (_trigger(PadButton.l2, s.l2, s.buttons & HidBits.l2 != 0)) {
      held.add(PadButton.l2);
    }
    if (_trigger(PadButton.r2, s.r2, s.buttons & HidBits.r2 != 0)) {
      held.add(PadButton.r2);
    }
    held.addAll(dpad(s.buttons));
    // Left stick (deadzone, hysteresis, one axis), only while the D-pad
    // is not held.
    final stickDir = _gate.feed(axis(s.lx), axis(s.ly));
    if (stickDir != null && !held.any(_isDir)) held.add(stickDir);
    return held;
  }

  static bool _isDir(PadButton b) =>
      b == PadButton.up ||
      b == PadButton.down ||
      b == PadButton.left ||
      b == PadButton.right;

  /// Taps that came and went between two polls: in [s.latched], not held
  /// now and not held before.
  Set<PadButton> tapsIn(HidSlot s, Set<PadButton> now) {
    if (s.latched == 0) return const <PadButton>{};
    final taps = <PadButton>{};
    _bits.forEach((bit, b) {
      if (s.latched & bit != 0) taps.add(b);
    });
    taps.addAll(dpad(s.latched));
    if (s.latched & HidBits.l2 != 0) taps.add(PadButton.l2);
    if (s.latched & HidBits.r2 != 0) taps.add(PadButton.r2);
    return taps.difference(now).difference(_held);
  }

  Offset rightStick(HidSlot s) =>
      s.connected ? Offset(axis(s.rx), axis(s.ry)) : Offset.zero;

  void feed(HidSlot s,
      {required void Function(PadButton) down,
      required void Function(PadButton) up}) {
    final now = heldIn(s);
    final taps = tapsIn(s, now);
    for (final b in _held.difference(now)) {
      up(b);
    }
    final pressed = now.difference(_held);
    _held = now;
    for (final b in taps) {
      down(b);
      up(b);
    }
    for (final b in pressed) {
      down(b);
    }
  }

  void clear({required void Function(PadButton) up}) {
    final held = _held;
    _held = <PadButton>{};
    _gate.reset();
    for (final b in held) {
      up(b);
    }
  }
}

/// The native calls (fqp_* in fqtorrent.dll); faked in tests.
abstract class HidPadNative {
  /// True when the native side reads HID on this platform.
  bool start({bool forceExtended = false});

  /// Fills [out] (up to 4 x 32 bytes); returns the slot count. Never blocks.
  int poll(Uint8List out);
  void stop();

  /// Native log lines since the last call.
  String takeLog();
}

typedef _StartC = Int32 Function(Int32);
typedef _StartD = int Function(int);
typedef _PollC = Int32 Function(Pointer<Uint8>, Int32);
typedef _PollD = int Function(Pointer<Uint8>, int);
typedef _VoidC = Void Function();
typedef _VoidD = void Function();
typedef _LogC = Pointer<Utf8> Function();
typedef _FreeC = Void Function(Pointer<Utf8>);
typedef _FreeD = void Function(Pointer<Utf8>);
typedef _InjectC = Int32 Function(Int32, Int32, Int32, Pointer<Uint8>, Int32);
typedef _InjectD = int Function(int, int, int, Pointer<Uint8>, int);

abstract interface class HidPadReadiness {
  bool get initialScanComplete;
}

typedef _ReadyC = Int32 Function();
typedef _ReadyD = int Function();

class FfiHidPad implements HidPadNative, HidPadReadiness {
  FfiHidPad(DynamicLibrary lib)
      : _start = lib.lookupFunction<_StartC, _StartD>('fqp_start'),
        _poll = lib.lookupFunction<_PollC, _PollD>('fqp_poll'),
        _stop = lib.lookupFunction<_VoidC, _VoidD>('fqp_stop'),
        _log = lib.lookupFunction<_LogC, _LogC>('fqp_log'),
        _free = lib.lookupFunction<_FreeC, _FreeD>('fqt_free'),
        _inject = lib.lookupFunction<_InjectC, _InjectD>('fqp_inject') {
    try {
      _ready = lib.lookupFunction<_ReadyC, _ReadyD>('fqp_ready');
    } catch (_) {}
  }
  _ReadyD? _ready;
  @override
  bool get initialScanComplete => _ready?.call() == 1;

  final _StartD _start;
  final _PollD _poll;
  final _VoidD _stop;
  final _LogC _log;
  final _FreeD _free;
  final _InjectD _inject;
  final Pointer<Uint8> _buf = malloc<Uint8>(HidSlot.size * HidSlot.maxSlots);

  @override
  bool start({bool forceExtended = false}) =>
      _start(forceExtended ? 1 : 0) == 1;

  @override
  int poll(Uint8List out) {
    final n = _poll(_buf, HidSlot.size * HidSlot.maxSlots);
    out.setRange(0, n * HidSlot.size, _buf.asTypedList(n * HidSlot.size));
    return n;
  }

  @override
  void stop() => _stop();

  @override
  String takeLog() {
    final p = _log();
    if (p == nullptr) return '';
    final s = p.toDartString();
    _free(p);
    return s;
  }

  /// Tests: feeds raw report [r] to [slot] as if read from a device.
  /// kind 1 DualSense / 3 DS4, transport 1 USB / 2 Bluetooth.
  bool inject(int slot, int kind, int transport, List<int> r) {
    final p = malloc<Uint8>(r.length);
    p.asTypedList(r.length).setAll(0, r);
    final ok = _inject(slot, kind, transport, p, r.length) == 1;
    malloc.free(p);
    return ok;
  }

  /// Tests: [slot] disconnects.
  void disconnect(int slot) => _inject(-slot - 1, 0, 0, nullptr, 0);
}

/// Polls the native HID reader (a snapshot copy, no I/O on this thread) and
/// feeds [GamepadInput]: every 8 ms while a pad is connected, every 250 ms
/// otherwise. Pads (re)connecting and disconnecting are noticed by the
/// native side within 2 s; a disconnect releases everything that pad held.
class HidPadSource {
  HidPadSource(this.input, this.native, {this.onNames});
  final GamepadInput input;
  final HidPadNative native;

  /// The connected HID pads changed (names, in slot order).
  final void Function(List<String> names)? onNames;

  static const Duration fast = Duration(milliseconds: 8);
  static const Duration idle = Duration(milliseconds: 250);

  final Uint8List _buf = Uint8List(HidSlot.size * HidSlot.maxSlots);
  final List<HidPadDecoder?> _decoders =
      List<HidPadDecoder?>.filled(HidSlot.maxSlots, null);
  final List<int> _gens = List<int>.filled(HidSlot.maxSlots, -1);
  List<String> _names = const <String>[];
  Offset _stick = Offset.zero;
  Timer? _timer;
  bool _running = false;
  bool _baselineTaken = false;
  int _logTick = 0;

  List<String> get names => _names;
  bool get running => _running;

  /// Starts the native reader; false when there is none on this platform.
  bool start({bool forceExtended = false}) {
    if (_running) return true;
    if (!native.start(forceExtended: forceExtended)) {
      _flushLog();
      return false;
    }
    _running = true;
    _baselineTaken = false;
    _schedule(idle);
    return true;
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    if (_running) native.stop();
    _running = false;
    for (var i = 0; i < _decoders.length; i++) {
      _decoders[i]?.clear(up: input.release);
      _decoders[i] = null;
      _gens[i] = -1;
    }
    _setNames(const <String>[]);
  }

  void _schedule(Duration d) {
    _timer = Timer(d, () {
      if (!_running) return;
      final sw = Stopwatch()..start();
      final any = pollOnce();
      final took = sw.elapsedMilliseconds;
      // fqp_poll copies a snapshot and never blocks; anything this slow is
      // worth knowing about.
      if (took > 8) DiagLog.instance.log('pad/hid: slow poll $took ms');
      if (++_logTick % 250 == 0) _flushLog();
      _schedule(any ? fast : idle);
    });
  }

  void _flushLog() {
    final log = native.takeLog();
    if (log.isEmpty) return;
    for (final line in log.split('\n')) {
      debugPrint('[pad/hid] $line');
      DiagLog.instance.log('pad/hid native: $line');
    }
  }

  /// One poll; true while any pad is connected. Public for tests.
  bool pollOnce() {
    final n = native.poll(_buf);
    final names = <String>[];
    var stick = Offset.zero;
    for (var i = 0; i < HidSlot.maxSlots; i++) {
      final s =
          i < n ? HidSlot.decode(_buf, i * HidSlot.size) : const HidSlot();
      if (!s.connected) {
        if (_decoders[i] != null) {
          _decoders[i]!.clear(up: input.release);
          _decoders[i] = null;
          _gens[i] = -1;
          _flushLog();
        }
        continue;
      }
      var d = _decoders[i];
      if (d == null || _gens[i] != s.gen) {
        // New pad, or the same slot reconnected between two polls: nothing
        // stays held from before.
        d?.clear(up: input.release);
        d = _decoders[i] = HidPadDecoder();
        _gens[i] = s.gen;
        if (_baselineTaken) input.connectedAfterStartup();
        _flushLog();
      }
      names.add(s.name);
      d.feed(s, down: input.press, up: input.release);
      final r = d.rightStick(s);
      if (r.distance > stick.distance) stick = r;
    }
    if (stick.distance < GamepadInput.deadZone) stick = Offset.zero;
    if (stick != _stick) {
      _stick = stick;
      input.stick(stick);
    }
    _setNames(names);
    final readiness = native;
    if (readiness is HidPadReadiness &&
        (readiness as HidPadReadiness).initialScanComplete)
      _baselineTaken = true;
    return names.isNotEmpty;
  }

  void _setNames(List<String> names) {
    if (listEquals(names, _names)) return;
    DiagLog.instance
        .log('pad/hid: pads ${names.isEmpty ? '-' : names.join(', ')}');
    _names = List<String>.unmodifiable(names);
    onNames?.call(_names);
  }
}
