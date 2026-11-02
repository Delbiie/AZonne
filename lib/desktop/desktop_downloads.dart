// Offline downloads on the PC: the same gateway the Android download
// service implements, written in Dart. Files go to the download folder
// chosen in Settings › PC (a direct file, or HLS segments joined into one
// .ts/.mp4; AES-128 streams are decrypted). One download runs at a time,
// paused or interrupted downloads continue where they stopped.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:pointycastle/export.dart' as pc;

import '../models/offline_download.dart';
import '../services/offline_download_service.dart';
import 'desktop_files.dart';
import 'hls.dart';

class _Record {
  _Record(this.request, this.createdAt);
  OfflineDownloadRequest request;
  DateTime createdAt;
  OfflineDownloadState state = OfflineDownloadState.queued;
  int bytes = 0;
  int length = -1;
  double progress = 0;
  String? error;
  String? path;
  String? audioPath;
  String? subtitlePath;
  int segmentsDone = 0;
  double rate = 0;

  Map<String, Object?> toJson() => {
        'request': request.toMap(),
        'createdAt': createdAt.millisecondsSinceEpoch,
        'state': state.name,
        'bytes': bytes,
        'length': length,
        'progress': progress,
        'error': error,
        'path': path,
        'audioPath': audioPath,
        'subtitlePath': subtitlePath,
        'segmentsDone': segmentsDone,
      };

  static _Record fromJson(Map<String, Object?> j) {
    final m = (j['request'] as Map).cast<String, Object?>();
    Map<String, String> h(Object? v) =>
        v is Map ? v.map((k, v) => MapEntry('$k', '$v')) : const {};
    final r = _Record(
        OfflineDownloadRequest(
          id: '${m['id']}',
          url: '${m['url']}',
          format: '${m['format'] ?? 'hls'}',
          title: '${m['title'] ?? 'Untitled'}',
          subtitle: m['subtitle'] as String?,
          mediaType: '${m['mediaType'] ?? 'video'}',
          quality: '${m['quality'] ?? 'Auto'}',
          posterUrl: m['posterUrl'] as String?,
          maxVideoHeight: (m['maxVideoHeight'] as num?)?.toInt(),
          headers: h(m['headers']),
          contentId: (m['contentId'] as num?)?.toInt(),
          seasonNumber: (m['seasonNumber'] as num?)?.toInt(),
          episodeNumber: (m['episodeNumber'] as num?)?.toInt(),
          subtitleTrackUrl: m['subtitleTrackUrl'] as String?,
          subtitleTrackName: m['subtitleTrackName'] as String?,
          subtitleTrackHeaders: h(m['subtitleTrackHeaders']),
        ),
        DateTime.fromMillisecondsSinceEpoch(
            (j['createdAt'] as num?)?.toInt() ?? 0));
    r.state = OfflineDownloadState.fromName(j['state'] as String?);
    r.bytes = (j['bytes'] as num?)?.toInt() ?? 0;
    r.length = (j['length'] as num?)?.toInt() ?? -1;
    r.progress = (j['progress'] as num?)?.toDouble() ?? 0;
    r.error = j['error'] as String?;
    r.path = j['path'] as String?;
    r.audioPath = j['audioPath'] as String?;
    r.subtitlePath = j['subtitlePath'] as String?;
    r.segmentsDone = (j['segmentsDone'] as num?)?.toInt() ?? 0;
    // A download that was running when the app closed continues.
    if (r.state == OfflineDownloadState.downloading ||
        r.state == OfflineDownloadState.restarting) {
      r.state = OfflineDownloadState.queued;
    }
    return r;
  }

  OfflineDownload toDownload() => OfflineDownload(
        id: request.id,
        title: request.title,
        subtitle: request.subtitle,
        mediaType: request.mediaType,
        quality: request.quality,
        state: state,
        progress: progress,
        bytesDownloaded: bytes,
        contentLength: length,
        createdAt: createdAt,
        networkRateBytesPerSecond: rate,
        posterUrl: request.posterUrl,
        error: error,
        contentId: request.contentId,
        seasonNumber: request.seasonNumber,
        episodeNumber: request.episodeNumber,
        offlineSubtitlePath: subtitlePath,
        offlineSubtitleName: request.subtitleTrackName,
      );
}

