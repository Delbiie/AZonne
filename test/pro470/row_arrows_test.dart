import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/desktop/row_scroll.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => debugIsDesktopOverride = null);

  Widget app() => MaterialApp(
        scrollBehavior: const DesktopScrollBehavior(),
        home: Scaffold(
          body: SizedBox(
            height: 200,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: 30,
              itemBuilder: (_, i) => SizedBox(width: 150, child: Text('$i')),
            ),
          ),
        ),
      );

  testWidgets('PC: hovering a row shows arrows that page it', (tester) async {
    debugIsDesktopOverride = true;
    await tester.pumpWidget(app());
    expect(find.byKey(const ValueKey('row_forward')), findsNothing);
    final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await g.addPointer(location: const Offset(400, 100));
    await tester.pump();
    expect(find.byKey(const ValueKey('row_forward')), findsOneWidget);
    expect(find.byKey(const ValueKey('row_back')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('row_forward')));
    await tester.pumpAndSettle();
    final pos = tester.state<ScrollableState>(find.byType(Scrollable)).position;
    expect(pos.pixels, greaterThan(500));
    expect(find.byKey(const ValueKey('row_back')), findsOneWidget);
    await g.removePointer();
  });

  testWidgets('phones/TV: no arrows', (tester) async {
    debugIsDesktopOverride = false;
    await tester.pumpWidget(app());
    final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await g.addPointer(location: const Offset(400, 100));
    await tester.pump();
    expect(find.byType(RowArrows), findsNothing);
    await g.removePointer();
  });
}
