import 'dart:convert';
import 'dart:io';

import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/controllers/live_tv_database_controller.dart';
import 'package:flixquest/screens/common/live_tv_screen.dart';
import 'package:flixquest/services/free_tv_service.dart';
import 'package:flixquest/services/live_tv_service.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';

const _xml = '''<?xml version="1.0" encoding="UTF-8"?>
<tv>
  <channel id="Das.Erste.de"><display-name>Das Erste</display-name></channel>
  <programme start="20261025170000 +0000" stop="20261025180000 +0000" channel="Das.Erste.de">
    <title lang="de">Sportschau</title>
  </programme>
  <programme start="20261025180000 +0000" stop="20261025181500 +0000" channel="Das.Erste.de">
    <title lang="de">Tagesschau</title>
  </programme>
  <programme start="20261025181500 +0000" stop="20261025194500 +0000" channel="Das.Erste.de">
    <title lang="de">Tatort</title>
    <sub-title lang="de">Rot &amp; Schwarz</sub-title>
  </programme>
  <programme start="20261025190000 +0100" stop="20261025200000 +0100" channel="France.24.(engl.).de">
    <title lang="de">News</title>
  </programme>
  <programme start="20261025180000 +0000" stop="20261025190000 +0000" channel="Other.de">
    <title lang="de">Skip me</title>
  </programme>
</tv>''';

const _de = FreeTvChannel(
    id: 'daserste',
    name: 'Das Erste',
    language: 'de',
    group: FreeTvGroup.national,
    epgId: 'Das.Erste.de',
    urls: ['https://a.test/de.m3u8', 'https://a.test/int.m3u8']);
const _en = FreeTvChannel(
    id: 'france24-en',
    name: 'France 24 English',
    language: 'en',
    group: FreeTvGroup.english,
    epgId: 'France.24.(engl.).de',
    urls: ['https://b.test/master.m3u8']);

final _now = DateTime.utc(2026, 10, 25, 18, 5);

http.Response _playlist() => http.Response('#EXTM3U\n#EXT-X-VERSION:3\n', 200);

