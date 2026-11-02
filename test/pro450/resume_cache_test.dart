// 4.5.0 item 6: the resume cache. The policy (8 days, > 60 s, > 90 %, the
// 2 GB floor, LRU), the cache with a fake engine/phone (pins, purges,
// persistence across restarts, clear) and replaying the last source.
import 'dart:io';

import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/playback_prefs.dart';
import 'package:flixquest/sources/resume_cache.dart';
import 'package:flixquest/sources/smart_play.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_gatherer.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const gib = 1 << 30;
final t0 = DateTime(2026, 10, 18, 20);

LastSource entry(String key,
        {Duration age = Duration.zero,
        int gb = 0,
        double fraction = .3,
        bool cached = true}) =>
    LastSource(
      titleKey: key,
      kind: LastSourceKind.torrent,
      savedAt: t0.subtract(age),
      infoHash: key.hashCode.toRadixString(16).padLeft(40, '0'),
      position: Duration(seconds: (6000 * fraction).round()),
      duration: const Duration(seconds: 6000),
      bytes: gb * gib,
      cached: cached,
    );

var _n = 0;
SourceCandidate torrent([String? hash]) => SourceCandidate.addon(StremioStream(
      name: 'Torrentio\n1080p',
      title: 'Film 1080p BluRay\n👤 90 💾 3 GB',
      infoHash: hash ?? (++_n).toRadixString(16).padLeft(40, 'c'),
      fileIdx: 2,
      addonName: 'Torrentio',
    ));

SourceCandidate direct() => SourceCandidate.addon(const StremioStream(
      name: 'Direct\n720p',
      title: 'Film 720p WEB-DL',
      url: 'https://cdn.example/film.mp4',
      addonName: 'Direct',
    ));

SourceCandidate builtIn() => SourceCandidate.builtIn(
      const VideoProvider(
          codeName: 'vixsrc', fullName: 'VixSrc', content: 'all'),
      ProviderLoadResult(success: true, videoLinks: <RegularVideoLinks>[
        RegularVideoLinks(
            url: 'https://vixsrc.example/1080.m3u8',
            quality: '1080p',
            isM3U8: true),
      ]),
    );

class FakeBackend implements ResumeCacheBackend {
  Set<String> pins = <String>{};
  final List<String> purged = <String>[];
  final Map<String, int> sizes = <String, int>{};
  int free = 100 * gib;

  @override
  Future<int> bytesOf(String infoHash) async => sizes[infoHash] ?? 3 * gib;
  @override
  Future<int> freeBytes() async => free;
  @override
  Future<void> pin(Set<String> infoHashes) async => pins = {...infoHashes};
  @override
  Future<int> purge(String infoHash) async {
    purged.add(infoHash);
    return sizes[infoHash] ?? 3 * gib;
  }
}

