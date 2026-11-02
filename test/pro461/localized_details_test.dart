// 4.6.1: details text in the app language (not the device locale), English
// per field when TMDB has no translation.
import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/api/endpoints.dart';
import 'package:flixquest/catalog/details_play.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/catalog/title_details_source.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/functions/tmdb_localize.dart';
import 'package:flixquest/mobile/screens/title_details_screen.dart';
import 'package:flixquest/models/external_id_lookup.dart';
import 'package:flixquest/models/movie.dart';
import 'package:flixquest/models/tv.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';

const _germanOverview =
    'Harry erfährt an seinem elften Geburtstag, dass er ein Zauberer ist, '
    'und kommt nach Hogwarts.';
const _englishOverview =
    'Harry Potter has lived under the stairs at his aunt and uncle\'s house.';

Map<String, dynamic> _deMovieJson({String overview = '', String tagline = ''}) =>
    <String, dynamic>{
      'id': 671,
      'title': 'Harry Potter und der Stein der Weisen',
      'overview': overview,
      'tagline': tagline,
      'translations': <String, dynamic>{
        'translations': <dynamic>[
          <String, dynamic>{
            'iso_639_1': 'en',
            'iso_3166_1': 'GB',
            'data': <String, dynamic>{'overview': 'GB text', 'tagline': ''},
          },
          <String, dynamic>{
            'iso_639_1': 'en',
            'iso_3166_1': 'US',
            'data': <String, dynamic>{
              'overview': _englishOverview,
              'tagline': 'Let the magic begin.',
              'title': "Harry Potter and the Philosopher's Stone",
            },
          },
          <String, dynamic>{
            'iso_639_1': 'de',
            'iso_3166_1': 'DE',
            'data': <String, dynamic>{'overview': overview},
          },
        ],
      },
    };

/// TMDB answered in German; the item arrived with English add-on text.
class _GermanDetails extends FakeDetails {
  @override
  Future<MovieDetails> movie(int id) async => MovieDetails.fromJson(
      applyEnglishFallback(_deMovieJson(overview: _germanOverview)));
}

MediaItem _englishAddonItem() => const MediaItem(
      kind: MediaKind.movie,
      id: 671,
      title: "Harry Potter and the Philosopher's Stone",
      overview: _englishOverview,
      posterPath: null,
      backdropPath: null,
      rating: 7.9,
      releaseDate: '2001',
    );