class _Stopped implements Exception {}

class DesktopDownloadService implements OfflineDownloadGateway {
  DesktopDownloadService({
    http.Client Function()? client,
    Future<Directory> Function()? stateDir,
    Future<Directory> Function()? targetDir,
  })  : _client = client ?? http.Client.new,
        _stateDir = stateDir ?? getApplicationSupportDirectory,
        _targetDir = targetDir ?? (() => DesktopFiles.downloadFolder());

  static final DesktopDownloadService instance = DesktopDownloadService();

  final http.Client Function() _client;
  final Future<Directory> Function() _stateDir;
  final Future<Directory> Function() _targetDir;

  final List<_Record> _records = [];
  final _events = StreamController<List<OfflineDownload>>.broadcast();
  Future<void>? _loaded;
  _Record? _active;
  bool _stopActive = false;
  Timer? _emitTimer;

  /// Where the file of a finished download is (null if missing).
  String? fileFor(String id) {
    final r = _find(id);
    final p = r?.path;
    if (p == null || !File(p).existsSync()) return null;
    return p;
  }

  /// The separate audio file of an HLS download with its own audio track.
  String? audioFileFor(String id) => _find(id)?.audioPath;

  _Record? _find(String id) {
    for (final r in _records) {
      if (r.request.id == id) return r;
    }
    return null;
  }

  Future<File> _stateFile() async => File(
      '${(await _stateDir()).path}${Platform.pathSeparator}desktop_downloads.json');

  Future<void> _ensureLoaded() => _loaded ??= () async {
        try {
          final f = await _stateFile();
          if (await f.exists()) {
            final list = jsonDecode(await f.readAsString()) as List;
            for (final j in list) {
              _records
                  .add(_Record.fromJson((j as Map).cast<String, Object?>()));
            }
          }
        } catch (e) {
          debugPrint('[downloads] state unreadable: $e');
        }
        unawaited(_pump());
      }();

  Future<void> _save() async {
    try {
      final f = await _stateFile();
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.tmp');
      await tmp
          .writeAsString(jsonEncode([for (final r in _records) r.toJson()]));
      await tmp.rename(f.path);
    } catch (e) {
      debugPrint('[downloads] save failed: $e');
    }
  }

  void _emit({bool now = false}) {
    if (now) {
      _emitTimer?.cancel();
      _emitTimer = null;
      _events.add(_snapshot());
      return;
    }
    _emitTimer ??= Timer(const Duration(milliseconds: 500), () {
      _emitTimer = null;
      _events.add(_snapshot());
    });
  }

  List<OfflineDownload> _snapshot() =>
      [for (final r in _records.reversed) r.toDownload()];

  @override
  Stream<List<OfflineDownload>> get downloadEvents => _events.stream;

  @override
  Future<List<OfflineDownload>> getDownloads() async {
    await _ensureLoaded();
    return _snapshot();
  }

  @override
  Future<void> enqueue(OfflineDownloadRequest request) async {
    await _ensureLoaded();
    final existing = _find(request.id);
    if (existing != null) {
      if (existing.state == OfflineDownloadState.completed &&
          fileFor(request.id) != null) {
        throw PlatformException(code: 'ALREADY_DOWNLOADED');
      }
      _records.remove(existing);
      await _deleteFiles(existing);
    }
    _records.add(_Record(request, DateTime.now()));
    await _save();
    _emit(now: true);
    unawaited(_pump());
  }

  @override
  Future<void> pause(String id) async {
    await _ensureLoaded();
    final r = _find(id);
    if (r == null) return;
    if (_active == r) _stopActive = true;
    r.state = OfflineDownloadState.stopped;
    r.rate = 0;
    await _save();
    _emit(now: true);
  }

