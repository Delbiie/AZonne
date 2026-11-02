// 4.8.1 S4: identified files get a proper name, their sidecars follow,
// nothing is overwritten, locked / playing files wait, undo works per file
// and per run, the .nfo round-trips and an .nfo with ids means 100 %
// without AI; after a rename the Play link and the fingerprint stay.
import 'dart:io';
import 'package:path/path.dart' as p;

import 'package:flixquest/local/files_in_use.dart';
import 'package:flixquest/local/local_library.dart';
import 'package:flixquest/local/local_models.dart';
import 'package:flixquest/local/local_renamer.dart';
import 'package:flixquest/local/media_naming.dart';
import 'package:flixquest/local/nfo.dart';
import 'package:flixquest/local/recognition_log.dart';
import 'package:flixquest/local/recognition_queue.dart';
import 'package:flixquest/local/recognizer.dart';
import 'package:flixquest/local/tmdb_lookup.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeDetails implements TmdbDetails {
  final calls = <String>[];
  @override
  Future<TitleDetails?> details(String type, int id,
      {int? season, int? episode}) async {
    calls.add('$type/$id/$season/$episode');
    if (type == 'movie' && id == 672) {
      return const TitleDetails(
          title: 'Harry Potter und die Kammer des Schreckens',
          year: 2002,
          overview: 'Harrys zweites Jahr in Hogwarts.',
          imdbId: 'tt0295297');
    }
    if (type == 'tv' && id == 1396) {
      return TitleDetails(
          title: 'Breaking Bad',
          year: 2008,
          imdbId: 'tt0903747',
          episodeTitle: episode == 3 ? 'Bit by a Dead Bee' : 'Folge $episode',
          episodeOverview: 'Walt und Jesse …');
    }
    return null;
  }
}

class FakeTmdb implements TmdbLookup {
  final searches = <String>[];
  int finds = 0;
  @override
  Future<List<TmdbCandidate>> search(String type, String query,
      {int? year}) async {
    searches.add('$type:$query');
    return const [];
  }

  @override
  Future<(String, int)?> findByImdb(String imdbId) async {
    finds++;
    return imdbId == 'tt0295297' ? ('movie', 672) : null;
  }

  @override
  Future<List<TmdbEpisode>> season(int seriesId, int season) async => [
        for (var e = 1; e <= 13; e++)
          TmdbEpisode(season, e, e == 3 ? 'Bit by a Dead Bee' : 'Ep $e')
      ];

  @override
  dynamic noSuchMethod(Invocation i) => null;
}

const hp2 = LocalMatch(
    tmdbId: 672,
    type: 'movie',
    title: 'Harry Potter and the Chamber of Secrets',
    year: 2002,
    confidence: 1,
    method: MatchMethod.manual);

const bb = LocalMatch(
    tmdbId: 1396,
    type: 'tv',
    season: 2,
    episode: 3,
    title: 'Breaking Bad',
    year: 2008,
    confidence: .95,
    method: MatchMethod.ai);

