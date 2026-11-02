// 4.8.0 B2/B6: aggregation, early stop, the recognizer's confidence rules,
// AI only when needed, manual assignments untouched, the queue (rate
// limit, cancel, fingerprint cache).
import 'dart:io';
import 'dart:typed_data';

import 'package:flixquest/local/ai/ai_provider.dart';
import 'package:flixquest/local/local_library.dart';
import 'package:flixquest/local/local_models.dart';
import 'package:flixquest/local/media_probe.dart';
import 'package:flixquest/local/recognition_queue.dart';
import 'package:flixquest/local/recognizer.dart';
import 'package:flixquest/local/tmdb_lookup.dart';
import 'package:flixquest/local/vote_aggregator.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeTmdb implements TmdbLookup {
  final searches = <String>[];
  @override
  Future<List<TmdbCandidate>> search(String type, String query,
      {int? year}) async {
    searches.add('$type:$query:$year');
    final q = normTitle(query);
    if (type == 'movie' && q.contains('harry potter')) {
      return const [
        TmdbCandidate(
            id: 672,
            type: 'movie',
            title: 'Harry Potter and the Chamber of Secrets',
            year: 2002,
            popularity: 80),
        TmdbCandidate(
            id: 671,
            type: 'movie',
            title: "Harry Potter and the Philosopher's Stone",
            year: 2001,
            popularity: 90),
      ];
    }
    if (type == 'movie' && q == 'inception') {
      return const [
        TmdbCandidate(
            id: 27205, type: 'movie', title: 'Inception', year: 2010)
      ];
    }
    if (type == 'tv' && q == 'breaking bad') {
      return const [
        TmdbCandidate(id: 1396, type: 'tv', title: 'Breaking Bad', year: 2008)
      ];
    }
    return const [];
  }

  @override
  Future<int?> movieRuntime(int id) async => id == 27205 ? 148 : 161;
  @override
  Future<List<TmdbEpisode>> season(int seriesId, int season) async => [
        for (var e = 1; e <= 13; e++)
          TmdbEpisode(season, e, 'Episode $e', runtimeMinutes: 47)
      ];
  @override
  Future<int?> seriesEpisodeRuntime(int seriesId) async => 47;
  @override
  Future<int?> seasonCount(int seriesId) async => 5;
  @override
  Future<String?> imdbId(String type, int id) async =>
      {672: 'tt0295297', 1396: 'tt0903747', 27205: 'tt1375666'}[id];
  @override
  Future<(String, int)?> findByImdb(String imdbId) async => null;
}

class FakeProbe implements MediaProbe {
  FakeProbe(this.d);
  final Duration? d;
  @override
  Future<ProbeInfo?> probe(String path) async =>
      ProbeInfo(duration: d, width: 1920, height: 1080, audioLanguages: ['ger']);
}

class FakeFrames implements FrameSource {
  final at = <Duration>[];
  @override
  Future<Uint8List?> frameAt(String path, Duration t, {int width = 768}) async {
    at.add(t);
    return Uint8List.fromList(List<int>.filled(2000, 1));
  }

  @override
  Future<void> close() async {}
}

class FakeAi implements AiClient {
  FakeAi(this.answers);
  final List<FrameVote> answers;
  int calls = 0;
  List<AiCandidate>? lastCands;
  @override
  String get name => 'fake';
  @override
  Future<FrameVote> identify(Uint8List jpeg, List<AiCandidate> candidates,
      {String? fileName}) async {
    lastCands = candidates;
    return answers[calls++ % answers.length];
  }

  @override
  Future<OpenGuess> identifyOpen(Uint8List jpeg,
          {String? fileName, String? hint}) async =>
      const OpenGuess();
  @override
  Future<List<AiModelInfo>> models() async => const <AiModelInfo>[];
  @override
  Future<AiTestResult> test() async => const AiTestResult(true, 'ok');
}

LocalFile lf(String path, {int? ms}) =>
    LocalFile(path: path, size: 1 << 30, mtimeMs: 1, durationMs: ms);