void main() {
  group('ResumeCachePolicy', () {
    test('fresh under 8 days and up to 90 % watched', () {
      expect(
          ResumeCachePolicy.isFresh(
              entry('a', age: const Duration(days: 7)), t0),
          isTrue);
      expect(
          ResumeCachePolicy.isFresh(
              entry('a', age: const Duration(days: 8)), t0),
          isFalse);
      expect(ResumeCachePolicy.isFresh(entry('a', fraction: .9), t0), isTrue);
      expect(ResumeCachePolicy.isFresh(entry('a', fraction: .91), t0), isFalse);
    });

    test('kept after more than 60 s, or when already kept', () {
      expect(
          ResumeCachePolicy.shouldKeep(const Duration(seconds: 60)), isFalse);
      expect(ResumeCachePolicy.shouldKeep(const Duration(seconds: 61)), isTrue);
      expect(
          ResumeCachePolicy.shouldKeep(const Duration(seconds: 5),
              existing: entry('a')),
          isTrue);
    });

    test('the budget: the limit, never below 2 GB free, nothing reserved', () {
      // Plenty of room: the limit.
      expect(
          ResumeCachePolicy.budget(
              limitBytes: 50 * gib, freeBytes: 200 * gib, cachedBytes: 0),
          50 * gib);
      // 10 GB free, 5 in the cache: 13 GB at most (2 stay free).
      expect(
          ResumeCachePolicy.budget(
              limitBytes: 50 * gib, freeBytes: 10 * gib, cachedBytes: 5 * gib),
          13 * gib);
      // A full phone: nothing.
      expect(
          ResumeCachePolicy.budget(
              limitBytes: 50 * gib, freeBytes: gib, cachedBytes: 0),
          0);
      // Unknown free space: the limit.
      expect(
          ResumeCachePolicy.budget(
              limitBytes: 50 * gib, freeBytes: -1, cachedBytes: 0),
          50 * gib);
    });

    test('evictions: expired and finished, then least recently watched', () {
      final list = <LastSource>[
        entry('old', age: const Duration(days: 9), gb: 4),
        entry('done', fraction: .95, gb: 4),
        entry('lru1', age: const Duration(days: 5), gb: 10),
        entry('lru2', age: const Duration(days: 3), gb: 10),
        entry('new', age: const Duration(hours: 1), gb: 10),
        entry('direct', age: const Duration(days: 6), cached: false),
      ];
      final drop =
          ResumeCachePolicy.evictions(list, now: t0, budgetBytes: 15 * gib);
      expect(
          drop.map((e) => e.titleKey), <String>['old', 'done', 'lru1', 'lru2']);
      // The playing title is never evicted, even the oldest.
      final p = ResumeCachePolicy.evictions(list,
          now: t0, budgetBytes: 15 * gib, protect: <String>{'lru1'});
      expect(p.map((e) => e.titleKey), <String>['old', 'done', 'lru2', 'new']);
    });

    test('LastSource survives JSON', () {
      final c = torrent();
      final e = LastSource.forCandidate(c,
              titleKey: 'tv:1:2:3', now: t0, title: 'Show', subtitle: 'S2 E3')!
          .copyWith(
              position: const Duration(minutes: 12),
              duration: const Duration(minutes: 45),
              watched: const Duration(minutes: 10),
              bytes: 123,
              cached: true);
      final back = LastSource.fromJson(e.toJson());
      expect(back.toJson(), e.toJson());
      expect(back.kind, LastSourceKind.torrent);
      expect(back.infoHash, c.stream!.infoHash);
      expect(back.fileIdx, 2);
      expect(back.quality, '1080p');
      final again = back.toCandidate()!;
      expect(again.stream!.infoHash, c.stream!.infoHash);
      expect(again.stream!.fileIdx, 2);
      expect(again.originName, c.originName);
      expect(again.quality.height, 1080);
    });

    test('a magnet link gives its infoHash', () {
      final c = SourceCandidate.addon(const StremioStream(
          name: 'X',
          title: 'Film 1080p',
          url: 'magnet:?xt=urn:btih:ABCDEFABCDEFABCDEFABCDEFABCDEFABCDEFABCD'));
      final e = LastSource.forCandidate(c, titleKey: 'movie:1', now: t0)!;
      expect(e.infoHash, 'abcdefabcdefabcdefabcdefabcdefabcdefabcd');
    });
  });

  group('ResumeCache', () {
    late Directory dir;
    late FakeBackend backend;
    late PlaybackPrefs prefs;
    late DateTime now;

    ResumeCache make() => ResumeCache(
        prefs: prefs,
        backend: backend,
        file: () async => File('${dir.path}/fq_resume_cache.json'),
        now: () => now);

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      dir = await Directory.systemTemp.createTemp('fq-resume');
      backend = FakeBackend();
      prefs = PlaybackPrefs()..resetForTest();
      now = t0;
    });
    tearDown(() => dir.delete(recursive: true));

    Future<bool> stop(ResumeCache c, String key, SourceCandidate cand,
            {int watched = 120, int at = 1200, int length = 6000}) =>
        c.recordStop(
            titleKey: key,
            candidate: cand,
            position: Duration(seconds: at),
            duration: Duration(seconds: length),
            watched: Duration(seconds: watched),
            title: 'Film');

    test('60 s or less: not kept, torrent data goes', () async {
      final c = make();
      expect(await stop(c, 'movie:1', torrent(), watched: 60), isFalse);
      expect(await c.lookup('movie:1'), isNull);
      expect(backend.pins, isEmpty);
    });

    test('more than 60 s: kept and pinned, resumes the same torrent', () async {
      final c = make();
      final t = torrent();
      expect(await stop(c, 'movie:1', t), isTrue);
      expect(backend.pins, <String>{t.stream!.infoHash!});
      final e = (await c.lookup('movie:1'))!;
      expect(e.infoHash, t.stream!.infoHash);
      expect(e.fileIdx, 2);
      expect(e.position, const Duration(seconds: 1200));
      expect(e.cached, isTrue);
      expect(e.bytes, 3 * gib);
      // Back for a few seconds: still kept (already in the cache).
      expect(await stop(c, 'movie:1', t, watched: 5, at: 1205), isTrue);
      expect(
          (await c.lookup('movie:1'))!.watched, const Duration(seconds: 125));
    });

    test('direct links and built-in providers are remembered, not cached',
        () async {
      final c = make();
      expect(await stop(c, 'movie:2', direct()), isFalse);
      expect(await stop(c, 'movie:3', builtIn()), isFalse);
      final d = (await c.lookup('movie:2'))!;
      expect(d.kind, LastSourceKind.direct);
      expect(d.toCandidate()!.stream!.url, 'https://cdn.example/film.mp4');
      final b = (await c.lookup('movie:3'))!;
      expect(b.kind, LastSourceKind.builtIn);
      expect(b.providerCode, 'vixsrc');
      expect(backend.pins, isEmpty);
    });

    test('over 90 % watched: dropped and unpinned', () async {
      final c = make();
      final t = torrent();
      await stop(c, 'movie:1', t);
      expect(await stop(c, 'movie:1', t, at: 5500), isFalse);
      expect(await c.lookup('movie:1'), isNull);
      expect(backend.pins, isEmpty);
    });

    test('another source for the title: the old torrent is purged', () async {
      final c = make();
      final a = torrent();
      await stop(c, 'movie:1', a);
      await stop(c, 'movie:1', direct());
      expect(backend.purged, <String>[a.stream!.infoHash!]);
      expect((await c.lookup('movie:1'))!.kind, LastSourceKind.direct);
    });

    test('persists across restarts; 8 days later it is gone', () async {
      final t = torrent();
      await stop(make(), 'tv:5:1:2', t);
      final again = make();
      expect((await again.lookup('tv:5:1:2'))!.infoHash, t.stream!.infoHash);
      now = t0.add(const Duration(days: 8, minutes: 1));
      final later = make();
      expect(await later.lookup('tv:5:1:2'), isNull);
      await later.sweep();
      expect(backend.purged, <String>[t.stream!.infoHash!]);
      expect(backend.pins, isEmpty);
      expect((await later.usage()).entries, isEmpty);
    });

    test('over the size limit: least recently watched go first', () async {
      prefs.resumeCacheGb = 10;
      final c = make();
      final ts = <SourceCandidate>[torrent(), torrent(), torrent(), torrent()];
      for (var i = 0; i < ts.length; i++) {
        backend.sizes[ts[i].stream!.infoHash!] = 4 * gib;
        now = t0.add(Duration(hours: i));
        await stop(c, 'movie:$i', ts[i]);
      }
      // 4 GB each, 10 GB limit: the two newest stay.
      expect((await c.usage()).entries.map((e) => e.titleKey),
          <String>['movie:3', 'movie:2']);
      expect(backend.purged,
          <String>[ts[0].stream!.infoHash!, ts[1].stream!.infoHash!]);
      expect((await c.usage()).cachedBytes, 8 * gib);
    });

    test('never below 2 GB free: a full phone keeps nothing', () async {
      backend.free = gib;
      final c = make();
      expect(await stop(c, 'movie:1', torrent()), isFalse,
          reason: 'its data is dropped on stop');
      final u = await c.usage();
      expect(u.budgetBytes, lessThanOrEqualTo(2 * gib));
    });

    test('the playing title is not evicted by another one stopping', () async {
      prefs.resumeCacheGb = 5;
      final c = make();
      final a = torrent();
      final b = torrent();
      backend.sizes[a.stream!.infoHash!] = 4 * gib;
      backend.sizes[b.stream!.infoHash!] = 4 * gib;
      await stop(c, 'movie:a', a);
      c.playing.add('movie:a');
      now = t0.add(const Duration(hours: 1));
      expect(await stop(c, 'movie:b', b), isFalse);
      expect(backend.purged, <String>[b.stream!.infoHash!]);
      expect(await c.lookup('movie:a'), isNotNull);
    });

    test('one season pack for two episodes: dropping one keeps the other',
        () async {
      final c = make();
      const pack = 'abcdefabcdefabcdefabcdefabcdefabcdefabcd';
      await stop(c, 'tv:5:1:1', torrent(pack));
      now = t0.add(const Duration(hours: 1));
      await stop(c, 'tv:5:1:2', torrent(pack));
      // Episode 1 removed (or evicted): its entry goes, the pack stays.
      await c.remove('tv:5:1:1');
      expect(backend.purged, isEmpty);
      expect(backend.pins, <String>{pack});
      expect((await c.lookup('tv:5:1:2'))!.infoHash, pack);
      // Removing episode 2 too: now the pack's data goes.
      await c.remove('tv:5:1:2');
      expect(backend.purged, <String>[pack]);
      expect(backend.pins, isEmpty);
    });

    test('remove and clear', () async {
      final c = make();
      final a = torrent();
      final b = torrent();
      await stop(c, 'movie:a', a);
      await stop(c, 'movie:b', b);
      await stop(c, 'movie:c', direct());
      await c.remove('movie:a');
      expect(backend.purged, <String>[a.stream!.infoHash!]);
      expect(backend.pins, <String>{b.stream!.infoHash!});
      expect(await c.clear(), 3 * gib);
      expect(backend.pins, isEmpty);
      expect((await make().usage()).entries, isEmpty);
    });

    test('off in Settings: nothing remembered or looked up', () async {
      prefs.resumeCacheEnabled = false;
      final c = make();
      expect(await stop(c, 'movie:1', torrent()), isFalse);
      expect(await c.lookup('movie:1'), isNull);
      expect(await c.willKeep('movie:1', const Duration(minutes: 5)), isFalse);
    });
  });

  group('resumeCandidate', () {
    test('torrents and direct links replay as they are', () async {
      final t = torrent();
      final e = LastSource.forCandidate(t, titleKey: 'movie:1', now: t0)!;
      final g = SourceGatherer(<SourceJob>[]);
      final c = (await resumeCandidate(e, g))!;
      expect(c.stream!.infoHash, t.stream!.infoHash);
    });

    test('built-in: the provider is asked again for a fresh link', () async {
      final e =
          LastSource.forCandidate(builtIn(), titleKey: 'movie:1', now: t0)!;
      final g = SourceGatherer(<SourceJob>[
        SourceJob(
            key: 'builtin:vixsrc',
            name: 'VixSrc',
            fetch: () async {
              await Future<void>.delayed(const Duration(milliseconds: 20));
              return <SourceCandidate>[builtIn()];
            }),
      ]);
      final run = g.run();
      final c = await resumeCandidate(e, g);
      expect(c, isNotNull);
      expect(c!.provider!.codeName, 'vixsrc');
      await run;
    });

    test('built-in provider without it now: null (the search goes on)',
        () async {
      final e =
          LastSource.forCandidate(builtIn(), titleKey: 'movie:1', now: t0)!;
      final g = SourceGatherer(<SourceJob>[
        SourceJob(
            key: 'builtin:vixsrc',
            name: 'VixSrc',
            fetch: () async => <SourceCandidate>[]),
      ]);
      final run = g.run();
      expect(await resumeCandidate(e, g), isNull);
      await run;
    });
  });
}
