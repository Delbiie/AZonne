
import 'package:fake_async/fake_async.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_gatherer.dart';
import 'package:flixquest/sources/smart_play.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flutter_test/flutter_test.dart';

SourceCandidate cand(String addon, String title) => SourceCandidate.addon(
    StremioStream(name: addon, title: title, url: 'https://$addon/$title', addonName: addon));

SourceJob job(String name, Duration after, List<SourceCandidate> items,
        {Object? error, Duration? timeout}) =>
    SourceJob(
      key: 'addon:$name',
      name: name,
      isAddon: true,
      timeout: timeout,
      fetch: () async {
        await Future<void>.delayed(after);
        if (error != null) throw error;
        return items;
      },
    );

void main() {
  test('all jobs run at once and each answer arrives on its own', () {
    fakeAsync((fa) {
      final g = SourceGatherer(<SourceJob>[
        job('slow', const Duration(seconds: 8), <SourceCandidate>[cand('slow', '1080p')]),
        job('fast', const Duration(seconds: 1), <SourceCandidate>[cand('fast', '720p')]),
        job('mid', const Duration(seconds: 3), <SourceCandidate>[cand('mid', '2160p')]),
      ]);
      final seen = <int>[];
      g.updates.listen((s) => seen.add(s.candidates.length));
      GatherSnapshot? done;
      g.run().then((s) => done = s);
      fa.elapse(const Duration(seconds: 1));
      expect(g.snapshot.candidates.map((c) => c.originName), <String>['fast']);
      expect(g.snapshot.jobs.where((j) => j.state == JobState.loading).length, 2);
      fa.elapse(const Duration(seconds: 2));
      expect(g.snapshot.candidates.length, 2);
      expect(done, isNull);
      fa.elapse(const Duration(seconds: 5));
      expect(done!.complete, isTrue);
      expect(done!.candidates.map((c) => c.originName), <String>['fast', 'mid', 'slow']);
      // Progressive: one update per answer (plus the start).
      expect(seen, <int>[0, 1, 2, 3]);
    });
  });

  test('a slow source times out without holding the others', () {
    fakeAsync((fa) {
      final g = SourceGatherer(<SourceJob>[
        job('hang', const Duration(minutes: 5), <SourceCandidate>[cand('hang', 'x')]),
        job('ok', const Duration(seconds: 2), <SourceCandidate>[cand('ok', '1080p')]),
      ], timeout: const Duration(seconds: 10));
      GatherSnapshot? done;
      g.run().then((s) => done = s);
      fa.elapse(const Duration(seconds: 9));
      expect(done, isNull);
      fa.elapse(const Duration(seconds: 2));
      expect(done, isNotNull);
      final hang = done!.jobs.firstWhere((j) => j.job.name == 'hang');
      expect(hang.state, JobState.timedOut);
      expect(hang.error, contains('10 s'));
      expect(done!.candidates.map((c) => c.originName), <String>['ok']);
    });
  });

  test('per-job timeout overrides the default', () {
    fakeAsync((fa) {
      final g = SourceGatherer(<SourceJob>[
        job('a', const Duration(seconds: 4), <SourceCandidate>[cand('a', 'x')],
            timeout: const Duration(seconds: 3)),
      ], timeout: const Duration(seconds: 30));
      GatherSnapshot? done;
      g.run().then((s) => done = s);
      fa.elapse(const Duration(seconds: 3, milliseconds: 1));
      expect(done!.jobs.single.state, JobState.timedOut);
    });
  });

  test('a failing source is reported and the rest carry on', () async {
    final g = SourceGatherer(<SourceJob>[
      job('bad', Duration.zero, const <SourceCandidate>[], error: Exception('HTTP 500')),
      job('good', Duration.zero, <SourceCandidate>[cand('good', '1080p')]),
    ]);
    final s = await g.run();
    expect(s.jobs.first.state, JobState.failed);
    expect(s.jobs.first.error, contains('HTTP 500'));
    expect(s.candidates.single.originName, 'good');
  });

  test('duplicates (same add-on, same stream) are kept once', () async {
    final g = SourceGatherer(<SourceJob>[
      job('a', Duration.zero, <SourceCandidate>[cand('a', 'x'), cand('a', 'x'), cand('a', 'y')]),
    ]);
    final s = await g.run();
    expect(s.candidates.length, 2);
    expect(s.jobs.single.count, 2);
  });

  test('cancel drops later answers', () {
    fakeAsync((fa) {
      final g = SourceGatherer(<SourceJob>[
        job('late', const Duration(seconds: 5), <SourceCandidate>[cand('late', 'x')]),
      ]);
      GatherSnapshot? done;
      g.run().then((s) => done = s);
      fa.elapse(const Duration(seconds: 1));
      g.cancel();
      fa.flushMicrotasks();
      expect(done!.candidates, isEmpty);
      fa.elapse(const Duration(seconds: 10));
      expect(g.snapshot.candidates, isEmpty);
    });
  });

  test('no jobs completes at once', () async {
    final s = await SourceGatherer(const <SourceJob>[]).run();
    expect(s.complete, isTrue);
  });

  // The old loader stopped at the first built-in provider that answered
  // and never asked add-ons. Now every built-in provider is asked, even
  // after one succeeded, alongside the add-ons.
  test('every built-in provider is asked even when the first succeeds', () async {
    final asked = <String>[];
    final providers = <VideoProvider>[
      for (final c in <String>['a', 'b', 'c', 'd', 'e'])
        VideoProvider(codeName: c, fullName: c, content: 'all'),
    ];
    final prefetched = <String, Future<ProviderLoadResult>>{};
    final jobs = builtInJobs(providers, (p) async {
      asked.add(p.codeName);
      return ProviderLoadResult(
        success: p.codeName != 'c',
        videoLinks: p.codeName == 'c'
            ? null
            : <RegularVideoLinks>[RegularVideoLinks(url: 'https://${p.codeName}', quality: '1080p')],
        errorMessage: p.codeName == 'c' ? 'down' : null,
      );
    }, prefetched);
    final s = await SourceGatherer(<SourceJob>[
      ...jobs,
      job('Torrentio', Duration.zero, <SourceCandidate>[cand('Torrentio', '2160p')]),
    ]).run();
    expect(asked, <String>['a', 'b', 'c', 'd', 'e']);
    expect(prefetched.keys, <String>['a', 'b', 'c', 'd', 'e']);
    expect(s.candidates.map((c) => c.originName), <String>['a', 'b', 'd', 'e', 'Torrentio']);
    expect(s.jobs.firstWhere((j) => j.job.key == 'builtin:c').state, JobState.failed);
  });
}