  @override
  Future<void> resume(String id) async {
    await _ensureLoaded();
    final r = _find(id);
    if (r == null || r.state == OfflineDownloadState.completed) return;
    r.state = OfflineDownloadState.queued;
    r.error = null;
    await _save();
    _emit(now: true);
    unawaited(_pump());
  }

  @override
  Future<void> retry(String id) => resume(id);

  @override
  Future<void> remove(String id) async {
    await _ensureLoaded();
    final r = _find(id);
    if (r == null) return;
    if (_active == r) {
      _stopActive = true;
      r.state = OfflineDownloadState.removing;
      // The loop removes the files once it stopped.
    }
    _records.remove(r);
    await _deleteFiles(r);
    await _save();
    _emit(now: true);
  }

  @override
  Future<OfflineExportProgress> getExportProgress(String id) async =>
      const OfflineExportProgress(state: 'done', progress: 100);

  /// "Open in another app": the file in its default player.
  @override
  Future<void> openExternal(String id) async {
    final p = fileFor(id);
    if (p != null) await DesktopFiles.open(p);
  }

  /// On the PC the file already is in the download folder: show it.
  @override
  Future<bool> saveCopy(String id) async {
    final p = fileFor(id);
    if (p == null) return false;
    await DesktopFiles.reveal(p);
    return true;
  }

