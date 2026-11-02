import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flixquest/desktop/desktop_downloads.dart';
import 'package:flixquest/desktop/desktop_files.dart';
import 'package:flixquest/desktop/hls.dart';
import 'package:flixquest/models/offline_download.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart' as pc;

Uint8List _encrypt(Uint8List data, Uint8List key, Uint8List iv) {
  final c = pc.PaddedBlockCipherImpl(
      pc.PKCS7Padding(), pc.CBCBlockCipher(pc.AESEngine()))
    ..init(
        true,
        pc.PaddedBlockCipherParameters<pc.CipherParameters,
                pc.CipherParameters>(
            pc.ParametersWithIV<pc.KeyParameter>(pc.KeyParameter(key), iv),
            null));
  return c.process(data);
}

void main() {
  late HttpServer server;
  late Directory tmp;
  late Uri base;
  final key = Uint8List.fromList(List.generate(16, (i) => i * 7 % 256));
  final seg = [
    for (var i = 0; i < 3; i++)
      Uint8List.fromList(List.filled(1000 + i, 65 + i))
  ];
  final file = Uint8List.fromList(List.generate(200000, (i) => i % 251));
  var lastRange = '';

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('fqdl');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = Uri.parse('http://127.0.0.1:${server.port}/');
    server.listen((req) async {
      final p = req.uri.path;
      final res = req.response;
      if (p == '/master.m3u8') {
        res.headers.contentType =
            ContentType('application', 'vnd.apple.mpegurl');
        res.write(
            '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360\nlow.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=3000000,RESOLUTION=1920x1080\nhi.m3u8\n');
      } else if (p == '/hi.m3u8') {
        res.headers.contentType =
            ContentType('application', 'vnd.apple.mpegurl');
        res.write(
            '#EXTM3U\n#EXT-X-MEDIA-SEQUENCE:5\n#EXT-X-KEY:METHOD=AES-128,URI="key.bin"\n#EXTINF:4,\ns0.ts\n#EXTINF:4,\ns1.ts\n#EXTINF:4,\ns2.ts\n#EXT-X-ENDLIST\n');
      } else if (p == '/key.bin') {
        res.add(key);
      } else if (p.startsWith('/s')) {
        final i = int.parse(p.substring(2, 3));
        res.add(_encrypt(seg[i], key, Uint8List.fromList(sequenceIv(5 + i))));
      } else if (p == '/movie.mp4') {
        final range = req.headers.value('range');
        lastRange = range ?? '';
        if (range != null) {
          final from = int.parse(range.split('=')[1].split('-')[0]);
          res.statusCode = 206;
          res.contentLength = file.length - from;
          res.add(file.sublist(from));
        } else {
          res.contentLength = file.length;
          res.add(file);
        }
      } else {
        res.statusCode = 404;
      }
      await res.close();
    });
  });

  tearDown(() async {
    await server.close(force: true);
    await tmp.delete(recursive: true);
  });

  DesktopDownloadService service() => DesktopDownloadService(
      stateDir: () async => tmp, targetDir: () async => tmp);

  Future<OfflineDownload> waitDone(DesktopDownloadService s, String id) async {
    for (var i = 0; i < 200; i++) {
      final d = (await s.getDownloads()).firstWhere((d) => d.id == id);
      if (d.state == OfflineDownloadState.completed ||
          d.state == OfflineDownloadState.failed) {
        return d;
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    throw TimeoutException('download');
  }

  OfflineDownloadRequest req(String id, String path) => OfflineDownloadRequest(
      id: id,
      url: base.resolve(path).toString(),
      format: 'hls',
      title: 'Film: A/B',
      mediaType: 'movie',
      quality: '1080p');

  test('HLS: best variant, AES-128 decrypted, segments joined', () async {
    final s = service();
    await s.enqueue(req('movie_1', 'master.m3u8'));
    final d = await waitDone(s, 'movie_1');
    expect(d.state, OfflineDownloadState.completed, reason: d.error);
    final out = File(s.fileFor('movie_1')!);
    expect(out.path.endsWith('Film_ A_B [1080p].ts'), isTrue);
    expect(await out.readAsBytes(), [...seg[0], ...seg[1], ...seg[2]]);
    // A second request for a finished title says so.
    expect(
        () => s.enqueue(req('movie_1', 'master.m3u8')),
        throwsA(isA<PlatformException>()
            .having((e) => e.code, 'code', 'ALREADY_DOWNLOADED')));
  });

  test('direct file, resumed with Range after an interruption', () async {
    final s = service();
    final partPath = '${tmp.path}/Film_ A_B [1080p].mp4.part';
    await File(partPath).writeAsBytes(file.sublist(0, 50000));
    // A state file from a run that was interrupted.
    await File('${tmp.path}/desktop_downloads.json').writeAsString(jsonEncode([
      {
        'request': {
          'id': 'movie_2',
          'url': '${base.resolve('movie.mp4')}',
          'title': 'Film: A/B',
          'mediaType': 'movie',
          'quality': '1080p'
        },
        'createdAt': 1,
        'state': 'downloading',
        'path': '${tmp.path}/Film_ A_B [1080p].mp4',
      }
    ]));
    final d = await waitDone(s, 'movie_2');
    expect(d.state, OfflineDownloadState.completed, reason: d.error);
    expect(lastRange, 'bytes=50000-');
    expect(await File(s.fileFor('movie_2')!).readAsBytes(), file);
  });

  test('remove deletes the file', () async {
    final s = service();
    await s.enqueue(req('movie_3', 'movie.mp4'));
    await waitDone(s, 'movie_3');
    final p = s.fileFor('movie_3')!;
    await s.remove('movie_3');
    expect(File(p).existsSync(), isFalse);
    expect(await s.getDownloads(), isEmpty);
  });

  test('safe names for Windows', () {
    expect(DesktopFiles.safeName('CON'), '_CON');
    expect(DesktopFiles.safeName('a:b?c. '), 'a_b_c');
    // 4.6.0 D3d: a cut never leaves a trailing dot/space; COM5-9/LPT4-9.
    expect(DesktopFiles.safeName('ab. cd', max: 4), 'ab');
    expect(DesktopFiles.safeName('com7.mkv'), '_com7.mkv');
    expect(DesktopFiles.safeName('LPT9'), '_LPT9');
    expect(DesktopFiles.safeName('Console'), 'Console');
  });

  test('master playlist parsing picks by height cap and audio language', () {
    final m = parseMaster(
        '#EXTM3U\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",LANGUAGE="en",URI="en.m3u8"\n#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",LANGUAGE="de",DEFAULT=YES,URI="de.m3u8"\n#EXT-X-STREAM-INF:BANDWIDTH=1,RESOLUTION=1280x720,AUDIO="a"\n720.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=2,RESOLUTION=3840x2160,AUDIO="a"\n2160.m3u8\n',
        Uri.parse('http://x/'));
    final v = m.pick(maxHeight: 1080)!;
    expect(v.height, 720);
    expect(m.audioFor(v, languages: ['de'])!.uri.path, '/de.m3u8');
    expect(m.audioFor(v, languages: ['fr'])!.language, 'de');
  });
}
