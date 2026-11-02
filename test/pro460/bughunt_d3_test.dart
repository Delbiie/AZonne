import 'package:flixquest/design/toast.dart';
import 'package:flixquest/desktop/player/desktop_player.dart';
import 'package:flixquest/sources/ui/player_toast.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('player toasts replace each other instead of stacking',
      (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
      ctx = c;
      return const SizedBox();
    })));
    showPlayerToast(ctx, 'Upgraded to 4K');
    showPlayerToast(ctx, 'Torrent too slow');
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('player-toast')), findsOneWidget);
    expect(find.text('Torrent too slow'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(const ValueKey<String>('player-toast')), findsNothing);
  });

  testWidgets('toastVia replaces the toast showing, never queues',
      (tester) async {
    late BuildContext ctx;
    await tester
        .pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) {
      ctx = c;
      return const SizedBox();
    }))));
    final m = ScaffoldMessenger.of(ctx);
    toastVia(m, 'Skipped A');
    await tester.pumpAndSettle();
    toastVia(m, 'Skipped B');
    await tester.pumpAndSettle();
    expect(find.text('Skipped A'), findsNothing);
    expect(find.text('Skipped B'), findsOneWidget);
  });

  test('PC wheel: volume steps, but not while a panel is open', () {
    PointerScrollEvent scroll(double dx, double dy) =>
        PointerScrollEvent(scrollDelta: Offset(dx, dy));
    expect(wheelVolumeStep(scroll(0, -120), menuOpen: false), 5);
    expect(wheelVolumeStep(scroll(0, 120), menuOpen: false), -5);
    expect(wheelVolumeStep(scroll(0, 120), menuOpen: true), 0);
    expect(wheelVolumeStep(scroll(120, 10), menuOpen: false), 0);
  });
}
