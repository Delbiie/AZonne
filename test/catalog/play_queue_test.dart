import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/catalog/play_queue.dart';
import 'package:flutter_test/flutter_test.dart';

MediaItem _m(int id, [MediaKind kind = MediaKind.movie]) =>
    MediaItem(
    kind: kind,
    id: id,
    title: 'T$id',
    overview: '',
    posterPath: null,
    backdropPath: null,
    rating: null,
    releaseDate: null);

void main() {
  test('start, advance, end', () {
    final q = PlayQueue()..start('L', [_m(1), _m(2), _m(3)]);
    expect(q.current!.title, 'T1');
    expect(q.upNext.map((e) => e.title), ['T2', 'T3']);
    expect(q.advance()!.title, 'T2');
    expect(q.advance()!.title, 'T3');
    expect(q.hasNext, isFalse);
    expect(q.advance(), isNull);
    expect(q.isActive, isFalse);
  });

  test('start at a card plays from it', () {
    final q = PlayQueue()..start('L', [_m(1), _m(2), _m(3)], startAt: 1);
    expect(q.current!.title, 'T2');
    expect(q.upNext.map((e) => e.title), ['T3']);
  });

  test('reorder, remove and play-next-first', () {
    final q = PlayQueue()..start('L', [_m(1), _m(2), _m(3), _m(4)]);
    q.move(0, 3); // T2 to the end (ReorderableListView index)
    expect(q.upNext.map((e) => e.title), ['T3', 'T4', 'T2']);
    q.remove(1);
    expect(q.upNext.map((e) => e.title), ['T3', 'T2']);
    q.playNextFirst(1);
    expect(q.next!.title, 'T2');
  });

  test('claim matches the resolved TMDB id, or a fresh add-on launch', () {
    final q = PlayQueue()..start('L', [_m(5), _m(6)]);
    q.current!.native = _m(5);
    expect(q.claim(tmdbId: 5), same(q.current));
    expect(q.claim(tmdbId: 7), isNull);
    q.advance();
    expect(q.claim(), isNull); // not launched
    q.markLaunched();
    expect(q.claim(), same(q.current));
    expect(q.claim(now: DateTime.now().add(const Duration(minutes: 5))),
        isNull);
  });
}
