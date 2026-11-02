import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../desktop/diag_log.dart';
import '../desktop/platform.dart';
import 'pad_core.dart';
import 'pad_hid.dart';

/// One poll of a controller through winmm (joyGetPosEx): what Windows'
/// built-in HID game controller driver reports for a DualSense over
/// Bluetooth or USB, with no extra drivers or SDKs.
@immutable
class RawPadState {
  const RawPadState({
    required this.buttons,
    required this.pov,
    this.x = 32767,
    this.y = 32767,
    this.z = 32767,
    this.r = 32767,
    this.u = 32767,
    this.v = 32767,
  });
  final int buttons;

  /// Hundredths of a degree clockwise from up; 0xFFFF when centred.
  final int pov;
  final int x, y, z, r, u, v;

  static const RawPadState idle = RawPadState(buttons: 0, pov: 0xFFFF);
}

/// How a controller's buttons and axes are laid out under winmm.
enum PadProfile {
  /// DualSense, DualSense Edge, DUALSHOCK 4: Square, Cross, Circle, Triangle,
  /// L1, R1, L2, R2, Create, Options, L3, R3, PS, Touchpad; right stick on
  /// Z / R.
  playStation,

  /// Xbox and other XInput pads: A, B, X, Y, LB, RB, View, Menu, LS, RS;
  /// triggers share Z; right stick on U / R.
  xinput,
}

/// Names and layouts by USB vendor / product id.
({String name, PadProfile profile}) padIdentity(int vendor, int product) {
  if (vendor == 0x054C) {
    final name = switch (product) {
      0x0CE6 => 'DualSense Wireless Controller',
      0x0DF2 => 'DualSense Edge Wireless Controller',
      0x05C4 || 0x09CC || 0x0BA0 => 'DUALSHOCK 4 Wireless Controller',
      _ => 'PlayStation controller',
    };
    return (name: name, profile: PadProfile.playStation);
  }
  if (vendor == 0x045E) {
    return (name: 'Xbox controller', profile: PadProfile.xinput);
  }
  return (name: 'Game controller', profile: PadProfile.xinput);
}

/// Turns successive [RawPadState]s into button presses and releases plus the
/// right stick, for [GamepadInput].
class PadDecoder {
  PadDecoder(this.profile);
  final PadProfile profile;
  Set<PadButton> _held = <PadButton>{};
  final StickGate _gate = StickGate();

  static const List<PadButton> _sonyBits = <PadButton>[
    PadButton.square,
    PadButton.cross,
    PadButton.circle,
    PadButton.triangle,
    PadButton.l1,
    PadButton.r1,
    PadButton.l2,
    PadButton.r2,
    PadButton.create,
    PadButton.options,
    PadButton.l3,
    PadButton.r3,
    PadButton.ps,
    PadButton.touchpad,
  ];

  static const List<PadButton> _xinputBits = <PadButton>[
    PadButton.cross,
    PadButton.circle,
    PadButton.square,
    PadButton.triangle,
    PadButton.l1,
    PadButton.r1,
    PadButton.create,
    PadButton.options,
    PadButton.l3,
    PadButton.r3,
  ];

  static double axis(int raw) => ((raw - 32767.5) / 32767.5).clamp(-1.0, 1.0);

  /// Buttons held in [s] (sticks and the hat count as the D-pad).
  Set<PadButton> heldIn(RawPadState s) {
    final held = <PadButton>{};
    final bits = profile == PadProfile.playStation ? _sonyBits : _xinputBits;
    for (var i = 0; i < bits.length; i++) {
      if (s.buttons & (1 << i) != 0) held.add(bits[i]);
    }
    if (profile == PadProfile.xinput) {
      // Both triggers on one axis: LT pushes Z up, RT down.
      final z = axis(s.z);
      if (z > .5) held.add(PadButton.l2);
      if (z < -.5) held.add(PadButton.r2);
    }
    if (s.pov != 0xFFFF && s.pov <= 36000) {
      final d = s.pov;
      if (d >= 31500 || d <= 4500) held.add(PadButton.up);
      if (d >= 4500 && d <= 13500) held.add(PadButton.right);
      if (d >= 13500 && d <= 22500) held.add(PadButton.down);
      if (d >= 22500 && d <= 31500) held.add(PadButton.left);
      // Diagonals: keep only the nearer direction, so focus moves once.
      if (d % 9000 == 4500) {
        held.removeAll(<PadButton>{
          PadButton.up,
          PadButton.down,
          PadButton.left,
          PadButton.right
        });
        held.add(switch (d) {
          4500 => PadButton.up,
          13500 => PadButton.down,
          22500 => PadButton.down,
          _ => PadButton.up,
        });
      }
    }
    // Left stick (deadzone, hysteresis, one axis), only while the D-pad
    // is not held, so the two never fire together.
    final stickDir = _gate.feed(axis(s.x), axis(s.y));
    if (stickDir != null && !held.any(padIsDirection)) held.add(stickDir);
    return held;
  }

