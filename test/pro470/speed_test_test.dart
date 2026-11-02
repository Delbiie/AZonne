// 4.7.0 item S: background speed test and stream selection that fits the
// measured connection (bitrate x 1.3), app language first.
import 'dart:convert';

import 'package:flixquest/sources/bitrate.dart';
import 'package:flixquest/sources/playback_prefs.dart';
import 'package:flixquest/sources/pro_device.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/speed_test.dart';
import 'package:flixquest/sources/language_policy.dart' show AppLanguage;
import 'package:flixquest/sources/torrent_upgrade.dart';
import 'package:flixquest/sources/ui/sources_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../sources/smart_play_ui_test.dart' show app;
import '../pro451/language_pick_test.dart'
    show de, en, pickTitle, scraper, torrentio, vixsrc;

/// A body that never ends: [chunk] bytes every 20 ms.
http.Client streaming({int chunk = 50000, Set<String> down = const {}}) =>
    MockClient.streaming((req, _) async {
      if (down.contains(req.url.host)) {
        return http.StreamedResponse(const Stream<List<int>>.empty(), 503);
      }
      return http.StreamedResponse(
          Stream<List<int>>.periodic(const Duration(milliseconds: 20),
              (_) => List<int>.filled(chunk, 0)),
          200);
    });

class FakeTest extends SpeedTest {
  FakeTest(this.mbps, {super.maxBytes});
  final double? mbps;
  static int runs = 0;
  static int? lastMax;
  @override
  Future<double?> run() async {
    runs++;
    lastMax = maxBytes;
    return mbps;
  }

  @override
  int get bytes => 1000;
}

