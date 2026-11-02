// 4.8.0 B1: the catalogue: scan (new, skipped, changed, moved, missing),
// persistence, manual assignments surviving recognition, removal.
import 'dart:io';
import 'package:path/path.dart' as p;

import 'package:flixquest/local/local_library.dart';
import 'package:flixquest/local/local_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory tmp;
  late String store;
  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('fq_lib');
    store = '${tmp.path}/store/lib.json';
  });
  tearDown(() => tmp.delete(recursive: true));

  Future<File> put(String rel, int bytes, [int fill = 7]) async {
    final f = File('${tmp.path}/media/$rel');
    await f.create(recursive: true);
    await f.writeAsBytes(List<int>.filled(bytes, fill));
    return f;
  }

  const m = LocalMatch(
      tmdbId: 1396,
      type: 'tv',
      season: 2,
      episode: 3,
      title: 'Breaking Bad',
      confidence: .5,
      method: MatchMethod.filename);

  test('skip rules', () {
    expect(skipLocalFile('a/Film.mkv', 200 << 20), isFalse);
    expect(skipLocalFile('a/Film.srt', 200 << 20), isTrue);
    expect(skipLocalFile('a/Film.mkv', 50 << 20), isTrue);
    expect(skipLocalFile('a/Film-sample.mkv', 200 << 20), isTrue);
    expect(skipLocalFile('a/Extras/Making of.mkv', 200 << 20), isTrue);
    for (final ext in localVideoExtensions) {
      expect(skipLocalFile('x.$ext', 200 << 20), isFalse, reason: ext);
    }
  });

  test('scan, persist, move, missing, manual wins', () async {
    final lib = LocalLibrary(storePath: store, minBytes: 1000);
    final queued = <String>[];
    lib.onNeedsRecognition = queued.addAll;
    await lib.addFolder('${tmp.path}/media');
    final a = await put('Show/Staffel 2/Show.S02E03.mkv', 5000, 1);
    final b = await put('Film (2001)/Film.2001.mp4', 6000, 2);
    await put('Film (2001)/Film.sample.mp4', 6000, 3);
    await put('tiny.mkv', 10);
    await put('notes.txt', 5000);
    var r = await lib.scan();
    expect(r.added, 2);
    expect(queued.map(p.normalize).toSet(), <String>{p.normalize(a.path), p.normalize(b.path)});
    expect(lib.file(a.path)!.fingerprint, isNotNull);

    // Recognition: auto at >= .9, review below; manual never overwritten.
    lib.applyRecognition(a.path, m.copyWith(confidence: .95),
        autoThreshold: .9);
    expect(lib.file(a.path)!.status, MatchStatus.auto);
    lib.applyRecognition(b.path, m.copyWith(confidence: .6),
        autoThreshold: .9);
    expect(lib.file(b.path)!.status, MatchStatus.needsReview);
    lib.assignManual(
        b.path,
        const LocalMatch(
            tmdbId: 11,
            type: 'movie',
            title: 'Film',
            confidence: .3,
            method: MatchMethod.filename));
    expect(
        lib.applyRecognition(b.path, m.copyWith(confidence: .99),
            autoThreshold: .9),
        isFalse);
    expect(lib.file(b.path)!.match!.tmdbId, 11);
    expect(lib.file(b.path)!.match!.confidence, 1);
    await lib.save();

    // Reload from disk.
    final again = LocalLibrary(storePath: store, minBytes: 1000);
    await again.ensureLoaded();
    expect(again.folders, <String>['${tmp.path}/media']);
    expect(again.file(b.path)!.status, MatchStatus.manual);
    expect(p.normalize(
        again
            .fileFor(tmdbId: 1396, type: 'tv', season: 2, episode: 3)!
            .path),
        p.normalize(a.path));

    // Moved: keeps its assignment by fingerprint.
    final moved = '${tmp.path}/media/Show/S2/Show.S02E03.mkv';
    await Directory('${tmp.path}/media/Show/S2').create();
    await a.rename(moved);
    r = await again.scan();
    expect(r.moved, 1);
    expect(again.file(moved)!.match!.tmdbId, 1396);
    expect(again.file(a.path), isNull);

    // Missing: kept, marked, not offered for playback.
    await File(b.path).delete();
    r = await again.scan();
    expect(r.missing, 1);
    expect(again.file(b.path)!.missing, isTrue);
    expect(again.fileFor(tmdbId: 11, type: 'movie'), isNull);

    // Remove from the catalogue only: the file stays.
    again.removeFromCatalogue(moved);
    expect(again.file(moved), isNull);
    expect(File(moved).existsSync(), isTrue);
    await again.addFiles(<String>[moved]);
    expect(again.file(moved)!.manualAdd, isTrue);
    await again.deleteFromDisk(moved);
    expect(File(moved).existsSync(), isFalse);
    await again.save();
    lib.dispose();
    again.dispose();
  });

  test('a changed file is recognised again unless manual', () async {
    final lib = LocalLibrary(storePath: store, minBytes: 10);
    await lib.addFolder('${tmp.path}/media');
    final a = await put('A.S01E01.mkv', 100);
    await lib.scan();
    lib.applyRecognition(a.path, m.copyWith(confidence: .95),
        autoThreshold: .9);
    final queued = <String>[];
    lib.onNeedsRecognition = queued.addAll;
    await a.writeAsBytes(List<int>.filled(200, 9));
    await lib.scan();
    expect(queued.map(p.normalize).toList(), <String>[p.normalize(a.path)]);
    expect(lib.file(a.path)!.status, MatchStatus.unmatched);
    await lib.save();
    lib.dispose();
  });

  test('json round trip keeps the IMDb id', () {
    final j = m.copyWith(imdbId: 'tt0903747').toJson();
    expect(LocalMatch.fromJson(j)!.imdbId, 'tt0903747');
  });
}
