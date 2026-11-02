import 'dart:convert';

import 'package:flixquest/torrent/torrent_engine.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _Native implements TorrentNative {
  @override
  ({int port, String token}) start(String configJson) =>
      (port: 1, token: 'tok');
  @override
  void stop() {}
}

/// A simulated engine with hold/select: each status poll is one second of
/// swarm time; bytes arrive at [rate] (bytes/s) once a file is selected.
class SimEngine {
  SimEngine({
    required this.files,
    this.rate = 1048576.0,
    this.seeds = 5,
    this.peers = 12,
    this.metadataPolls = 1,
    this.supportsHold = true,
    this.pieceLength = 0,
  });

  /// 4.7.6: > 0: startReady / aheadBytes count whole pieces only (as the
  /// engine does), startReceived / aheadReceived every byte.
  int pieceLength;

  final List<(String, int)> files;
  double Function(double t)? rateAt;
  double rate;
  int seeds;
  int peers;
  int metadataPolls;
  bool supportsHold;

  final List<String> calls = <String>[];
  final List<Map<String, dynamic>> selects = <Map<String, dynamic>>[];
  final List<Map<String, dynamic>> focuses = <Map<String, dynamic>>[];
  final Set<String> removed = <String>{};
  int polls = 0;
  double t = 0;
  int fileIdx = -1;
  bool hold = false;
  double bytes = 0;
  int target = 6 << 20;
  int focusAt = 0;
  bool payloadBeforeSelect = false;

  DateTime now() =>
      DateTime(2026).add(Duration(milliseconds: (t * 1000).round()));

  int get size => fileIdx < 0 ? 0 : files[fileIdx].$2;

  Map<String, Object?> status(String id, {bool withFiles = false, int? at}) {
    final info = polls >= metadataPolls;
    final have = bytes.floor().clamp(0, size == 0 ? 0 : size);
    return <String, Object?>{
      'id': id,
      'hasInfo': info,
      'hold': info && hold && supportsHold,
      'fileIdx': fileIdx,
      'file': fileIdx < 0 ? '' : files[fileIdx].$1,
      'fileSize': size,
      'downloaded': have,
      'usefulBytes': have,
      'progress': size == 0 ? 0 : have / size,
      'startBytes': target,
      'startReady': _whole(have).clamp(0, target),
      'startReceived': have.clamp(0, target),
      'pieceLength': pieceLength,
      'ready': fileIdx >= 0 && _whole(have) >= target,
      'peers': peers,
      'seeds': seeds,
      'downSpeed': fileIdx < 0 ? 0 : rate,
      'streamPath': '/tok/stream/$id',
      if (at != null) 'at': at,
      if (at != null) 'aheadBytes': (_whole(have) - at).clamp(0, 1 << 62),
      if (at != null) 'aheadReceived': (have - at).clamp(0, 1 << 62),
      if (withFiles)
        'files': <Object>[
          for (var i = 0; i < files.length; i++)
            <String, Object>{
              'index': i,
              'path': files[i].$1,
              'size': files[i].$2
            }
        ],
    };
  }

  int _whole(int have) => pieceLength <= 0 || have >= size
      ? have
      : have ~/ pieceLength * pieceLength;

  void _tick() {
    t += 1;
    if (fileIdx >= 0) {
      final r = rateAt?.call(t) ?? rate;
      rate = r;
      bytes += r;
    }
  }

  late final http.Client client = MockClient((req) async {
    final p = req.url.path;
    calls.add('${req.method} $p');
    if (p == '/tok/api/add') {
      final b = jsonDecode(req.body) as Map<String, dynamic>;
      hold = b['hold'] == true;
      if (!hold || !supportsHold) {
        // Old behaviour: the hinted (or largest) file at once.
        fileIdx = (b['fileIdx'] as int?) ?? 0;
        payloadBeforeSelect = true;
      }
      return http.Response(jsonEncode(status('h1')), 200);
    }
    if (p.startsWith('/tok/api/status/')) {
      final withFiles = req.url.queryParameters['files'] == '1';
      final at = int.tryParse(req.url.queryParameters['at'] ?? '');
      if (!withFiles) {
        polls++;
        _tick();
      }
      return http.Response(
          jsonEncode(status('h1', withFiles: withFiles, at: at)), 200);
    }
    if (p.startsWith('/tok/api/select/')) {
      final b = jsonDecode(req.body) as Map<String, dynamic>;
      selects.add(b);
      fileIdx = b['fileIdx'] as int;
      hold = false;
      if (b['startBytes'] != null) target = b['startBytes'] as int;
      return http.Response(jsonEncode(status('h1')), 200);
    }
    if (p.startsWith('/tok/api/focus/')) {
      focuses.add(jsonDecode(req.body) as Map<String, dynamic>);
      return http.Response('{"ok":true}', 200);
    }
    if (req.method == 'DELETE') {
      removed.add(p.split('/').last);
      return http.Response('{}', 200);
    }
    return http.Response('{"error":"not found"}', 404);
  });

  Future<TorrentEngine> engine() async {
    final e = TorrentEngine(_Native(), client: client);
    await e.ensureStarted(const TorrentEngineConfig(cacheDir: '/tmp/fq-sim'));
    return e;
  }
}
