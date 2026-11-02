import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flixquest/sources/ui/mini_player.dart';

void main() {
  testWidgets('4.7.7: the mini player stays in its corner while resizing',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1600, 900);
    addTearDown(tester.view.reset);
    final session = MiniPlayerSession(const ColoredBox(color: Colors.red));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: MiniPlayerWindow(session: session))));
    await tester.pumpAndSettle();
    Rect r() => tester.getRect(find.byKey(const ValueKey('mini-player')));
    expect(r().right, closeTo(1600 - 12, .5));
    expect(r().bottom, closeTo(900 - 12, .5));
    for (final s in const [Size(1000, 600), Size(800, 500), Size(1920, 1080)]) {
      tester.view.physicalSize = s;
      await tester.pump();
      // Right after the resize, not 220 ms later.
      expect(r().right, closeTo(s.width - 12, .5), reason: '$s');
      expect(r().bottom, closeTo(s.height - 12, .5), reason: '$s');
    }
  });
}
