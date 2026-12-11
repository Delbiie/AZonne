// 4.5.1: streams in the app language win the auto-pick (Winston: "it
// still does not try to find the stream in my language"), with realistic
// German release names as Torrentio/Comet/MediaFusion/AIOStreams send them.
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/bitrate.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_gatherer.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/source_search.dart';
import 'package:flixquest/sources/stream_quality.dart';
import 'package:flixquest/sources/torrent_upgrade.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flixquest/video_providers/vixsrc.dart';
import 'package:flutter_test/flutter_test.dart';

var _n = 0;
SourceCandidate torrentio(String release, {int seeders = 200, String? size}) =>
    SourceCandidate.addon(StremioStream(
      name: 'Torrentio\n',
      title: '$release\n👤 $seeders ${size == null ? '' : '💾 $size'} ⚙️ 1337x',
      infoHash: (_n++).toRadixString(16).padLeft(40, '0'),
      addonName: 'Torrentio',
    ))
      ..order = _n;

SourceCandidate vixsrc({List<String> audio = const <String>[]}) =>
    SourceCandidate.builtIn(
      VideoProvider.directVixSrc,
      ProviderLoadResult(
        success: true,
        audioLanguages: audio,
        videoLinks: <RegularVideoLinks>[
          RegularVideoLinks(
              url: 'https://vixsrc.to/p.m3u8', quality: 'auto', isM3U8: true),
        ],
      ),
      order: _n++,
    );

SourceCandidate scraper(String q, {String? server, List<String>? audio}) =>
    SourceCandidate.builtIn(
      VideoProvider.scraper(id: 'p$_n', name: 'P$_n'),
      ProviderLoadResult(success: true, videoLinks: <RegularVideoLinks>[
        RegularVideoLinks(
            url: 'https://p/$q.m3u8',
            quality: q,
            server: server,
            audioLanguages: audio ?? const <String>[]),
      ]),
      order: _n++,
    );

final de = RankingPrefs(
  preferredLanguages: preferredAudioLanguages('de'),
  originalLanguage: 'en',
  minSeeders: 3,
);
final en = RankingPrefs(
  preferredLanguages: preferredAudioLanguages('en'),
  originalLanguage: 'en',
);

String? pickTitle(List<SourceCandidate> cs, RankingPrefs p,
    {NetworkMeter? meter}) {
  final ranked = rankCandidates(cs, p);
  final b = smartBest(ranked, meter: meter ?? NetworkMeter(), prefs: p);
  return b?.candidate.stream?.title?.split('\n').first ??
      b?.candidate.originName;
}

