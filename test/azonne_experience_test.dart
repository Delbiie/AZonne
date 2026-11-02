import 'package:flixquest/desktop/desktop_window.dart';
import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/desktop/experience/desktop_experience.dart';
import 'package:flixquest/gamepad/pad_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'pro481/window_state_test.dart' show FakeNative;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeNative native;
  final experience = DesktopExperience.instance;
  setUp(() async {
    debugIsDesktopOverride = true;
    SharedPreferences.setMockInitialValues({});
    native = FakeNative();
    DesktopWindow.instance.native = native;
    DesktopWindow.instance.debugReady = true;
    DesktopWindow.instance.fullScreen.value = false;
    await experience.load();
  });
  tearDown(() {
    DesktopWindow.instance.debugReady = false;
    debugIsDesktopOverride = null;
  });
  test('portrait density and readable landscape density adapt to PC and TV',
      () async {
    await experience.select(DesktopMode.pc, finishSetup: true);
    expect(experience.columns(1700), 12);
    expect(experience.columns(1160, landscape: true), 5);
    expect(experience.columns(1700, landscape: true), 8);
    await experience.select(DesktopMode.television);
    expect(experience.columns(1700), 8);
    expect(experience.columns(1700, landscape: true), 6);
  });
  testWidgets(
      'first launch uses TV, equal choices, and excludes hidden content from focus',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final hiddenFocus = FocusNode();
    addTearDown(hiddenFocus.dispose);
    await tester.pumpWidget(MaterialApp(
        home: DesktopExperienceHost(
      child: Scaffold(body: TextField(focusNode: hiddenFocus)),
    )));
    await tester.pumpAndSettle();
    expect(experience.isTv, isTrue);
    expect(native.full, isTrue);
    expect(hiddenFocus.canRequestFocus, isFalse);
    final pc = find.widgetWithText(OutlinedButton, 'PC');
    final tv = find.widgetWithText(OutlinedButton, 'TV');
    expect(tester.getSize(pc), tester.getSize(tv));
    expect(tester.getTopLeft(pc).dy, tester.getTopLeft(tv).dy);
    await tester.tap(pc);
    await tester.pumpAndSettle();
    expect(experience.mode, DesktopMode.pc);
    expect(native.full, isFalse);
    expect(hiddenFocus.canRequestFocus, isTrue);
    expect(
        (await SharedPreferences.getInstance())
            .getString(DesktopExperience.modeKey),
        'pc');
    expect(tester.takeException(), isNull);
  });
  test('startup controller inventory preserves saved mode; hot-plug changes it',
      () async {
    await experience.select(DesktopMode.pc, finishSetup: true);
    GamepadInput.instance.setControllers(['DualSense']);
    await Future<void>.delayed(Duration.zero);
    expect(experience.mode, DesktopMode.pc);
    GamepadInput.instance.connectedAfterStartup();
    await Future<void>.delayed(Duration.zero);
    expect(experience.mode, DesktopMode.television);
    expect(native.full, isTrue);
  });
  testWidgets('mode changes keep the current route and entered text mounted',
      (tester) async {
    await experience.select(DesktopMode.pc, finishSetup: true);
    final controller = TextEditingController(text: 'Unfinished search');
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
        home: DesktopExperienceHost(
      child: Scaffold(body: TextField(controller: controller)),
    )));
    await tester.pumpAndSettle();
    final before = tester.state(find.byType(EditableText));
    await experience.select(DesktopMode.television);
    await tester.pumpAndSettle();
    await experience.select(DesktopMode.pc);
    await tester.pumpAndSettle();
    expect(identical(before, tester.state(find.byType(EditableText))), isTrue);
    expect(controller.text, 'Unfinished search');
  });
  testWidgets('TV overrides design text size while preserving its font',
      (tester) async {
    await experience.select(DesktopMode.television, finishSetup: true);
    const inherited = ButtonStyle(
        textStyle: WidgetStatePropertyAll(
            TextStyle(fontFamily: 'DesignFont', fontSize: 14)));
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(
        elevatedButtonTheme: const ElevatedButtonThemeData(style: inherited),
        chipTheme: const ChipThemeData(
            labelStyle: TextStyle(fontFamily: 'DesignFont', fontSize: 14)),
        iconButtonTheme: const IconButtonThemeData(
            style: ButtonStyle(
                minimumSize: WidgetStatePropertyAll(Size.square(40)))),
        filledButtonTheme: const FilledButtonThemeData(style: inherited),
        textButtonTheme: const TextButtonThemeData(style: inherited),
        outlinedButtonTheme: const OutlinedButtonThemeData(style: inherited),
      ),
      builder: (_, child) => DesktopExperienceHost(child: child!),
      home: Scaffold(
          body: Column(children: [
        FilledButton(onPressed: () {}, child: const Text('Filled')),
        TextButton(onPressed: () {}, child: const Text('Text')),
        OutlinedButton(onPressed: () {}, child: const Text('Outlined')),
        ElevatedButton(onPressed: () {}, child: const Text('Elevated')),
        ChoiceChip(
            label: const Text('Filter'), selected: true, onSelected: (_) {}),
        IconButton(onPressed: () {}, icon: const Icon(Icons.settings)),
      ])),
    ));
    await tester.pumpAndSettle();
    TextStyle rendered(String value) => tester
        .widget<RichText>(find.byWidgetPredicate(
            (w) => w is RichText && w.text.toPlainText() == value))
        .text
        .style!;
    for (final value in ['Filled', 'Text', 'Outlined', 'Elevated']) {
      expect(rendered(value).fontSize, 22);
      expect(rendered(value).fontFamily, 'DesignFont');
    }
    expect(rendered('Filter').fontSize, 20);
    expect(rendered('Filter').fontFamily, 'DesignFont');
    expect(tester.getSize(find.byType(IconButton)).shortestSide,
        greaterThanOrEqualTo(64));
    await experience.select(DesktopMode.pc);
    await tester.pumpAndSettle();
    expect(rendered('Filled').fontSize, 14);
    expect(rendered('Filter').fontSize, 14);
    expect(tester.takeException(), isNull);
  });
}
