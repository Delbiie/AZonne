import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:http/http.dart' as http;

import '../desktop/platform.dart';

/// What the engine reports about one torrent (GET /api/status).
class TorrentStatus {
  const TorrentStatus({
    required this.id,
    this.name = '',
    this.hasInfo = false,
    this.file = '',
    this.fileIdx = -1,
    this.fileSize = 0,
    this.downloaded = 0,
    this.progress = 0,
    this.startBytes = 0,
    this.startReady = 0,
    this.bufferPercent = 0,
    this.ready = false,
    this.peers = 0,
    this.seeds = 0,
    this.totalPeers = 0,
    this.downSpeed = 0,
    this.upSpeed = 0,
    this.streamPath = '',
    this.files = const <TorrentFileInfo>[],
    this.at = 0,
    this.aheadBytes = 0,
    this.pinned = false,
    this.hold = false,
    this.usefulBytes = 0,
    this.pieceLength = 0,
    this.startReceived = 0,
    this.aheadReceived = 0,
    this.released = false,
  });

  factory TorrentStatus.fromJson(Map<String, dynamic> m) {
    num n(String k) => (m[k] as num?) ?? 0;
    return TorrentStatus(
      id: m['id'] as String? ?? '',
      name: m['name'] as String? ?? '',
      hasInfo: m['hasInfo'] == true,
      file: m['file'] as String? ?? '',
      fileIdx: n('fileIdx').toInt(),
      fileSize: n('fileSize').toInt(),
      downloaded: n('downloaded').toInt(),
      progress: n('progress').toDouble(),
      startBytes: n('startBytes').toInt(),
      startReady: n('startReady').toInt(),
      bufferPercent: n('bufferPercent').toDouble(),
      ready: m['ready'] == true,
      peers: n('peers').toInt(),
      seeds: n('seeds').toInt(),
      totalPeers: n('totalPeers').toInt(),
      downSpeed: n('downSpeed').toDouble(),
      upSpeed: n('upSpeed').toDouble(),
      streamPath: m['streamPath'] as String? ?? '',
      at: n('at').toInt(),
      aheadBytes: n('aheadBytes').toInt(),
      pinned: m['pinned'] == true,
      hold: m['hold'] == true,
      usefulBytes: n('usefulBytes').toInt(),
      pieceLength: n('pieceLength').toInt(),
      startReceived: n('startReceived').toInt(),
      aheadReceived: n('aheadReceived').toInt(),
      released: m['released'] == true,
      files: <TorrentFileInfo>[
        for (final f in (m['files'] as List?) ?? const <Object?>[])
          TorrentFileInfo(
            (f as Map)['index'] as int,
            f['path'] as String,
            (f['size'] as num).toInt(),
          ),
      ],
    );
  }

  final String id;
  final String name;
  final bool hasInfo;
  final String file;
  final int fileIdx;
  final int fileSize;
  final int downloaded;
  final double progress;
  final int startBytes;
  final int startReady;
  final double bufferPercent;
  final bool ready;
  final int peers;
  final int seeds;
  final int totalPeers;
  final double downSpeed;
  final double upSpeed;
  final String streamPath;
  final List<TorrentFileInfo> files;

  /// With [TorrentEngine.status] `at`: that byte offset and the complete
  /// bytes in a row from it (what is ready ahead of a play position).
  final int at;
  final int aheadBytes;

  /// In the long-term resume cache (never trimmed or cleared).
  final bool pinned;

  /// 4.7.5: metadata only, waiting for [TorrentEngine.select].
  final bool hold;

  /// 4.7.6: bytes of the start target (with `at`: of the window ahead)
  /// received so far, partial pieces included: the progress shown while
  /// big pieces fill ([startReady] / [aheadBytes] count verified whole
  /// pieces only). 0 from an older engine.
  final int startReceived;
  final int aheadReceived;

  /// 4.7.6: the head is in and the rest of the file is wanted too.
  final bool released;

