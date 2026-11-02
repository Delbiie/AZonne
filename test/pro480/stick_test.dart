// 4.7.9 A2: the left stick as a D-pad (deadzone, hysteresis, one axis, no
// double fire with the D-pad) and the right stick's frame-synced scroll.
import 'package:flixquest/gamepad/pad_core.dart';
import 'package:flixquest/gamepad/pad_hid.dart';
import 'package:flixquest/gamepad/pad_windows.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('StickGate', () {
    test('deadzone and press threshold', () {
      final g = StickGate();
      expect(g.feed(.2, 0), isNull);
      expect(g.feed(.5, 0), isNull, reason: 'below the press threshold');
      expect(g.feed(.7, 0), PadButton.right);
    });
    test('hysteresis: held until under keep', () {
      final g = StickGate();
      g.feed(.7, 0);
      expect(g.feed(.4, 0), PadButton.right);
      expect(g.feed(.3, 0), isNull);
      expect(g.feed(.5, 0), isNull, reason: 'needs the full push again');
    });
    test('a diagonal does not chatter between axes', () {
      final g = StickGate();
      expect(g.feed(.75, .7), PadButton.right);
      for (final (x, y) in [(.7, .75), (.72, .8), (.68, .7), (.7, .74)]) {
        expect(g.feed(x, y), PadButton.right, reason: '($x,$y)');
      }
      expect(g.feed(.2, .9), PadButton.down, reason: 'clearly down');
    });
    test('flick to the other side releases first', () {
      final g = StickGate();
      g.feed(.8, 0);
      expect(g.feed(-.5, 0), isNull);
      expect(g.feed(-.8, 0), PadButton.left);
      expect(g.feed(0, -.9), PadButton.up);
      g.reset();
      expect(g.held, isNull);
    });
  });

  group('decoders', () {
    test('winmm: D-pad wins over the stick (no double fire)', () {
      final d = PadDecoder(PadProfile.xinput);
      // pov 9000 = right; stick pushed down.
      final s = RawPadState(
          buttons: 0,
          pov: 9000,
          x: 32767,
          y: 65535,
          z: 32767,
          r: 32767,
          u: 32767,
          v: 32767);
      final held = d.heldIn(s);
      expect(held.where(padIsDirection), [PadButton.right]);
    });
    test('winmm: stick alone moves', () {
      final d = PadDecoder(PadProfile.xinput);
      final s = RawPadState(
          buttons: 0,
          pov: 0xFFFF,
          x: 65535,
          y: 32767,
          z: 32767,
          r: 32767,
          u: 32767,
          v: 32767);
      expect(d.heldIn(s).where(padIsDirection), [PadButton.right]);
    });
    test('hid: stick alone moves, D-pad wins', () {
      final d = HidPadDecoder();
      expect(
          d
              .heldIn(const HidSlot(connected: true, lx: 255, ly: 128))
              .where(padIsDirection),
          [PadButton.right]);
      expect(
          d
              .heldIn(const HidSlot(
                  connected: true, lx: 128, ly: 255, buttons: HidBits.left))
              .where(padIsDirection),
          [PadButton.left]);
    });
  });

  testWidgets('right stick scrolls per frame, by elapsed time', (t) async {
    final c = ScrollController();
    final node = FocusNode();
    await t.pumpWidget(MaterialApp(
      home: ListView(controller: c, children: [
        Focus(focusNode: node, child: const SizedBox(height: 40)),
        for (var i = 0; i < 100; i++) const SizedBox(height: 100),
      ]),
    ));
    node.requestFocus();
    await t.pump();
    final pad = GamepadInput.instance;
    pad.reset();
    pad.stick(const Offset(0, 1));
    for (var i = 0; i < 61; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    // ~1 s at full push: about stickSpeed px (frames clamp at 50 ms).
    expect(c.offset, closeTo(GamepadInput.stickSpeed * .96, 60));
    final at = c.offset;
    pad.stick(Offset.zero);
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    expect(c.offset, at, reason: 'stops when released');
    pad.reset();
    node.dispose();
  });
}