  /// The right stick, -1..1, y down.
  Offset rightStick(RawPadState s) => profile == PadProfile.playStation
      ? Offset(axis(s.z), axis(s.r))
      : Offset(axis(s.u), axis(s.r));

  /// Feeds [s]; reports what changed.
  void feed(RawPadState s,
      {required void Function(PadButton) down,
      required void Function(PadButton) up}) {
    final now = heldIn(s);
    for (final b in _held.difference(now)) {
      up(b);
    }
    final pressed = now.difference(_held);
    _held = now;
    for (final b in pressed) {
      down(b);
    }
  }

  void clear({required void Function(PadButton) up}) {
    for (final b in _held) {
      up(b);
    }
    _held = <PadButton>{};
    _gate.reset();
  }
}

/// Controllers on Windows.
///
/// 4.7.8: PlayStation pads (DualSense, DualSense Edge, DUALSHOCK 4; USB and
/// Bluetooth) are read as raw HID by the native library ([HidPadSource]).
/// Everything else goes through a background isolate: XInput (Xbox and
/// XInput pads) and, when XInput has none, winmm for other DirectInput
/// pads — and for PlayStation pads only if the HID reader is unavailable.
/// Plugging a controller in or out is noticed within two seconds.
class WindowsPadSource {
  WindowsPadSource(this.input, {HidPadNative? hid}) : _hidNative = hid;
  final GamepadInput input;
  HidPadNative? _hidNative;
  HidPadSource? _hid;
  Isolate? _isolate;
  bool _scanReady = false;
  ReceivePort? _port;
  final Map<int, PadDecoder> _decoders = <int, PadDecoder>{};
  final Map<int, String> _names = <int, String>{};

  /// Whether PlayStation pads are read as raw HID.
  bool get hidActive => _hid?.running ?? false;

  /// 4.7.9: hidden safe mode. FQ_NO_RAWHID=1 in the environment turns the
  /// raw HID reader off (PlayStation pads then go through winmm, as in
  /// 4.7.7). Tests set [debugEnvironment].
  @visibleForTesting
  static Map<String, String>? debugEnvironment;

  static bool get rawHidDisabled {
    final v = (debugEnvironment ?? Platform.environment)['FQ_NO_RAWHID'];
    return v == '1' || v == 'true' || v == 'yes';
  }

  Future<void> start() async {
    if (_isolate != null || _hid != null) return;
    if (rawHidDisabled) {
      debugPrint('[pad] FQ_NO_RAWHID=1: raw HID reader off');
      DiagLog.instance.log('pad: FQ_NO_RAWHID=1, raw HID reader off');
    } else {
      try {
        _hidNative ??=
            FfiHidPad(DynamicLibrary.open(nativeLibraryPath('fqtorrent')));
      } catch (e) {
        debugPrint('[pad] HID reader unavailable: $e');
        DiagLog.instance.log('pad: HID reader unavailable: $e');
      }
      final native = _hidNative;
      if (native != null) {
        final hid =
            _hid = HidPadSource(input, native, onNames: (_) => _publish());
        final sw = Stopwatch()..start();
        final ok = hid.start();
        DiagLog.instance.log('pad: HID reader '
            '${ok ? 'started' : 'did not start'} in '
            '${sw.elapsedMilliseconds} ms');
        if (!ok) debugPrint('[pad] HID reader did not start');
      }
    }
    _scanReady = false;
    final port = ReceivePort();
    _port = port;
    port.listen(_onMessage);
    _isolate = await Isolate.spawn(
        _pollIsolate, <Object>[port.sendPort, hidActive],
        debugName: 'pad-poll', errorsAreFatal: false);
  }

  void stop() {
    DiagLog.instance.log('pad: stop');
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _port?.close();
    _port = null;
    _hid?.stop();
    _hid = null;
    for (final d in _decoders.values) {
      d.clear(up: input.release);
    }
    _decoders.clear();
    _names.clear();
  }