  /// Useful payload bytes received so far (the pre-flight's rate samples).
  final int usefulBytes;

  /// The torrent's piece size, bytes (0 before the metadata).
  final int pieceLength;
}

class TorrentFileInfo {
  const TorrentFileInfo(this.index, this.path, this.size);
  final int index;
  final String path;
  final int size;
}

/// Engine settings; mirrors the Go engine's Config.
class TorrentEngineConfig {
  const TorrentEngineConfig({
    required this.cacheDir,
    this.cacheMaxBytes = 0,
    this.uploadLimit = 0,
    this.seedAfterComplete = false,
    this.maxConnsPerTorrent = 55,
    this.maxHalfOpen = 40,
    this.startBytes = 0,
    this.noDht = false,
    this.noDefaultTrackers = false,
  });

  final String cacheDir;
  final int cacheMaxBytes;

  /// Bytes/s; 0: unlimited; negative: no upload.
  final int uploadLimit;
  final bool seedAfterComplete;
  final int maxConnsPerTorrent;
  final int maxHalfOpen;
  final int startBytes;
  final bool noDht;
  final bool noDefaultTrackers;

  Map<String, Object?> toJson() => <String, Object?>{
        'cacheDir': cacheDir,
        'cacheMaxBytes': cacheMaxBytes,
        'uploadLimit': uploadLimit,
        'seedAfterComplete': seedAfterComplete,
        'maxConnsPerTorrent': maxConnsPerTorrent,
        'maxHalfOpen': maxHalfOpen,
        if (startBytes > 0) 'startBytes': startBytes,
        'noDHT': noDht,
        'noDefaultTrackers': noDefaultTrackers,
      };
}

