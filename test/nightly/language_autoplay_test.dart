import 'package:flixquest/addons/addon_language.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_gatherer.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/source_search.dart';
import 'package:flixquest/sources/stream_quality.dart';
import 'package:flutter_test/flutter_test.dart';

RankingPrefs _prefs() => const RankingPrefs(
      preferredLanguages: <String>['de'],
      originalLanguage: 'en',
    );

SourceCandidate _stream(String title, {String? description}) =>
    SourceCandidate.addon(StremioStream(
      url: 'https://cdn.test/film.mkv',
      name: 'Addon',
      title: title,
      description: description,
      addonName: 'Addon',
    ));

void main() {
  group('parseStreamQuality language evidence', () {
    test('subtitle-only tags never count as a German dub', () {
      final gerSub = parseStreamQuality(title: 'Film.2024.GerSub.Eng.1080p.WEB-DL');
      expect(gerSub.languages, contains('en'));
      expect(gerSub.languages, isNot(contains('de')));

      final omu = parseStreamQuality(title: 'Film.2024.OmU.Eng.1080p.WEB-DL');
      expect(omu.languages, isNot(contains('de')));
    });

    test('a "Subtitles: German" line is not audio evidence', () {
      final q = parseStreamQuality(
        title: 'Film.2024.1080p.Eng.WEB-DL',
        description: 'Subtitles: German',
      );
      expect(q.languages, contains('en'));
      expect(q.languages, isNot(contains('de')));
    });

    test('German dub markers still register', () {
      for (final title in <String>[
        'Film.2024.1080p.German.DL.WEB-DL',
        'Film.2024.1080p.AC3D.WEB-DL',
        'Film.2024.1080p.Deutsch.WEB-DL',
      ]) {
        expect(parseStreamQuality(title: title).languages, contains('de'),
            reason: title);
      }
    });

    test('Usenet is recognised from the URL and the release tags', () {
      expect(parseStreamQuality(url: 'https://index.test/api?t=get&id=1.nzb').isUsenet,
          isTrue);
      expect(parseStreamQuality(title: '[TB Usenet] Film 2024 1080p').isUsenet,
          isTrue);
      expect(parseStreamQuality(title: 'Film 2024 1080p WEB-DL').isUsenet, isFalse);
    });
  });

  group('Torrentio language configuration', () {
    test('the app language is prepended, keeping the existing ones', () {
      expect(
        withPreferredLanguage(
            'https://torrentio.strem.fun/language=english/stream/movie/tt1.json',
            'de'),
        'https://torrentio.strem.fun/language=german,english/stream/movie/tt1.json',
      );
    });

    test('a bare host gains a language configuration', () {
      expect(withPreferredLanguage('https://torrentio.strem.fun/', 'de'),
          'https://torrentio.strem.fun/language=german');
    });

    test('other add-ons and a null language are untouched', () {
      const other = 'https://comet.example/manifest.json';
      expect(withPreferredLanguage(other, 'de'), other);
      const tio = 'https://torrentio.strem.fun/language=english/stream/movie/tt1.json';
      expect(withPreferredLanguage(tio, null), tio);
      expect(withPreferredLanguage(tio, 'xx'), tio);
    });
  });

  group('search decision with a pending add-on', () {
    SourceJob addon(JobState state) => SourceJob(
          key: 'addon:torrentio',
          name: 'Torrentio',
          isAddon: true,
          fetch: () async => const <SourceCandidate>[],
        );

    test('keeps waiting while an English stream could hide a German one', () {
      final c = _stream('Film 2024 1080p English WEB-DL');
      final snap = GatherSnapshot(
        <SourceCandidate>[c],
        <JobStatus>[JobStatus(addon(JobState.loading), JobState.loading)],
        softExpired: true,
      );
      final best = rankCandidates(<SourceCandidate>[c], _prefs()).first;
      expect(best.autoPlayable, isTrue);
      expect(decideSearch(snap, best, _prefs()), SearchReason.wait);
    });

    test('decides once the add-ons have all answered', () {
      final c = _stream('Film 2024 1080p English WEB-DL');
      final snap = GatherSnapshot(
        <SourceCandidate>[c],
        <JobStatus>[JobStatus(addon(JobState.done), JobState.done)],
        softExpired: true,
      );
      final best = rankCandidates(<SourceCandidate>[c], _prefs()).first;
      expect(decideSearch(snap, best, _prefs()), SearchReason.soft);
    });

    test('a German stream at 1080p stops the search at once', () {
      final c = _stream('Film 2024 1080p German DL WEB-DL');
      final snap = GatherSnapshot(
        <SourceCandidate>[c],
        <JobStatus>[JobStatus(addon(JobState.loading), JobState.loading)],
      );
      final best = rankCandidates(<SourceCandidate>[c], _prefs()).first;
      expect(decideSearch(snap, best, _prefs()), SearchReason.good);
    });
  });

  group('AudioTrackInfo', () {
    test('reads German from codes and full names in the label', () {
      expect(const AudioTrackInfo(label: 'DTS-HD MA 5.1 Deutsch').code, 'de');
      expect(const AudioTrackInfo(label: 'AC3 (ger)').code, 'de');
      expect(const AudioTrackInfo(label: 'Audio 2 - Deutsch').code, 'de');
      expect(const AudioTrackInfo(language: 'de-DE').code, 'de');
    });

    test('reads English and ignores codec/quality fragments', () {
      expect(const AudioTrackInfo(label: 'English AC3 5.1').code, 'en');
      expect(const AudioTrackInfo(label: 'TrueHD Atmos').code, isNull);
      expect(const AudioTrackInfo(label: 'DTS-HD MA 5.1').code, isNull);
      expect(const AudioTrackInfo(label: 'Audio 2').code, isNull);
      expect(const AudioTrackInfo(language: 'und', label: 'und').code, isNull);
    });

    test('the app language track is picked over the default', () {
      const tracks = <AudioTrackInfo>[
        AudioTrackInfo(language: 'en', label: 'English AC3', isDefault: true),
        AudioTrackInfo(language: 'de', label: 'Deutsch AC3'),
        AudioTrackInfo(language: 'en', label: 'English Commentary'),
      ];
      expect(pickAudioTrack(tracks, 'de'), 1);
      expect(pickAudioTrack(tracks, 'en'), 0);
    });
  });

  group('source ranking language policy', () {
    test('an untagged stream falls back to the original language', () {
      final c = _stream('Film 2024 1080p WEB-DL');
      expect(languageRankOf(c, const <String>['de'], 'de'), 0);
      expect(languageRankOf(c, const <String>['de'], 'en'), 2);
    });

    test('the first wanted language wins over a second one', () {
      final german = _stream('Film 2024 1080p German DL WEB-DL');
      final english = _stream('Film 2024 2160p English WEB-DL');
      final ranked =
          rankCandidates(<SourceCandidate>[english, german], _prefs());
      expect(ranked.first.candidate.id, german.id);
      expect(languageRankOf(english, const <String>['de', 'en'], null), 1);
    });
  });

  group('searchKey', () {
    test('changes with the app language and the Debrid setup', () {
      String key({String? lang, String? debrid}) => searchKey(
            type: 'movie',
            tmdbId: 42,
            jobKeys: const <String>['addon:a', 'builtin:x'],
            languageKey: lang,
            debridKey: debrid,
          );
      final base = key();
      expect(key(lang: 'de'), isNot(base));
      expect(key(debrid: 'torbox:1'), isNot(base));
      expect(key(lang: 'de'), isNot(key(lang: 'en')));
      expect(key(lang: 'de', debrid: 'torbox:1'),
          key(lang: 'de', debrid: 'torbox:1'));
    });
  });
}
