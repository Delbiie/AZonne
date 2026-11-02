import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/toast.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app(Size size) => MediaQuery(
      data: MediaQueryData(size: size),
      child: MaterialApp(
        theme: ThemeData(
            snackBarTheme:
                const SnackBarThemeData(behavior: SnackBarBehavior.floating)),
        builder: (context, child) => DesignHost(
            design: AppDesign.current, playIntro: false, child: child!),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showToast(context, 'Hello'),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );

void main() {
  testWidgets('a new toast replaces the one showing instead of queueing',
      (tester) async {
    await tester.pumpWidget(_app(const Size(400, 800)));
    final ctx = tester.element(find.text('go'));
    showToast(ctx, 'First');
    await tester.pumpAndSettle();
    showToast(ctx, 'Second');
    await tester.pumpAndSettle();
    expect(find.text('First'), findsNothing);
    expect(find.text('Second'), findsOneWidget);
  });

  testWidgets('toasts stay narrow on wide windows', (tester) async {
    tester.view.physicalSize = const Size(1600, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(const Size(1600, 900)));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    final card = find
        .descendant(of: find.byType(SnackBar), matching: find.byType(Material))
        .first;
    expect(tester.getSize(card).width, lessThanOrEqualTo(480));
  });
}
