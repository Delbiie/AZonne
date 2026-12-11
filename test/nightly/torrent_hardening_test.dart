import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/torrent_aggregator.dart';
import 'package:flixquest/torrent/torrent_engine.dart';
import 'package:flixquest/torrent/video_file_failsafe.dart';
import 'package:flutter_test/flutter_test.dart';

const String _hashA = 'abcdef0123456789abcdef0123456789abcdef01';

SourceCandidate _torrent({
  required String hash,
  String? title,
  String? fileName,
  int? seeders,
  int? size,
  int fileIdx = 0,
  String addon = 'Torrentio',
  List<String> sources = const <String>[],
  String? url,
}) =>
    SourceCandidate.addon(StremioStream(
      infoHash: hash,
      fileIdx: fileIdx,
      url: url,
      name: addon,
      title: title ?? 'Film 2024 1080p WEB-DL',
      fileName: fileName,
      seeders: seeders,
      videoSize: size,
      addonName: addon,
      sources: sources,
    ));

void main() {
  group('normalizeInfoHash', () {
    test('accepts 40-char hex in any case and lowercases it', () {
      expect(normalizeInfoHash('ABCDEF0123456789ABCDEF0123456789ABCDEF01'),
          _hashA);
      expect(normalizeInfoHash('  $_hashA  '), _hashA);
    });

    test('decodes 32-char Base32 to 40-char hex', () {
      // 20 zero bytes: 32 'A' in Base32.
      expect(normalizeInfoHash('A' * 32), '0' * 40);
      final decoded = normalizeInfoHash('ABCDEFGHIJKLMNOPQRSTUVWXYZ234567');
      expect(decoded, isNotNull);
      expect(decoded, hasLength(40));
      expect(RegExp(r'^[0-9a-f]{40}$').hasMatch(decoded!), isTrue);
    });

    test('rejects malformed hashes', () {
      expect(normalizeInfoHash(null), isNull);
      expect(normalizeInfoHash(''), isNull);
      expect(normalizeInfoHash('   '), isNull);
      expect(normalizeInfoHash('ABC'), isNull);
      expect(normalizeInfoHash('z' * 40), isNull);
      expect(normalizeInfoHash('0' * 39), isNull);
      expect(normalizeInfoHash('0' * 41), isNull);
    });

    test('extracts urn:btih: from a magnet URI', () {
      const magnet = 'magnet:?xt=urn:btih:'
          'ABCDEF0123456789ABCDEF0123456789ABCDEF01&dn=Film&tr=udp://t.example:80';
      expect(extractInfoHashFromMagnet(magnet), _hashA);
      expect(normalizeInfoHash(magnet), _hashA);
      expect(extractInfoHashFromMagnet('https://example.com/x.torrent'), isNull);
      expect(extractInfoHashFromMagnet(null), isNull);
    });
  });

  group('mergeTorrentTrackers', () {
    test('collects tracker: sources and magnet tr= params, deduped', () {
      final trackers = mergeTorrentTrackers(
        const <String>[
          'tracker:udp://tracker.one.example:1337/announce',
          'DHT:abcdef',
          'tracker:UDP://TRACKER.ONE.EXAMPLE:1337/announce',
          'tracker:udp://tracker.two.example:6969/announce',
          'tracker:udp://tracker.three.example:451/announce',
        ],
        magnetUrl: 'magnet:?xt=urn:btih:$_hashA&tr=udp%3A%2F%2Ftracker.four.example%3A80',
      );
      expect(trackers, hasLength(4));
      expect(trackers.where((t) => t.toLowerCase().contains('one.example')),
          hasLength(1));
      expect(trackers.any((t) => t.contains('four.example')), isTrue);
      expect(trackers.any((t) => t.startsWith('DHT:')), isFalse);
    });

    test('drops invalid schemes and hosts, adds curated fallback under 3', () {
      final trackers = mergeTorrentTrackers(
        const <String>[
          'tracker:ftp://tracker.bad.example:21/announce',
          'tracker:udp:///announce',
          'tracker:udp://tracker.good.example:1337/announce',
        ],
      );
      expect(trackers.first, 'udp://tracker.good.example:1337/announce');
      expect(trackers.length, greaterThanOrEqualTo(3));
      expect(trackers, containsAll(curatedFallbackTrackers.take(2)));
      expect(trackers.any((t) => t.startsWith('ftp://')), isFalse);
    });

    test('a localhost-only tracker list gets no public fallback', () {
      final trackers = mergeTorrentTrackers(
        const <String>['tracker:http://127.0.0.1:8080/announce'],
      );
      expect(trackers, const <String>['http://127.0.0.1:8080/announce']);
    });

    test('includeFallback: false leaves a short list alone', () {
      final trackers = mergeTorrentTrackers(
        const <String>['tracker:udp://only.example:1337/announce'],
        includeFallback: false,
      );
      expect(trackers, hasLength(1));
    });
  });

  group('mergeTorrentCandidates', () {
    test('merges the same hash/fileIdx from two add-ons into one richest row',
        () {
      final a = _torrent(
        hash: _hashA.toUpperCase(),
        addon: 'Torrentio',
        seeders: 12,
        size: 800 * 1024 * 1024,
        title: 'Film 2024 1080p WEB-DL',
        sources: const <String>['tracker:udp://a.example:1337/announce'],
      );
      final b = _torrent(
        hash: _hashA,
        addon: 'Comet',
        seeders: 140,
        size: 1500 * 1024 * 1024,
        title: 'Film 2024 2160p WEB-DL',
        sources: const <String>[
          'tracker:udp://b.example:6969/announce',
          'tracker:udp://a.example:1337/announce',
        ],
      );
      expect(canonicalCandidateKey(a), canonicalCandidateKey(b));

      final merged = mergeTorrentCandidates(a, b);
      expect(merged.stream!.seeders, 140);
      expect(merged.quality.seeders, 140);
      expect(merged.quality.sizeBytes, 1500 * 1024 * 1024);
      expect(merged.quality.height, 2160);
      final trackers =
          merged.stream!.sources.where((s) => s.startsWith('tracker:')).toList();
      expect(trackers, hasLength(2));
      expect(merged.mergedOrigins, containsAll(<String>['Torrentio', 'Comet']));
      expect(merged.id, a.id);
    });

    test('a Usenet flag survives the merge', () {
      final a = _torrent(hash: _hashA, addon: 'A');
      final b = _torrent(hash: _hashA, addon: 'B');
      final usenetA = a.copyWith(
          quality: a.quality.copyWith(isUsenet: true));
      final merged = mergeTorrentCandidates(usenetA, b);
      expect(merged.quality.isUsenet, isTrue);
    });
  });

  group('inspectStreamIdentity', () {
    RankingPrefs seriesPrefs() => const RankingPrefs(
          preferredLanguages: <String>['de'],
          expectedType: 'series',
          expectedSeason: 1,
          expectedEpisode: 2,
        );

    Demotion demotionOfCandidate(SourceCandidate c) =>
        rankCandidates(<SourceCandidate>[c], seriesPrefs()).single.demotion;

    test('a wrong episode is demoted, the wanted one is not', () {
      expect(
          demotionOfCandidate(_torrent(
              hash: _hashA, title: 'Show.S01E05.1080p.WEB-DL', fileName: 'Show.S01E05.1080p.mkv')),
          Demotion.wrongEpisode);
      expect(
          demotionOfCandidate(_torrent(
              hash: _hashA, title: 'Show.S01E02.1080p.WEB-DL', fileName: 'Show.S01E02.1080p.mkv')),
          Demotion.none);
    });

    test('archives, installers and samples are unplayable', () {
      for (final name in <String>[
        'Release.rar',
        'Release.7z',
        'setup.exe',
        'Film.2024.sample.mkv',
      ]) {
        expect(
            demotionOfCandidate(
                _torrent(hash: _hashA, fileName: name, size: 10 * 1024 * 1024)),
            Demotion.unplayable,
            reason: name);
      }
    });

    test('a large sample-named file is still a real release', () {
      expect(
          demotionOfCandidate(_torrent(
              hash: _hashA,
              fileName: 'Film.2024.sample.mkv',
              size: 900 * 1024 * 1024,
              seeders: 100)),
          Demotion.none);
    });
  });

  group('pickVideoFile', () {
    const files = <TorrentFileInfo>[
      TorrentFileInfo(0, 'Show/Sample/show.s01e02.sample.mkv', 20 * 1024 * 1024),
      TorrentFileInfo(1, 'Show/Show.S01E02.1080p.mkv', 2 * 1024 * 1024 * 1024),
      TorrentFileInfo(2, 'Show/Show.S01E03.1080p.mkv', 2 * 1024 * 1024 * 1024),
      TorrentFileInfo(3, 'Show/info.nfo', 1024),
    ];

    test('picks the wanted SxxExx file, not the sample or the next episode',
        () {
      final v = pickVideoFile(files, season: 1, episode: 2);
      expect(v.ok, isTrue);
      expect(v.file!.path, contains('S01E02'));
    });

    test('understands German "Staffel 1 Folge 2" names', () {
      const de = <TorrentFileInfo>[
        TorrentFileInfo(0, 'Serie - Staffel 1 Folge 1 - Start.mkv', 1500000000),
        TorrentFileInfo(1, 'Serie - Staffel 1 Folge 2 - Weiter.mkv', 1500000000),
      ];
      final v = pickVideoFile(de, season: 1, episode: 2);
      expect(v.ok, isTrue);
      expect(v.file!.path, contains('Folge 2'));
    });

    test('treats S01E01-E02 as covering episode 2', () {
      const range = <TorrentFileInfo>[
        TorrentFileInfo(0, 'Show.S01E01-E02.1080p.mkv', 3000000000),
      ];
      expect(episodesIn('Show.S01E01-E02.1080p.mkv'),
          containsAll(<(int?, int)>[(1, 1), (1, 2)]));
      expect(pickVideoFile(range, season: 1, episode: 2).ok, isTrue);
    });

    test('rejects a torrent with no video file at all', () {
      const noVideo = <TorrentFileInfo>[
        TorrentFileInfo(0, 'Release/Release.rar', 5000000000),
      ];
      expect(pickVideoFile(noVideo).ok, isFalse);
    });
  });
}