  void _onMessage(Object? m) {
    if (m is! List || m.isEmpty) return;
    if (m[0] == 'ready') { _scanReady = true; return; }
    final id = m[1] as int;
    switch (m[0]) {
      case 'on':
        if (_scanReady) input.connectedAfterStartup();
        final who = padIdentity(m[2] as int, m[3] as int);
        _decoders.remove(id)?.clear(up: input.release);
        _decoders[id] = PadDecoder(who.profile);
        _names[id] = who.name;
        _publish();
      case 'off':
        _decoders.remove(id)?.clear(up: input.release);
        _names.remove(id);
        input.stick(Offset.zero);
        _publish();
      case 'state':
        final d = _decoders[id];
        if (d == null) return;
        final s = RawPadState(
          buttons: m[2] as int,
          pov: m[3] as int,
          x: m[4] as int,
          y: m[5] as int,
          z: m[6] as int,
          r: m[7] as int,
          u: m[8] as int,
          v: m[9] as int,
        );
        d.feed(s, down: input.press, up: input.release);
        input.stick(d.rightStick(s));
    }
  }

  void _publish() {
    final ids = _names.keys.toList()..sort();
    input.setControllers(<String>[
      ...?_hid?.names,
      for (final i in ids) _names[i]!,
    ]);
  }
}

// ---- the polling isolate (XInput + winmm) ---------------------------------------

typedef _JoyGetPosExC = Uint32 Function(Uint32 id, Pointer<Uint32> info);
typedef _JoyGetPosEx = int Function(int id, Pointer<Uint32> info);
typedef _JoyGetDevCapsC = Uint32 Function(
    IntPtr id, Pointer<Uint8> caps, Uint32 size);
typedef _JoyGetDevCaps = int Function(int id, Pointer<Uint8> caps, int size);
typedef _JoyConfigChangedC = Uint32 Function(Uint32 flags);
typedef _JoyConfigChanged = int Function(int flags);
typedef _XInputGetStateC = Uint32 Function(Uint32 user, Pointer<Uint8> state);
typedef _XInputGetState = int Function(int user, Pointer<Uint8> state);

const int _joyReturnAll = 0xFF;
const int _joyCapsSize = 728; // sizeof(JOYCAPSW)

/// Ids of XInput pads in the isolate's messages (winmm uses 0..15).
const int xinputIdBase = 100;

/// An XINPUT_STATE (wButtons, triggers, thumbs) as the winmm-style
/// [RawPadState] of [PadProfile.xinput]: A B X Y LB RB View Menu LS RS on
/// bits 0..9, D-pad as POV, triggers sharing Z, right stick on U / R.
@visibleForTesting
List<int> xinputToRaw(
    int buttons, int lt, int rt, int lx, int ly, int rx, int ry) {
  const order = <int>[
    0x1000, 0x2000, 0x4000, 0x8000, // A B X Y
    0x0100, 0x0200, // LB RB
    0x0020, 0x0010, // Back (View), Start (Menu)
    0x0040, 0x0080, // LS RS
  ];
  var b = 0;
  for (var i = 0; i < order.length; i++) {
    if (buttons & order[i] != 0) b |= 1 << i;
  }
  final up = buttons & 1 != 0, down = buttons & 2 != 0;
  final left = buttons & 4 != 0, right = buttons & 8 != 0;
  final pov = switch ((up, down, left, right)) {
    (true, false, false, false) => 0,
    (true, false, false, true) => 4500,
    (false, false, false, true) => 9000,
    (false, true, false, true) => 13500,
    (false, true, false, false) => 18000,
    (false, true, true, false) => 22500,
    (false, false, true, false) => 27000,
    (true, false, true, false) => 31500,
    _ => 0xFFFF,
  };
  int axis(int v) => (v + 32768).clamp(0, 65535); // -32768..32767 -> 0..65535
  int inv(int v) => (32767 - v).clamp(0, 65535); // y up -> down
  final z = (32767 + (lt - rt) * 128).clamp(0, 65535);
  return <int>[b, pov, axis(lx), inv(ly), z, inv(ry), axis(rx), 32767];
}

