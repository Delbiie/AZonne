import 'package:flixquest/torrent/torrent_engine.dart';
import 'package:flixquest/torrent/video_file_failsafe.dart';
import 'package:flutter_test/flutter_test.dart';

const mb = 1024 * 1024;
List<TorrentFileInfo> files(List<(String, int)> l) => <TorrentFileInfo>[
      for (var i = 0; i < l.length; i++) TorrentFileInfo(i, l[i].$1, l[i].$2)
    ];

void main() {
  const twoH = Duration(minutes: 120);
  test('movie: the largest valid video, samples and extras skipped', () {
    final v = pickVideoFile(
        files(<(String, int)>[
          ('Movie.2010.1080p/Sample/movie-sample.mkv', 40 * mb),
          ('Movie.2010.1080p/Movie.2010.1080p.mkv', 9000 * mb),
          ('Movie.2010.1080p/Featurettes/Making Of.mkv', 700 * mb),
          ('Movie.2010.1080p/movie.nfo', 4000),
          ('Movie.2010.1080p/Trailer.mp4', 90 * mb),
        ]),
        runtime: twoH,
        height: 1080);
    expect(v.index, 1);
    expect(v.checks[0].rejection, FileRejection.extra);
    expect(v.checks[2].rejection, FileRejection.extra);
    expect(v.checks[3].rejection, FileRejection.notVideo);
    expect(v.checks[4].rejection, FileRejection.extra);
  });

  test('a 30 MB "2 h 1080p movie" is rejected before download', () {
    final v = pickVideoFile(
        files(<(String, int)>[('Movie.2024.1080p.mkv', 30 * mb)]),
        runtime: twoH,
        height: 1080);
    expect(v.ok, isFalse);
    expect(v.reason, contains('too small'));
  });

  test('a torrent with a program is rejected outright', () {
    final v = pickVideoFile(
        files(<(String, int)>[
          ('Movie.2024.2160p.mkv', 20000 * mb),
          ('Codec/Install.exe', 2 * mb),
        ]),
        runtime: twoH);
    expect(v.ok, isFalse);
    expect(v.reason, contains('program'));
    // The other files are still checked (no "ok" next to an archive).
    final all = pickVideoFile(
        files(<(String, int)>[
          ('Sample/movie-sample.mkv', 20 * mb),
          ('Movie.2024.1080p.rar', 3000 * mb),
          ('Setup.exe', 2 * mb),
        ]),
        runtime: twoH);
    expect(all.checks.map((c) => c.rejection), <FileRejection>[
      FileRejection.extra,
      FileRejection.archive,
      FileRejection.program,
    ]);
    for (final n in <String>['movie.mkv.lnk', 'Movie.mp4.scr']) {
      expect(pickVideoFile(files(<(String, int)>[(n, 3000 * mb)])).ok, isFalse);
    }
  });

  test('archives and disc images only: rejected', () {
    final v = pickVideoFile(files(<(String, int)>[
      ('Movie.rar', 4000 * mb),
      ('Movie.r00', 4000 * mb),
      ('Movie.part2.7z', 100 * mb),
      ('Movie.iso', 8000 * mb),
      ('Movie.zip', 10),
    ]));
    expect(v.ok, isFalse);
    expect(v.checks.every((c) => c.rejection == FileRejection.archive), isTrue);
  });

  test('every allowed container is accepted', () {
    for (final e in allowedVideoExtensions) {
      expect(pickVideoFile(files(<(String, int)>[('Film.$e', 3000 * mb)])).ok,
          isTrue,
          reason: e);
    }
    expect(pickVideoFile(files(<(String, int)>[('Film.flv', 3000 * mb)])).ok,
        isFalse);
  });

  test('the add-on fileIdx is taken when valid, overruled when it is a sample',
      () {
    final l = files(<(String, int)>[
      ('Movie/Movie.mkv', 6000 * mb),
      ('Movie/Movie.sample.mkv', 50 * mb),
    ]);
    final ok = pickVideoFile(l, fileIdxHint: 0, runtime: twoH);
    expect(ok.hintUsed, isTrue);
    expect(ok.index, 0);
    final bad = pickVideoFile(l, fileIdxHint: 1, runtime: twoH);
    expect(bad.index, 0);
    expect(bad.hintRejected, isTrue);
    expect(bad.reason, contains('Movie.sample.mkv'));
    // Out of range index: the filename hint, then the largest.
    expect(
        pickVideoFile(l, fileIdxHint: 9, fileNameHint: 'Movie.mkv').index, 0);
  });

  test('season pack: SxxEyy, 1x02, Episode N, anime dash; the hint checked',
      () {
    final l = files(<(String, int)>[
      ('Show.S01.1080p/Show.S01E01.1080p.mkv', 1500 * mb),
      ('Show.S01.1080p/Show.S01E02.1080p.mkv', 1400 * mb),
      ('Show.S01.1080p/Show.S01E03.1080p.mkv', 2600 * mb),
      ('Show.S01.1080p/Sample/Show.S01E02.sample.mkv', 30 * mb),
    ]);
    const ep = Duration(minutes: 45);
    expect(pickVideoFile(l, season: 1, episode: 2, runtime: ep).index, 1);
    // An add-on pointing at the wrong episode is overruled.
    final w =
        pickVideoFile(l, season: 1, episode: 2, fileIdxHint: 2, runtime: ep);
    expect(w.index, 1);
    expect(w.hintRejected, isTrue);
    expect(pickVideoFile(l, season: 1, episode: 2, fileIdxHint: 1).hintUsed,
        isTrue);
    expect(
        pickVideoFile(
                files(<(String, int)>[
                  ('Show/1x01.avi', 400 * mb),
                  ('Show/1x02.avi', 410 * mb),
                ]),
                season: 1,
                episode: 2)
            .index,
        1);
    expect(
        pickVideoFile(
                files(<(String, int)>[
                  ('Season 2/Episode 1.mp4', 400 * mb),
                  ('Season 2/Episode 2.mp4', 300 * mb),
                ]),
                season: 2,
                episode: 2)
            .index,
        1);
    expect(
        pickVideoFile(
                files(<(String, int)>[
                  ('[Grp] Show - 01 [1080p].mkv', 900 * mb),
                  ('[Grp] Show - 02 [1080p].mkv', 800 * mb),
                ]),
                season: 1,
                episode: 2)
            .index,
        1);
    // No episode names at all: the largest valid video.
    expect(
        pickVideoFile(
                files(<(String, int)>[
                  ('a.mkv', 400 * mb),
                  ('b.mkv', 900 * mb),
                ]),
                season: 1,
                episode: 5)
            .index,
        1);
    // Folder season disambiguates "Episode 2" of season 1 vs 2.
    expect(
        pickVideoFile(
                files(<(String, int)>[
                  ('Season 1/Episode 2.mkv', 900 * mb),
                  ('Season 2/Episode 2.mkv', 800 * mb),
                ]),
                season: 2,
                episode: 2)
            .index,
        1);
  });

  test('mislabelled: a film named like an extra is still the main file', () {
    final v = pickVideoFile(
        files(<(String, int)>[
          ('Trailer.Park.Boys.The.Movie.2006.mkv', 1400 * mb),
          ('sample.mkv', 20 * mb),
        ]),
        runtime: const Duration(minutes: 95));
    expect(v.index, 0);
    // "The 2 ..." is not an episode number.
    expect(episodesIn('The 2 Towers.mkv'), isEmpty);
  });

  test('a fake 1080p that is really tiny for the title, with a real one too',
      () {
    final v = pickVideoFile(
        files(<(String, int)>[
          ('Movie.2024.1080p.WEB.mkv', 25 * mb),
          ('Movie.2024.720p.mkv', 900 * mb),
        ]),
        runtime: twoH);
    expect(v.index, 1);
  });
}
