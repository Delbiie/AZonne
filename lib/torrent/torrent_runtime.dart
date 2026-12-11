import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../addons/stremio_models.dart';
import '../sources/bitrate.dart';
import '../sources/playback_prefs.dart';
import '../sources/pro_device.dart';
import '../sources/source_candidate.dart';
import '../sources/torrent_aggregator.dart';
import 'torrent_engine.dart';
import 'torrent_session.dart';

class TorrentUnavailableException implements Exception {
  TorrentUnavailableException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The app's one torrent engine, configured from [PlaybackPrefs].
class TorrentRuntime {
  TorrentRuntime({TorrentNative Function()? native, this.cacheDirOverride})
      : _nativeFactory = native ?? (() => FfiTorrentNative());

  static TorrentRuntime instance = TorrentRuntime();

  final TorrentNative Function() _nativeFactory;

  /// Tests point the cache somewhere temporary.
  final String? cacheDirOverride;
  TorrentEngine? _engine;
  final Set<TorrentSession> _sessions = <TorrentSession>{};

  /// Torrents added ahead of Play (info-hash -> drop timer).
  final Map<String, Timer> _prewarmed = <String, Timer>{};

  /// How long a prewarmed torrent waits for Play before it is dropped.
  static const prewarmFor = Duration(minutes: 2);

  Set<String> get prewarmed => _prewarmed.keys.toSet();

  /// The engine request for [s], with its estimated bitrate.
  static TorrentRequest requestFor(StremioStream s) {
    final magnet = (s.url?.startsWith('magnet:') ?? false) ? s.url : null;
    final trackers = mergeTorrentTrackers(
      s.sources,
      magnetUrl: s.url,
      includeFallback: true,
    );
    final enrichedSources = <String>[
      for (final src in s.sources)
        if (!src.startsWith('tracker:')) src,
      for (final t in trackers) 'tracker:$t',
    ];
    return TorrentRequest(
      infoHash: magnet == null ? (normalizeInfoHash(s.infoHash) ?? s.infoHash) : null,
      magnet: magnet,
      fileIdx: s.fileIdx,
      fileName: s.fileName,
      sources: enrichedSources,
      torrentUrl: s.torrentUrl,
      bitrateKbps: estimateBitrate(SourceCandidate.addon(s)).kbps,
    );
  }

  /// Adds [s] to the engine now (metadata, first and last pieces) so Play
  /// starts warm; dropped after [prewarmFor] unless a session opens it.
  /// Only after the one-time torrent notice was accepted.
  /// Returns the engine id (null: not added).
  Future<String?> prewarm(StremioStream s, PlaybackPrefs p) async {
    if (!p.torrentNoticeAccepted) return null;
    if (await blockedReason(p) != null) return null;
    final e = await engine(p);
    // 4.7.5: metadata only; the session vets the files before payload.
    final st = await e.add(requestFor(s).copyWith(hold: true));
    final id = st.id.toLowerCase();
    _prewarmed[id]?.cancel();
    _prewarmed[id] = Timer(prewarmFor, () => _dropWarm(e, id, p));
    return id;
  }

  /// 4.7.5 G: a prewarmed torrent nobody needs any more (the player that
  /// warmed it closed) leaves the engine now, not after [prewarmFor].
  /// One a session plays stays.
  Future<void> dropPrewarm(String id, PlaybackPrefs p) async {
    final key = id.toLowerCase();
    final t = _prewarmed[key];
    if (t == null) return;
    t.cancel();
    await _dropWarm(await engine(p), key, p);
  }

  Future<void> _dropWarm(TorrentEngine e, String id, PlaybackPrefs p) async {
    _prewarmed.remove(id);
    if (_sessions.any((x) => x.id?.toLowerCase() == id)) return;
    await e.remove(id, keepData: !p.autoClearCache).catchError((Object _) {});
  }

  Future<String> cacheDir(PlaybackPrefs p) async {
    final o = cacheDirOverride;
    if (o != null) return o;
    Directory? base;
    if (p.cacheLocation == TorrentCacheLocation.external &&
        !kIsWeb &&
        Platform.isAndroid) {
      final list = await getExternalCacheDirectories();
      if (list != null && list.isNotEmpty) base = list.first;
    }
    base ??= await getApplicationCacheDirectory();
    return '${base.path}${Platform.pathSeparator}fqtorrent';
  }