class TorrentEngineException implements Exception {
  TorrentEngineException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Starts and stops the native engine (libfqtorrent.so, fqtorrent.dll on
/// Windows) through dart:ffi.
abstract class TorrentNative {
  /// Returns the engine's {port, token}.
  ({int port, String token}) start(String configJson);
  void stop();
}

typedef _StartC = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _StopC = Void Function();
typedef _StopD = void Function();
typedef _FreeC = Void Function(Pointer<Utf8>);
typedef _FreeD = void Function(Pointer<Utf8>);

class FfiTorrentNative implements TorrentNative {
  FfiTorrentNative([String? libraryPath])
      : _lib =
            DynamicLibrary.open(libraryPath ?? nativeLibraryPath('fqtorrent'));

  final DynamicLibrary _lib;
  late final _start = _lib.lookupFunction<_StartC, _StartC>('fqt_start');
  late final _stop = _lib.lookupFunction<_StopC, _StopD>('fqt_stop');
  late final _free = _lib.lookupFunction<_FreeC, _FreeD>('fqt_free');

  @override
  ({int port, String token}) start(String configJson) {
    final arg = configJson.toNativeUtf8();
    try {
      final out = _start(arg);
      final s = out.toDartString();
      _free(out);
      final m = jsonDecode(s) as Map<String, dynamic>;
      if (m['error'] != null) {
        throw TorrentEngineException('Torrent engine: ${m['error']}');
      }
      return (port: m['port'] as int, token: m['token'] as String);
    } finally {
      malloc.free(arg);
    }
  }

  @override
  void stop() => _stop();
}

/// Arguments for adding a stream's torrent.
class TorrentRequest {
  const TorrentRequest({
    this.infoHash,
    this.magnet,
    this.fileIdx,
    this.fileName,
    this.sources = const <String>[],
    this.torrentUrl,
    this.peers = const <String>[],
    this.bitrateKbps,
    this.hold = false,
    this.startBytes,
  });

  final String? infoHash;
  final String? magnet;
  final int? fileIdx;
  final String? fileName;

  /// Stremio `sources`: tracker:…, dht:…
  final List<String> sources;
  final String? torrentUrl;
  final List<String> peers;

  /// Estimated video bitrate: the engine sizes its read-ahead to ~30 s.
  final int? bitrateKbps;

  /// 4.7.5: fetch the metadata only; nothing of the payload downloads
  /// until [TorrentEngine.select] (the failsafe vets the file list first).
  final bool hold;

  /// Per-torrent start target, bytes.
  final int? startBytes;

  TorrentRequest copyWith({bool? hold, int? fileIdx, int? startBytes}) =>
      TorrentRequest(
        infoHash: infoHash,
        magnet: magnet,
        fileIdx: fileIdx ?? this.fileIdx,
        fileName: fileName,
        sources: sources,
        torrentUrl: torrentUrl,
        peers: peers,
        bitrateKbps: bitrateKbps,
        hold: hold ?? this.hold,
        startBytes: startBytes ?? this.startBytes,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        if (infoHash != null) 'infoHash': infoHash,
        if (magnet != null) 'magnet': magnet,
        if (fileIdx != null) 'fileIdx': fileIdx,
        if (fileName != null) 'fileName': fileName,
        'sources': sources,
        if (torrentUrl != null) 'torrentUrl': torrentUrl,
        if (peers.isNotEmpty) 'peers': peers,
        if (bitrateKbps != null && bitrateKbps! > 0) 'bitrateKbps': bitrateKbps,
        if (hold) 'hold': true,
        if (startBytes != null && startBytes! > 0) 'startBytes': startBytes,
      };
}

/// The running engine: the native library plus its HTTP control API on
/// 127.0.0.1. One per app.
class TorrentEngine {
  TorrentEngine(this._native, {http.Client? client})
      : _http = client ?? http.Client();

  final TorrentNative _native;
  final http.Client _http;
  String? _base;
  String? _configKey;
  final Set<String> _active = <String>{};

  bool get running => _base != null;

  /// http://127.0.0.1:port/token
  String get baseUrl => _base ?? (throw StateError('engine not started'));

  /// Starts with [config], or restarts when it changed and nothing plays.
  Future<void> ensureStarted(TorrentEngineConfig config) async {
    final key = jsonEncode(config.toJson());
    if (_base != null && (key == _configKey || _active.isNotEmpty)) return;
    await Directory(config.cacheDir).create(recursive: true);
    final r = _native.start(key);
    _base = 'http://127.0.0.1:${r.port}/${r.token}';
    _configKey = key;
  }

  Future<Map<String, dynamic>> _json(http.Response r) async {
    final body = r.body.isEmpty ? '{}' : r.body;
    final m = jsonDecode(body);
    if (r.statusCode >= 400) {
      throw TorrentEngineException(
          (m is Map ? m['error'] : null)?.toString() ?? 'HTTP ${r.statusCode}');
    }
    return Map<String, dynamic>.from(m as Map);
  }

  Future<TorrentStatus> add(TorrentRequest req) async {
    final r = await _http
        .post(Uri.parse('$baseUrl/api/add'),
            headers: <String, String>{'content-type': 'application/json'},
            body: jsonEncode(req.toJson()))
        .timeout(const Duration(seconds: 20));
    final st = TorrentStatus.fromJson(await _json(r));
    _active.add(st.id);
    return st;
  }

  Future<TorrentStatus> status(String id, {bool files = false, int? at}) async {
    final q = <String>[if (files) 'files=1', if (at != null) 'at=$at'];
    final r = await _http
        .get(Uri.parse(
            '$baseUrl/api/status/$id${q.isEmpty ? '' : '?${q.join('&')}'}'))
        .timeout(const Duration(seconds: 10));
    return TorrentStatus.fromJson(await _json(r));
  }

  /// 4.7.5: streams file [fileIdx] of a held torrent and prebuffers
  /// [startBytes] of its start (first chunk now, the rest in order, the
  /// tail early). Calling again moves the target.
  Future<TorrentStatus> select(String id,
      {required int fileIdx, int? startBytes, int? bitrateKbps}) async {
    final r = await _http
        .post(Uri.parse('$baseUrl/api/select/$id'),
            headers: <String, String>{'content-type': 'application/json'},
            body: jsonEncode(<String, int>{
              'fileIdx': fileIdx,
              if (startBytes != null && startBytes > 0)
                'startBytes': startBytes,
              if (bitrateKbps != null && bitrateKbps > 0)
                'bitrateKbps': bitrateKbps,
            }))
        .timeout(const Duration(seconds: 10));
    return TorrentStatus.fromJson(await _json(r));
  }

  /// Downloads [bytes] from [offset] of the file first (an upgrade that
  /// starts mid-film).
  Future<bool> focus(String id, int offset, int bytes) async {
    final r = await _http
        .post(Uri.parse('$baseUrl/api/focus/$id'),
            headers: <String, String>{'content-type': 'application/json'},
            body: jsonEncode(<String, int>{'offset': offset, 'bytes': bytes}))
        .timeout(const Duration(seconds: 10));
    return (await _json(r))['ok'] == true;
  }

  /// 4.7.5: stops (or resumes) [id]'s payload download, e.g. a background
  /// upgrade while the playing torrent is short of data.
  Future<bool> pause(String id, bool paused) async {
    final r = await _http
        .post(Uri.parse('$baseUrl/api/pause/$id'),
            headers: <String, String>{'content-type': 'application/json'},
            body: jsonEncode(<String, bool>{'paused': paused}))
        .timeout(const Duration(seconds: 10));
    return (await _json(r))['ok'] == true;
  }

  /// The long-term resume cache's torrents: kept on stop, never trimmed.
  Future<void> pin(Iterable<String> ids) async {
    final r = await _http
        .post(Uri.parse('$baseUrl/api/pin'),
            headers: <String, String>{'content-type': 'application/json'},
            body: jsonEncode(<String, Object>{'ids': ids.toList()}))
        .timeout(const Duration(seconds: 10));
    await _json(r);
  }

  /// Deletes one torrent's cached data, pinned or not. Returns bytes freed.
  Future<int> purge(String id) async {
    final r = await _http
        .delete(Uri.parse('$baseUrl/api/cache/$id'))
        .timeout(const Duration(seconds: 30));
    return (((await _json(r))['freed'] as num?) ?? 0).toInt();
  }

  /// Bytes cached for one torrent.
  Future<int> entryBytes(String id) async {
    final r = await _http
        .get(Uri.parse('$baseUrl/api/cache/$id'))
        .timeout(const Duration(seconds: 30));
    return (((await _json(r))['bytes'] as num?) ?? 0).toInt();
  }

  /// Drops the torrent; deletes its data unless [keepData].
  Future<void> remove(String id, {bool keepData = false}) async {
    _active.remove(id);
    if (_base == null) return;
    try {
      await _http
          .delete(
              Uri.parse('$baseUrl/api/torrent/$id${keepData ? '?keep=1' : ''}'))
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  /// Deletes cached data of torrents not playing. Returns bytes freed.
  Future<int> clearCache() async {
    final r = await _http
        .post(Uri.parse('$baseUrl/api/clear'))
        .timeout(const Duration(seconds: 30));
    return ((await _json(r))['freed'] as num).toInt();
  }

  Future<int> cacheBytes() async {
    final r = await _http
        .get(Uri.parse('$baseUrl/api/cache'))
        .timeout(const Duration(seconds: 30));
    return ((await _json(r))['bytes'] as num).toInt();
  }

  String streamUrl(TorrentStatus st) {
    final b = Uri.parse(baseUrl);
    return '${b.scheme}://${b.host}:${b.port}${st.streamPath}';
  }

  void stop() {
    if (_base == null) return;
    _native.stop();
    _base = null;
    _configKey = null;
    _active.clear();
  }
}
