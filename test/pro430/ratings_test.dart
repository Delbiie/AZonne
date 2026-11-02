import 'dart:io';
import 'dart:convert';

import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/mobile/widgets/design_parts.dart';
import 'package:flixquest/ratings/rating_strip.dart';
import 'package:flixquest/ratings/ratings.dart';
import 'package:flixquest/ratings/ratings_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support.dart';

MediaItem _item(int id, {double rating = 7.8, String title = 'Title'}) =>
    MediaItem(
      kind: MediaKind.movie,
      id: id,
      title: title,
      overview: '',
      posterPath: null,
      backdropPath: null,
      rating: rating,
      releaseDate: '2008-07-16',
    );

Map<String, Object?> _binding(String tmdb,
        {String? imdb, String? reviewer, String? score, String? when}) =>
    <String, Object?>{
      'tmdb': <String, String>{'type': 'literal', 'value': tmdb},
      if (imdb != null) 'imdb': <String, String>{'value': imdb},
      if (reviewer != null)
        'reviewer': <String, String>{
          'value': 'http://www.wikidata.org/entity/$reviewer'
        },
      if (score != null) 'score': <String, String>{'value': score},
      if (when != null) 'when': <String, String>{'value': when},
    };

Future<void> _fonts() async {
  await loadTestFonts();
  Future<void> load(String family, String file) async {
    final l = FontLoader(family)
      ..addFont(Future<ByteData>.value(
          ByteData.view(File('assets/fonts/$file').readAsBytesSync().buffer)));
    await l.load();
  }

  await load('FigtreeBold', 'Figtree/Figtree-Bold.ttf');
  await load('FigtreeSB', 'Figtree/Figtree-SemiBold.ttf');
  await load('Figtree', 'Figtree/Figtree-Regular.ttf');
}