  Future<TorrentEngineConfig> configFor(PlaybackPrefs p) async =>
      TorrentEngineConfig(
        cacheDir: await cacheDir(p),
        cacheMaxBytes: p.cacheMaxMb * 1024 * 1024,
        uploadLimit: p.uploadLimitKBs < 0 ? -1 : p.uploadLimitKBs * 1024,
        seedAfterComplete: p.seedAfterFinish,
        maxConnsPerTorrent: p.maxConnections,
        maxHalfOpen: (p.maxConnections * .7).round().clamp(10, 100),
      );

  Future<TorrentEngine> engine(PlaybackPrefs p) async {
    final e = _engine ??= TorrentEngine(_nativeFactory());
    await e.ensureStarted(await configFor(p));
    return e;
  }

  /// Why torrents cannot play right now, or null.
  Future<String?> blockedReason(PlaybackPrefs p) async {
    if (!p.torrentsEnabled) return 'Torrent streaming is off in Settings.';
    if (p.wifiOnly) {
      final n = await ProDevice.instance.network();
      if (n.type != 'unknown' && !n.isWifiLike) {
        return 'Torrents are set to Wi-Fi only.';
      }
    }
    return null;
  }

  /// A session for a Stremio torrent stream (infoHash or magnet url).
  Future<TorrentSession> open(StremioStream s, PlaybackPrefs p) async {
    final reason = await blockedReason(p);
    if (reason != null) throw TorrentUnavailableException(reason);
    final e = await engine(p);
    final h = s.infoHash?.toLowerCase();
    if (h != null) _prewarmed.remove(h)?.cancel();
    final session = TorrentSession(
      e,
      requestFor(s),
      keepData: !p.autoClearCache,
    );
    _sessions.add(session);
    return session;
  }

  /// [keep]: keep its data (the resume cache keeps titles watched > 60 s).
  Future<void> close(TorrentSession s, {bool? keep}) async {
    _sessions.remove(s);
    await s.stop(keep: keep);
  }

  bool get busy => _sessions.isNotEmpty;

  Future<int> cacheSize(PlaybackPrefs p) async {
    final e = _engine;
    if (e != null && e.running) {
      try {
        return await e.cacheBytes();
      } catch (_) {}
    }
    final dir = Directory(await cacheDir(p));
    if (!await dir.exists()) return 0;
    var n = 0;
    await for (final f in dir.list(recursive: true, followLinks: false)) {
      if (f is File) n += await f.length();
    }
    return n;
  }

  /// Deletes cached torrent data not in use. Returns bytes freed.
  Future<int> clearCache(PlaybackPrefs p) async {
    final e = _engine;
    if (e != null && e.running) return e.clearCache();
    // Without the engine: every torrent folder except the resume cache's
    // pinned ones (the engine's .fq-pinned.json).
    final dir = Directory(await cacheDir(p));
    if (!await dir.exists()) return 0;
    final pinned = await pinnedOnDisk(dir.path);
    var freed = 0;
    await for (final e in dir.list(followLinks: false)) {
      if (e is! Directory) continue;
      final name = e.path.split(Platform.pathSeparator).last.toLowerCase();
      if (pinned.contains(name)) continue;
      await for (final f in e.list(recursive: true, followLinks: false)) {
        if (f is File) freed += await f.length();
      }
      await e.delete(recursive: true);
    }
    return freed;
  }

  /// The resume cache's torrents as the engine saved them.
  static Future<Set<String>> pinnedOnDisk(String dir) async {
    try {
      final f = File('$dir${Platform.pathSeparator}.fq-pinned.json');
      if (!await f.exists()) return const <String>{};
      final list = jsonDecode(await f.readAsString()) as List;
      return <String>{for (final x in list) '$x'.toLowerCase()};
    } catch (_) {
      return const <String>{};
    }
  }

  /// At app start: with "Clear after watching" on, deletes what an earlier
  /// run left behind (a crash or a kill skips the normal cleanup).
  Future<int> startupCleanup(PlaybackPrefs p) async {
    if (!p.autoClearCache || busy) return 0;
    try {
      return await clearCache(p);
    } catch (_) {
      return 0;
    }
  }

  /// Stops the engine when nothing plays (settings changed, app paused).
  void stopIfIdle() {
    if (_sessions.isEmpty) {
      _engine?.stop();
    }
  }
}
