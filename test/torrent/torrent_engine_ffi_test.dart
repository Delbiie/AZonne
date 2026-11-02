// The real engine (libfqtorrent.so built for this computer) driven through
// the same dart:ffi + HTTP code the app uses on Android. The torrent's
// metadata and pieces come from a local web seed, so the test needs no
// network; pieces are hash-checked like any peer's.
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flixquest/torrent/torrent_engine.dart';
import 'package:flixquest/torrent/torrent_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'torrent_test_support.dart';

void main() {
  final lib = hostEngineLibrary();
  final skip = lib == null ? 'run native/fqtorrent/build.sh host first' : null;

  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('fqt'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('streams a torrent over localhost with valid Range answers', () async {
    final media = Directory('${tmp.path}/media')..createSync();
    final clip = await makeClip(media);
    if (clip == null) {
      markTestSkipped('ffmpeg not installed');
      return;
    }
    final want = clip.readAsBytesSync();
    late HttpServer server;
    final made = <String, List<int>>{};
    server = await serveFiles(media, extra: made);
    final t = makeTorrent(clip, 'http://127.0.0.1:${server.port}/files/');
    made['/clip.torrent'] = t.torrent;

    final engine = TorrentEngine(FfiTorrentNative(lib));
    await engine.ensureStarted(TorrentEngineConfig(
      cacheDir: '${tmp.path}/cache',
      noDht: true,
      noDefaultTrackers: true,
      startBytes: 1 << 20,
      uploadLimit: -1,
    ));
    addTearDown(engine.stop);
    addTearDown(() => server.close(force: true));

    final session = TorrentSession(
      engine,
      TorrentRequest(
        infoHash: t.infoHash,
        fileIdx: 0,
        torrentUrl: 'http://127.0.0.1:${server.port}/clip.torrent',
        sources: const <String>['tracker:udp://127.0.0.1:1/announce'],
      ),
      pollEvery: const Duration(milliseconds: 200),
    );
    final phases = <TorrentPhase>[];
    session.progress.listen((p) => phases.add(p.phase));
    final url = await session.start().timeout(const Duration(seconds: 60));
    expect(url, startsWith('http://127.0.0.1:'));
    expect(url, contains('/stream/${t.infoHash}'));
    expect(session.last.phase, TorrentPhase.ready);
    await Future<void>.delayed(Duration.zero);
    expect(phases.first, TorrentPhase.connecting);
    expect(phases.last, TorrentPhase.ready);
    final st = session.status!;
    expect(st.ready, isTrue);
    expect(st.fileSize, want.length);
    expect(st.file, 'clip.mp4');
    expect(st.bufferPercent, 100);

    // The first request ExoPlayer makes, a seek, the tail, past the end.
    var r = await rangeGet(url, 'bytes=0-1023');
    expect(r.status, 206);
    expect(r.headers.value('content-range'), 'bytes 0-1023/${want.length}');
    expect(r.headers.value('accept-ranges'), 'bytes');
    expect(r.headers.contentType?.mimeType, 'video/mp4');
    expect(r.body, want.sublist(0, 1024));
    expect(String.fromCharCodes(r.body.sublist(4, 8)), 'ftyp');
    final mid = want.length ~/ 2;
    r = await rangeGet(url, 'bytes=$mid-${mid + 99999}');
    expect(r.status, 206);
    expect(r.body, want.sublist(mid, mid + 100000));
    r = await rangeGet(url, 'bytes=-5000');
    expect(r.status, 206);
    expect(r.body, want.sublist(want.length - 5000));
    r = await rangeGet(url, 'bytes=${want.length + 1}-');
    expect(r.status, 416);
    r = await rangeGet(url);
    expect(r.status, 200);
    expect(sha1.convert(r.body), sha1.convert(want));

    // A demuxer plays it straight from the engine.
    final probe = await Process.run('ffprobe', <String>[
      '-v', 'error', '-show_entries', 'stream=codec_name', '-of', 'csv=p=0', url,
    ]);
    expect(probe.exitCode, 0, reason: '${probe.stderr}');
    expect('${probe.stdout}', allOf(contains('h264'), contains('aac')));

    // Stopping removes the torrent and its data.
    final dataDir = Directory('${tmp.path}/cache/${t.infoHash}');
    expect(dataDir.existsSync(), isTrue);
    await session.stop();
    expect(dataDir.existsSync(), isFalse);
    expect((await rangeGet(url, 'bytes=0-1')).status, 404);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));

  test('errors, status of unknown torrents, cache clear, restart', () async {
    final engine = TorrentEngine(FfiTorrentNative(lib));
    final cfg = TorrentEngineConfig(cacheDir: '${tmp.path}/c', noDht: true, noDefaultTrackers: true);
    await engine.ensureStarted(cfg);
    addTearDown(engine.stop);
    await expectLater(engine.add(const TorrentRequest(infoHash: 'nothex')),
        throwsA(isA<TorrentEngineException>()));
    await expectLater(engine.status('a' * 40), throwsA(isA<TorrentEngineException>()));
    final leftover = Directory('${tmp.path}/c/${'b' * 40}')..createSync(recursive: true);
    File('${leftover.path}/x').writeAsBytesSync(List<int>.filled(4096, 1));
    expect(await engine.cacheBytes(), 4096);
    expect(await engine.clearCache(), 4096);
    expect(leftover.existsSync(), isFalse);
    // Same config: no restart; a new one restarts on a new port/token.
    final before = engine.baseUrl;
    await engine.ensureStarted(cfg);
    expect(engine.baseUrl, before);
    await engine.ensureStarted(TorrentEngineConfig(
        cacheDir: '${tmp.path}/c', noDht: true, noDefaultTrackers: true, uploadLimit: 100 * 1024));
    expect(engine.baseUrl, isNot(before));
    // A torrent that never gets metadata stalls out.
    final s = TorrentSession(engine, TorrentRequest(infoHash: 'c' * 40),
        pollEvery: const Duration(milliseconds: 100),
        metadataTimeout: const Duration(seconds: 1));
    await expectLater(s.start(), throwsA(isA<TorrentStallException>()));
    expect(s.last.phase, TorrentPhase.stalled);
    await s.stop();
  }, skip: skip);
}
