// 4.5.1 final bug pass: regressions for what the pass found.
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/catalog/play_queue.dart';
import 'package:flixquest/screens/common/player/player_watch_page.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('a short cancelled drag on the portrait video springs back, a long release collapses',
      (tester) async {
    var fired = 0;
    await tester.pumpWidget(MaterialApp(
      home: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: 400,
          height: 225,
          child: WatchVideoSwipeDown(
            onSwipeDown: () => fired++,
            child: const ColoredBox(color: Colors.black),
          ),
        ),
      ),
    ));
    final g = await tester.startGesture(const Offset(200, 100));
    for (var i = 0; i < 4; i++) {
      await g.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 100));
    }
    // 40 px down, short of the 72 px threshold; then the system cancels.
    await g.cancel();
    await tester.pumpAndSettle();
    expect(fired, 0);
    final t = tester.widget<Transform>(find
        .descendant(
            of: find.byType(WatchVideoSwipeDown),
            matching: find.byType(Transform))
        .first);
    expect(t.transform.getTranslation().y, 0);

    // A real release past the threshold still collapses.
    final g2 = await tester.startGesture(const Offset(200, 100),
        kind: PointerDeviceKind.touch);
    for (var i = 0; i < 10; i++) {
      await g2.moveBy(const Offset(0, 15));
      await tester.pump(const Duration(milliseconds: 100));
    }
    await g2.up();
    await tester.pumpAndSettle();
    expect(fired, 1);
  });

  test('queue: remove / move out of range never throw, clear ends it', () {
    final q = PlayQueue();
    MediaItem item(int id) => MediaItem(
        kind: MediaKind.movie,
        id: id,
        title: 'T$id',
        overview: '',
        posterPath: null,
        backdropPath: null,
        rating: null,
        releaseDate: null);
    q.start('L', <MediaItem>[item(1), item(2), item(3)]);
    q.remove(5);
    q.move(7, 0);
    q.move(0, 99);
    expect(q.upNext.map((e) => e.title), <String>['T3', 'T2']);
    expect(q.advance()?.title, 'T3');
    expect(q.advance()?.title, 'T2');
    expect(q.advance(), isNull);
    expect(q.isActive, isFalse);
    q.start('Empty', const <MediaItem>[]);
    expect(q.isActive, isFalse);
  });
}