void _pollIsolate(List<Object> args) {
  final out = args[0] as SendPort;
  final skipSony = args[1] as bool;
  _JoyGetPosEx? getPos;
  _JoyGetDevCaps? getCaps;
  _JoyConfigChanged? configChanged;
  _XInputGetState? xinput;
  try {
    final winmm = DynamicLibrary.open('winmm.dll');
    getPos = winmm.lookupFunction<_JoyGetPosExC, _JoyGetPosEx>('joyGetPosEx');
    getCaps =
        winmm.lookupFunction<_JoyGetDevCapsC, _JoyGetDevCaps>('joyGetDevCapsW');
    configChanged = winmm.lookupFunction<_JoyConfigChangedC, _JoyConfigChanged>(
        'joyConfigChanged');
  } catch (_) {}
  for (final name in <String>['xinput1_4.dll', 'xinput9_1_0.dll']) {
    try {
      xinput = DynamicLibrary.open(name)
          .lookupFunction<_XInputGetStateC, _XInputGetState>('XInputGetState');
      break;
    } catch (_) {}
  }
  if (getPos == null && xinput == null) return;
  final info = calloc<Uint32>(13);
  final caps = calloc<Uint8>(_joyCapsSize);
  final xs = calloc<Uint8>(16);
  final connected = <int>{}; // winmm ids
  final skipped = <int>{}; // winmm ids of Sony pads (read as HID)
  final xconnected = <int>{};
  final last = <int, List<int>>{};
  final xpacket = <int, int>{};
  var tick = 0;

  bool read(int id) {
    info[0] = 52; // dwSize
    info[1] = _joyReturnAll;
    return getPos!(id, info) == 0;
  }

  bool xread(int user) => xinput!(user, xs) == 0;

  void winmmOff() {
    for (final id in connected) {
      out.send(<Object>['off', id]);
      last.remove(id);
    }
    connected.clear();
  }

  void scan() {
    if (xinput != null) {
      // XInputGetState on an empty slot is slow: only while scanning.
      for (var u = 0; u < 4; u++) {
        if (xconnected.contains(u) || !xread(u)) continue;
        xconnected.add(u);
        out.send(<Object>['on', xinputIdBase + u, 0x045E, 0]);
      }
    }
    if (getPos == null) return;
    if (xconnected.isNotEmpty) {
      // Xbox pads also show up in winmm: one source only.
      winmmOff();
      return;
    }
    if (connected.isEmpty) configChanged!(0);
    skipped.removeWhere((id) => !read(id));
    for (var id = 0; id < 16; id++) {
      if (connected.contains(id) || skipped.contains(id)) continue;
      if (!read(id)) continue;
      var vendor = 0, product = 0;
      if (getCaps!(id, caps, _joyCapsSize) == 0) {
        vendor = caps[0] | (caps[1] << 8);
        product = caps[2] | (caps[3] << 8);
      }
      if (skipSony && vendor == 0x054C) {
        skipped.add(id);
        continue;
      }
      connected.add(id);
      out.send(<Object>['on', id, vendor, product]);
    }
  }

  scan();
  out.send(<Object>['ready']);
  Timer.periodic(const Duration(milliseconds: 16), (_) {
    tick++;
    if (tick % 125 == 0) scan(); // every 2 s
    for (final u in xconnected.toList()) {
      final id = xinputIdBase + u;
      if (!xread(u)) {
        xconnected.remove(u);
        last.remove(id);
        xpacket.remove(u);
        out.send(<Object>['off', id]);
        continue;
      }
      final d = ByteData.sublistView(xs.asTypedList(16));
      final packet = d.getUint32(0, Endian.little);
      if (xpacket[u] == packet) continue;
      xpacket[u] = packet;
      final now = xinputToRaw(
          d.getUint16(4, Endian.little),
          xs[6],
          xs[7],
          d.getInt16(8, Endian.little),
          d.getInt16(10, Endian.little),
          d.getInt16(12, Endian.little),
          d.getInt16(14, Endian.little));
      final prev = last[id];
      if (prev != null && !_changed(prev, now)) continue;
      last[id] = now;
      out.send(<Object>['state', id, ...now]);
    }
    for (final id in connected.toList()) {
      if (!read(id)) {
        connected.remove(id);
        last.remove(id);
        out.send(<Object>['off', id]);
        continue;
      }
      // x y z r u v buttons pov = info[2..7], info[8], info[10]
      final now = <int>[
        info[8],
        info[10] & 0xFFFF,
        info[2],
        info[3],
        info[4],
        info[5],
        info[6],
        info[7],
      ];
      final prev = last[id];
      if (prev != null && !_changed(prev, now)) continue;
      last[id] = now;
      out.send(<Object>['state', id, ...now]);
    }
  });
}

bool _changed(List<int> a, List<int> b) {
  if (a[0] != b[0] || a[1] != b[1]) return true;
  for (var i = 2; i < a.length; i++) {
    if ((a[i] - b[i]).abs() > 600) return true;
  }
  return false;
}
