import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// The engine built for this computer by native/fqtorrent/build.sh host.
String? hostEngineLibrary() {
  final override = Platform.environment['AZONNE_TEST_NATIVE_LIBRARY'];
  if (override != null && override.isNotEmpty) {
    final native = File(override);
    return native.existsSync() ? native.absolute.path : null;
  }
  final f = File('native/fqtorrent/build/host/libfqtorrent.so');
  return f.existsSync() ? f.absolute.path : null;
}

List<int> bencode(Object? v) {
  final out = BytesBuilder();
  void enc(Object? x) {
    if (x is int) {
      out.add(utf8.encode('i${x}e'));
    } else if (x is String) {
      final b = utf8.encode(x);
      out.add(utf8.encode('${b.length}:'));
      out.add(b);
    } else if (x is List<int> && x is Uint8List) {
      out.add(utf8.encode('${x.length}:'));
      out.add(x);
    } else if (x is List) {
      out.addByte(0x6c);
      x.forEach(enc);
      out.addByte(0x65);
    } else if (x is Map<String, Object?>) {
      out.addByte(0x64);
      final keys = x.keys.toList()..sort();
      for (final k in keys) {
        enc(k);
        enc(x[k]);
      }
      out.addByte(0x65);
    } else {
      throw ArgumentError('cannot bencode $x');
    }
  }

  enc(v);
  return out.takeBytes();
}

/// A single-file .torrent for [file] with a web seed at [webSeed].
({List<int> torrent, String infoHash}) makeTorrent(File file, String webSeed,
    {int pieceLength = 256 * 1024}) {
  final bytes = file.readAsBytesSync();
  final pieces = BytesBuilder();
  for (var i = 0; i < bytes.length; i += pieceLength) {
    final end = i + pieceLength > bytes.length ? bytes.length : i + pieceLength;
    pieces.add(sha1.convert(bytes.sublist(i, end)).bytes);
  }
  final info = <String, Object?>{
    'length': bytes.length,
    'name': file.uri.pathSegments.last,
    'piece length': pieceLength,
    'pieces': pieces.takeBytes(),
  };
  final ih = sha1.convert(bencode(info)).toString();
  final torrent = bencode(<String, Object?>{
    'info': info,
    'url-list': webSeed,
    'created by': 'AZonne tests',
  });
  return (torrent: torrent, infoHash: ih);
}

/// Serves [dir]'s files with Range support (a web seed) and [extra] paths.
Future<HttpServer> serveFiles(Directory dir, {Map<String, List<int>> extra = const {}}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    final path = Uri.decodeComponent(req.uri.path);
    final res = req.response;
    if (extra.containsKey(path)) {
      res.headers.contentType = ContentType('application', 'x-bittorrent');
      res.add(extra[path]!);
      await res.close();
      return;
    }
    final f = File('${dir.path}${path.replaceFirst('/files', '')}');
    if (!f.existsSync()) {
      res.statusCode = 404;
      await res.close();
      return;
    }
    final len = f.lengthSync();
    final range = req.headers.value('range');
    var start = 0, end = len - 1;
    if (range != null) {
      final m = RegExp(r'bytes=(\d*)-(\d*)').firstMatch(range)!;
      if (m.group(1)!.isNotEmpty) start = int.parse(m.group(1)!);
      if (m.group(2)!.isNotEmpty) end = int.parse(m.group(2)!);
      res.statusCode = 206;
      res.headers.set('content-range', 'bytes $start-$end/$len');
    }
    res.headers.set('accept-ranges', 'bytes');
    res.contentLength = end - start + 1;
    await res.addStream(f.openRead(start, end + 1));
    await res.close();
  });
  return server;
}

Future<File?> makeClip(Directory dir, {int seconds = 12}) async {
  try {
    final p = '${dir.path}/clip.mp4';
    final r = await Process.run('ffmpeg', <String>[
      '-loglevel', 'error', '-f', 'lavfi', '-i', 'testsrc2=size=640x360:rate=24',
      '-f', 'lavfi', '-i', 'sine=frequency=440', '-t', '$seconds', '-c:v', 'libx264',
      '-preset', 'ultrafast', '-b:v', '2M', '-c:a', 'aac', '-movflags', '+faststart', '-y', p,
    ]);
    return r.exitCode == 0 ? File(p) : null;
  } on ProcessException {
    return null;
  }
}

class RangeResponse {
  RangeResponse(this.status, this.headers, this.body);
  final int status;
  final HttpHeaders headers;
  final List<int> body;
}

Future<RangeResponse> rangeGet(String url, [String? range]) async {
  final c = HttpClient();
  try {
    final req = await c.getUrl(Uri.parse(url));
    if (range != null) req.headers.set('range', range);
    final res = await req.close();
    final b = BytesBuilder();
    await for (final chunk in res) {
      b.add(chunk);
    }
    return RangeResponse(res.statusCode, res.headers, b.takeBytes());
  } finally {
    c.close(force: true);
  }
}