void main() {
  group('parsing', () {
    test('Tomatometer only from percentages', () {
      expect(parseRtScore('94%'), 94);
      expect(parseRtScore(' 100 % '), 100);
      expect(parseRtScore('8.6/10'), isNull);
      expect(parseRtScore('140%'), isNull);
    });
    test('Metascore from x/100', () {
      expect(parseMetascore('85/100'), 85);
      expect(parseMetascore('85'), isNull);
      expect(parseMetascore('8.5/10'), isNull);
    });
  });

  group('RatingsService', () {
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    test('one Wikidata query per batch, Cinemeta per IMDb id, cached',
        () async {
      final queries = <String>[];
      final client = MockClient((req) async {
        if (req.url.host == 'query.wikidata.org') {
          final q = req.url.queryParameters['query']!;
          queries.add(q);
          expect(req.headers['Accept'], contains('sparql-results+json'));
          expect(q, contains('wdt:P4947'));
          return http.Response(
              jsonEncode(<String, Object?>{
                'results': <String, Object?>{
                  'bindings': <Object?>[
                    _binding('155',
                        imdb: 'tt0468569',
                        reviewer: 'Q105584',
                        score: '94%',
                        when: '2020-01-01T00:00:00Z'),
                    _binding('155',
                        imdb: 'tt0468569',
                        reviewer: 'Q105584',
                        score: '8.6/10'),
                    _binding('155',
                        imdb: 'tt0468569',
                        reviewer: 'Q105584',
                        score: '93%',
                        when: '2012-01-01T00:00:00Z'),
                    _binding('155',
                        imdb: 'tt0468569',
                        reviewer: 'Q150248',
                        score: '84/100'),
                    _binding('550', imdb: 'tt0137523'),
                  ],
                },
              }),
              200);
        }
        if (req.url.host == 'v3-cinemeta.strem.io') {
          expect(req.url.path, startsWith('/meta/movie/tt'));
          final rating = req.url.path.contains('tt0468569') ? '9.1' : '8.8';
          return http.Response(
              jsonEncode(<String, Object?>{
                'meta': <String, Object?>{'imdbRating': rating}
              }),
              200);
        }
        return http.Response('', 404);
      });
      final svc = RatingsService(client: client, online: true);
      var notified = 0;
      svc.addListener(() => notified++);
      final early = svc.ratingsFor(_item(155, rating: 8.5));
      expect(early.tmdb, 8.5);
      expect(early.imdb, isNull);
      svc.ratingsFor(_item(550));
      await svc.flush();
      expect(queries, hasLength(1));
      expect(queries.single, contains('"155" "550"'));
      final r = svc.ratingsFor(_item(155, rating: 8.5));
      expect(r.imdb, 9.1);
      expect(r.rottenTomatoes, 94, reason: 'latest Tomatometer wins');
      expect(r.metacritic, 84);
      expect(r.tmdb, 8.5);
      expect(svc.ratingsFor(_item(550)).imdb, 8.8);
      expect(svc.ratingsFor(_item(550)).rottenTomatoes, isNull);
      expect(notified, 1);
      await svc.flush();
      expect(svc.requests['wikidata'], 1, reason: 'fresh entries are reused');
    });

    test('batches of 40 titles per query', () async {
      var wikidata = 0;
      final svc = RatingsService(
          online: true,
          client: MockClient((req) async {
            if (req.url.host == 'query.wikidata.org') wikidata++;
            return http.Response('{"results":{"bindings":[]}}', 200);
          }));
      for (var i = 1; i <= 90; i++) {
        svc.ratingsFor(_item(i));
      }
      await svc.flush();
      expect(wikidata, 3);
    });

    test('offline under flutter test unless asked', () async {
      final svc = RatingsService(
          client: MockClient((_) async => fail('no network expected')));
      expect(svc.online, isFalse);
      svc.ratingsFor(_item(1));
      await svc.flush();
    });

    test('a failed lookup leaves TMDB and retries later', () async {
      final svc = RatingsService(
          online: true,
          client: MockClient((_) async => http.Response('busy', 429)));
      svc.ratingsFor(_item(7));
      await svc.flush();
      expect(svc.ratingsFor(_item(7, rating: 6)).tmdb, 6);
      await svc.flush();
      expect(svc.requests['wikidata'], 1, reason: 'backs off, no retry storm');
    });
  });

  group('RatingsPrefs', () {
    test('defaults, persistence and the cap', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final p = RatingsPrefs();
      expect(p.shown, <RatingSource>[
        RatingSource.imdb,
        RatingSource.rottenTomatoes,
        RatingSource.tmdb
      ]);
      await p.update((p) => p.shown = <RatingSource>[
            RatingSource.metacritic,
            RatingSource.imdb,
            RatingSource.tmdb,
            RatingSource.rottenTomatoes,
          ]);
      expect(p.shown, hasLength(3));
      await p.update((p) => p.onCards = false);
      final q = RatingsPrefs();
      await q.load();
      expect(q.onCards, isFalse);
      expect(q.shown.first, RatingSource.metacritic);
      expect(q.shows(RatingSource.imdb), isFalse);
    });
  });

  group('RatingStrip', () {
    late RatingsService svc;
    late RatingsPrefs prefs;
    setUp(() {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      svc = RatingsService(online: false)
        ..seed(MediaKind.movie, 155,
            const TitleRatings(imdb: 9.1, rottenTomatoes: 94, metacritic: 84));
      prefs = RatingsPrefs();
    });

    testWidgets('shows the chosen ratings in order', (tester) async {
      await tester.pumpWidget(testApp(Center(
          child: RatingStrip(
              item: _item(155, rating: 8.5), service: svc, prefs: prefs))));
      expect(find.text('9.1'), findsOneWidget);
      expect(find.text('94%'), findsOneWidget);
      expect(find.text('85%'), findsOneWidget, reason: 'TMDB 8.5 → 85%');
      expect(find.text('84'), findsNothing, reason: 'Metacritic not chosen');
      await prefs
          .update((p) => p.shown = <RatingSource>[RatingSource.metacritic]);
      await tester.pump();
      expect(find.text('84'), findsOneWidget);
      expect(find.text('9.1'), findsNothing);
      await prefs.update((p) => p.onCards = false);
      await tester.pump();
      expect(find.byType(Text), findsNothing);
    });

    testWidgets('only TMDB for an unknown title, nothing when unrated',
        (tester) async {
      await tester.pumpWidget(testApp(Column(children: <Widget>[
        RatingStrip(item: _item(9, rating: 6.4), service: svc, prefs: prefs),
        RatingStrip(item: _item(10, rating: 0), service: svc, prefs: prefs),
      ])));
      expect(find.text('64%'), findsOneWidget);
      expect(find.text('TMDB'), findsOneWidget);
      expect(find.byType(Text), findsNWidgets(2), reason: 'value + mark');
    });

    test('look per design', () {
      expect(RatingLook.of(AppDesign.netflix), RatingLook.netflix);
      expect(RatingLook.of(AppDesign.prime), RatingLook.prime);
      expect(RatingLook.of(AppDesign.apple), RatingLook.apple);
      expect(RatingLook.of(AppDesign.disney), RatingLook.disney);
      expect(RatingLook.of(AppDesign.classic), RatingLook.classic);
    });
  });

  testWidgets('settings pick up to three ratings', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = RatingsPrefs();
    await tester.pumpWidget(testApp(RatingsSettingsScreen(prefs: prefs)));
    final mc = find.byKey(const ValueKey<String>('ratings-metacritic'));
    expect(tester.widget<CheckboxListTile>(mc).enabled, isFalse,
        reason: 'three already chosen');
    await tester.tap(find.byKey(const ValueKey<String>('ratings-tmdb')));
    await tester.pump();
    expect(tester.widget<CheckboxListTile>(mc).enabled, isTrue);
    await tester.tap(mc);
    await tester.pump();
    expect(prefs.shown.last, RatingSource.metacritic);
    expect(RatingsSettingsScreen.summary(prefs), 'IMDb · RT · MC');
    await tester.tap(find.byKey(const ValueKey<String>('ratings-on-cards')));
    await tester.pump();
    expect(prefs.onCards, isFalse);
    expect(RatingsSettingsScreen.summary(prefs), 'Posters only');
    await shot430('item1_ratings_settings');
  });

  group('goldens per design', () {
    setUpAll(_fonts);
    final prefsAll = RatingsPrefs()
      ..shown = <RatingSource>[
        RatingSource.imdb,
        RatingSource.rottenTomatoes,
        RatingSource.metacritic,
      ];
    for (final design in <AppDesign>[
      AppDesign.classic,
      AppDesign.netflix,
      AppDesign.prime,
      AppDesign.apple,
      AppDesign.disney,
    ]) {
      testWidgets('ratings on ${design.id}', (tester) async {
        phoneView(tester);
        SharedPreferences.setMockInitialValues(<String, Object>{});
        final old = RatingsService.instance;
        final oldPrefs = RatingsPrefs.instance.shown;
        addTearDown(() {
          RatingsService.instance = old;
          RatingsPrefs.instance.shown = oldPrefs;
        });
        RatingsService.instance = RatingsService(online: false)
          ..seed(MediaKind.movie, 155,
              const TitleRatings(imdb: 9.1, rottenTomatoes: 94, metacritic: 84))
          ..seed(MediaKind.movie, 550,
              const TitleRatings(imdb: 8.8, rottenTomatoes: 41, metacritic: 67))
          ..seed(
              MediaKind.movie,
              680,
              const TitleRatings(
                  imdb: 8.9, rottenTomatoes: 92, metacritic: 35));
        RatingsPrefs.instance.shown = <RatingSource>[
          RatingSource.imdb,
          RatingSource.rottenTomatoes,
          RatingSource.tmdb,
        ];
        Widget plate(Widget child) => Container(
              padding: const EdgeInsets.all(14),
              decoration: const BoxDecoration(
                gradient: LinearGradient(colors: <Color>[
                  Color(0xFF3A4A5C),
                  Color(0xFF1B2433),
                  Color(0xFF5C3A2E)
                ]),
              ),
              child: Align(alignment: Alignment.centerLeft, child: child),
            );
        await tester.pumpWidget(testApp(DesignScope(
          design: design,
          child: Scaffold(
            backgroundColor: const Color(0xFF101114),
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: <Widget>[
                Text('${design.label}: wide cards',
                    style: const TextStyle(color: Colors.white70)),
                const SizedBox(height: 8),
                Row(children: <Widget>[
                  LandscapeCard(
                      item: _item(155, rating: 8.5, title: 'The Dark Knight'),
                      width: 180),
                  const SizedBox(width: 10),
                  LandscapeCard(
                      item: _item(550, rating: 8.4, title: 'Fight Club'),
                      width: 180,
                      badge: 'NEW'),
                ]),
                const SizedBox(height: 16),
                const Text('Top 10', style: TextStyle(color: Colors.white70)),
                const SizedBox(height: 8),
                LandscapeCard(
                  item: _item(680, rating: 8.5, title: 'Pulp Fiction'),
                  width: 220,
                  showTitle: false,
                  overlay: const TopTenRibbon(rank: 3),
                ),
                const SizedBox(height: 16),
                const Text('Hero / billboard line',
                    style: TextStyle(color: Colors.white70)),
                const SizedBox(height: 8),
                plate(Row(children: <Widget>[
                  RatingStrip(item: _item(155, rating: 8.5), gapAfter: 8),
                  const Flexible(
                      child: Text('Action  •  Crime  •  Drama',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Colors.white))),
                ])),
                const SizedBox(height: 10),
                plate(RatingStrip(
                    item: _item(550, rating: 8.4), prefs: prefsAll)),
                const SizedBox(height: 10),
                plate(RatingStrip(
                    item: _item(680, rating: 8.5), prefs: prefsAll)),
              ],
            ),
          ),
        )));
        await tester.pump();
        expect(find.text('9.1'), findsWidgets);
        await shot430('item1_ratings_${design.id}');
      });
    }
  });
}