void main() {
  group('tmdbLanguage', () {
    test('maps the app-language setting to a TMDB language', () {
      expect(tmdbLanguage('de'), 'de-DE');
      expect(tmdbLanguage('en'), 'en-US');
      expect(tmdbLanguage('pt-BR'), 'pt-BR');
      expect(tmdbLanguage(''), 'en-US');
      expect(isEnglish(tmdbLanguage('en')), isTrue);
      expect(isEnglish(tmdbLanguage('de')), isFalse);
    });
  });

  group('applyEnglishFallback', () {
    test('keeps German text when it exists', () {
      final json = applyEnglishFallback(
          _deMovieJson(overview: _germanOverview, tagline: 'Magie!'));
      expect(json['overview'], _germanOverview);
      expect(json['tagline'], 'Magie!');
      expect(json['title'], 'Harry Potter und der Stein der Weisen');
    });

    test('fills each empty field from en-US, not en-GB', () {
      final d = MovieDetails.fromJson(applyEnglishFallback(_deMovieJson()));
      expect(d.overview, _englishOverview);
      expect(d.tagline, 'Let the magic begin.');
      expect(d.title, 'Harry Potter und der Stein der Weisen');
    });

    test('series name and overview fall back per field', () {
      final d = TVDetails.fromJson(applyEnglishFallback(<String, dynamic>{
        'name': '',
        'overview': 'Deutsch',
        'translations': <String, dynamic>{
          'translations': <dynamic>[
            <String, dynamic>{
              'iso_639_1': 'en',
              'iso_3166_1': 'US',
              'data': <String, dynamic>{'name': 'Dark', 'overview': 'English'},
            },
          ],
        },
      }));
      expect(d.name, 'Dark');
      expect(d.overview, 'Deutsch');
    });

    test('no translations: untouched', () {
      final json = applyEnglishFallback(<String, dynamic>{'overview': ''});
      expect(json['overview'], '');
    });
  });

  group('episodes', () {
    test('placeholder names are recognised', () {
      expect(isGenericEpisodeName('Folge 5'), isTrue);
      expect(isGenericEpisodeName('Episode 12'), isTrue);
      expect(isGenericEpisodeName(''), isTrue);
      expect(isGenericEpisodeName('Geheimnisse'), isFalse);
    });

    test('merge: German wins, English fills the gaps per episode', () {
      final de = <EpisodeList>[
        EpisodeList(episodeNumber: 1, name: 'Geheimnisse', overview: 'Deutsch'),
        EpisodeList(episodeNumber: 2, name: 'Folge 2', overview: ''),
        EpisodeList(episodeNumber: 3, name: 'Folge 3', overview: 'Nur DE'),
      ];
      final en = <EpisodeList>[
        EpisodeList(episodeNumber: 1, name: 'Secrets', overview: 'English 1'),
        EpisodeList(episodeNumber: 2, name: 'Lies', overview: 'English 2'),
        EpisodeList(episodeNumber: 3, name: 'Episode 3', overview: 'English 3'),
      ];
      expect(needsEpisodeFallback(de), isTrue);
      final merged = mergeEpisodeFallback(de, en);
      expect(merged.map((e) => e.name),
          <String>['Geheimnisse', 'Lies', 'Folge 3']);
      expect(merged.map((e) => e.overview),
          <String>['Deutsch', 'English 2', 'Nur DE']);
      expect(needsEpisodeFallback(<EpisodeList>[merged.first]), isFalse);
    });
  });

  group('endpoints', () {
    setUpAll(() => dotenv.testLoad(fileInput: 'TMDB_API_KEY=key'));
    test('ask for translations outside English, keyed by language', () {
      expect(Endpoints.movieDetailsUrl(1, 'de-DE'),
          allOf(contains('language=de-DE'),
              contains('append_to_response=translations')));
      expect(Endpoints.tvDetailsUrl(1, 'de-DE'),
          contains('append_to_response=translations'));
      expect(Endpoints.getSeasonDetails(1, 1, 'de-DE'),
          contains('append_to_response=translations'));
      expect(Endpoints.movieDetailsUrl(1, 'en-US'),
          isNot(contains('append_to_response')));
    });
  });

  test('IMDb lookup keeps the localized overview (add-on titles)', () {
    final found = ExternalIdLookup.fromJson(<String, dynamic>{
      'movie_results': <dynamic>[
        <String, dynamic>{'id': 671, 'title': 'HP', 'overview': _germanOverview}
      ],
    });
    expect(found.movie!.overview, _germanOverview);
    expect(pickText(found.movie!.overview, _englishOverview), _germanOverview);
    expect(pickText('', _englishOverview), _englishOverview);
  });

  group('details screen', () {
    setUpAll(() async {
      dotenv.testLoad(
          fileInput: 'TMDB_API_KEY=key\nFLIXQUEST_API_URL=https://x.invalid');
      await loadTestFonts();
      FallbackImage.offline = true;
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      sharedPrefsSingleton = await SharedPreferences.getInstance();
      await EasyLocalization.ensureInitialized();
      await addonStore.load();
      for (final a in List<InstalledAddon>.of(addonStore.all)) {
        await addonStore.remove(a.key);
      }
    });

    tearDown(() => DesignHost.apply(AppDesign.classic));

    Future<void> pump(WidgetTester tester, TitleDetailsSource source) async {
      final design =
          AppDesign.presets.firstWhere((d) => d.kind == DesignKind.netflix);
      tester.view.physicalSize = const Size(393 * 2, 852 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await addonStore.chooseDesign(
          DesignPresets.addonJson(design), DesignPresets.keys);
      DesignHost.apply(design);
      await tester.pumpWidget(testApp(
        design,
        TitleDetailsScreen(
          item: _englishAddonItem(),
          source: source,
          history: const WatchHistory(),
          showTitleLogos: false,
          now: () => DateTime(2026, 10, 25),
        ),
        locale: const Locale('de'),
      ));
      await settle(tester);
    }

    testWidgets('shows the German TMDB overview and title, not the English '
        'add-on text', (tester) async {
      await pump(tester, _GermanDetails());
      expect(find.text(_germanOverview), findsOneWidget);
      expect(find.text(_englishOverview), findsNothing);
      expect(find.text('Harry Potter und der Stein der Weisen'), findsWidgets);
    });

    // 4.7.0 item L: a TMDB title never shows text stored in another
    // language; with no German or English TMDB overview the synopsis is
    // left out rather than showing the stored English add-on text.
    testWidgets('without a TMDB overview, the stored text of a TMDB title '
        'is not shown', (tester) async {
      await pump(tester, FakeDetails());
      expect(find.text(_englishOverview), findsNothing);
    });

    testWidgets('screenshot: German overview', (tester) async {
      await pump(tester, _GermanDetails());
      await expectLater(find.byType(MaterialApp),
          matchesGoldenFile('goldens/german_overview_netflix_de.png'));
    });
  });
}
