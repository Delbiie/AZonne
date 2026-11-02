import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/stream_quality.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flutter_test/flutter_test.dart';

var _n = 0;
SourceCandidate torrent(String title, {int seeders = 200}) =>
    SourceCandidate.addon(StremioStream(
      name: 'Torrentio\n',
      title: '$title\n👤 $seeders',
      infoHash: (_n++).toRadixString(16).padLeft(40, '0'),
      addonName: 'Torrentio',
    ))
      ..order = _n;
SourceCandidate direct(String title) => SourceCandidate.addon(StremioStream(
      name: 'Direct',
      title: title,
      url: 'https://cdn.example/${_n++}.mp4',
      addonName: 'Direct',
    ))
      ..order = _n;
SourceCandidate builtIn(String q) => SourceCandidate.builtIn(
      VideoProvider(codeName: 'b$_n', fullName: 'B', content: 'all'),
      ProviderLoadResult(success: true, videoLinks: <RegularVideoLinks>[
        RegularVideoLinks(url: 'https://b/$q.m3u8', quality: q),
      ]),
      order: _n++,
    );

void main() {
  group('German tags', () {
    test('German, Deutsch, GER, flags and dub tags', () {
      for (final t in <String>[
        'Film.2023.German.1080p.WEB.x264',
        'Film 2023 Deutsch 720p',
        'Film.2023.GER.2160p',
        'Film 2023 🇩🇪 1080p',
        'Film.2023.AC3D.1080p.BluRay',
        'Film.2023.German.Dubbed.1080p',
      ]) {
        expect(parseStreamQuality(title: t).languages, contains('de'),
            reason: t);
      }
    });
    test('German.DL is German + English (dual)', () {
      final q =
          parseStreamQuality(title: 'Film.2023.German.DL.1080p.BluRay.x264');
      expect(q.languages, containsAll(<String>['de', 'en']));
      expect(q.multiAudio, isTrue);
    });
    test('no false German from words in titles', () {
      expect(parseStreamQuality(title: 'The.Germ.Theory.2020.1080p').languages,
          isNot(contains('de')));
    });
  });

  group('German app ranking', () {
    const de = RankingPrefs(preferredLanguages: <String>['de', 'en']);
    test('a German stream beats a better English one', () {
      final r = rankCandidates(<SourceCandidate>[
        torrent('Film.2160p.WEB-DL.ENG'),
        torrent('Film.720p.German.WEB'),
        builtIn('1080p'),
      ], de.copyWith(originalLanguage: 'en'));
      expect(r.first.candidate.quality.languages, contains('de'));
    });
    test('then English (built-in counts as the original language)', () {
      final r = rankCandidates(<SourceCandidate>[
        torrent('Film.1080p.WEB-DL.FRENCH'),
        builtIn('1080p'),
      ], de.copyWith(originalLanguage: 'en'));
      expect(r.first.candidate.origin, CandidateOrigin.builtIn);
    });
    test('an unplayable German match loses', () {
      final r = rankCandidates(<SourceCandidate>[
        torrent('Film.1080p.German.WEB', seeders: 0),
        builtIn('1080p'),
      ], de.copyWith(originalLanguage: 'en'));
      expect(r.first.candidate.origin, CandidateOrigin.builtIn);
      expect(r.last.demotion, Demotion.fewSeeders);
    });
    test('a German original: untagged streams count as German', () {
      expect(
          languageRankOf(builtIn('720p'), const <String>['de', 'en'], 'de'), 0);
      expect(
          languageRankOf(builtIn('720p'), const <String>['de', 'en'], null), 2);
    });
  });
}
