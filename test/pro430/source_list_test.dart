// 4.3.0 items 8-10: the source list (sort, filters, design badges), the
// bitrate/throughput auto-pick, the downshift on rebuffering and the
// countdown prebuffer.
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/sources/bitrate.dart';
import 'package:flixquest/sources/playback_prefs.dart';
import 'package:flixquest/sources/prebuffer.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_gatherer.dart';
import 'package:flixquest/sources/source_list.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/stream_quality.dart';
import 'package:flixquest/sources/ui/source_chooser.dart';
import 'package:flixquest/torrent/torrent_runtime.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

var _n = 0;
String _hash() => (++_n).toRadixString(16).padLeft(40, 'b');

SourceCandidate tor(String title, {String addon = 'Torrentio'}) =>
    SourceCandidate.addon(StremioStream(
      name: addon,
      title: title,
      infoHash: _hash(),
      fileIdx: 0,
      addonName: addon,
    ))
      ..order = _n;

SourceCandidate web(String title, {String addon = 'Direct'}) =>
    SourceCandidate.addon(StremioStream(
      name: addon,
      title: title,
      url: 'https://cdn.example/${++_n}.mp4',
      addonName: addon,
    ))
      ..order = _n;

SourceCandidate deb(String title) => SourceCandidate.addon(StremioStream(
      name: '[RD+] Comet 2160p',
      title: title,
      url: 'https://rd.example/${++_n}.mkv',
      addonName: 'Comet',
    ))
      ..order = _n;

const caps = RankingPrefs(
    capabilities:
        DeviceCapabilities(hevc: true, hdr10: true, dolbyVision: true));

List<SourceCandidate> sample() => <SourceCandidate>[
      tor('Film 2023 2160p BluRay REMUX HEVC DV HDR10 TrueHD Atmos 7.1\n'
          '👤 80 💾 58.2 GB'),
      tor('Film 2023 1080p WEB-DL x264 DDP5.1 🇮🇹 ITA ENG\n👤 300 💾 4.1 GB',
          addon: 'TorrentsDB'),
      web('Film 2023 1080p WEB-DL H.264 AAC', addon: 'Archive.org'),
      tor('Film 2023 720p WEBRip x265 AAC 🇪🇸 Spanish\n👤 25 💾 900 MB',
          addon: 'Peerflix'),
      deb('Film 2023 2160p WEB-DL HEVC HDR10+ DDP5.1 💾 18 GB'),
      web('Film 2023 480p DVDRip XviD MP3', addon: 'Archive.org'),
    ];