void main() {
  setUpAll(() async {
    dotenv.testLoad(fileInput: 'TMDB_API_KEY=key\nFLIXQUEST_API_URL=');
  });

  setUp(() async {
    AppLanguage.current = 'en';
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
  });

  group('XMLTV', () {
    test('parses times with offsets', () {
      expect(parseXmltvTime('20261025180000 +0000'),
          DateTime.utc(2026, 10, 25, 18));
      expect(parseXmltvTime('20261025180000 +0100'),
          DateTime.utc(2026, 10, 25, 17));
      expect(parseXmltvTime('20261025180000'), DateTime.utc(2026, 10, 25, 18));
      expect(parseXmltvTime('nonsense'), isNull);
    });

    test('keeps wanted channels in the window, unescapes text', () {
      final list = parseXmltv(_xml,
          channelIds: {'Das.Erste.de', 'France.24.(engl.).de'},
          from: _now,
          until: _now.add(const Duration(hours: 36)));
      expect(list.map((p) => p.title), isNot(contains('Skip me')));
      // Sportschau ended at 18:00 UTC, before now.
      expect(list.map((p) => p.title),
          containsAll(<String>['Tagesschau', 'Tatort', 'News']));
      final tatort = list.firstWhere((p) => p.title == 'Tatort');
      expect(tatort.displayTitle, 'Tatort – Rot & Schwarz');
      expect(list.where((p) => p.title == 'Sportschau'), isEmpty);
    });

    test('now/next and one guide section per channel', () {
      final programmes = parseXmltv(_xml,
          channelIds: {'Das.Erste.de', 'France.24.(engl.).de'},
          from: _now,
          until: _now.add(const Duration(hours: 36)));
      final built = buildFreeTvCatalog([_de, _en], programmes, _now, 'de');
      final erste = built.channels.first;
      expect(erste.nowPlaying, 'Tagesschau');
      expect(erste.nextUp, 'Tatort – Rot & Schwarz');
      expect(erste.categories, ['Öffentlich-rechtlich']);
      expect(built.epg.days, hasLength(1));
      expect(built.epg.days.single.categories.map((c) => c.name),
          ['Das Erste', 'France 24 English']);
      // Cached guide read back later: now/next move on.
      final later = refreshNowNext(
          built.channels, built.epg, DateTime.utc(2026, 10, 25, 18, 30));
      expect(later.first.nowPlaying, 'Tatort – Rot & Schwarz');
    });
  });

  test('app language first, then English', () {
    const fr = FreeTvChannel(
        id: 'x',
        name: 'X',
        language: 'fr',
        group: FreeTvGroup.national,
        urls: ['https://x.test']);
    expect(orderFreeTvChannels([_en, fr, _de], 'de').map((c) => c.id),
        ['daserste', 'france24-en', 'x']);
    expect(orderFreeTvChannels([_de, fr, _en], 'en').map((c) => c.id),
        ['france24-en', 'daserste', 'x']);
    // The real list: German first when the app is German.
    final real = orderFreeTvChannels(freeTvChannels, 'de');
    expect(real.first.language, 'de');
    expect(real.last.language, 'en');
    expect(orderFreeTvChannels(freeTvChannels, 'en').first.language, 'en');
  });

  test('curated list is official HTTPS HLS only, no duplicates', () {
    final ids = <String>{};
    for (final c in freeTvChannels) {
      expect(ids.add(c.id), isTrue, reason: c.id);
      expect(c.urls, isNotEmpty);
      for (final u in c.urls) {
        expect(u, startsWith('https://'));
        expect(u, contains('.m3u8'));
      }
    }
  });

  group('streams', () {
    test('falls over to the next official URL', () async {
      final service = FreeTvService(
        channels: [_de],
        client: MockClient((r) async =>
            r.url.path == '/de.m3u8' ? http.Response('', 403) : _playlist()),
      );
      final stream = await service.getStream('daserste');
      expect(stream.url, 'https://a.test/int.m3u8');
      expect(stream.mediaType, 'hls');
    });

    test('all geo-blocked → clear Germany-only message', () async {
      final service = FreeTvService(
        channels: [_de],
        client: MockClient((r) async => http.Response('Forbidden', 403)),
      );
      final error = await service
          .getStream('daserste')
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect(error, isA<DaddyLiveException>());
      expect((error as DaddyLiveException).kind, LiveTvFailure.geoBlocked);
      expect(friendlyLiveTvError(error), contains('Germany'));
      AppLanguage.current = 'de';
      expect(friendlyLiveTvError(error), contains('Deutschland'));
    });

    test('offline → connection message', () async {
      final service = FreeTvService(
        channels: [_de],
        client: MockClient(
            (r) async => throw const SocketException('Failed host lookup')),
      );
      final error = await service
          .getStream('daserste')
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect((error as DaddyLiveException).kind, LiveTvFailure.network);
      expect(friendlyLiveTvError(error), contains('internet connection'));
    });

    test('a 200 that is not a playlist is rejected', () async {
      final service = FreeTvService(
        channels: [_en],
        client: MockClient((r) async => http.Response('<html>', 200)),
      );
      expect(
          service.getStream('france24-en'), throwsA(isA<DaddyLiveException>()));
    });
  });

  group('catalog', () {
    MockClient guide(int status) => MockClient((r) async {
          if (r.url.path.endsWith('.xml.gz')) {
            return status == 200
                ? http.Response.bytes(
                    GZipCodec().encode(utf8.encode(_xml)), 200)
                : http.Response('', status);
          }
          return _playlist();
        });

    test('gzip guide → channels with now/next, cached', () async {
      final service = FreeTvService(
          channels: [_en, _de],
          language: 'de',
          clock: () => _now,
          client: guide(200));
      final db = LiveTVDatabaseController(namespace: 'freetv_test');
      final catalog = await loadFreeTvCatalog(service, db, clock: () => _now);
      expect(catalog.channels.first.id, 'daserste');
      expect(catalog.channels.first.nowPlaying, 'Tagesschau');
      expect(catalog.epg.days, isNotEmpty);
      expect((await db.getCachedEpg())!.days, isNotEmpty);
      // Second load comes from the cache, no network needed.
      final offline = FreeTvService(
          channels: [_en, _de],
          language: 'de',
          client: MockClient((r) async => throw const SocketException('x')));
      final again = await loadFreeTvCatalog(offline, db, clock: () => _now);
      expect(again.channels.first.nowPlaying, 'Tagesschau');
    });

    test('guide down → channels still listed, guide empty', () async {
      final service = FreeTvService(
          channels: [_de, _en], clock: () => _now, client: guide(500));
      final catalog = await loadFreeTvCatalog(
          service, LiveTVDatabaseController(namespace: 'freetv_test2'),
          clock: () => _now);
      expect(catalog.channels, hasLength(2));
      expect(catalog.epg.days, isEmpty);
    });
  });

  for (final lang in <String>['en', 'de']) {
    for (final design in <AppDesign>[AppDesign.classic, AppDesign.netflix]) {
      testWidgets('[$lang/${design.id}] channels list, guide error + retry',
          (tester) async {
        await EasyLocalization.ensureInitialized();
        AppLanguage.current = lang;
        final service = FreeTvService(
          channels: [_en, _de],
          language: lang,
          client: MockClient((r) async => http.Response('', 500)),
        );
        await tester.pumpWidget(testApp(design, ChannelList(service: service),
            locale: Locale(lang)));
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 300)));
        await settle(tester);
        expect(find.text('Das Erste'), findsWidgets);
        expect(find.text('France 24 English'), findsWidgets);
        // App language first: in German the German channel is on top.
        double order(String t) {
          final o = tester.getTopLeft(find.text(t).first);
          return o.dy * 10000 + o.dx;
        }

        final erste = order('Das Erste');
        final f24 = order('France 24 English');
        expect(erste < f24, lang == 'de');
        await tester
            .tap(find.text(lang == 'de' ? 'Programm' : 'Schedule').first);
        await settle(tester);
        expect(
            find.textContaining(lang == 'de'
                ? 'Das Programm konnte nicht geladen werden'
                : 'programme guide couldn’t be loaded'),
            findsOneWidget);
        expect(find.text(lang == 'de' ? 'Aktualisieren' : 'Refresh'),
            findsWidgets);
        await tester.pumpWidget(const SizedBox());
        await settle(tester);
      });
    }
  }
}
