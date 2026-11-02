// 4.7.0 A4: borderless PC window. Windowed: a slim title bar drawn by the
// app with the content below it (nothing hidden under it). Full screen and
// compact mini player: no bar. "Start the app in full screen" is on by
// default and remembered.
import 'package:flixquest/desktop/desktop_frame.dart';
import 'package:flixquest/desktop/desktop_settings.dart';
import 'package:flixquest/desktop/native_window.dart';
import 'package:flixquest/desktop/desktop_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final w = DesktopWindow.instance;

  setUp(() {
    w.debugReady = true;
    w.fullScreen.value = false;
    w.compact.value = false;
  });
  tearDown(() => w.debugReady = false);

  Widget host() => MaterialApp(
        builder: (context, child) => DesktopFrame(window: w, child: child!),
        home: Builder(
          builder: (context) => Scaffold(
            body: SizedBox.expand(
              key: const ValueKey<String>('content'),
              child: Text('h=${MediaQuery.sizeOf(context).height} '
                  'top=${MediaQuery.paddingOf(context).top}'),
            ),
          ),
        ),
      );

  testWidgets('windowed: bar on top, content below it', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host());
    final bar = find.byKey(const ValueKey<String>('desktop-title-bar'));
    expect(bar, findsOneWidget);
    expect(tester.getRect(bar), const Rect.fromLTWH(0, 0, 1920, 34));
    final content = tester.getRect(find.byKey(const ValueKey('content')));
    expect(content.top, 34);
    expect(content.bottom, 1080);
    expect(find.text('h=1046.0 top=0.0'), findsOneWidget);
    for (final k in <String>['fullscreen', 'minimize', 'maximize', 'close']) {
      final b =
          tester.getRect(find.byKey(ValueKey<String>('desktop-title-$k')));
      expect(b.height, 34);
      expect(b.right, lessThanOrEqualTo(1920));
    }
    expect(
        tester.getRect(find.byKey(const ValueKey('desktop-title-close'))).right,
        1920);
  });

  testWidgets('full screen and compact: no bar, content fills', (tester) async {
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(host());
    w.fullScreen.value = true;
    await tester.pump();
    expect(find.byKey(const ValueKey('desktop-title-bar')), findsNothing);
    expect(tester.getRect(find.byKey(const ValueKey('content'))).top, 0);
    w.fullScreen.value = false;
    w.compact.value = true;
    await tester.pump();
    expect(find.byKey(const ValueKey('desktop-title-bar')), findsNothing);
    w.compact.value = false;
    await tester.pump();
    expect(find.byKey(const ValueKey('desktop-title-bar')), findsOneWidget);
  });

  testWidgets('4.7.7: F11 / mini player keep the page state', (tester) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey<_KeepState>();
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => DesktopFrame(window: w, child: child!),
      home: _Keep(key: key),
    ));
    final state = key.currentState;
    for (final step in <void Function()>[
      () => w.fullScreen.value = true,
      () => w.fullScreen.value = false,
      () => w.compact.value = true,
      () => w.compact.value = false,
      () => w.maximized.value = true,
      () => w.maximized.value = false,
    ]) {
      step();
      await tester.pump();
      expect(key.currentState, same(state));
    }
  });

  testWidgets('title follows setTitle', (tester) async {
    await tester.pumpWidget(host());
    w.debugReady = false; // no platform channel in tests
    await w.setTitle('Dune');
    w.debugReady = true;
    await tester.pump();
    expect(find.text('Dune · AZonne'), findsOneWidget);
    w.debugReady = false;
    await w.setTitle(null);
  });

  test('start in full screen: 4.8.1 default off (new key), remembered',
      () async {
    // The old key defaulted to on; it no longer counts.
    SharedPreferences.setMockInitialValues(
        <String, Object>{'flutter.desktop_app_start_fullscreen': true});
    final s = DesktopSettings.instance..resetForTest();
    await s.load();
    expect(s.appStartFullscreen, isFalse);
    await s.update((s) => s.appStartFullscreen = true);
    final p = await SharedPreferences.getInstance();
    expect(p.getBool(DesktopSettings.appStartFullscreenKey), isTrue);
    s.resetForTest();
    await s.load();
    expect(s.appStartFullscreen, isTrue);
    // The window reads the same key before the settings load.
    expect(DesktopSettings.appStartFullscreenKey,
        WindowStartup.startFullScreenKey);
    s.resetForTest();
  });
}

class _Keep extends StatefulWidget {
  const _Keep({super.key});
  @override
  State<_Keep> createState() => _KeepState();
}

class _KeepState extends State<_Keep> {
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}