void main() {
  setUpAll(loadTestFonts);
  setUp(() => NetworkMeter.instance.reset());

  group('estimates', () {
    test('bitrate from size and runtime, else a norm', () {
      final remux = sample().first;
      final e = estimateBitrate(remux, runtime: const Duration(minutes: 120));
      expect(e.fromSize, isTrue);
      expect(e.kbps, closeTo(58.2 * 1024 * 1024 * 1024 * 8 / 7200 / 1000, 50));
      final archive = sample()[2];
      final n = estimateBitrate(archive);
      expect(n.fromSize, isFalse);
      expect(n.kbps, 8500);
      expect(n.label, '~8.5 Mbps');
      // HEVC needs less than H.264 at the same height.
      expect(
          nominalKbps(
              const StreamQuality(height: 1080, codec: VideoCodec.hevc)),
          lessThan(nominalKbps(const StreamQuality(height: 1080))));
    });

    test('a wild size is kept near the norm', () {
      final pack = tor('Film 2023 720p WEB-DL x264\n💾 160 GB');
      expect(estimateBitrate(pack).kbps, 4000 * 4);
    });

    test('swarm throughput grows with seeders and peers', () {
      expect(swarmKbps(seeders: 0), 1500);
      expect(swarmKbps(seeders: 1), lessThan(swarmKbps(seeders: 10)));
      expect(swarmKbps(seeders: 10), lessThan(swarmKbps(seeders: 100)));
      expect(swarmKbps(seeders: 10, peers: 40),
          greaterThan(swarmKbps(seeders: 10)));
      expect(swarmKbps(seeders: 45), inInclusiveRange(14000, 16000));
    });

    test('NetworkMeter smooths measurements', () {
      final m = NetworkMeter(alpha: .5);
      expect(m.linkKbps, isNull);
      m.recordDirect(1 << 20, const Duration(seconds: 1)); // ~8.4 Mbps
      expect(m.linkKbps, closeTo(8389, 2));
      m.recordDirect(1 << 20, const Duration(milliseconds: 500));
      expect(m.linkKbps, closeTo((8389 + 16777) / 2, 3));
      m.recordDirect(10, const Duration(seconds: 1)); // too small: ignored
      expect(m.linkKbps, closeTo((8389 + 16777) / 2, 3));
      m.recordTorrent(250000); // 2 Mbps
      expect(m.torrentKbps, 2000);
      expect(m.linkKbps, greaterThan(2000),
          reason: 'a slow swarm is not the link');
    });
  });

  group('smart auto-pick', () {
    test('no measurement: direct links fit, torrents by their swarm', () {
      final ranked = rankCandidates(sample(), caps);
      final m = NetworkMeter();
      // Unknown link: the ranking's best (the cached-debrid 4K) fits.
      expect(
          smartBest(ranked, meter: m)!.candidate.id, ranked.first.candidate.id);
      // Without it, the 58 GB remux needs ~83 Mbps but 80 seeders give
      // ~17 Mbps: skipped for the next best that fits.
      final noDebrid = rankCandidates(sample().where((c) => !c.isDebrid), caps);
      expect(noDebrid.first.candidate.quality.source, ReleaseSource.remux);
      final pick = smartBest(noDebrid, meter: m)!;
      expect(pick.candidate.quality.source, isNot(ReleaseSource.remux));
      expect(pick.candidate.quality.height, 1080);
    });

    test('a slow link picks the highest quality that will not buffer', () {
      final ranked = rankCandidates(sample(), caps);
      final m = NetworkMeter()
        ..recordDirect(1 << 20, const Duration(seconds: 1)); // ~8.4 Mbps
      final pick = smartBest(ranked, meter: m)!;
      expect(pick.candidate.quality.height, 1080);
      expect(fitsThroughput(pick.candidate, m), isTrue);
      expect(estimateBitrate(pick.candidate).kbps * 1.25,
          lessThanOrEqualTo(throughputKbps(pick.candidate, m)!));
    });

    test('nothing fits: the one with the most headroom', () {
      final ranked = rankCandidates(sample(), caps);
      final m = NetworkMeter()
        ..recordDirect(100 << 10, const Duration(seconds: 1)); // ~0.8 Mbps
      final pick = smartBest(ranked, meter: m)!;
      expect(pick.candidate.quality.height, 720,
          reason: 'the 480p DVD is CAM-free but ranks lower; 720p x265 '
              'with 25 seeders has the best ratio');
    });

    test('lower-bitrate fallback skips equally heavy streams', () {
      final c = <SourceCandidate>[
        web('A 2160p WEB-DL'),
        web('B 2160p WEBRip'),
        web('C 1080p WEB-DL'),
      ];
      final ranked = rankCandidates(c, caps);
      final next = lowerBitrateFallback(ranked, c[0], failed: {c[0].id})!;
      expect(next.candidate.id, c[2].id);
      expect(lowerBitrateFallback(ranked, c[2], failed: {c[2].id}), isNull);
      expect(
          isBufferingReason('Buffering repeatedly (3 times in 2 min)'), isTrue);
      expect(isBufferingReason('Stuck buffering for 30 s'), isTrue);
      expect(isBufferingReason('Did not start in 15 s'), isFalse);
    });

    test('RebufferMonitor: 3 real stalls within 2 minutes', () {
      var now = DateTime(2026, 10, 17, 20);
      final m = RebufferMonitor(clock: () => now);
      bool stall(int ms) {
        m.bufferingStart();
        now = now.add(Duration(milliseconds: ms));
        return m.bufferingEnd();
      }

      expect(stall(500), isFalse, reason: 'a blip does not count');
      expect(stall(2000), isFalse);
      now = now.add(const Duration(seconds: 30));
      expect(stall(3000), isFalse);
      now = now.add(const Duration(minutes: 3));
      expect(stall(2000), isFalse, reason: 'older stalls left the window');
      expect(stall(2000), isFalse);
      expect(stall(2000), isTrue);
      expect(m.count, 3);
      expect(m.bufferingEnd(), isFalse, reason: 'no start, no stall');
    });
  });

  group('filters and sorts', () {
    final ranked = rankCandidates(sample(), caps);

    List<String> titles(SourceFilter f) => applySourceFilter(ranked, f)
        .map((r) => r.candidate.label.split(' ').skip(2).take(2).join(' '))
        .toList();

    test('facets list only what is there', () {
      final f = SourceFacets(ranked);
      expect(f.res.keys, containsAll(ResBucket.values));
      expect(f.types[SourceType.torrent], 3);
      expect(f.types[SourceType.debrid], 1);
      expect(f.hdr.keys,
          containsAll(<HdrKind>[HdrKind.dv, HdrKind.hdr10Plus, HdrKind.sdr]));
      expect(f.codecs.keys,
          containsAll(<VideoCodec>[VideoCodec.hevc, VideoCodec.avc]));
      expect(f.audio.keys, containsAll(<String>['Atmos', 'DD+', 'AAC']));
      expect(f.languages.keys, containsAll(<String>['it', 'es']));
      expect(f.addons.keys,
          containsAll(<String>['Torrentio', 'Archive.org', 'Comet']));
    });

    test('each filter', () {
      expect(
          applySourceFilter(ranked, const SourceFilter(res: {ResBucket.uhd})),
          hasLength(2));
      expect(
          applySourceFilter(ranked, const SourceFilter(hdr: {HdrKind.dv}))
              .single
              .candidate
              .quality
              .source,
          ReleaseSource.remux);
      expect(
          applySourceFilter(
              ranked, const SourceFilter(codecs: {VideoCodec.hevc})).length,
          3);
      expect(
          applySourceFilter(ranked, const SourceFilter(audio: {'Atmos'}))
              .length,
          1);
      expect(
          applySourceFilter(ranked, const SourceFilter(languages: {'es'}))
              .single
              .candidate
              .originName,
          'Peerflix');
      expect(
          applySourceFilter(
                  ranked, const SourceFilter(types: {SourceType.direct}))
              .every((r) => r.candidate.sourceType == SourceType.direct),
          isTrue);
      expect(
          applySourceFilter(ranked, const SourceFilter(addons: {'Archive.org'}))
              .length,
          2);
      const f = SourceFilter(res: {ResBucket.fhd}, types: {SourceType.torrent});
      expect(applySourceFilter(ranked, f).single.candidate.originName,
          'TorrentsDB');
      expect(f.activeCount, 2);
      expect(f.cleared().activeCount, 0);
      expect(toggled(<int>{1, 2}, 2), <int>{1});
      expect(toggled(<int>{1}, 2), <int>{1, 2});
      expect(titles(const SourceFilter()), hasLength(6));
    });

    test('sorts', () {
      List<RankedCandidate> by(SourceSort s) =>
          applySourceFilter(ranked, SourceFilter(sort: s));
      expect(by(SourceSort.best).map((r) => r.candidate.id),
          ranked.map((r) => r.candidate.id));
      expect(by(SourceSort.size).first.candidate.quality.sizeBytes,
          greaterThan(50 << 30));
      expect(by(SourceSort.seeders).first.candidate.quality.seeders, 300);
      expect(
          by(SourceSort.quality).first.candidate.quality.dolbyVision, isTrue);
      final names = by(SourceSort.addon).map((r) => r.candidate.originName);
      expect(names.first, 'Archive.org');
      final rates = by(SourceSort.bitrate)
          .map((r) => estimateBitrate(r.candidate).kbps)
          .toList();
      expect(rates.first, rates.reduce((a, b) => a > b ? a : b));
    });

    test('language flags', () {
      expect(languageFlag('it'), '🇮🇹');
      expect(languageFlag('en'), '🇬🇧');
      expect(languageFlag('xx'), 'XX');
    });
  });

  group('chooser list UI', () {
    Future<void> pump(WidgetTester tester, AppDesign design,
        {ValueChanged<SourceChoice>? onChoice,
        void Function(SourceCandidate)? prebuffer,
        bool list = true,
        NetworkMeter? meter}) async {
      phoneView(tester);
      await tester.pumpWidget(testApp(DesignScope(
        design: design,
        child: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SourceChooser(
              initial:
                  GatherSnapshot(sample(), const <JobStatus>[], complete: true),
              prefs: caps,
              title: 'Film (2023)',
              startInList: list,
              meter: meter,
              prebuffer: prebuffer,
              runtime: const Duration(minutes: 120),
              onChoice: onChoice ?? (_) {},
            ),
          ),
        ),
      )));
      await tester.pumpAndSettle();
    }

    List<String> rows(WidgetTester tester) => tester
        .widgetList(find.byWidgetPredicate((w) =>
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('cand-')))
        .map((w) => (w.key! as ValueKey<String>).value)
        .toList();

    for (final design in AppDesign.presets) {
      testWidgets('badges follow the ${design.id} design', (tester) async {
        await pump(tester, design);
        expect(find.text('DV'), findsOneWidget);
        expect(find.text('HDR10+'), findsOneWidget);
        expect(find.text('Atmos'), findsOneWidget);
        expect(find.text('REMUX'), findsOneWidget);
        expect(find.textContaining('🇮🇹'), findsWidgets);
        await shot430('item8_sources_${design.id}');
      });
    }

    testWidgets('filter chips narrow the list; sort; clear', (tester) async {
      await pump(tester, AppDesign.classic);
      expect(rows(tester), hasLength(6));
      await tester.tap(find.byKey(const ValueKey<String>('src-type-torrent')));
      await tester.pumpAndSettle();
      expect(rows(tester), hasLength(3));
      // The chip bar: the horizontal list holding the chips.
      final bar = find.ancestor(
          of: find.byKey(const ValueKey<String>('src-sort')),
          matching: find.byType(Scrollable));
      final barRect = tester.getRect(bar.first);
      await tester.scrollUntilVisible(
          find.byKey(const ValueKey<String>('src-res-fhd')), 120,
          scrollable: bar.first);
      await tester
          .ensureVisible(find.byKey(const ValueKey<String>('src-res-fhd')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('src-res-fhd')));
      await tester.pumpAndSettle();
      expect(rows(tester), hasLength(1));
      await shot430('item8_sources_filtered');
      // The sort chip that found the bar may be scrolled away by now.
      await tester.dragFrom(barRect.center, const Offset(2000, 0));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('src-clear')));
      await tester.pumpAndSettle();
      expect(rows(tester), hasLength(6));
      await tester.tap(find.byKey(const ValueKey<String>('src-sort')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('src-sort-seeders')));
      await tester.pumpAndSettle();
      expect(find.text('Seeders'), findsOneWidget);
      expect(find.textContaining('300 seeds'), findsOneWidget);
      final pos300 = tester.getTopLeft(find.textContaining('300 seeds')).dy;
      final pos80 = tester.getTopLeft(find.textContaining('80 seeds')).dy;
      expect(pos300, lessThan(pos80));
    });

    testWidgets('countdown prebuffers the pick once; slow link marks rows',
        (tester) async {
      final warmed = <String>[];
      final m = NetworkMeter()
        ..recordDirect(1 << 20, const Duration(seconds: 1));
      SourceChoice? got;
      await pump(tester, AppDesign.classic,
          list: false,
          meter: m,
          prebuffer: (c) => warmed.add(c.id),
          onChoice: (c) => got = c);
      expect(warmed, hasLength(1));
      await tester.pump(const Duration(seconds: 6));
      expect(got, isNotNull);
      expect(got!.chosen!.candidate.id, warmed.single);
      expect(got!.chosen!.candidate.quality.height, 1080);
    });

    testWidgets('list marks streams that may buffer', (tester) async {
      final m = NetworkMeter()
        ..recordDirect(1 << 20, const Duration(milliseconds: 1400));
      await pump(tester, AppDesign.classic, meter: m);
      expect(find.byIcon(Icons.speed_rounded), findsWidgets);
    });
  });

  group('prebuffer', () {
    test('direct: reads the first MiB and measures the link', () async {
      final m = NetworkMeter();
      var asked = '';
      final client = MockClient.streaming((req, _) async {
        asked = req.headers['Range'] ?? '';
        return http.StreamedResponse(
            Stream<List<int>>.fromIterable(List<List<int>>.generate(
                16, (_) => List<int>.filled(65536, 0))),
            206);
      });
      final p = SourcePrebuffer(client: client, meter: m);
      final n = await p.measure('https://cdn.example/x.mp4');
      expect(n, 1 << 20);
      expect(asked, 'bytes=0-1048575');
      expect(m.linkKbps, isNotNull);
    });

    test('torrent requests carry the bitrate estimate and torrentUrl', () {
      final r =
          TorrentRuntime.requestFor(StremioStream.fromJson(<String, Object?>{
        'infoHash': 'a' * 40,
        'fileIdx': 5,
        'title': 'Sintel 1080p x264\n💾 1.1 GB',
        'behaviorHints': <String, Object?>{
          'torrentUrl': 'https://webtorrent.io/torrents/sintel.torrent',
          'filename': 'Sintel.mp4',
        },
      }));
      final j = r.toJson();
      expect(j['bitrateKbps'], isA<int>());
      expect(j['bitrateKbps'] as int, greaterThan(500));
      expect(j['torrentUrl'], 'https://webtorrent.io/torrents/sintel.torrent');
      expect(j['fileIdx'], 5);
    });

    test('prewarm needs the torrent notice accepted', () async {
      // Without acceptance nothing reaches the engine (no native lib in
      // tests, which would throw).
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = PlaybackPrefs();
      await prefs.ensureLoaded();
      expect(prefs.torrentNoticeAccepted, isFalse);
      final rt = TorrentRuntime();
      await rt.prewarm(
          const StremioStream(
              infoHash: 'cccccccccccccccccccccccccccccccccccccccc'),
          prefs);
      expect(rt.prewarmed, isEmpty);
    });
  });
}
