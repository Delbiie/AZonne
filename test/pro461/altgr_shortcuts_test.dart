// 4.6.1: '@' on a German keyboard (AltGr+Q = Ctrl+Alt+Q on Windows) used to
// quit the PC app while typing the login e-mail.
import 'package:flixquest/desktop/key_mods.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const altGr = KeyMods(control: true, alt: true);
  const ctrl = KeyMods(control: true);

  group('resolveDesktopShortcut', () {
    test('AltGr+Q (@) never quits, in or outside a text field', () {
      expect(resolveDesktopShortcut(LogicalKeyboardKey.keyQ, altGr, typing: true),
          isNull);
      expect(
          resolveDesktopShortcut(LogicalKeyboardKey.keyQ, altGr, typing: false),
          isNull);
      expect(
          resolveDesktopShortcut(LogicalKeyboardKey.keyQ,
              const KeyMods(altGraph: true),
              typing: false),
          isNull);
    });
    test('every German AltGr character is ignored', () {
      // { [ ] } \ ~ | € @  -> 7 8 9 0 ß + < E Q
      for (final k in [
        LogicalKeyboardKey.digit7,
        LogicalKeyboardKey.digit8,
        LogicalKeyboardKey.digit9,
        LogicalKeyboardKey.digit0,
        LogicalKeyboardKey.minus,
        LogicalKeyboardKey.equal,
        LogicalKeyboardKey.add,
        LogicalKeyboardKey.slash,
        LogicalKeyboardKey.keyE,
        LogicalKeyboardKey.keyQ,
        LogicalKeyboardKey.keyV,
        LogicalKeyboardKey.keyF,
        LogicalKeyboardKey.braceLeft,
        LogicalKeyboardKey.at,
      ]) {
        for (final typing in [true, false]) {
          expect(resolveDesktopShortcut(k, altGr, typing: typing), isNull,
              reason: '$k typing=$typing');
        }
      }
    });
    test('real Ctrl+Q quits outside a text field only', () {
      expect(resolveDesktopShortcut(LogicalKeyboardKey.keyQ, ctrl, typing: false),
          DesktopShortcut.quit);
      expect(resolveDesktopShortcut(LogicalKeyboardKey.keyQ, ctrl, typing: true),
          isNull);
    });
    test('Ctrl+V pastes a link only outside a field', () {
      expect(resolveDesktopShortcut(LogicalKeyboardKey.keyV, ctrl, typing: false),
          DesktopShortcut.paste);
      expect(resolveDesktopShortcut(LogicalKeyboardKey.keyV, ctrl, typing: true),
          isNull);
    });
    test('zoom, search and help still work with real Ctrl', () {
      expect(
          resolveDesktopShortcut(LogicalKeyboardKey.digit0, ctrl, typing: false),
          DesktopShortcut.zoom);
      expect(resolveDesktopShortcut(LogicalKeyboardKey.keyF, ctrl, typing: true),
          DesktopShortcut.search);
      expect(resolveDesktopShortcut(LogicalKeyboardKey.slash, ctrl, typing: false),
          DesktopShortcut.help);
      expect(
          resolveDesktopShortcut(LogicalKeyboardKey.slash, const KeyMods(),
              typing: true),
          isNull);
      expect(
          resolveDesktopShortcut(LogicalKeyboardKey.slash, const KeyMods(),
              typing: false),
          DesktopShortcut.search);
      expect(resolveDesktopShortcut(LogicalKeyboardKey.f1, const KeyMods(),
          typing: true), DesktopShortcut.help);
    });
  });

  group('in a real widget tree', () {
    Future<List<DesktopShortcut>> pump(WidgetTester tester,
        TextEditingController controller, FocusNode field) async {
      final fired = <DesktopShortcut>[];
      await tester.pumpWidget(MaterialApp(
        home: Focus(
          autofocus: true,
          onKeyEvent: (_, e) {
            if (e is! KeyDownEvent) return KeyEventResult.ignored;
            final s = resolveDesktopShortcut(e.logicalKey, KeyMods.current(),
                typing: isTypingInTextField());
            if (s == null) return KeyEventResult.ignored;
            fired.add(s);
            return KeyEventResult.handled;
          },
          child: Scaffold(
            body: Column(children: [
              TextField(controller: controller, focusNode: field),
              const Focus(child: Text('elsewhere')),
            ]),
          ),
        ),
      ));
      return fired;
    }

    testWidgets('AltGr+Q in the e-mail field types @ and does not quit',
        (tester) async {
      final controller = TextEditingController();
      final field = FocusNode();
      final fired = await pump(tester, controller, field);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(isTypingInTextField(), isTrue);
      tester.testTextInput.enterText('winston');
      // Windows reports AltGr as Left Ctrl + Right Alt.
      await simulateKeyDownEvent(LogicalKeyboardKey.controlLeft,
          platform: 'windows');
      await simulateKeyDownEvent(LogicalKeyboardKey.altRight,
          platform: 'windows');
      await simulateKeyDownEvent(LogicalKeyboardKey.keyQ,
          platform: 'windows', character: '@');
      // The platform text input then inserts the character.
      tester.testTextInput.enterText('winston@');
      await simulateKeyUpEvent(LogicalKeyboardKey.keyQ, platform: 'windows');
      await simulateKeyUpEvent(LogicalKeyboardKey.altRight,
          platform: 'windows');
      await simulateKeyUpEvent(LogicalKeyboardKey.controlLeft,
          platform: 'windows');
      await tester.pump();
      expect(fired, isEmpty);
      expect(controller.text, 'winston@');
      expect(field.hasFocus, isTrue);
    });

    testWidgets('real Ctrl+Q outside a text field still quits',
        (tester) async {
      final fired =
          await pump(tester, TextEditingController(), FocusNode());
      await simulateKeyDownEvent(LogicalKeyboardKey.controlLeft,
          platform: 'windows');
      await simulateKeyDownEvent(LogicalKeyboardKey.keyQ, platform: 'windows');
      await simulateKeyUpEvent(LogicalKeyboardKey.keyQ, platform: 'windows');
      await simulateKeyUpEvent(LogicalKeyboardKey.controlLeft,
          platform: 'windows');
      await tester.pump();
      expect(fired, [DesktopShortcut.quit]);
    });
  });

  test('4.7.7: German "/" (Shift+7) and numpad / open the search', () {
    expect(
        resolveDesktopShortcut(
            LogicalKeyboardKey.digit7, const KeyMods(shift: true),
            typing: false, character: '/'),
        DesktopShortcut.search);
    expect(
        resolveDesktopShortcut(LogicalKeyboardKey.numpadDivide, const KeyMods(),
            typing: false),
        DesktopShortcut.search);
    // Typing "/" in a field types it.
    expect(
        resolveDesktopShortcut(
            LogicalKeyboardKey.digit7, const KeyMods(shift: true),
            typing: true, character: '/'),
        isNull);
    // AltGr+7 is "{" on German keyboards: nothing.
    expect(
        resolveDesktopShortcut(LogicalKeyboardKey.digit7,
            const KeyMods(control: true, alt: true),
            typing: false, character: '{'),
        isNull);
  });
}
