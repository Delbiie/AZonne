// 4.7.5: a simulated engine with several torrents (hold/select/focus/
// pause). Each torrent has its own swarm clock: one status poll is one
// second of its swarm time.
import 'dart:convert';

import 'package:flixquest/torrent/torrent_engine.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class SimNative implements TorrentNative {
  @override
  ({int port, String token}) start(String configJson) =>
      (port: 1, token: 'tok');
  @override
  void stop() {}
}

class SimTorrent {
  SimTorrent(this.files, {this.rate = 1048576.0, this.seeds = 5});
  final List<(String, int)> files;
  double rate;
  int seeds;
  int peers = 12;
  double t = 0;
  int polls = 0;
  int fileIdx = -1;
  bool hold = false;
  bool paused = false;
  double bytes = 0;
  int target = 6 << 20;
  bool added = false;
  bool removed = false;
  final List<Map<String, dynamic>> selects = <Map<String, dynamic>>[];
  final List<bool> pauses = <bool>[];
  final List<Map<String, dynamic>> focuses = <Map<String, dynamic>>[];

  DateTime now() =>
      DateTime(2026).add(Duration(milliseconds: (t * 1000).round()));
  int get size => fileIdx < 0 ? 0 : files[fileIdx].$2;

  void tick() {
    t += 1;
    if (fileIdx >= 0 && !paused) bytes += rate;
  }

  Map<String, Object?> status(String id, {bool withFiles = false, int? at}) {
    final have = bytes.floor().clamp(0, size);
    return <String, Object?>{
      'id': id,
      'hasInfo': polls >= 1,
      'hold': polls >= 1 && hold,
      'fileIdx': fileIdx,
      'file': fileIdx < 0 ? '' : files[fileIdx].$1,
      'fileSize': size,
      'downloaded': have,
      'usefulBytes': have,
      'progress': size == 0 ? 0 : have / size,
      'startBytes': target,
      'startReady': have.clamp(0, target),
      'ready': fileIdx >= 0 && have >= target,
      'peers': peers,
      'seeds': seeds,
      'downSpeed': fileIdx < 0 || paused ? 0 : rate,
      'streamPath': '/tok/stream/$id',
      if (at != null) 'at': at,
      if (at != null) 'aheadBytes': (have - at).clamp(0, 1 << 62),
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
}

class MultiSim {
  MultiSim(this.torrents);
  final Map<String, SimTorrent> torrents;

  SimTorrent _of(String id) => torrents[id.toLowerCase()]!;

  late final http.Client client = MockClient((req) async {
    final p = req.url.path;
    final id = p.split('/').last;
    if (p == '/tok/api/add') {
      final b = jsonDecode(req.body) as Map<String, dynamic>;
      final h = (b['infoHash'] as String).toLowerCase();
      final t = _of(h)
        ..added = true
        ..removed = false
        ..hold = b['hold'] == true;
      if (!t.hold) t.fileIdx = (b['fileIdx'] as int?) ?? 0;
      return http.Response(jsonEncode(t.status(h)), 200);
    }
    if (p.startsWith('/tok/api/status/')) {
      final t = _of(id);
      final withFiles = req.url.queryParameters['files'] == '1';
      final at = int.tryParse(req.url.queryParameters['at'] ?? '');
      if (!withFiles) {
        t.polls++;
        t.tick();
      }
      return http.Response(
          jsonEncode(t.status(id, withFiles: withFiles, at: at)), 200);
    }
    if (p.startsWith('/tok/api/select/')) {
      final t = _of(id);
      final b = jsonDecode(req.body) as Map<String, dynamic>;
      t.selects.add(b);
      t.fileIdx = b['fileIdx'] as int;
      t.hold = false;
      if (b['startBytes'] != null) t.target = b['startBytes'] as int;
      return http.Response(jsonEncode(t.status(id)), 200);
    }
    if (p.startsWith('/tok/api/focus/')) {
      if (req.body.isNotEmpty) {
        _of(id).focuses.add(jsonDecode(req.body) as Map<String, dynamic>);
      }
      return http.Response('{"ok":true}', 200);
    }
    if (p.startsWith('/tok/api/pause/')) {
      final t = _of(id);
      final b = jsonDecode(req.body) as Map<String, dynamic>;
      t.paused = b['paused'] == true;
      t.pauses.add(t.paused);
      return http.Response('{"ok":true}', 200);
    }
    if (req.method == 'DELETE') {
      if (torrents.containsKey(id.toLowerCase())) _of(id).removed = true;
      return http.Response('{}', 200);
    }
    return http.Response('{"error":"not found"}', 404);
  });

  TorrentEngine engine() => TorrentEngine(SimNative(), client: client);
}
