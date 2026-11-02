// 4.7.0 item B: PS5 DualSense (and other controllers) on Windows and Android.
import 'package:fake_async/fake_async.dart';
import 'package:flixquest/gamepad/pad_android.dart';
import 'package:flixquest/gamepad/pad_core.dart';
import 'package:flixquest/gamepad/pad_keyboard.dart';
import 'package:flixquest/gamepad/pad_overlay.dart';
import 'package:flixquest/gamepad/pad_tap.dart';
import 'package:flixquest/gamepad/pad_windows.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

GamepadInput get pad => GamepadInput.instance;

RawPadState _state(
        {int buttons = 0,
        int pov = 0xFFFF,
        int x = 32767,
        int y = 32767,
        int z = 32767,
        int r = 32767,
        int u = 32767}) =>
    RawPadState(buttons: buttons, pov: pov, x: x, y: y, z: z, r: r, u: u);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() {
    PadKeyboard.close();
    pad.reset();
  });

  group('decoder', () {
    test('DualSense buttons, hat and its diagonals', () {
      final d = PadDecoder(PadProfile.playStation);
      expect(d.heldIn(_state(buttons: 1 << 1)), {PadButton.cross});
      expect(d.heldIn(_state(buttons: 1 << 2)), {PadButton.circle});
      expect(d.heldIn(_state(buttons: 1 << 11)), {PadButton.r3});
      expect(d.heldIn(_state(buttons: 1 << 13)), {PadButton.touchpad});
      expect(d.heldIn(_state(pov: 0)), {PadButton.up});
      expect(d.heldIn(_state(pov: 9000)), {PadButton.right});
      expect(d.heldIn(_state(pov: 18000)), {PadButton.down});
      expect(d.heldIn(_state(pov: 27000)), {PadButton.left});
      expect(d.heldIn(_state(pov: 4500)).length, 1);
    });

    test('left stick moves with hysteresis', () {
      final d = PadDecoder(PadProfile.playStation);
      final events = <String>[];
      void feed(int x) => d.feed(_state(x: x),
          down: (b) => events.add('+${b.name}'),
          up: (b) => events.add('-${b.name}'));
      feed(65535); // full right
      feed(55000); // 0.68: still held
      feed(46000); // 0.40: above the release point
      feed(42000); // 0.28: released
      expect(events, ['+right', '-right']);
    });

    test('XInput triggers share Z; right stick on U / R', () {
      final d = PadDecoder(PadProfile.xinput);
      expect(d.heldIn(_state(z: 65535)), {PadButton.l2});
      expect(d.heldIn(_state(z: 0)), {PadButton.r2});
      expect(d.rightStick(_state(u: 65535)).dx, closeTo(1, .01));
      expect(PadDecoder(PadProfile.playStation).rightStick(_state(r: 0)).dy,
          closeTo(-1, .01));
    });

    test('names by vendor / product', () {
      expect(padIdentity(0x054C, 0x0CE6).name, 'DualSense Wireless Controller');
      expect(padIdentity(0x054C, 0x0CE6).profile, PadProfile.playStation);
      expect(padIdentity(0x045E, 0x02FD).profile, PadProfile.xinput);
    });
  });

  group('layer', () {
    test('held D-pad repeats after 400 ms, then from 120 ms, faster', () {
      fakeAsync((async) {
        final got = <PadEvent>[];
        pad.register((e) {
          got.add(e);
          return true;
        });
        pad.press(PadButton.down);
        async.elapse(const Duration(milliseconds: 399));
        expect(got.length, 1);
        async.elapse(const Duration(milliseconds: 1));
        expect(got.length, 2);
        expect(got.last.repeat, isTrue);
        // Repeats at 400, 520, 632, 736 ms.
        async.elapse(const Duration(milliseconds: 336));
        expect(got.length, 5);
        pad.release(PadButton.down);
        async.elapse(const Duration(seconds: 1));
        expect(got.length, 5);
        // Cross does not repeat.
        pad.press(PadButton.cross);
        async.elapse(const Duration(seconds: 1));
        expect(got.length, 6);
        pad.releaseAll();
      });
    });

    test('ignored while the window is in the background', () {
      final focused = ValueNotifier<bool>(false);
      pad.acceptInput = focused;
      var n = 0;
      pad.register((_) => ++n > 0);
      pad.press(PadButton.cross);
      expect(n, 0);
      focused.value = true;
      pad.press(PadButton.cross);
      expect(n, 1);
    });

    test('hot-plug notices; unplugging ends controller mode', () {
      pad.setControllers(['DualSense Wireless Controller']);
      expect(pad.present, isTrue);
      expect(pad.notice.value?.connected, isTrue);
      pad.press(PadButton.cross);
      expect(pad.active.value, isTrue);
      pad.setControllers(const []);
      expect(pad.notice.value?.connected, isFalse);
      expect(pad.active.value, isFalse);
    });

    test('Android keys: game buttons always, arrows only with a pad', () {
      final src = AndroidPadSource(pad);
      final got = <PadButton>[];
      pad.register((e) {
        got.add(e.button);
        return true;
      });
      KeyEvent down(LogicalKeyboardKey k) => KeyDownEvent(
          physicalKey: PhysicalKeyboardKey.gameButtonA,
          logicalKey: k,
          timeStamp: Duration.zero);
      expect(src.handleKey(down(LogicalKeyboardKey.arrowDown)), isFalse);
      expect(src.handleKey(down(LogicalKeyboardKey.gameButtonB)), isTrue);
      pad.setControllers(['Wireless Controller']);
      expect(src.handleKey(down(LogicalKeyboardKey.arrowDown)), isTrue);
      expect(
          src.handleKey(down(LogicalKeyboardKey.gameButtonThumbRight)), isTrue);
      expect(got, [PadButton.circle, PadButton.down, PadButton.r3]);
      pad.releaseAll();
    });
  });

  group('navigation', () {
    testWidgets('D-pad moves focus, Cross activates', (tester) async {
      final taps = <String>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Column(children: [
            for (final n in ['a', 'b', 'c'])
              TextButton(onPressed: () => taps.add(n), child: Text(n)),
          ]),
        ),
      ));
      pad.setControllers(['DualSense']);
      pad.press(PadButton.down); // nothing focused: the first item
      await tester.pump();
      pad.press(PadButton.down);
      await tester.pump();
      pad.press(PadButton.cross);
      await tester.pump();
      pad.releaseAll();
      expect(taps, ['b']);
    });

    testWidgets('Circle closes a dialog', (tester) async {
      final nav = GlobalKey<NavigatorState>();
      pad.defaults = PadDefaults(navigator: nav);
      await tester.pumpWidget(MaterialApp(
        navigatorKey: nav,
        home: Builder(
          builder: (c) => TextButton(
            onPressed: () => showDialog<void>(
                context: c,
                builder: (_) => const AlertDialog(title: Text('D'))),
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('D'), findsOneWidget);
      pad.press(PadButton.circle);
      await tester.pumpAndSettle();
      expect(find.text('D'), findsNothing);
    });

    testWidgets('R1 switches the page tabs', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: DefaultTabController(
          length: 3,
          child: Scaffold(
            appBar: AppBar(
                bottom: const TabBar(
                    tabs: [Tab(text: '1'), Tab(text: '2'), Tab(text: '3')])),
            body: const TabBarView(
                children: [Text('one'), Text('two'), Text('three')]),
          ),
        ),
      ));
      pad.press(PadButton.down);
      await tester.pump();
      pad.releaseAll();
      pad.press(PadButton.r1);
      await tester.pumpAndSettle();
      expect(find.text('two'), findsOneWidget);
    });

    testWidgets('tappables become focusable with a controller', (tester) async {
      var taps = 0;
      pad.setControllers(['DualSense']);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: PadGestureDetector(
              onTap: () => taps++,
              child: const SizedBox(width: 80, height: 40)),
        ),
      ));
      pad.press(PadButton.down);
      await tester.pump();
      pad.press(PadButton.cross);
      await tester.pump();
      pad.releaseAll();
      expect(taps, 1);
    });

    testWidgets('a screen handler gets presses first', (tester) async {
      final got = <PadButton>[];
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (c) {
          pad.register((e) {
            got.add(e.button);
            return e.button == PadButton.r3;
          }, context: c);
          return const SizedBox();
        }),
      ));
      pad.press(PadButton.r3);
      expect(got, [PadButton.r3]);
    });
  });

  group('on-screen keyboard', () {
    test('edits: insert, backspace, caret', () {
      var v = const TextEditingValue(
          text: 'ab', selection: TextSelection.collapsed(offset: 2));
      v = PadKeyboardModel.insert(v, 'c');
      expect(v.text, 'abc');
      v = PadKeyboardModel.caret(v, -1);
      v = PadKeyboardModel.backspace(v);
      expect(v.text, 'ac');
      expect(v.selection.baseOffset, 1);
      v = PadKeyboardModel.caret(v, 9);
      expect(v.selection.baseOffset, 2);
    });

    test('German layout has umlauts; cursor wraps', () {
      final m = PadKeyboardModel(PadKeyboardLayout.forLanguage('de'));
      expect(m.layout.rows.join(), contains('ü'));
      expect(m.current, 'q');
      m.move(TraversalDirection.left);
      expect(m.current, 'ü');
      m.move(TraversalDirection.down);
      m.move(TraversalDirection.down);
      m.move(TraversalDirection.down);
      expect(m.current, isA<PadKey>());
      m.move(TraversalDirection.up);
      expect(m.current, '-');
      m.move(TraversalDirection.up);
      m.toggleShift();
      expect(m.current, isA<String>());
      expect(m.current, (m.current as String).toUpperCase());
    });

    testWidgets('Cross on a field opens it; typing reaches the field',
        (tester) async {
      final ctl = TextEditingController();
      pad.defaults = PadDefaults(onTextField: PadKeyboard.open);
      pad.setControllers(['DualSense']);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: TextField(controller: ctl)),
      ));
      pad.press(PadButton.down);
      await tester.pump();
      pad.press(PadButton.cross);
      await tester.pump();
      expect(find.byKey(const ValueKey('pad-keyboard')), findsOneWidget);
      expect(pad.keyboardOpen, isTrue);
      pad.press(PadButton.cross); // q
      pad.press(PadButton.right);
      pad.press(PadButton.cross); // w
      pad.press(PadButton.triangle); // space
      pad.press(PadButton.square); // delete
      pad.releaseAll();
      await tester.pump();
      expect(ctl.text, 'qw');
      pad.press(PadButton.circle);
      await tester.pump();
      expect(find.byKey(const ValueKey('pad-keyboard')), findsNothing);
      expect(pad.keyboardOpen, isFalse);
    });
  });

  group('overlay', () {
    testWidgets('ring follows focus; hides on touch', (tester) async {
      pad.setControllers(['DualSense']);
      await tester.pumpWidget(MaterialApp(
        home: GamepadOverlay(
          child: Scaffold(
            body: Center(
              child: TextButton(onPressed: () {}, child: const Text('x')),
            ),
          ),
        ),
      ));
      expect(find.byKey(const ValueKey('pad-ring')), findsNothing);
      pad.press(PadButton.down);
      pad.release(PadButton.down);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pad-ring')), findsOneWidget);
      // The legend shows what the buttons do.
      expect(find.text('Select'), findsOneWidget);
      expect(find.text('Back'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('pad-ring')), findsNothing);
      // The legend fades after 5 s idle.
      await tester.pump(const Duration(seconds: 6));
      pad.releaseAll();
    });

    testWidgets('connect toast', (tester) async {
      await tester.pumpWidget(const MaterialApp(
        home: GamepadOverlay(child: Scaffold()),
      ));
      pad.setControllers(['DualSense Wireless Controller']);
      await tester.pump();
      expect(
          find.text('DualSense Wireless Controller connected'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(find.textContaining('connected'), findsNothing);
    });
  });
}
