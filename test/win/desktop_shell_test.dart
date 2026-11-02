import 'package:flixquest/desktop/desktop_app.dart';
import 'package:flixquest/desktop/desktop_settings.dart';
import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/desktop/update_check.dart';
import 'package:flixquest/services/app_navigator.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    debugIsDesktopOverride = true;
    DesktopSettings.instance.showTrayIcon = false;
  });
  tearDown(() => debugIsDesktopOverride = null);

  Future<void> pumpShell(WidgetTester tester) async {
    await tester.pumpWidget(DesktopAppShell(
      child: MaterialApp(
        navigatorKey: AppNavigator.navigatorKey,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                autofocus: true,
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<
                        void>(
                    builder: (_) => const Scaffold(
                        body: Focus(autofocus: true, child: Text('second'))))),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('second'), findsOneWidget);
  }

  testWidgets('Alt+Left goes back a page', (tester) async {
    await pumpShell(tester);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();
    expect(find.text('second'), findsNothing);
  });

  testWidgets('Esc goes back a page (4.6.0 D3e)', (tester) async {
    await pumpShell(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('second'), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('the mouse back button goes back a page', (tester) async {
    await pumpShell(tester);
    final g = await tester.createGesture(
        kind: PointerDeviceKind.mouse, buttons: kBackMouseButton);
    await g.down(const Offset(200, 200));
    await g.up();
    await tester.pumpAndSettle();
    expect(find.text('second'), findsNothing);
  });

  testWidgets('F1 lists the shortcuts', (tester) async {
    await pumpShell(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.f1);
    await tester.pumpAndSettle();
    expect(find.text('Keyboard shortcuts'), findsNWidgets(2)); // title + F1 row
    expect(find.text('F11'), findsOneWidget);
  });

  test('version compare for the update check', () {
    expect(compareVersions('4.5.2', '4.5.1-pro'), 1);
    expect(compareVersions('4.5.1', '4.5.1-pro'), 0);
    expect(compareVersions('4.10.0', '4.9.9'), 1);
    expect(compareVersions('4.5', '4.5.1'), -1);
  });
}