void main() {
  group('German release names', () {
    final german = <String>[
      'Dune.Part.Two.2024.German.DL.2160p.UHD.BluRay.HEVC-GSG9',
      'Dune.Part.Two.2024.GERMAN.DL.1080p.WEB.H264-ZeroTwo',
      'Oppenheimer.2023.German.AC3D.ML.1080p.BluRay.x264-HQX',
      'Oppenheimer.2023.German.EAC3.DL.2160p.WEB.H265-ZeroTwo',
      'Der.Pinguin.S01E01.German.DL.EAC3.1080p.AMZN.WEB.H264-ZeroTwo',
      'Oppenheimer.2023.GER.DUBBED.1080p.WEBRip.x264',
      'oppenheimer.2023.german.720p.web.x264-tmsf',
      'Oppenheimer [2023] DE-EN 1080p',
      'Oppenheimer.2023.GERMAN.MD.1080p.HDRip',
      'Oppenheimer.2023.1080p.WEB-DL.German.Dubbed',
      'Oppenheimer 2023 Deutsch 1080p',
      'Oppenheimer 2023 1080p 🇩🇪 / 🇬🇧',
      'Oppenheimer.2023.Dual.Audio.Ger.Eng.1080p',
      'Oppenheimer.2023.DL.1080p.BluRay.x264-SAUERKRAUT',
      'Oppenheimer.2023.ML.2160p.UHD.BluRay.x265',
      'Oppenheimer.2023.Multi.German.1080p.BluRay',
    ];
    for (final t in german) {
      test('German: $t', () {
        expect(parseStreamQuality(title: t).languages, contains('de'));
      });
    }
    test('DL and ML releases carry English too (dual/multi audio)', () {
      for (final t in <String>[
        'Dune.Part.Two.2024.German.DL.1080p.BluRay.x264',
        'Oppenheimer.2023.German.AC3D.ML.1080p.BluRay.x264-HQX',
      ]) {
        final q = parseStreamQuality(title: t);
        expect(q.languages, containsAll(<String>['de', 'en']), reason: t);
        expect(q.multiAudio, isTrue, reason: t);
      }
    });
    test('WEB-DL is not a German dual-language tag', () {
      final q =
          parseStreamQuality(title: 'Oppenheimer.2023.1080p.WEB-DL.DDP5.1');
      expect(q.languages, isEmpty);
      expect(
          parseStreamQuality(title: 'Film.2023.German.1080p.WEB-DL').languages,
          <String>{'de'});
    });
    test('a long Torrentio flag row is subtitles, not German audio (live)', () {
      const yts = 'Superman 2025 2160p WEBRip\n👤 290 💾 5.78 GB ⚙️ YTS\n'
          '🇬🇧 / 🇯🇵 / 🇷🇺 / 🇮🇹 / 🇵🇹 / 🇪🇸 / 🇰🇷 / 🇨🇳 / 🇫🇷 / 🇩🇪 / 🇳🇱 / 🇵🇱 / '
          '🇨🇿 / 🇭🇺 / 🇧🇬 / 🇺🇦 / 🇩🇰 / 🇸🇪 / 🇳🇴 / 🇹🇷 / 🇸🇦 / 🇮🇱 / 🇮🇩 / 🇹🇭';
      expect(parseStreamQuality(name: 'Torrentio\n4k', title: yts).languages,
          isNot(contains('de')));
      const btm = 'Superman.2025.2160p.UHD.BluRay.REMUX.DV.P7.HDR.LATINO.FR.IT.'
          'GER.HINDI.PL.RUS-BTM\n👤 29 💾 65.71 GB ⚙️ ThePirateBay\n'
          'Multi Audio / 🇷🇺 / 🇲🇽 / 🇫🇷 / 🇩🇪 / 🇮🇳 / 🇵🇱';
      expect(parseStreamQuality(title: btm).languages, contains('de'));
      expect(
          parseStreamQuality(title: 'Film 2024 1080p\n👤 5\n🇩🇪 / 🇬🇧').languages,
          <String>{'de', 'en'});
    });
    test('MediaFusion / AIOStreams language lines', () {
      expect(
          parseStreamQuality(
                  title: '📂 Dune Part Two (2024) 1080p\n🌐 German + English')
              .languages,
          containsAll(<String>['de', 'en']));
      expect(
          parseStreamQuality(title: '🎥 BluRay\n🗣 Deutsch | English')
              .languages,
          contains('de'));
    });
    test('English-only and other-language releases stay non-German', () {
      for (final t in <String>[
        'Dune.Part.Two.2024.2160p.UHD.BluRay.REMUX.DV.HDR.HEVC-FGT',
        'Dune.Part.Two.2024.FRENCH.1080p.WEB.H264',
        'Dune Part Two 2024 MULTi VFF 1080p',
        'The.Germ.Theory.2020.1080p',
      ]) {
        expect(parseStreamQuality(title: t).languages, isNot(contains('de')),
            reason: t);
      }
    });
  });

  group('auto-pick (root cause: smartBest ignored language)', () {
    test(
        'a German 1080p torrent the swarm guess calls slow beats the '
        'unmeasured English built-in', () {
      final g = torrentio('Oppenheimer.2023.German.DL.1080p.BluRay.x264-HQX',
          seeders: 9, size: '9.3 GB');
      final v = vixsrc(audio: <String>['ita', 'eng']);
      final ranked = rankCandidates(<SourceCandidate>[v, g], de);
      // The ranking already had German first ...
      expect(ranked.first.candidate, g);
      // ... but without the language the throughput check skipped it
      // (this was the 4.5.0 auto-pick):
      expect(smartBest(ranked, meter: NetworkMeter())!.candidate, v);
      // 4.5.1:
      expect(smartBest(ranked, meter: NetworkMeter(), prefs: de)!.candidate, g);
    });
    test('any acceptable German quality beats an English 4K', () {
      expect(
          pickTitle(<SourceCandidate>[
            torrentio('Dune.Part.Two.2024.2160p.UHD.BluRay.REMUX.DV.HDR-FGT',
                seeders: 900, size: '70 GB'),
            torrentio('Dune.Part.Two.2024.German.720p.WEB.x264-WvF',
                seeders: 12, size: '1.4 GB'),
          ], de),
          'Dune.Part.Two.2024.German.720p.WEB.x264-WvF');
    });
    test('a German torrent beats an English built-in 1080p server', () {
      expect(
          pickTitle(<SourceCandidate>[
            scraper('1080p'),
            torrentio('Dune.Part.Two.2024.German.DL.1080p.WEB.H264-ZeroTwo',
                seeders: 40, size: '6.1 GB'),
          ], de),
          'Dune.Part.Two.2024.German.DL.1080p.WEB.H264-ZeroTwo');
    });
    test('a built-in server that names German audio is German', () {
      final s = scraper('1080p', server: 'Server 2 (German Dub)');
      expect(s.quality.languages, contains('de'));
      final s2 = scraper('1080p', audio: <String>['de', 'en']);
      expect(s2.quality.languages, <String>{'de', 'en'});
      expect(s2.quality.multiAudio, isTrue);
      // ... and wins over an English torrent of the same quality.
      final ranked = rankCandidates(<SourceCandidate>[
        torrentio('Dune.Part.Two.2024.1080p.WEB.H264', seeders: 500),
        s,
      ], de);
      expect(ranked.first.candidate, s);
    });
    test('HLS audio renditions name the built-in stream languages', () {
      const master = '#EXTM3U\n'
          '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",LANGUAGE="ita",NAME="Italian",DEFAULT=YES\n'
          '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",LANGUAGE="deu",NAME="Deutsch"\n'
          '#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="s",LANGUAGE="eng",NAME="English",URI="s.m3u8"\n'
          '#EXT-X-STREAM-INF:BANDWIDTH=5000000,AUDIO="a"\nv.m3u8\n';
      final langs = VixSrc.parseHlsAudioLanguages(master);
      expect(langs, <String>['ita', 'deu']);
      expect(vixsrc(audio: langs).quality.languages, <String>{'it', 'de'});
    });
    test('English app: English first, German not preferred', () {
      expect(
          pickTitle(<SourceCandidate>[
            torrentio('Dune.Part.Two.2024.German.1080p.WEB.x264', seeders: 90),
            torrentio('Dune.Part.Two.2024.1080p.WEB.H264-FLUX', seeders: 90),
          ], en),
          'Dune.Part.Two.2024.1080p.WEB.H264-FLUX');
    });
    test('no German stream at all: English, not another language', () {
      expect(
          pickTitle(<SourceCandidate>[
            torrentio('Dune.Part.Two.2024.FRENCH.1080p.WEB.H264', seeders: 900),
            torrentio('Dune.Part.Two.2024.720p.WEB.H264-FLUX', seeders: 30),
          ], de),
          'Dune.Part.Two.2024.720p.WEB.H264-FLUX');
    });
    test('a German torrent with too few seeders does not win', () {
      expect(
          pickTitle(<SourceCandidate>[
            torrentio('Dune.Part.Two.2024.German.1080p.WEB.x264', seeders: 1),
            torrentio('Dune.Part.Two.2024.1080p.WEB.H264-FLUX', seeders: 300),
          ], de),
          'Dune.Part.Two.2024.1080p.WEB.H264-FLUX');
    });
  });

  group('fallback and upgrade keep the language', () {
    test('buffering on a German stream: a lighter German one, never English',
        () {
      final g4k = torrentio('Dune.Part.Two.2024.German.DL.2160p.UHD.BluRay',
          seeders: 60, size: '55 GB');
      final enLight = torrentio('Dune.Part.Two.2024.720p.WEB.H264',
          seeders: 900, size: '1 GB');
      final gLight = torrentio('Dune.Part.Two.2024.German.720p.WEB.x264',
          seeders: 20, size: '1.5 GB');
      final ranked =
          rankCandidates(<SourceCandidate>[g4k, enLight, gLight], de);
      expect(lowerBitrateFallback(ranked, g4k, prefs: de)!.candidate, gLight);
      final noGermanLight = rankCandidates(<SourceCandidate>[g4k, enLight], de);
      expect(lowerBitrateFallback(noGermanLight, g4k, prefs: de), isNull);
    });
    test(
        'English built-in playing: a German torrent is an upgrade at the same tier',
        () {
      final v = vixsrc();
      final g = torrentio('Dune.Part.Two.2024.German.DL.1080p.WEB.H264',
          seeders: 6, size: '6 GB');
      final ranked = rankCandidates(<SourceCandidate>[v, g], de);
      final cur = ranked.firstWhere((r) => r.candidate == v);
      expect(
          pickUpgrade(ranked, cur, de.copyWith(), meter: NetworkMeter())
              ?.candidate,
          g);
    });
    test('German playing: never an upgrade to an English 4K', () {
      final gb = scraper('1080p', server: 'German');
      final e4k = torrentio('Dune.Part.Two.2024.2160p.WEB.H265',
          seeders: 2000, size: '15 GB');
      final ranked = rankCandidates(<SourceCandidate>[gb, e4k], de);
      final cur = ranked.firstWhere((r) => r.candidate == gb);
      expect(pickUpgrade(ranked, cur, de, meter: NetworkMeter()), isNull);
    });
  });

  group('search decision', () {
    GatherSnapshot snap(List<SourceCandidate> cs,
            {required bool addonPending}) =>
        GatherSnapshot(
          cs,
          <JobStatus>[
            JobStatus(
                SourceJob(key: 'builtin:x', name: 'x', fetch: () async => cs),
                JobState.done),
            JobStatus(
                SourceJob(
                    key: 'addon:t',
                    name: 't',
                    isAddon: true,
                    fetch: () async => const <SourceCandidate>[]),
                addonPending ? JobState.loading : JobState.done),
          ],
          softExpired: true,
        );
    test('soft deadline with only English in: waits for the add-ons', () {
      final e = torrentio('Dune.Part.Two.2024.1080p.WEB.H264', seeders: 300);
      final best = bestCandidate(rankCandidates(<SourceCandidate>[e], de));
      expect(
          decideSearch(
              snap(<SourceCandidate>[e], addonPending: true), best, de),
          SearchReason.wait);
      expect(
          decideSearch(
              snap(<SourceCandidate>[e], addonPending: false), best, de),
          SearchReason.soft);
    });
    test('... and an upgradable built-in still waits for the add-ons', () {
      // 5.1.0: with the add-ons still answering, an English built-in pick
      // never wins even though it could be upgraded later; once they are
      // done, the upgrade path lets it start.
      final v = vixsrc();
      final best = bestCandidate(rankCandidates(<SourceCandidate>[v], de));
      expect(
          decideSearch(snap(<SourceCandidate>[v], addonPending: true), best, de,
              upgradeLater: true),
          SearchReason.wait);
      expect(
          decideSearch(snap(<SourceCandidate>[v], addonPending: false), best, de,
              upgradeLater: true),
          SearchReason.soft);
    });
  });
}
