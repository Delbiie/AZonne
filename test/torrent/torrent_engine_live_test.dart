// Live: the public-domain Big Buck Bunny torrent through the real engine via
// dart:ffi. Uses the swarm (trackers/DHT) where the network allows it, and
// the torrent's web seed otherwise.
@Tags(<String>['live'])
library;

import 'dart:io';

import 'package:flixquest/torrent/torrent_engine.dart';
import 'package:flixquest/torrent/torrent_session.dart';
import 'package:flutter_test/flutter_test.dart';

import 'torrent_test_support.dart';

const bbb = '08ada5a7a6183aae1e09d831df6748d566095a10';

void main() {
  final lib = hostEngineLibrary();
  test('Big Buck Bunny streams with valid Range answers', () async {
    final tmp = Directory.systemTemp.createTempSync('fqtlive');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final engine = TorrentEngine(FfiTorrentNative(lib));
    await engine.ensureStarted(TorrentEngineConfig(cacheDir: tmp.path, uploadLimit: -1));
    addTearDown(engine.stop);
    final session = TorrentSession(
      engine,
      const TorrentRequest(
        infoHash: bbb,
        torrentUrl: 'https://webtorrent.io/torrents/big-buck-bunny.torrent',
        sources: <String>[
          'tracker:udp://tracker.opentrackr.org:1337/announce',
          'tracker:wss://tracker.webtorrent.dev',
          'dht:$bbb',
        ],
      ),
      pollEvery: const Duration(milliseconds: 250),
      metadataTimeout: const Duration(seconds: 60),
    );
    final sw = Stopwatch()..start();
    final url = await session.start().timeout(const Duration(minutes: 3));
    final st = session.status!;
    // ignore: avoid_print
    print('BBB ready in ${sw.elapsedMilliseconds} ms: ${st.file} '
        '${st.fileSize} B, peers ${st.peers}, ${st.downSpeed} B/s');
    expect(st.file, endsWith('.mp4'));
    var r = await rangeGet(url, 'bytes=0-65535');
    expect(r.status, 206);
    expect(r.headers.value('content-range'), 'bytes 0-65535/${st.fileSize}');
    expect(String.fromCharCodes(r.body.sublist(4, 8)), 'ftyp');
    final seek = (st.fileSize * 0.4).round();
    r = await rangeGet(url, 'bytes=$seek-${seek + 262143}');
    expect(r.status, 206);
    expect(r.body.length, 262144);
    final probe = await Process.run('ffprobe', <String>[
      '-v', 'error', '-show_entries', 'stream=codec_name,width', '-of', 'csv=p=0', url,
    ]);
    expect('${probe.stdout}', contains('h264'));
    await session.stop();
  }, skip: lib == null ? 'build the host engine first' : null, timeout: const Timeout(Duration(minutes: 5)));
}
