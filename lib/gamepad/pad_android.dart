import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'pad_core.dart';

/// Android: a DualSense paired over Bluetooth arrives as key events
/// (KEYCODE_BUTTON_*, the D-pad as arrow keys) and, for the right stick,
/// motion events forwarded by MainActivity. Both go through [GamepadInput].
///
/// 4.7.8: the bridge also forwards the D-pad as hat axes and L2 / R2 as
/// analog triggers, which some phones send instead of (or as well as) key
/// events. A button held through several of these acts once, and when any
/// controller goes away everything held is let go.
class AndroidPadSource {
  AndroidPadSource(this.input, {MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'dev.beamlak.flixquest/gamepad';

  final GamepadInput input;
  final MethodChannel _channel;
  bool _started = false;
  List<String> _names = const <String>[];

  /// What holds each button down: 'key', 'hat' or 'axis'.
  final Map<PadButton, Set<String>> _held = <PadButton, Set<String>>{};

  void _down(PadButton b, String from) {
    final by = _held.putIfAbsent(b, () => <String>{});
    final first = by.isEmpty;
    by.add(from);
    if (first) input.press(b);
  }

  /// Returns whether [b] was held.
  bool _up(PadButton b, String from) {
    final by = _held[b];
    if (by == null || !by.remove(from)) return false;
    if (by.isEmpty) {
      _held.remove(b);
      input.release(b);
    }
    return true;
  }

  void _releaseAll() {
    _held.clear();
    _hat = (0, 0);
    input.releaseAll();
  }

  (int, int) _hat = (0, 0);

  void _setControllers(List<String> names) {
    // A controller went away (or changed): nothing stays held.
    if (names.length < _names.length || !_names.every(names.contains)) {
      _releaseAll();
    }
    _names = List<String>.of(names);
    input.setControllers(names);
  }

  Future<void> start() async {
    if (_started) return;
    _started = true;
    HardwareKeyboard.instance.addHandler(handleKey);
    _channel.setMethodCallHandler(_onCall);
    try {
      final names = await _channel.invokeListMethod<String>('devices');
      _setControllers(names ?? const <String>[]);
    } catch (e) {
      debugPrint('[pad] devices: $e');
    }
  }

  void stop() {
    if (!_started) return;
    _started = false;
    HardwareKeyboard.instance.removeHandler(handleKey);
    _channel.setMethodCallHandler(null);
    _releaseAll();
  }

  @visibleForTesting
  Future<Object?> onCall(MethodCall call) => _onCall(call);

  Future<Object?> _onCall(MethodCall call) async {
    switch (call.method) {
      case 'devices':
        final list = (call.arguments as List?)?.cast<String>();
        _setControllers(list ?? const <String>[]);
      case 'stick':
        final v = (call.arguments as List).cast<num>();
        input.stick(Offset(v[0].toDouble(), v[1].toDouble()));
      case 'hat':
        final v = (call.arguments as List).cast<num>();
        _onHat(v[0].toInt(), v[1].toInt());
      case 'trigger':
        final v = call.arguments as List;
        final b = (v[0] as num).toInt() == 0 ? PadButton.l2 : PadButton.r2;
        if (v[1] == true) {
          _down(b, 'axis');
        } else {
          _up(b, 'axis');
        }
    }
    return null;
  }

  /// The D-pad as hat axes (-1, 0, 1; y down). A diagonal keeps its
  /// vertical part, like on Windows.
  void _onHat(int x, int y) {
    final (ox, oy) = _hat;
    _hat = (x, y);
    PadButton? dir(int x, int y) => y < 0
        ? PadButton.up
        : y > 0
            ? PadButton.down
            : x < 0
                ? PadButton.left
                : x > 0
                    ? PadButton.right
                    : null;
    final was = dir(ox, oy);
    final now = dir(x, y);
    if (was == now) return;
    if (was != null) _up(was, 'hat');
    if (now != null) _down(now, 'hat');
  }

  /// Takes a controller's buttons, and while one is connected, the D-pad.
  @visibleForTesting
  bool handleKey(KeyEvent e) {
    var button = padButtonForKey(e.logicalKey);
    final arrow = button == null;
    if (arrow) {
      if (!input.present) return false;
      button = padArrowForKey(e.logicalKey);
      if (button == null) return false;
    }
    if (e is KeyRepeatEvent) return true; // repeats are timed by the layer
    if (e is KeyUpEvent) {
      // An arrow key up that we never took (no pad then) stays with Flutter.
      return _up(button, 'key') || !arrow;
    }
    if (_held[button]?.isNotEmpty ?? false) {
      // Already down through the hat or a trigger axis: act once.
      _held[button]!.add('key');
      return true;
    }
    _held.putIfAbsent(button, () => <String>{}).add('key');
    return input.press(button) || !arrow;
  }
}