  Future<void> _deleteFiles(_Record r) async {
    for (final p in [r.path, r.audioPath, r.subtitlePath]) {
      if (p == null) continue;
      for (final f in [File(p), File('$p.part')]) {
        try {
          if (await f.exists()) await f.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> _pump() async {
    if (_active != null) return;
    while (true) {
      _Record? next;
      for (final r in _records) {
        if (r.state == OfflineDownloadState.queued) {
          next = r;
          break;
        }
      }
      if (next == null) return;
      _active = next;
      _stopActive = false;
      try {
        await _run(next);
      } finally {
        _active = null;
      }
    }
  }

  Future<void> _run(_Record r) async {
    r.state = OfflineDownloadState.downloading;
    r.error = null;
    _emit(now: true);
    final client = _client();
    try {
      final dir = await _targetDir();
      final base = DesktopFiles.safeName(
          '${r.request.title}${r.request.subtitle == null || r.request.mediaType == 'movie' ? '' : ' ${_episodeTag(r.request)}'} [${r.request.quality}]');
      if (r.request.subtitleTrackUrl != null && r.subtitlePath == null) {
        r.subtitlePath = await _subtitle(client, r, dir, base);
      }
      final uri = Uri.parse(r.request.url);
      final probe = await _get(client, uri, r.request.headers);
      final type = probe.headers['content-type'] ?? '';
      final textual = type.contains('mpegurl') ||
          type.contains('text') ||
          uri.path.toLowerCase().endsWith('.m3u8');
      final body =
          textual ? utf8.decode(probe.bodyBytes, allowMalformed: true) : '';
      if (textual && isHlsText(body)) {
        await _hls(client, r, dir, base, uri, body);
      } else if (uri.path.toLowerCase().endsWith('.mpd') ||
          type.contains('dash')) {
        throw const HttpException(
            'DASH streams cannot be downloaded on the PC yet. Pick another source.');
      } else {
        await _file(client, r, dir, base, uri);
      }
      r.state = OfflineDownloadState.completed;
      r.progress = 100;
      r.rate = 0;
    } on _Stopped {
      r.rate = 0;
      if (r.state == OfflineDownloadState.removing) await _deleteFiles(r);
    } catch (e) {
      r.state = OfflineDownloadState.failed;
      r.error = e is HttpException ? e.message : '$e';
      r.rate = 0;
    } finally {
      client.close();
      await _save();
      _emit(now: true);
    }
  }

  String _episodeTag(OfflineDownloadRequest q) =>
      'S${(q.seasonNumber ?? 0).toString().padLeft(2, '0')}E${(q.episodeNumber ?? 0).toString().padLeft(2, '0')}';

  Future<http.Response> _get(
      http.Client c, Uri u, Map<String, String> h) async {
    final r = await c.get(u, headers: h);
    if (r.statusCode >= 400) {
      throw HttpException('HTTP ${r.statusCode}', uri: u);
    }
    return r;
  }

  Future<String?> _subtitle(
      http.Client c, _Record r, Directory dir, String base) async {
    try {
      final u = Uri.parse(r.request.subtitleTrackUrl!);
      final res = await _get(c, u, r.request.subtitleTrackHeaders);
      final text = utf8.decode(res.bodyBytes, allowMalformed: true);
      final ext = text.trimLeft().startsWith('WEBVTT') ? 'vtt' : 'srt';
      final lang = DesktopFiles.safeName(r.request.subtitleTrackName ?? 'sub');
      final f = File('${dir.path}${Platform.pathSeparator}$base.$lang.$ext');
      await f.writeAsString(text);
      return f.path;
    } catch (e) {
      debugPrint('[downloads] subtitle skipped: $e');
      return null;
    }
  }

  void _check() {
    if (_stopActive) throw _Stopped();
  }

  final _rateWindow = <(DateTime, int)>[];
  void _measure(_Record r) {
    final now = DateTime.now();
    _rateWindow.add((now, r.bytes));
    _rateWindow
        .removeWhere((e) => now.difference(e.$1) > const Duration(seconds: 4));
    final first = _rateWindow.first;
    final ms = now.difference(first.$1).inMilliseconds;
    if (ms > 300) r.rate = (r.bytes - first.$2) * 1000 / ms;
    _emit();
  }

  Future<void> _file(
      http.Client c, _Record r, Directory dir, String base, Uri uri) async {
    var ext = uri.path.split('.').last.toLowerCase();
    if (!const {'mp4', 'mkv', 'webm', 'avi', 'mov', 'ts', 'm4v'}
        .contains(ext)) {
      ext = 'mp4';
    }
    final target = r.path ??= '${dir.path}${Platform.pathSeparator}$base.$ext';
    final part = File('$target.part');
    var have = await part.exists() ? await part.length() : 0;
    final req = http.Request('GET', uri)..headers.addAll(r.request.headers);
    if (have > 0) req.headers['Range'] = 'bytes=$have-';
    final res = await c.send(req);
    if (res.statusCode >= 400) {
      throw HttpException('HTTP ${res.statusCode}', uri: uri);
    }
    if (res.statusCode != 206) have = 0; // the server ignored Range
    final total = res.contentLength == null ? -1 : res.contentLength! + have;
    r.length = total;
    r.bytes = have;
    final sink =
        part.openWrite(mode: have > 0 ? FileMode.append : FileMode.write);
    try {
      await for (final chunk in res.stream) {
        _check();
        sink.add(chunk);
        r.bytes += chunk.length;
        if (total > 0) r.progress = r.bytes * 100 / total;
        _measure(r);
      }
    } finally {
      await sink.close();
    }
    await part.rename(target);
  }

  Future<void> _hls(http.Client c, _Record r, Directory dir, String base,
      Uri uri, String body) async {
    var mediaUri = uri;
    var mediaBody = body;
    Uri? audioUri;
    if (isMasterPlaylist(body)) {
      final master = parseMaster(body, uri);
      final v = master.pick(maxHeight: r.request.maxVideoHeight);
      if (v == null) throw const HttpException('Empty HLS playlist');
      mediaUri = v.uri;
      mediaBody = utf8.decode(
          (await _get(c, mediaUri, r.request.headers)).bodyBytes,
          allowMalformed: true);
      audioUri = master.audioFor(v, languages: [
        Platform.localeName.split(RegExp('[_-]')).first,
        'en'
      ])?.uri;
    }
    final media = parseMedia(mediaBody, mediaUri);
    if (media.segments.isEmpty) throw const HttpException('Empty HLS playlist');
    if (media.segments.any((s) => s.key?.method == 'SAMPLE-AES')) {
      throw const HttpException(
          'This stream is DRM protected and cannot be downloaded.');
    }
    HlsMedia? audio;
    if (audioUri != null) {
      audio = parseMedia(
          utf8.decode((await _get(c, audioUri, r.request.headers)).bodyBytes,
              allowMalformed: true),
          audioUri);
    }
    final ext = media.isFragmentedMp4 ? 'mp4' : 'ts';
    final target = r.path ??= '${dir.path}${Platform.pathSeparator}$base.$ext';
    if (audio != null) {
      r.audioPath ??=
          '${dir.path}${Platform.pathSeparator}$base.audio.${audio.isFragmentedMp4 ? 'm4a' : 'ts'}';
    }
    final total = media.segments.length + (audio?.segments.length ?? 0);
    final keys = <Uri, Uint8List>{};
    // Video first, then the separate audio track.
    var index = 0;
    for (final (list, path) in [
      (media, target),
      if (audio != null) (audio, r.audioPath!),
    ]) {
      final part = File('$path.part');
      final doneHere = (r.segmentsDone - index).clamp(0, list.segments.length);
      if (doneHere == 0 && await part.exists()) await part.delete();
      final sink =
          part.openWrite(mode: doneHere > 0 ? FileMode.append : FileMode.write);
      Uri? writtenMap;
      try {
        if (doneHere > 0) writtenMap = list.segments.first.map;
        for (var i = doneHere; i < list.segments.length; i++) {
          _check();
          final s = list.segments[i];
          if (s.map != null && s.map != writtenMap) {
            final init = (await _get(c, s.map!, r.request.headers)).bodyBytes;
            sink.add(init);
            writtenMap = s.map;
          }
          var data = await _segment(c, s, r.request.headers);
          final k = s.key;
          if (k != null && k.method == 'AES-128' && k.uri != null) {
            final key = keys[k.uri!] ??=
                (await _get(c, k.uri!, r.request.headers)).bodyBytes;
            data = decryptAes128(
                data, key, Uint8List.fromList(k.iv ?? sequenceIv(s.sequence)));
          }
          sink.add(data);
          r.bytes += data.length;
          r.segmentsDone = index + i + 1;
          r.progress = r.segmentsDone * 100 / total;
          _measure(r);
          if (r.segmentsDone % 20 == 0) unawaited(_save());
        }
      } finally {
        await sink.flush();
        await sink.close();
      }
      await part.rename(path);
      index += list.segments.length;
    }
    r.length = r.bytes;
  }

  Future<Uint8List> _segment(
      http.Client c, HlsSegment s, Map<String, String> h) async {
    Object? last;
    for (var attempt = 0; attempt < 4; attempt++) {
      try {
        return (await _get(c, s.uri, h)).bodyBytes;
      } catch (e) {
        last = e;
        _check();
        await Future<void>.delayed(Duration(milliseconds: 500 * (attempt + 1)));
      }
    }
    throw last ?? const HttpException('segment failed');
  }
}

/// AES-128-CBC with PKCS#7 padding, as HLS uses it.
Uint8List decryptAes128(Uint8List data, Uint8List key, Uint8List iv) {
  final cipher = pc.PaddedBlockCipherImpl(
      pc.PKCS7Padding(), pc.CBCBlockCipher(pc.AESEngine()))
    ..init(
        false,
        pc.PaddedBlockCipherParameters<pc.CipherParameters,
                pc.CipherParameters>(
            pc.ParametersWithIV<pc.KeyParameter>(pc.KeyParameter(key), iv),
            null));
  try {
    return cipher.process(data);
  } catch (_) {
    // Some servers do not pad the last block; decrypt without padding.
    final raw = pc.CBCBlockCipher(pc.AESEngine())
      ..init(false,
          pc.ParametersWithIV<pc.KeyParameter>(pc.KeyParameter(key), iv));
    final out = Uint8List(data.length - data.length % 16);
    for (var o = 0; o < out.length; o += 16) {
      raw.processBlock(data, o, out, o);
    }
    return out;
  }
}