void main() {
  setUp(() => RecognitionLog.instance.debugLines = <String>[]);
  tearDown(() => RecognitionLog.instance.debugLines = null);

  group('names', () {
    test('movies, episodes, umlauts, colons, reserved names', () {
      expect(movieBaseName('Die Schöne und das Biest', 1991),
          'Die Schöne und das Biest (1991)');
      expect(movieBaseName('Mission: Impossible', 1996),
          'Mission - Impossible (1996)');
      expect(movieBaseName('AC/DC: Live at <River> "Plate"', 2011),
          "AC-DC - Live at (River) 'Plate' (2011)");
      expect(movieBaseName('What If...?', null), 'What If');
      expect(movieBaseName('Star Wars: Episode IV – Eine neue Hoffnung', 1977),
          'Star Wars - Episode IV – Eine neue Hoffnung (1977)');
      expect(episodeBaseName('Star Trek: Picard', 2020, 1, 2, 'Karten & Legenden'),
          'Star Trek - Picard (2020) - S01E02 - Karten & Legenden');
      expect(episodeBaseName('Breaking Bad', 2008, 2, 3, ''),
          'Breaking Bad (2008) - S02E03');
      expect(episodeBaseName('Dark', 2017, 1, 10, 'Alpha und Omega?'),
          'Dark (2017) - S01E10 - Alpha und Omega');
      expect(sanitizeFileName('CON'), 'CON_');
      expect(sanitizeFileName('nul.txt'), 'nul_.txt');
      expect(sanitizeFileName('Titel. '), 'Titel');
      expect(sanitizeNamePart('a\tb\u0001c'), 'a b c');
    });

    test('target path: extension lowercased, folders, MAX_PATH', () {
      const m = NamingInput(isEpisode: false, title: 'Inception', year: 2010);
      expect(targetPath(r'D:\Filme\inception.2010.1080p.MKV', m),
          r'D:\Filme\Inception (2010).mkv');
      expect(
          targetPath(r'D:\Filme\Neu\x.mkv', m, folders: true, root: r'D:\Filme'),
          r'D:\Filme\Movies\Inception (2010)\Inception (2010).mkv');
      const e = NamingInput(
          isEpisode: true,
          title: 'Breaking Bad',
          year: 2008,
          season: 2,
          episode: 3,
          episodeTitle: 'Bit by a Dead Bee');
      expect(targetPath(r'D:\TV\bb.s02e03.mkv', e, folders: true, root: r'D:\TV\'),
          r'D:\TV\Series\Breaking Bad (2008)\Season 02\Breaking Bad (2008) - S02E03 - Bit by a Dead Bee.mkv');
      expect(targetPath('/m/x.mkv', e), '/m/Breaking Bad (2008) - S02E03 - Bit by a Dead Bee.mkv');
      // No season / episode: no name.
      expect(
          targetPath(r'D:\x.mkv',
              const NamingInput(isEpisode: true, title: 'Dark', season: 1)),
          isNull);

      // Too long: the episode title is shortened first …
      final deep = 'D:\\${List.filled(18, 'Ordner').join(r'\')}\\x.mkv';
      final long = NamingInput(
          isEpisode: true,
          title: 'Breaking Bad',
          year: 2008,
          season: 2,
          episode: 3,
          episodeTitle: 'Ein sehr langer Episodentitel ' * 4);
      final p = targetPath(deep, long)!;
      expect(p.length + 17, lessThanOrEqualTo(maxWindowsPath));
      expect(baseNameOf(p), startsWith('Breaking Bad (2008) - S02E03 - Ein sehr'));
      expect(p, contains('…'));
      // … then dropped, then the title shortened; never over the limit.
      final deeper = 'D:\\${List.filled(32, 'Ordner').join(r'\')}\\x.mkv';
      final q = targetPath(deeper, long);
      if (q != null) expect(q.length + 17, lessThanOrEqualTo(maxWindowsPath));
      expect(targetPath('D:\\${'x' * 300}\\a.mkv', long), isNull);
    });

    test('free name: " (2)", never overwrite', () async {
      final taken = {r'D:\a\Film (2010).mkv', r'D:\a\Film (2010) (2).mkv'};
      expect(await freePath(r'D:\a\Film (2010).mkv', (p) async => taken.contains(p)),
          r'D:\a\Film (2010) (3).mkv');
    });

    test('sidecars and the preview', () {
      expect(sidecarTail('film.srt', 'film'), '.srt');
      expect(sidecarTail('film.de.forced.srt', 'film'), '.de.forced.srt');
      expect(sidecarTail('Film-poster.jpg', 'film'), '-poster.jpg');
      expect(sidecarTail('film.nfo', 'film'), '.nfo');
      expect(sidecarTail('film 2.srt', 'film'), isNull);
      expect(sidecarTail('film.mkv', 'film'), isNull);
      expect(sidecarTail('film.txt', 'film'), isNull);
      final pv = namingPreview();
      expect(pv.movie, 'Die Verurteilten (1994).mkv');
      expect(pv.episode,
          'Breaking Bad (2008) - S02E03 - Bit by a Dead Bee.mkv');
      expect(namingPreview(folders: true).episode,
          r'Series\Breaking Bad (2008)\Season 02\Breaking Bad (2008) - S02E03 - Bit by a Dead Bee.mkv');
      expect(genericEpisodeName('Folge 3'), isTrue);
      expect(genericEpisodeName('Episode 12'), isTrue);
      expect(genericEpisodeName('Pilot'), isFalse);
    });
  });

  group('nfo', () {
    test('movie round trip', () {
      const d = NfoData(
          isEpisode: false,
          tmdbId: 672,
          imdbId: 'tt0295297',
          title: 'Harry Potter und die Kammer des Schreckens',
          year: 2002,
          plot: 'Harrys zweites Jahr & mehr <b>',
          confidence: .934,
          method: 'ai',
          ours: true);
      final x = d.toXml();
      expect(x, contains('<movie>'));
      expect(x, contains('<uniqueid type="tmdb" default="true">672</uniqueid>'));
      expect(x, contains('<uniqueid type="imdb">tt0295297</uniqueid>'));
      expect(x, contains('<confidence>0.93</confidence>'));
      final p = NfoData.parse(x)!;
      expect(p.isEpisode, isFalse);
      expect(p.tmdbId, 672);
      expect(p.imdbId, 'tt0295297');
      expect(p.title, d.title);
      expect(p.year, 2002);
      expect(p.plot, d.plot);
      expect(p.confidence, .93);
      expect(p.method, 'ai');
      expect(p.ours, isTrue);
    });

    test('episode round trip keeps the series ids in our block', () {
      const d = NfoData(
          isEpisode: true,
          tmdbId: 1396,
          imdbId: 'tt0903747',
          title: 'Bit by a Dead Bee',
          showTitle: 'Breaking Bad',
          year: 2008,
          season: 2,
          episode: 3,
          confidence: 1,
          method: 'manual',
          ours: true);
      final x = d.toXml();
      expect(x, contains('<episodedetails>'));
      expect(x, isNot(contains('<uniqueid')));
      final p = NfoData.parse(x)!;
      expect(p.isEpisode, isTrue);
      expect((p.tmdbId, p.imdbId, p.season, p.episode, p.year),
          (1396, 'tt0903747', 2, 3, 2008));
      expect(p.showTitle, 'Breaking Bad');
      expect(p.title, 'Bit by a Dead Bee');
    });

    test('Kodi / Jellyfin / URL nfo, foreign episode ids ignored', () {
      final k = NfoData.parse('''<?xml version="1.0"?>
<movie><title>Inception</title><year>2010</year>
<uniqueid type="imdb" default="true">tt1375666</uniqueid>
<uniqueid type="tmdb">27205</uniqueid></movie>''')!;
      expect((k.tmdbId, k.imdbId, k.ours), (27205, 'tt1375666', false));
      final j = NfoData.parse(
          '<movie><tmdbid>27205</tmdbid><imdbid>tt1375666</imdbid></movie>')!;
      expect((j.tmdbId, j.imdbId), (27205, 'tt1375666'));
      final u = NfoData.parse('https://www.themoviedb.org/movie/27205-inception')!;
      expect((u.isEpisode, u.tmdbId), (false, 27205));
      final i = NfoData.parse('http://www.imdb.com/title/tt1375666/')!;
      expect(i.imdbId, 'tt1375666');
      final ep = NfoData.parse('''<episodedetails><title>Pilot</title>
<season>1</season><episode>1</episode>
<uniqueid type="tmdb">62085</uniqueid></episodedetails>''')!;
      expect(ep.tmdbId, isNull, reason: 'that is the episode id');
      expect(ep.hasIds, isFalse);
      final show = NfoData.parse(
          '<tvshow><title>Breaking Bad</title><uniqueid type="tmdb">1396</uniqueid></tvshow>')!;
      expect((show.isEpisode, show.tmdbId), (true, 1396));
      expect(NfoData.parse('garbage'), isNull);
    });
  });

  group('renamer', () {
    late Directory tmp;
    late LocalLibrary lib;
    late RenameJournal journal;
    late FakeDetails details;
    var settings = const RenameSettings();
    final playing = <String>{};
    Future<void> Function(String, String)? renameHook;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('fq_ren');
      lib = LocalLibrary(storePath: '${tmp.path}/store/lib.json', minBytes: 1);
      journal = RenameJournal(path: '${tmp.path}/store/local-renames.json');
      details = FakeDetails();
      settings = const RenameSettings();
      playing.clear();
      renameHook = null;
    });
    tearDown(() async {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      await tmp.delete(recursive: true);
    });

    LocalRenamer renamer() => LocalRenamer(
          library: lib,
          journal: journal,
          settings: () => settings,
          details: details,
          inUse: playing.contains,
          renameFile: (a, b) async {
            final h = renameHook;
            if (h != null) return h(a, b);
            await File(a).rename(b);
          },
        );

    Future<File> put(String rel, [int bytes = 64, int fill = 7]) async {
      final f = File('${tmp.path}/media/$rel');
      await f.create(recursive: true);
      await f.writeAsBytes(List<int>.filled(bytes, fill));
      return f;
    }

    String m(String rel) => '${tmp.path}/media/$rel';

    test('movie: name in the app language, sidecars, nfo, catalogue moves',
        () async {
      final v = await put('hp2.2002.x264.MKV');
      await put('hp2.2002.x264.de.forced.srt');
      await put('hp2.2002.x264-poster.jpg');
      await put('hp2.2002.x264.txt');
      await lib.addFolder('${tmp.path}/media');
      await lib.scan();
      final before = lib.file(v.path)!;
      final fp = before.fingerprint;
      final r = renamer();
      lib.assignManual(v.path, hp2);
      expect(await r.process(v.path), RenameOutcome.renamed);

      final to = m('Harry Potter und die Kammer des Schreckens (2002).mkv');
      expect(File(to).existsSync(), isTrue);
      expect(File(v.path).existsSync(), isFalse);
      expect(
          File(m('Harry Potter und die Kammer des Schreckens (2002).de.forced.srt'))
              .existsSync(),
          isTrue);
      expect(
          File(m('Harry Potter und die Kammer des Schreckens (2002)-poster.jpg'))
              .existsSync(),
          isTrue);
      expect(File(m('hp2.2002.x264.txt')).existsSync(), isTrue,
          reason: 'not a sidecar');
      final nfo = NfoData.parse(File(m(
              'Harry Potter und die Kammer des Schreckens (2002).nfo'))
          .readAsStringSync())!;
      expect((nfo.tmdbId, nfo.imdbId, nfo.year), (672, 'tt0295297', 2002));
      expect(nfo.plot, 'Harrys zweites Jahr in Hogwarts.');
      expect((nfo.confidence, nfo.method), (1.0, 'manual'));

      expect(lib.file(v.path), isNull);
      final now = lib.file(to)!;
      expect(now.fingerprint, fp);
      expect(now.status, MatchStatus.manual);
      expect(now.match!.tmdbId, 672);
      // The Play link finds it under the new name.
      expect(p.equals(lib.fileFor(tmdbId: 672, type: 'movie')!.path, to), isTrue);
      expect(lib.fileFor(imdbId: 'tt0295297', type: 'movie'), isNull,
          reason: 'the manual match had no imdb id');

      final e = journal.entryFor(to)!;
      expect(p.equals(e.from, v.path), isTrue);
      expect(e.sidecars, hasLength(2));
      // Persisted.
      final again = RenameJournal(path: journal.path);
      await again.ensureLoaded();
      expect(p.equals(again.entries.single.to, to), isTrue);

      // A scan afterwards: same file, nothing to recognise again.
      final queued = <String>[];
      lib.onNeedsRecognition = queued.addAll;
      final res = await lib.scan();
      expect(queued, isEmpty);
      expect(res.added, 0);
      expect(lib.file(to)!.status, MatchStatus.manual);

      // Again: the name is right, nothing happens.
      expect(await r.process(to), RenameOutcome.unchanged);
      expect(journal.entries, hasLength(1));
    });

    test('episode, folders, English fallback for a generic episode name',
        () async {
      settings = const RenameSettings(folders: true);
      final v = await put('in/bb.s02e03.720p.mkv');
      await lib.addFolder('${tmp.path}/media');
      await lib.scan();
      lib.applyRecognition(v.path, bb, autoThreshold: .9);
      final r = renamer();
      expect(await r.process(v.path), RenameOutcome.renamed);
      final to = m('Series/Breaking Bad (2008)/Season 02/'
          'Breaking Bad (2008) - S02E03 - Bit by a Dead Bee.mkv');
      expect(File(to).existsSync(), isTrue);
      final nfo = NfoData.parse(File('${to.substring(0, to.length - 4)}.nfo')
          .readAsStringSync())!;
      expect((nfo.isEpisode, nfo.tmdbId, nfo.season, nfo.episode),
          (true, 1396, 2, 3));
      expect(nfo.method, 'ai');
      expect(p.equals(lib.fileFor(tmdbId: 1396, type: 'tv', season: 2, episode: 3)!.path,
          to), isTrue);
    });

    test('collision: " (2)", the other file stays untouched', () async {
      final other = await put('Harry Potter und die Kammer des Schreckens (2002).mkv',
          10, 1);
      final v = await put('hp2.mkv', 64, 7);
      await lib.addFiles(<String>[v.path]);
      lib.assignManual(v.path, hp2);
      expect(await renamer().process(v.path), RenameOutcome.renamed);
      expect(other.readAsBytesSync(), List<int>.filled(10, 1));
      final to = m('Harry Potter und die Kammer des Schreckens (2002) (2).mkv');
      expect(File(to).readAsBytesSync(), List<int>.filled(64, 7));
      expect(lib.file(to), isNotNull);
    });

    test('sidecar target exists: that sidecar stays, the video moves',
        () async {
      final v = await put('hp2.mkv');
      await put('hp2.srt', 5, 1);
      final keep = await put(
          'Harry Potter und die Kammer des Schreckens (2002).srt', 5, 2);
      await lib.addFiles(<String>[v.path]);
      lib.assignManual(v.path, hp2);
      expect(await renamer().process(v.path), RenameOutcome.renamed);
      expect(keep.readAsBytesSync(), List<int>.filled(5, 2));
      expect(File(m('hp2.srt')).existsSync(), isTrue);
    });

    test('needs-review files are never renamed; auto and manual are',
        () async {
      final a = await put('a.mkv');
      final b = await put('b.mkv');
      await lib.addFiles(<String>[a.path, b.path]);
      final fired = <String>[];
      lib.onAssigned = fired.add;
      lib.applyRecognition(a.path, bb.copyWith(confidence: .6),
          autoThreshold: .9);
      expect(fired, isEmpty);
      expect(await renamer().process(a.path), RenameOutcome.notAssigned);
      expect(a.existsSync(), isTrue);
      lib.applyRecognition(b.path, bb, autoThreshold: .9);
      expect(fired, <String>[b.path]);
      lib.assignManual(a.path, hp2);
      expect(fired, <String>[b.path, a.path]);
    });

    test('playing or locked: skipped, retried later', () async {
      final v = await put('hp2.mkv');
      await lib.addFiles(<String>[v.path]);
      lib.assignManual(v.path, hp2);
      final r = renamer();
      playing.add(v.path);
      expect(await r.process(v.path), RenameOutcome.inUse);
      expect(v.existsSync(), isTrue);
      expect(r.pendingRetries, contains(v.path));
      playing.clear();
      var locked = true;
      renameHook = (a, b) async {
        if (locked) {
          throw FileSystemException('used by another process', a,
              const OSError('The process cannot access the file', 32));
        }
        await File(a).rename(b);
      };
      await r.retryPending();
      expect(v.existsSync(), isTrue);
      expect(r.pendingRetries, contains(v.path));
      expect(journal.entries, isEmpty);
      expect(RecognitionLog.instance.debugLines!.join('\n'), contains('locked'));
      locked = false;
      await r.retryPending();
      expect(v.existsSync(), isFalse);
      expect(r.pendingRetries, isEmpty);
      expect(lib.file(m('Harry Potter und die Kammer des Schreckens (2002).mkv')),
          isNotNull);
    });

    test('the player marks its file as in use', () {
      final owner = Object();
      FilesInUse.instance.playing(owner, r'D:\Filme\A.mkv');
      expect(FilesInUse.instance.contains(r'd:\filme\a.mkv'), isTrue);
      FilesInUse.instance.playing(owner, 'https://x/y.m3u8');
      expect(FilesInUse.instance.contains(r'D:\Filme\A.mkv'), isFalse);
      FilesInUse.instance.playing(owner, r'D:\Filme\A.mkv');
      FilesInUse.instance.release(owner);
      expect(FilesInUse.instance.contains(r'D:\Filme\A.mkv'), isFalse);
    });

    test('undo one: old names back (sidecars and nfo too), no new rename',
        () async {
      final v = await put('hp2.mkv');
      await put('hp2.de.srt');
      await lib.addFiles(<String>[v.path]);
      lib.assignManual(v.path, hp2);
      final r = renamer();
      await r.process(v.path);
      final to = m('Harry Potter und die Kammer des Schreckens (2002).mkv');
      final e = journal.entryFor(to)!;
      expect(await r.undo(e), isTrue);
      expect(v.existsSync(), isTrue);
      expect(File(m('hp2.de.srt')).existsSync(), isTrue);
      expect(File(m('hp2.nfo')).existsSync(), isTrue, reason: 'never deleted');
      expect(File(to).existsSync(), isFalse);
      expect(lib.file(v.path)!.keepName, isTrue);
      expect(lib.file(v.path)!.status, MatchStatus.manual);
      expect(journal.entryFor(to), isNull);
      expect(await r.undo(e), isFalse, reason: 'already undone');
      // Not renamed again.
      expect(await r.process(v.path), RenameOutcome.keepName);
      expect(v.existsSync(), isTrue);
      // keepName survives a restart.
      await lib.save();
      final again = LocalLibrary(storePath: '${tmp.path}/store/lib.json');
      await again.ensureLoaded();
      expect(again.file(v.path)!.keepName, isTrue);
    });

    test('undo refuses to overwrite', () async {
      final v = await put('hp2.mkv');
      await lib.addFiles(<String>[v.path]);
      lib.assignManual(v.path, hp2);
      final r = renamer();
      await r.process(v.path);
      await put('hp2.mkv', 3, 9); // something new took the old name
      final e = journal.entries.single;
      expect(await r.undo(e), isFalse);
      expect(File(v.path).readAsBytesSync(), List<int>.filled(3, 9));
      expect(File(e.to).existsSync(), isTrue);
    });

    test('undo the last run', () async {
      final a = await put('hp2.mkv');
      final b = await put('bb.s02e03.mkv', 80);
      final c = await put('old.mkv', 90);
      await lib.addFiles(<String>[a.path, b.path, c.path]);
      final r = renamer();
      lib.assignManual(c.path, const LocalMatch(
          tmdbId: 27205,
          type: 'movie',
          title: 'Inception',
          year: 2010,
          confidence: 1,
          method: MatchMethod.manual));
      await r.process(c.path);
      final first = journal.lastBatch;
      await Future<void>.delayed(const Duration(milliseconds: 5));
      r.beginBatch();
      expect(r.batch, isNot(first));
      lib.assignManual(a.path, hp2);
      lib.assignManual(b.path, bb);
      await r.process(a.path);
      await r.process(b.path);
      expect(journal.undoable(r.batch), hasLength(2));
      expect(await r.undoBatch(journal.lastBatch!), 2);
      expect(a.existsSync() && b.existsSync(), isTrue);
      expect(c.existsSync(), isFalse, reason: 'an earlier run');
      expect(File(m('Inception (2010).mkv')).existsSync(), isTrue);
      expect(journal.lastBatch, first);
    });

    test('rename off: only the nfo; a foreign nfo is never touched',
        () async {
      settings = const RenameSettings(rename: false);
      final v = await put('hp2.mkv');
      await lib.addFiles(<String>[v.path]);
      lib.assignManual(v.path, hp2);
      final r = renamer();
      expect(await r.process(v.path), RenameOutcome.unchanged);
      expect(v.existsSync(), isTrue);
      expect(NfoData.parse(File(m('hp2.nfo')).readAsStringSync())!.ours, isTrue);
      const foreign = '<movie><title>Mine</title></movie>';
      File(m('hp2.nfo')).writeAsStringSync(foreign);
      await r.process(v.path);
      expect(File(m('hp2.nfo')).readAsStringSync(), foreign);
      settings = const RenameSettings(rename: false, nfo: false);
      expect(await r.process(v.path), RenameOutcome.off);
    });

    test('mkv tags xml', () {
      final x = MkvTagger.tagsXml(bb, 'Breaking Bad (2008) - S02E03');
      expect(x, contains('<Name>TMDB</Name><String>tv/1396</String>'));
      expect(x, contains('<Name>AZONNE_METHOD</Name><String>ai</String>'));
      expect(x, contains('<String>Breaking Bad (2008) - S02E03</String>'));
    });
  });

  group('recognition from an nfo', () {
    test('movie nfo with ids: 100 %, no search, no AI', () async {
      final t = FakeTmdb();
      final files = <String, String>{
        '/m/whatever.nfo': '<movie><uniqueid type="tmdb">672</uniqueid>'
            '<title>Harry Potter</title><year>2002</year></movie>',
      };
      final r = Recognizer(tmdb: t, readText: (p) async => files[p]);
      final res = await r
          .recognize(LocalFile(path: '/m/whatever.mkv', size: 1, mtimeMs: 1));
      expect(res.match!.tmdbId, 672);
      expect(res.match!.confidence, 1.0);
      expect(res.match!.method, MatchMethod.nfo);
      expect(res.aiCalls, 0);
      expect(t.searches, isEmpty);
    });

    test('imdb only: looked up once', () async {
      final t = FakeTmdb();
      final r = Recognizer(
          tmdb: t,
          readText: (p) async => p == '/m/x.nfo'
              ? 'https://www.imdb.com/title/tt0295297/'
              : null);
      final res =
          await r.recognize(LocalFile(path: '/m/x.mkv', size: 1, mtimeMs: 1));
      expect((res.match!.tmdbId, res.match!.imdbId), (672, 'tt0295297'));
      expect(t.finds, 1);
      expect(t.searches, isEmpty);
    });

    test('episode: series ids from tvshow.nfo two folders up', () async {
      final t = FakeTmdb();
      final files = <String, String>{
        '/tv/Breaking Bad/tvshow.nfo':
            '<tvshow><title>Breaking Bad</title><uniqueid type="tmdb">1396</uniqueid><year>2008</year></tvshow>',
      };
      final r = Recognizer(tmdb: t, readText: (p) async => files[p]);
      final res = await r.recognize(LocalFile(
          path: '/tv/Breaking Bad/Season 2/bb.s02e03.mkv',
          size: 1,
          mtimeMs: 1));
      final m = res.match!;
      expect((m.type, m.tmdbId, m.season, m.episode), ('tv', 1396, 2, 3));
      expect(m.episodeTitle, 'Bit by a Dead Bee');
      expect(m.method, MatchMethod.nfo);
      expect(t.searches, isEmpty);
    });

    test('our own episode nfo after a rename reads back', () async {
      final t = FakeTmdb();
      final xml = const NfoData(
              isEpisode: true,
              tmdbId: 1396,
              title: 'Bit by a Dead Bee',
              showTitle: 'Breaking Bad',
              year: 2008,
              season: 2,
              episode: 3,
              ours: true)
          .toXml();
      final r = Recognizer(
          tmdb: t,
          readText: (p) async =>
              p == '/tv/Breaking Bad (2008) - S02E03 - Bit by a Dead Bee.nfo'
                  ? xml
                  : null);
      final res = await r.recognize(LocalFile(
          path: '/tv/Breaking Bad (2008) - S02E03 - Bit by a Dead Bee.mkv',
          size: 1,
          mtimeMs: 1));
      expect((res.match!.tmdbId, res.match!.confidence), (1396, 1.0));
    });

    test('an episode nfo without series ids does not count', () async {
      final t = FakeTmdb();
      final r = Recognizer(
          tmdb: t,
          readText: (p) async => p == '/tv/x.s01e01.nfo'
              ? '<episodedetails><uniqueid type="tmdb">62085</uniqueid>'
                  '<season>1</season><episode>1</episode></episodedetails>'
              : null);
      final res = await r
          .recognize(LocalFile(path: '/tv/x.s01e01.mkv', size: 1, mtimeMs: 1));
      expect(res.match?.method, isNot(MatchMethod.nfo));
    });
    test('the queue reads a real .nfo next to the file (default reader)',
        () async {
      final dir = await Directory.systemTemp.createTemp('fq_nfoq');
      addTearDown(() async {
        await Future<void>.delayed(const Duration(milliseconds: 800));
        if (dir.existsSync()) dir.deleteSync(recursive: true);
      });
      final v = File('${dir.path}/random name.mkv');
      await v.writeAsBytes(List<int>.filled(4000, 7));
      await File('${dir.path}/random name.nfo').writeAsString(
          '<movie><uniqueid type="tmdb" default="true">672</uniqueid>'
          '<title>Harry Potter</title><year>2002</year></movie>');
      final lib = LocalLibrary(storePath: '${dir.path}/lib.json', minBytes: 1);
      await lib.addFiles(<String>[v.path]);
      final t = FakeTmdb();
      final q = RecognitionQueue(lib, () => Recognizer(tmdb: t),
          aiMinInterval: Duration.zero);
      q.enqueue(<String>[v.path]);
      await q.idle();
      final f = lib.file(v.path)!;
      expect(f.status, MatchStatus.auto);
      expect(f.match!.method, MatchMethod.nfo);
      expect(f.match!.tmdbId, 672);
      expect(t.searches, isEmpty);
    });
  });
}
