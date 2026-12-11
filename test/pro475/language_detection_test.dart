// 4.7.5 L1: German streams were missed. Root causes fixed here: lower-case
// code lists, "german.dl", German language names, VOSTFR read as French
// audio, Torrentio asked without its language option, and the
// few-seeders minimum hiding small German swarms behind English.
import 'package:flixquest/addons/addon_language.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/stream_quality.dart';
import 'package:flutter_test/flutter_test.dart';

import '../pro450/language_preference_test.dart' show torrent;

void main() {
  group('release names', () {
    final cases = <String, Set<String>>{
      'Movie.2023.1080p.BluRay [ger eng] x264': {'de', 'en'},
      'Movie 2023 (ger,eng) 1080p': {'de', 'en'},
      'Movie.2023.1080p.ger-eng': {'de', 'en'},
      'Movie.2023.german.dl.1080p.web': {'de', 'en'},
      'Movie.2023.GERMAN.DL.1080p.WEB.h264-SAUERKRAUT': {'de', 'en'},
      'Movie.2023.DL.1080p.BluRay.x264-GROUP': {'de', 'en'},
      'Movie.2023.German.ML.1080p.BluRay': {'de', 'en'},
      'Movie.2023.1080p [Deutsch + Englisch]': {'de', 'en'},
      'Movie 2023 1080p\n🗣️ de, en': {'de', 'en'},
      'Movie 2023 1080p\n🌐 German | English': {'de', 'en'},
      'Movie 2023 1080p\n👤 25 💾 2.1 GB\nMulti Audio / 🇩🇪 / 🇬🇧': {
        'de',
        'en'
      },
      'Movie.2023.1080p.ITA-ENG': {'it', 'en'},
      'Movie.2023.1080p.Spanisch.Japanisch': {'es', 'ja'},
      'Movie.2023.1080p.VOSTFR': <String>{},
      'Movie.2023.1080p.WEB-DL.DDP5.1': <String>{},
      'It.Ends.With.Us.2024.1080p.WEB-DL': <String>{},
      'Let.It.Be.1970.1080p': <String>{},
    };
    for (final e in cases.entries) {
      test(e.key.replaceAll('\n', ' | '), () {
        expect(parseStreamQuality(title: e.key).languages, e.value);
      });
    }
    test('MULTi / Dual-Language: multi audio, languages unknown', () {
      for (final t in ['Movie.2023.MULTi.1080p', 'Movie.2023.Dual-Language']) {
        final q = parseStreamQuality(title: t);
        expect(q.multiAudio, isTrue, reason: t);
        expect(q.languages, isEmpty, reason: t);
      }
      expect(parseStreamQuality(title: 'Movie.2023.Multi-Sub.1080p').multiAudio,
          isFalse,
          reason: 'subtitles are not audio');
    });
    test('behaviorHints filename counts', () {
      expect(
          parseStreamQuality(
                  title: 'Torrentio 1080p',
                  fileName: 'Movie.2023.German.DL.1080p.mkv')
              .languages,
          {'de', 'en'});
    });
  });

  group('Torrentio language option', () {
    test('added to a bare or configured Torrentio, others untouched', () {
      expect(withPreferredLanguage('https://torrentio.strem.fun', 'de'),
          'https://torrentio.strem.fun/language=german');
      expect(
          withPreferredLanguage(
              'https://torrentio.strem.fun/providers=yts,eztv|sort=size', 'de'),
          'https://torrentio.strem.fun/providers=yts,eztv|sort=size|language=german');
      expect(
          withPreferredLanguage(
              'https://torrentio.strem.fun/language=italian|qualityfilter=cam',
              'de'),
          // 5.1.0: the app language goes first so Torrentio ranks German
          // releases above the ones it already lists.
          'https://torrentio.strem.fun/language=german,italian|qualityfilter=cam');
      const done = 'https://torrentio.strem.fun/language=german';
      expect(withPreferredLanguage(done, 'de'), done);
      expect(withPreferredLanguage('https://torrentio.strem.fun', 'en'),
          'https://torrentio.strem.fun');
      expect(
          withPreferredLanguage('https://mediafusion.elfhosted.com/abc', 'de'),
          'https://mediafusion.elfhosted.com/abc');
    });
  });

  group('few claimed seeders', () {
    const caps = DeviceCapabilities(maxHeight: 2160, hevc: true);
    const de = RankingPrefs(
        capabilities: caps,
        preferredLanguages: ['de', 'en'],
        originalLanguage: 'en');
    test('a German release with 2 seeders still beats English', () {
      final g = torrent('Film.2023.German.DL.1080p.WEB', seeders: 2);
      final e = torrent('Film.2023.1080p.BluRay.x264', seeders: 400);
      final r = rankCandidates([e, g], de);
      expect(r.first.candidate, g);
      expect(r.first.demotion, Demotion.none);
    });
    test('0 claimed seeders is still demoted, and English keeps the minimum',
        () {
      final g0 = torrent('Film.2023.German.1080p', seeders: 0);
      final e2 = torrent('Film.2023.1080p.WEB', seeders: 2);
      expect(demotionOf(g0, de), Demotion.fewSeeders);
      expect(demotionOf(e2, de), Demotion.fewSeeders);
    });
  });
}
