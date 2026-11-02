import 'package:flixquest/local/filename_parser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  void check(String path, String title,
      {int? year, int? season, int? episode, int? end}) {
    final p = parseMediaName(path);
    expect(p.title, title, reason: path);
    expect(p.year, year, reason: '$path year');
    expect(p.season, season, reason: '$path season');
    expect(p.episode, episode, reason: '$path episode');
    if (end != null) expect(p.episodeEnd, end, reason: '$path end');
  }

  test('scene names: SxxEyy, double episodes, tags cut', () {
    check(r'D:\TV\The.Office.US.S02E03.1080p.WEB-DL.x264.mkv', 'The Office US',
        season: 2, episode: 3);
    check('Breaking Bad - s5e14 - Ozymandias.mkv', 'Breaking Bad',
        season: 5, episode: 14);
    check('Friends.S01E01E02.720p.mkv', 'Friends',
        season: 1, episode: 1, end: 2);
    check('Show.S1.E7.mkv', 'Show', season: 1, episode: 7);
  });

  test('2x03 and German Staffel/Folge', () {
    check('Futurama 2x03 Ein Fisch zuviel.avi', 'Futurama',
        season: 2, episode: 3);
    check('Dark Staffel 2 Folge 3.mkv', 'Dark', season: 2, episode: 3);
    check('Babylon.Berlin.Staffel.1.Episode.5.German.DL.mkv', 'Babylon Berlin',
        season: 1, episode: 5);
    check(r'E:\Serien\Tatortreiniger\Staffel 3\Folge 04.mp4', 'Tatortreiniger',
        season: 3, episode: 4);
    check(r'E:\Serien\Dark (2017)\Season 02\S02E05.mkv', 'Dark',
        year: 2017, season: 2, episode: 5);
    check(r'E:\Serien\Stromberg\Staffel 1\E03 Der Parkplatz.mkv', 'Stromberg',
        season: 1, episode: 3);
  });

  test('movies with years; a year as the title stays', () {
    check('Der.Pate.1972.German.DL.1080p.BluRay.x264.mkv', 'Der Pate',
        year: 1972);
    check('The Matrix (1999).mp4', 'The Matrix', year: 1999);
    check('2001 A Space Odyssey 1968 2160p.mkv', '2001 A Space Odyssey',
        year: 1968);
    check('[Group] Inception 2010 [1080p].mkv', 'Inception', year: 2010);
    check('Arrival.mkv', 'Arrival');
    check('1917.2019.mkv', '1917', year: 2019);
  });

  test('a movie name is not taken for an episode', () {
    final p = parseMediaName('Ocean.s.Eleven.2001.mkv');
    expect(p.isEpisode, isFalse);
    expect(parseMediaName('Movie.1920x1080.mkv').isEpisode, isFalse);
  });
}
