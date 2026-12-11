import 'dart:async';

import 'package:flixquest/addons/addon_circuit_breaker.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/imdb_ids.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_gatherer.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

SourceCandidate _c(int i) => SourceCandidate.addon(StremioStream(
      name: 'Addon$i',
      title: 'Film $i 1080p WEB-DL',
      infoHash: i.toRadixString(16).padLeft(40, 'a'),
      fileIdx: 0,
      addonName: 'Addon$i',
    ));

void main() {
  group('SourceGatherer concurrency', () {
    test('25 jobs never exceed maxConcurrency and all answer', () async {
      var active = 0;
      var peak = 0;
      final jobs = <SourceJob>[
        for (var i = 0; i < 25; i++)
          SourceJob(
            key: 'addon:$i',
            name: 'Addon$i',
            isAddon: true,
            fetch: () async {
              active++;
              if (active > peak) peak = active;
              await Future<void>.delayed(const Duration(milliseconds: 20));
              active--;
              if (i % 7 == 3) throw StateError('boom');
              return <SourceCandidate>[_c(i)];
            },
          ),
      ];
      final g = SourceGatherer(jobs,
          timeout: const Duration(seconds: 2),
          maxConcurrency: 6,
          emitDebounce: Duration.zero);
      final snap = await g.run();
      expect(peak, lessThanOrEqualTo(6));
      expect(snap.complete, isTrue);
      expect(snap.candidates, hasLength(21));
      expect(snap.jobs.where((j) => j.state == JobState.failed), hasLength(4));
    });

    test('a fast answer is emitted before the hung job finishes', () async {
      final hang = Completer<List<SourceCandidate>>();
      final g = SourceGatherer(<SourceJob>[
        SourceJob(
            key: 'addon:fast',
            name: 'Fast',
            isAddon: true,
            fetch: () async => <SourceCandidate>[_c(1)]),
        SourceJob(
            key: 'addon:slow',
            name: 'Slow',
            isAddon: true,
            fetch: () => hang.future),
      ], timeout: const Duration(seconds: 5), emitDebounce: Duration.zero);

      final firstWithCandidate = g.updates
          .firstWhere((s) => s.candidates.isNotEmpty)
          .timeout(const Duration(seconds: 2));
      final all = g.run();
      final s = await firstWithCandidate;
      expect(s.complete, isFalse);
      hang.complete(const <SourceCandidate>[]);
      await all;
    });

    test('cancel stops updates and completes', () async {
      final g = SourceGatherer(<SourceJob>[
        SourceJob(
            key: 'addon:x',
            name: 'X',
            isAddon: true,
            fetch: () => Completer<List<SourceCandidate>>().future),
      ], timeout: const Duration(seconds: 30), emitDebounce: Duration.zero);
      final updates = <GatherSnapshot>[];
      final sub = g.updates.listen(updates.add);
      final done = g.run();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      final before = updates.length;
      g.cancel();
      await done.timeout(const Duration(seconds: 2));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await sub.cancel();
      // No further snapshots are emitted once the gatherer is cancelled.
      expect(updates.length, before);
    });
  });

  group('AddonCircuitBreaker', () {
    test('opens after two failures, backs off, half-opens, resets', () {
      var now = DateTime(2026, 1, 1, 12);
      final b = AddonCircuitBreaker(clock: () => now);
      const key = 'addon:x';
      expect(b.isOpen(key), isFalse);

      b.recordFailure(key);
      expect(b.failureCount(key), 1);
      expect(b.isOpen(key), isFalse);

      b.recordFailure(key);
      expect(b.isOpen(key), isTrue);
      expect(b.failureCount(key), 2);

      now = now.add(const Duration(minutes: 3));
      expect(b.isOpen(key), isFalse);
      expect(b.isHalfOpen(key), isTrue);
      // A shorter probe timeout while half-open.
      expect(b.effectiveTimeout(key, const Duration(seconds: 8)),
          lessThan(const Duration(seconds: 8)));

      b.recordSuccess(key);
      expect(b.failureCount(key), 0);
      expect(b.isOpen(key), isFalse);
      expect(b.isHalfOpen(key), isFalse);
    });
  });

  group('imdbIdFor', () {
    setUpAll(() => dotenv.testLoad(fileInput: 'TMDB_API_KEY=key'));
    setUp(clearImdbIdCache);

    test('a successful lookup is cached for later calls', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return http.Response(
            '{"id":1,"imdb_id":"tt1234567"}', 200);
      });
      final first = await imdbIdFor(movie: true, tmdbId: 1, client: client);
      final second = await imdbIdFor(movie: true, tmdbId: 1, client: client);
      expect(first, 'tt1234567');
      expect(second, 'tt1234567');
      expect(calls, 1);
    });

    test('a failed lookup is retried, not cached as no id', () async {
      var calls = 0;
      final client = MockClient((req) async {
        calls++;
        return http.Response('nope', 500);
      });
      expect(await imdbIdFor(movie: true, tmdbId: 2, client: client), isNull);
      expect(await imdbIdFor(movie: true, tmdbId: 2, client: client), isNull);
      expect(calls, 2);
    });
  });
}