void main() {
  group('robustMbps (averaging)', () {
    test('drops the ramp-up, trims outliers', () {
      // Ramp 2, 9, then steady ~50 with one 400 spike and one 5 dip.
      final s = <double>[2, 9, 50, 52, 48, 400, 51, 5, 49, 50, 50, 52];
      final v = robustMbps(s)!;
      expect(v, closeTo(50.1, 1.5));
      // A plain mean would be far off.
      final mean = s.skip(2).reduce((a, b) => a + b) / 10;
      expect((mean - 50).abs(), greaterThan(30));
    });
    test('short runs and nothing', () {
      expect(robustMbps(const <double>[]), isNull);
      expect(robustMbps(const <double>[1, 2]), isNull);
      expect(robustMbps(const <double>[1, 2, 30]), 30);
      expect(robustMbps(const <double>[1, 2, 30, 40]), 35);
      expect(robustMbps(const <double>[double.nan, 1, 10, 20, 30]), 20);
    });
  });

  group('SpeedTest', () {
    test('parallel connections, ~1 s samples, a robust result', () async {
      final hits = <String>[];
      final t = SpeedTest(
        client: () => MockClient.streaming((req, b) async {
          hits.add(req.url.host);
          return streaming().send(http.Request('GET', req.url));
        }),
        duration: const Duration(milliseconds: 1200),
        sampleEvery: const Duration(milliseconds: 100),
        connections: 3,
      );
      final mbps = await t.run();
      expect(mbps, isNotNull);
      // 3 x 50 kB / 20 ms = 7.5 MB/s = 60 Mbit/s (timer jitter aside).
      expect(mbps!, inInclusiveRange(15, 90));
      expect(hits.where((h) => h == 'speed.cloudflare.com').length, 3);
      expect(t.samples.length, inInclusiveRange(9, 13));
    });

    test('falls back to the next host', () async {
      final hits = <String>{};
      final t = SpeedTest(
        client: () => MockClient.streaming((req, b) async {
          hits.add(req.url.host);
          return streaming(down: {'speed.cloudflare.com'})
              .send(http.Request('GET', req.url));
        }),
        duration: const Duration(milliseconds: 800),
        sampleEvery: const Duration(milliseconds: 100),
      );
      expect(await t.run(), isNotNull);
      expect(
          hits,
          containsAll(
              <String>['speed.cloudflare.com', 'fsn1-speed.hetzner.com']));
    });

    test('all hosts down: null, quickly', () async {
      final t = SpeedTest(
        client: () => MockClient((_) async => http.Response('', 503)),
        duration: const Duration(seconds: 15),
      );
      final sw = Stopwatch()..start();
      expect(await t.run(), isNull);
      expect(sw.elapsed, lessThan(const Duration(seconds: 3)));
    });

    test('mobile cap: stops at maxBytes, asks for no more', () async {
      final asked = <String>[];
      final t = SpeedTest(
        client: () => MockClient.streaming((req, b) async {
          asked.add(req.url.query);
          return streaming().send(http.Request('GET', req.url));
        }),
        duration: const Duration(seconds: 15),
        sampleEvery: const Duration(milliseconds: 100),
        maxBytes: 2000000,
      );
      final sw = Stopwatch()..start();
      expect(await t.run(), isNotNull);
      expect(sw.elapsed, lessThan(const Duration(seconds: 3)));
      expect(t.bytes, lessThan(2000000 + 4 * 50000 + 1));
      expect(asked.first, 'bytes=2000000');
    });

    test('cancel (playback started): null', () async {
      final t =
          SpeedTest(client: streaming, duration: const Duration(seconds: 15));
      final f = t.run();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      t.cancel();
      expect(await f, isNull);
    });
  });

  group('SpeedTestService', () {
    late PlaybackPrefs prefs;
    late NetworkMeter meter;
    var net = const NetworkInfo('wifi');
    SpeedTestService svc({double? mbps = 40}) => SpeedTestService(
          prefs: prefs,
          meter: meter,
          network: () async => net,
          factory: ({int? maxBytes}) => FakeTest(mbps, maxBytes: maxBytes),
        );
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      prefs = PlaybackPrefs()..resetForTest();
      meter = NetworkMeter();
      net = const NetworkInfo('wifi');
      FakeTest.runs = 0;
      FakeTest.lastMax = null;
    });

    test('runs once per session, stores, feeds the meter', () async {
      final s = svc();
      final r = await s.maybeRun();
      expect(r!.mbps, 40);
      expect(r.networkType, 'wifi');
      expect(meter.linkKbps, 40000);
      expect(await s.maybeRun(), isNull, reason: 'fresh for this session');
      expect(FakeTest.runs, 1);
      final sp = await SharedPreferences.getInstance();
      expect(jsonDecode(sp.getString('fq_speed_test_v1')!)['mbps'], 40);
      // Wi-Fi -> mobile: again, capped at 25 MB.
      net = const NetworkInfo('cellular');
      expect(await s.maybeRun(), isNotNull);
      expect(FakeTest.lastMax, SpeedTestService.mobileMaxBytes);
      expect(s.result.value!.capped, isTrue);
    });

    test('a stored value from the last start is used until a new one',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'fq_speed_test_v1': jsonEncode(SpeedTestResult(
                mbps: 8,
                at: DateTime.now().subtract(const Duration(days: 1)),
                networkType: 'wifi')
            .toJson()),
      });
      final s = svc(mbps: null); // the new run fails
      await s.load();
      expect(meter.linkKbps, 8000);
      expect(s.due(net), isTrue, reason: 'older than this session');
      expect(await s.maybeRun(), isNull);
      expect(meter.linkKbps, 8000, reason: 'kept');
    });

    test('limit off: no baseline; mobile off: no test', () async {
      final s = svc();
      await s.maybeRun();
      await prefs.update((p) => p.limitQualityToConnection = false);
      expect(meter.linkKbps, isNull);
      await prefs.update((p) => p.limitQualityToConnection = true);
      expect(meter.linkKbps, 40000);
      await prefs.update((p) => p.speedTestOnMobile = false);
      net = const NetworkInfo('cellular');
      expect(await s.maybeRun(), isNull);
      expect(await s.maybeRun(force: true), isNotNull,
          reason: '"Test again" always runs');
    });

    test('never while playing', () async {
      final s = svc()..busy();
      expect(await s.maybeRun(force: true), isNull);
      s.idle();
      expect(await s.maybeRun(), isNotNull);
    });

    test('a slow torrent never pulls the measured link down', () {
      meter.baselineKbps = 40000;
      meter.recordTorrent(100000); // 0.8 Mbit/s
      expect(meter.linkKbps, 40000);
    });

    test('label EN', () {
      final now = DateTime(2026, 10, 25, 21);
      expect(
          speedTestLabel(
              SpeedTestResult(
                  mbps: 48.24,
                  at: DateTime(2026, 10, 25, 20, 5),
                  networkType: 'wifi'),
              now: now),
          'Measured speed: 48.2 Mbit/s (20:05)');
      expect(
          speedTestLabel(
              SpeedTestResult(
                  mbps: 250,
                  at: DateTime(2026, 10, 24, 9, 0),
                  networkType: 'wifi'),
              now: now),
          'Measured speed: 250 Mbit/s (24.10. 09:00)');
      expect(speedTestLabel(null), 'Not measured yet');
    });
  });

  group('Stream selection fits the measured speed', () {
    NetworkMeter at(int mbit) => NetworkMeter()..baselineKbps = mbit * 1000;

    test('1 MB/s (8 Mbit/s): never the 50 GB remux', () {
      final remux = torrentio(
          'Dune.Part.Two.2024.German.DL.2160p.UHD.BluRay.REMUX',
          size: '50 GB');
      final uhd = torrentio('Dune.Part.Two.2024.German.DL.2160p.WEB.H265',
          seeders: 5000, size: '18 GB');
      final hd = torrentio('Dune.Part.Two.2024.German.DL.1080p.WEB.H264',
          size: '4 GB');
      final cs = [remux, uhd, hd];
      expect(pickTitle(cs, de, meter: at(8)), contains('1080p'));
      // 50 Mbit/s carries the 4K WEB (18 GB / 100 min = 24 Mbit/s x 1.3).
      expect(pickTitle(cs, de, meter: at(50)), contains('2160p.WEB'));
      // Built-in (direct) streams: the link alone decides.
      final b4k = scraper('2160p', server: 'German');
      final b1080 = scraper('1080p', server: 'German');
      String? direct(NetworkMeter m) =>
          smartBest(rankCandidates([b4k, b1080], de), meter: m, prefs: de)
              ?.candidate
              .quality
              .height
              ?.toString();
      expect(direct(at(8)), '1080');
      expect(direct(at(60)), '2160');
    });

    test('app language first, best bitrate that fits, then English', () {
      final g4k =
          torrentio('Film.2024.German.DL.2160p.WEB.H265', size: '18 GB');
      final g720 =
          torrentio('Film.2024.German.DL.720p.WEB.x264', size: '1.5 GB');
      final e1080 = torrentio('Film.2024.1080p.WEB.H264', size: '4 GB');
      final cs = [g4k, e1080, g720];
      // 8 Mbit/s: the English 1080p would fit too, the German 720p wins.
      expect(pickTitle(cs, de, meter: at(8)), contains('German.DL.720p'));
      // Nothing German fits (1 Mbit/s): still German, the lightest.
      expect(pickTitle(cs, de, meter: at(1)), contains('German.DL.720p'));
      // English app: the English one.
      expect(pickTitle(cs, en, meter: at(8)), contains('Film.2024.1080p'));
    });

    test('no measurement: current behaviour (the best ranked)', () {
      final b4k = scraper('2160p', server: 'German');
      final b1080 = scraper('1080p', server: 'German');
      final ranked = rankCandidates([b4k, b1080], de);
      expect(
          smartBest(ranked, meter: NetworkMeter(), prefs: de)!.candidate, b4k);
      // The stored result: the limit applies at once.
      expect(
          smartBest(ranked,
                  meter: NetworkMeter()..baselineKbps = 8000, prefs: de)!
              .candidate,
          b1080);
    });

    test('upgrade only to a stream that still fits', () {
      final v = vixsrc();
      final gHeavy = torrentio('Film.2024.German.DL.2160p.BluRay.REMUX',
          seeders: 300, size: '50 GB');
      final gOk = torrentio('Film.2024.German.DL.1080p.WEB.H264',
          seeders: 300, size: '4 GB');
      final ranked = rankCandidates([v, gHeavy, gOk], de);
      final cur = ranked.firstWhere((r) => r.candidate == v);
      expect(pickUpgrade(ranked, cur, de, meter: at(10))!.candidate, gOk);
      expect(pickUpgrade(ranked, cur, de, meter: at(200))!.candidate, gHeavy);
      // Same language, higher tier: the 4K WEB does not fit 10 Mbit/s.
      final b720 = scraper('720p', server: 'German');
      final g4k = torrentio('Film.2024.German.DL.2160p.WEB.H265',
          seeders: 5000, size: '18 GB');
      final r2 = rankCandidates([b720, g4k], de);
      final cur2 = r2.firstWhere((r) => r.candidate == b720);
      expect(pickUpgrade(r2, cur2, de, meter: at(10)), isNull);
      expect(pickUpgrade(r2, cur2, de, meter: at(60))!.candidate, g4k);
    });
  });

  group('Settings', () {
    tearDown(() {
      AppLanguage.current = 'en';
      SpeedTestService.instance.resetForTest();
    });
    for (final lang in const <String>['en', 'de']) {
      testWidgets('measured speed, Test again, limit toggle ($lang)',
          (tester) async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        AppLanguage.current = lang;
        tester.view.physicalSize = const Size(1080, 2400);
        tester.view.devicePixelRatio = 2.6;
        addTearDown(tester.view.reset);
        final prefs = PlaybackPrefs()..resetForTest();
        SpeedTestService.instance.result.value = SpeedTestResult(
            mbps: 48.2, at: DateTime.now(), networkType: 'wifi');
        await tester.pumpWidget(app(SourcesSettingsScreen(prefs: prefs)));
        await tester.pump();
        final row = find.byKey(const ValueKey<String>('pref-speed-test'));
        await tester.scrollUntilVisible(row, 200,
            scrollable: find.byType(Scrollable).first);
        expect(
            find.textContaining(lang == 'de'
                ? 'Gemessene Geschwindigkeit: 48,2 Mbit/s'
                : 'Measured speed: 48.2 Mbit/s'),
            findsOneWidget);
        expect(find.text(lang == 'de' ? 'Erneut testen' : 'Test again'),
            findsOneWidget);
        expect(
            find.text(lang == 'de'
                ? 'Qualität an meine Verbindung anpassen'
                : 'Limit quality to my connection'),
            findsOneWidget);
        final toggle =
            find.byKey(const ValueKey<String>('pref-limit-connection'));
        await tester.ensureVisible(toggle);
        await tester.pump();
        await tester.tap(toggle);
        await tester.pump();
        expect(prefs.limitQualityToConnection, isFalse);
      });
    }
  });
}