void main() {
  group('aggregation', () {
    const a = Target(672, 'movie'), b = Target(671, 'movie');
    test('agreeing frames settle; needs two', () {
      final g = VoteAggregator({a: .6, b: .4});
      g.add(const FrameVote(a, .9));
      expect(g.leader, a);
      expect(g.settled, isFalse, reason: 'one frame is not enough');
      g.add(const FrameVote(a, .9));
      expect(g.confidence, greaterThan(.9));
      expect(g.agreeing, 2);
      expect(g.settled, isTrue);
    });
    test('disagreement lowers confidence; unknown frames change nothing', () {
      final g = VoteAggregator({a: .6, b: .4})
        ..add(const FrameVote(a, .9))
        ..add(const FrameVote(a, .9));
      final before = g.confidence;
      g.add(const FrameVote(b, .9));
      expect(g.confidence, lessThan(before));
      final c = g.confidence;
      g.add(const FrameVote(null, .5));
      expect(g.confidence, c);
    });
    test('strong frames overturn a wrong file name', () {
      final g = VoteAggregator({a: .85, b: .15});
      for (var i = 0; i < 4; i++) {
        g.add(const FrameVote(b, .95));
      }
      expect(g.leader, b);
      expect(g.settled, isTrue);
    });
    test('frame positions stay inside 5..95 %', () {
      final p = framePositions(20);
      expect(p.length, 20);
      expect(p.every((x) => x >= .05 && x <= .95), isTrue);
      expect(p.toSet().length, 20);
    });
  });

  group('recognizer', () {
    test('title similarity', () {
      expect(titleSimilarity('Breaking.Bad', 'Breaking Bad'), 1);
      expect(titleSimilarity('Die Simpsons', 'Simpsons'), 1);
      expect(titleSimilarity('Inceptoin', 'Inception'), greaterThan(.7));
      expect(titleSimilarity('Alien', 'Frozen'), lessThan(.5));
    });

    test('name + TMDB + running time: auto, no AI', () async {
      final ai = FakeAi(const [FrameVote(null, 0)]);
      final r = Recognizer(
          tmdb: FakeTmdb(),
          probe: FakeProbe(const Duration(minutes: 147)),
          frames: FakeFrames(),
          ai: ai);
      final res = await r.recognize(lf('/m/Inception (2010)/Inception.2010.1080p.mkv'));
      expect(res.match!.tmdbId, 27205);
      expect(res.match!.imdbId, 'tt1375666');
      expect(res.match!.confidence, greaterThanOrEqualTo(.9));
      expect(res.match!.method, MatchMethod.duration);
      expect(ai.calls, 0);
      expect(res.probe!.audioLanguages, ['ger']);
    });

    test('German episode, running time fits: auto', () async {
      final res = await Recognizer(tmdb: FakeTmdb()).recognize(
          lf('/s/Breaking Bad/Staffel 2/Breaking Bad - Staffel 2 Folge 3.mkv',
              ms: 47 * 60000));
      final m = res.match!;
      expect((m.tmdbId, m.type, m.season, m.episode), (1396, 'tv', 2, 3));
      expect(m.imdbId, 'tt0903747');
      expect(m.confidence, greaterThanOrEqualTo(.9));
    });

    test('no running time: never auto, AI off stays review', () async {
      final res = await Recognizer(tmdb: FakeTmdb())
          .recognize(lf('/m/Inception.2010.mkv'));
      expect(res.match!.confidence, lessThanOrEqualTo(.85));
      expect(res.aiCalls, 0);
    });

    test('unsure name → AI frames, early stop after 2 agreeing', () async {
      final frames = FakeFrames();
      final ai = FakeAi(const [FrameVote(Target(672, 'movie'), .95)]);
      final res = await Recognizer(
              tmdb: FakeTmdb(),
              probe: FakeProbe(const Duration(minutes: 120)),
              frames: frames,
              ai: ai)
          .recognize(lf('/m/Harry Potter 2.mkv'));
      expect(res.match!.tmdbId, 672);
      expect(res.match!.method, MatchMethod.ai);
      expect(res.match!.confidence, greaterThanOrEqualTo(.9));
      expect(ai.calls, 2);
      expect(res.aiCalls, 2);
      expect(ai.lastCands!.map((c) => c.target.tmdbId), containsAll([671, 672]));
      for (final t in frames.at) {
        expect(t.inMinutes, inInclusiveRange(6, 114)); // 5..95 % of 120
      }
    });

    test('frames that never agree: at most maxFrames, needs review', () async {
      final ai = FakeAi(const [
        FrameVote(Target(672, 'movie'), .6),
        FrameVote(Target(671, 'movie'), .6),
        FrameVote(null, 0),
      ]);
      final res = await Recognizer(
              tmdb: FakeTmdb(),
              probe: FakeProbe(const Duration(minutes: 120)),
              frames: FakeFrames(),
              ai: ai,
              settings: const RecognizerSettings(maxFrames: 7))
          .recognize(lf('/m/Harry Potter 2.mkv'));
      expect(ai.calls, 7);
      expect(res.match!.confidence, lessThan(.9));
    });

    test('episodes: the season list goes to the AI', () async {
      final ai = FakeAi(const [
        FrameVote(Target(1396, 'tv', season: 2, episode: 4), .9),
      ]);
      final res = await Recognizer(
              tmdb: FakeTmdb(),
              probe: FakeProbe(const Duration(minutes: 30)), // does not fit
              frames: FakeFrames(),
              ai: ai)
          .recognize(lf('/s/Breaking.Bad.S02E03.mkv'));
      expect(ai.lastCands!.length, 13);
      expect(res.match!.episode, 4);
      expect(res.match!.method, MatchMethod.ai);
    });
  });

  group('queue', () {
    late Directory tmp;
    setUp(() async => tmp = await Directory.systemTemp.createTemp('fq_q'));
    tearDown(() => tmp.delete(recursive: true));

    test('runs, keeps manual, rate-limits AI, caches by fingerprint, cancels',
        () async {
      final lib = LocalLibrary(storePath: '${tmp.path}/l.json', minBytes: 10);
      await lib.addFolder('${tmp.path}/m');
      Future<File> put(String n, int fill) async {
        final f = File('${tmp.path}/m/$n');
        await f.create(recursive: true);
        await f.writeAsBytes(List<int>.filled(500, fill));
        return f;
      }

      final hp = await put('Harry Potter 2.mkv', 1);
      final copy = await put('copy/Harry Potter 2.mkv', 1);
      final man = await put('Inception.2010.mkv', 2);
      await lib.scan();
      lib.assignManual(
          man.path,
          const LocalMatch(
              tmdbId: 1, type: 'movie', title: 'Mine', confidence: 1,
              method: MatchMethod.manual));
      final ai = FakeAi(const [FrameVote(Target(672, 'movie'), .95)]);
      final q = RecognitionQueue(
          lib,
          () => Recognizer(
              tmdb: FakeTmdb(),
              probe: FakeProbe(const Duration(minutes: 120)),
              frames: FakeFrames(),
              ai: ai),
          aiMinInterval: const Duration(milliseconds: 40));
      final sw = Stopwatch()..start();
      q.enqueue([hp.path, man.path, copy.path]);
      await q.idle();
      expect(lib.file(hp.path)!.status, MatchStatus.auto);
      expect(lib.file(hp.path)!.match!.imdbId, 'tt0295297');
      expect(lib.file(hp.path)!.aiCalls, 2);
      expect(lib.file(hp.path)!.durationMs, 120 * 60000);
      expect(lib.file(man.path)!.match!.tmdbId, 1, reason: 'manual stays');
      expect(lib.file(copy.path)!.match!.tmdbId, 672);
      expect(lib.file(copy.path)!.aiCalls, 0, reason: 'fingerprint cache');
      expect(ai.calls, 2);
      expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(40));

      // Cancel drops what is left.
      q.enqueue([hp.path, copy.path]);
      q.cancel();
      await q.idle();
      expect(q.pending, isEmpty);
      await lib.save();
      lib.dispose();
    });
  });
}
