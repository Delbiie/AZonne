/// AZonne 4.5.0 item 6: the resume cache.
///
/// Continue Watching under 8 days old reuses the last source (the torrent's
/// infoHash + file, the add-on's direct link, or the built-in provider)
/// and, for torrents, its pieces on disk, so it resumes at once without
/// buffering again. Only titles watched for more than 60 s are kept;
/// shorter ones are dropped when playback stops. Titles more than 90 %
/// watched or older than 8 days are dropped automatically, and the least
/// recently watched go first when the budget (default 50 GB) is reached.
/// The budget is a soft quota: nothing is reserved up front, torrent files
/// grow sparsely as pieces arrive, and the cache never takes the phone
/// below 2 GB free.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../addons/stremio_models.dart';
import '../torrent/torrent_runtime.dart';
import 'playback_prefs.dart';
import 'pro_device.dart';
import 'source_candidate.dart';

enum LastSourceKind { builtIn, direct, torrent }

/// The source a title was last watched with.
@immutable
class LastSource {
  const LastSource({
    required this.titleKey,
    required this.kind,
    required this.savedAt,
    this.title = '',
    this.subtitle = '',
    this.stream,
    this.originName = '',
    this.providerCode,
    this.quality = '',
    this.height,
    this.infoHash,
    this.fileIdx,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.watched = Duration.zero,
    this.bytes = 0,
    this.cached = false,
  });

  factory LastSource.fromJson(Map<String, Object?> m) {
    int n(String k) => (m[k] as num?)?.toInt() ?? 0;
    return LastSource(
      titleKey: m['titleKey'] as String? ?? '',
      kind: LastSourceKind.values.firstWhere((k) => k.name == m['kind'],
          orElse: () => LastSourceKind.direct),
      savedAt: DateTime.fromMillisecondsSinceEpoch(n('savedAt')),
      title: m['title'] as String? ?? '',
      subtitle: m['subtitle'] as String? ?? '',
      stream: m['stream'] is Map
          ? Map<String, Object?>.from(m['stream'] as Map)
          : null,
      originName: m['originName'] as String? ?? '',
      providerCode: m['providerCode'] as String?,
      quality: m['quality'] as String? ?? '',
      height: (m['height'] as num?)?.toInt(),
      infoHash: m['infoHash'] as String?,
      fileIdx: (m['fileIdx'] as num?)?.toInt(),
      position: Duration(seconds: n('position')),
      duration: Duration(seconds: n('duration')),
      watched: Duration(seconds: n('watched')),
      bytes: n('bytes'),
      cached: m['cached'] == true,
    );
  }

  /// `movie:<tmdb>` or `tv:<tmdb>:<season>:<episode>`.
  final String titleKey;
  final LastSourceKind kind;

  /// Last watched (the LRU order and the 8-day limit).
  final DateTime savedAt;
  final String title;
  final String subtitle;

  /// Add-on streams: the Stremio stream object, to play it again as is.
  final Map<String, Object?>? stream;
  final String originName;
  final String? providerCode;

  /// "1080p", "4K", …
  final String quality;
  final int? height;
  final String? infoHash;
  final int? fileIdx;
  final Duration position;
  final Duration duration;

  /// Content time actually played (all sessions).
  final Duration watched;

  /// Bytes on disk (torrents in the cache).
  final int bytes;

  /// Its torrent data is pinned in the long-term cache.
  final bool cached;

  double get fraction => duration.inSeconds <= 0
      ? 0
      : position.inMilliseconds / duration.inMilliseconds;

  /// Plays again as an add-on candidate (direct link or torrent).
  SourceCandidate? toCandidate() {
    final s = stream;
    if (s == null || kind == LastSourceKind.builtIn) return null;
    final c = SourceCandidate.addon(StremioStream.fromJson(s,
        addonName: originName,
        requestId:
            s['fqRequestId'] is String ? s['fqRequestId'] as String : null));
    return c.playable ? c : null;
  }

  LastSource copyWith({
    DateTime? savedAt,
    Duration? position,
    Duration? duration,
    Duration? watched,
    int? bytes,
    bool? cached,
  }) =>
      LastSource(
        titleKey: titleKey,
        kind: kind,
        savedAt: savedAt ?? this.savedAt,
        title: title,
        subtitle: subtitle,
        stream: stream,
        originName: originName,
        providerCode: providerCode,
        quality: quality,
        height: height,
        infoHash: infoHash,
        fileIdx: fileIdx,
        position: position ?? this.position,
        duration: duration ?? this.duration,
        watched: watched ?? this.watched,
        bytes: bytes ?? this.bytes,
        cached: cached ?? this.cached,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'titleKey': titleKey,
        'kind': kind.name,
        'savedAt': savedAt.millisecondsSinceEpoch,
        'title': title,
        'subtitle': subtitle,
        if (stream != null) 'stream': stream,
        'originName': originName,
        if (providerCode != null) 'providerCode': providerCode,
        'quality': quality,
        if (height != null) 'height': height,
        if (infoHash != null) 'infoHash': infoHash,
        if (fileIdx != null) 'fileIdx': fileIdx,
        'position': position.inSeconds,
        'duration': duration.inSeconds,
        'watched': watched.inSeconds,
        'bytes': bytes,
        'cached': cached,
      };

  /// A stream as Stremio JSON (what [StremioStream.fromJson] reads back).
  static Map<String, Object?> streamJson(StremioStream s) => <String, Object?>{
        if (s.url != null) 'url': s.url,
        if (s.infoHash != null) 'infoHash': s.infoHash,
        if (s.fileIdx != null) 'fileIdx': s.fileIdx,
        if (s.name != null) 'name': s.name,
        if (s.title != null) 'title': s.title,
        if (s.description != null) 'description': s.description,
        if (s.sources.isNotEmpty) 'sources': s.sources,
        if (s.seeders != null) 'seeders': s.seeders,
        if (s.language != null) 'language': s.language,
        if (s.requestId != null) 'fqRequestId': s.requestId,
        'behaviorHints': <String, Object?>{
          if (s.headers.isNotEmpty)
            'proxyHeaders': <String, Object?>{'request': s.headers},
          if (s.bingeGroup != null) 'bingeGroup': s.bingeGroup,
          if (s.fileName != null) 'filename': s.fileName,
          if (s.videoSize != null) 'videoSize': s.videoSize,
          if (s.torrentUrl != null) 'torrentUrl': s.torrentUrl,
          if (s.notWebReady) 'notWebReady': true,
        },
      };

  /// What to remember for [c] (null: a kind that cannot be replayed).
  static LastSource? forCandidate(
    SourceCandidate c, {
    required String titleKey,
    required DateTime now,
    String title = '',
    String subtitle = '',
  }) {
    // A file on this PC is found again by the local library each time.
    if (c.isLocal) return null;
    final h = c.quality.height;
    final q = h == null ? '' : (h >= 2000 ? '4K' : '${h}p');
    if (c.origin == CandidateOrigin.builtIn) {
      final code = c.provider?.codeName;
      if (code == null) return null;
      return LastSource(
          titleKey: titleKey,
          kind: LastSourceKind.builtIn,
          savedAt: now,
          title: title,
          subtitle: subtitle,
          originName: c.originName,
          providerCode: code,
          quality: q,
          height: h);
    }
    final s = c.stream;
    if (s == null) return null;
    return LastSource(
      titleKey: titleKey,
      kind: c.isTorrent ? LastSourceKind.torrent : LastSourceKind.direct,
      savedAt: now,
      title: title,
      subtitle: subtitle,
      stream: streamJson(s),
      originName: c.originName,
      quality: q,
      height: h,
      infoHash: s.infoHash ?? _hashFromMagnet(s.url),
      fileIdx: s.fileIdx,
    );
  }

  static String? _hashFromMagnet(String? url) {
    if (url == null || !url.startsWith('magnet:')) return null;
    final m = RegExp(r'btih:([0-9a-fA-F]{40})').firstMatch(url);
    return m?.group(1)?.toLowerCase();
  }
}

/// The rules, separate from storage so they can be tested on their own.
abstract final class ResumeCachePolicy {
  static const maxAge = Duration(days: 8);
  static const promoteAfter = Duration(seconds: 60);
  static const finishedFraction = .9;
  static const keepFree = 2 << 30;
  static const gib = 1 << 30;

  static bool isFinished(LastSource e) => e.fraction > finishedFraction;
  static bool isExpired(LastSource e, DateTime now) =>
      now.difference(e.savedAt) >= maxAge;

  /// Worth resuming from: fresh and not finished.
  static bool isFresh(LastSource e, DateTime now) =>
      !isExpired(e, now) && !isFinished(e);

  /// More than 60 s watched (this time, or a title already in the cache).
  static bool shouldKeep(Duration watchedNow, {LastSource? existing}) =>
      watchedNow > promoteAfter || (existing?.cached ?? false);

  /// The bytes the cache may hold: the limit, but never so much that the
  /// phone has less than 2 GB free ([freeBytes] < 0: unknown, the limit).
  static int budget({
    required int limitBytes,
    required int freeBytes,
    required int cachedBytes,
  }) {
    if (freeBytes < 0) return limitBytes;
    final room = cachedBytes + freeBytes - keepFree;
    final b = room < limitBytes ? room : limitBytes;
    return b < 0 ? 0 : b;
  }

  /// Entries to drop: expired and finished ones, then the least recently
  /// watched until the cached bytes fit [budgetBytes]. [protect]: playing.
  static List<LastSource> evictions(
    Iterable<LastSource> entries, {
    required DateTime now,
    required int budgetBytes,
    Set<String> protect = const <String>{},
  }) {
    final drop = <LastSource>[];
    final keep = <LastSource>[];
    for (final e in entries) {
      if (protect.contains(e.titleKey)) {
        keep.add(e);
      } else if (isExpired(e, now) || isFinished(e)) {
        drop.add(e);
      } else {
        keep.add(e);
      }
    }
    var total = keep.fold<int>(0, (n, e) => n + (e.cached ? e.bytes : 0));
    final lru = keep
        .where((e) => e.cached && !protect.contains(e.titleKey))
        .toList()
      ..sort((a, b) => a.savedAt.compareTo(b.savedAt));
    for (final e in lru) {
      if (total <= budgetBytes) break;
      drop.add(e);
      total -= e.bytes;
    }
    return drop;
  }
}

/// What the cache needs from the torrent engine and the phone (faked in
/// tests).
abstract class ResumeCacheBackend {
  Future<void> pin(Set<String> infoHashes);
  Future<int> purge(String infoHash);
  Future<int> bytesOf(String infoHash);
  Future<int> freeBytes();
}

class EngineResumeBackend implements ResumeCacheBackend {
  EngineResumeBackend(this.prefs, [TorrentRuntime? runtime])
      : _rt = runtime ?? TorrentRuntime.instance;
  final PlaybackPrefs prefs;
  final TorrentRuntime _rt;

  @override
  Future<void> pin(Set<String> infoHashes) async =>
      (await _rt.engine(prefs)).pin(infoHashes);

  @override
  Future<int> purge(String infoHash) async =>
      (await _rt.engine(prefs)).purge(infoHash);

  @override
  Future<int> bytesOf(String infoHash) async =>
      (await _rt.engine(prefs)).entryBytes(infoHash);

  @override
  Future<int> freeBytes() async =>
      (await ProDevice.instance.diskSpace(await _rt.cacheDir(prefs))).free;
}

/// Usage for the settings screen.
class ResumeCacheUsage {
  const ResumeCacheUsage(
      {required this.entries,
      required this.cachedBytes,
      required this.freeBytes,
      required this.limitBytes,
      required this.budgetBytes});
  final List<LastSource> entries;
  final int cachedBytes;
  final int freeBytes;
  final int limitBytes;
  final int budgetBytes;
}

/// The app's resume cache: last sources per title (a JSON file) and the
/// pinned torrents in the engine.
class ResumeCache extends ChangeNotifier {
  ResumeCache({
    PlaybackPrefs? prefs,
    ResumeCacheBackend? backend,
    Future<File> Function()? file,
    DateTime Function()? now,
  })  : prefs = prefs ?? PlaybackPrefs.instance,
        _backend = backend,
        _file = file ?? _defaultFile,
        _now = now ?? DateTime.now;

  static ResumeCache instance = ResumeCache();

  final PlaybackPrefs prefs;
  ResumeCacheBackend? _backend;
  ResumeCacheBackend get backend => _backend ??= EngineResumeBackend(prefs);
  final Future<File> Function() _file;
  final DateTime Function() _now;
  final Map<String, LastSource> _entries = <String, LastSource>{};
  bool _loaded = false;

  /// Titles playing now: never evicted.
  final Set<String> playing = <String>{};
  Future<void> _queue = Future<void>.value();

  static Future<File> _defaultFile() async => File(
      '${(await getApplicationSupportDirectory()).path}/fq_resume_cache.json');

  static String movieKey(int id) => 'movie:$id';
  static String episodeKey(int tvId, int season, int episode) =>
      'tv:$tvId:$season:$episode';

  List<LastSource> get entries =>
      _entries.values.toList()..sort((a, b) => b.savedAt.compareTo(a.savedAt));

  int get limitBytes => prefs.resumeCacheGb * ResumeCachePolicy.gib;

  /// Runs [f] after the previous change (one writer at a time).
  Future<T> _serial<T>(Future<T> Function() f) {
    final c = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        c.complete(await f());
      } catch (e, s) {
        c.completeError(e, s);
      }
    });
    return c.future;
  }

  Future<void> _load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final f = await _file();
      if (await f.exists()) {
        final list = jsonDecode(await f.readAsString()) as List;
        for (final m in list) {
          final e = LastSource.fromJson(Map<String, Object?>.from(m as Map));
          if (e.titleKey.isNotEmpty) _entries[e.titleKey] = e;
        }
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      final f = await _file();
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(
          jsonEncode(<Object?>[for (final e in _entries.values) e.toJson()]));
      await tmp.rename(f.path);
    } catch (_) {}
    notifyListeners();
  }

  Set<String> get _pins => <String>{
        for (final e in _entries.values)
          if (e.cached && e.infoHash != null) e.infoHash!,
      };

  /// The last source of [titleKey] if worth resuming from (8 days, not
  /// finished, cache on); else null.
  Future<LastSource?> lookup(String titleKey) => _serial(() async {
        await prefs.ensureLoaded();
        if (!prefs.resumeCacheEnabled) return null;
        await _load();
        final e = _entries[titleKey];
        if (e == null) return null;
        return ResumeCachePolicy.isFresh(e, _now()) ? e : null;
      });

  /// Whether stopping now keeps [titleKey]'s data ([watched] this session).
  Future<bool> willKeep(String titleKey, Duration watched) async {
    await prefs.ensureLoaded();
    if (!prefs.resumeCacheEnabled) return false;
    await _serial(_load);
    return ResumeCachePolicy.shouldKeep(watched, existing: _entries[titleKey]);
  }

  /// Playback of [candidate] stopped at [position] after [watched] of
  /// playing. Over 60 s: remembered (torrents pinned, kept on disk); else
  /// forgotten (its torrent data is dropped by the caller as usual).
  /// Finished titles (> 90 %) leave the cache. Returns whether the torrent
  /// data is kept.
  Future<bool> recordStop({
    required String titleKey,
    required SourceCandidate candidate,
    required Duration position,
    required Duration duration,
    required Duration watched,
    String title = '',
    String subtitle = '',
  }) =>
      _serial(() async {
        await prefs.ensureLoaded();
        playing.remove(titleKey);
        if (!prefs.resumeCacheEnabled) return false;
        await _load();
        final now = _now();
        final existing = _entries[titleKey];
        if (!ResumeCachePolicy.shouldKeep(watched, existing: existing)) {
          return false;
        }
        final made = LastSource.forCandidate(candidate,
            titleKey: titleKey, now: now, title: title, subtitle: subtitle);
        if (made == null) return false;
        final sameTorrent =
            existing?.infoHash != null && existing!.infoHash == made.infoHash;
        final sameSource = existing != null &&
            (sameTorrent ||
                (made.providerCode != null &&
                    made.providerCode == existing.providerCode) ||
                (made.stream?['url'] != null &&
                    made.stream?['url'] == existing.stream?['url']));
        var e = made.copyWith(
          position: position,
          duration: duration,
          watched: (sameSource ? existing.watched : Duration.zero) + watched,
        );
        // Switched source: the old torrent's data goes.
        if (existing != null &&
            existing.cached &&
            existing.infoHash != null &&
            !sameTorrent) {
          await _purge(existing.infoHash!, except: titleKey);
        }
        if (ResumeCachePolicy.isFinished(e)) {
          // Watched: unpinned, so stopping deletes its data.
          _entries.remove(titleKey);
          await _pinAll();
          await _save();
          return false;
        }
        var keepData = false;
        if (e.kind == LastSourceKind.torrent && e.infoHash != null) {
          var bytes = 0;
          try {
            bytes = await backend.bytesOf(e.infoHash!);
          } catch (_) {}
          e = e.copyWith(cached: true, bytes: bytes);
          keepData = true;
        }
        _entries[titleKey] = e;
        await _pinAll();
        await _sweepLocked();
        keepData = keepData && (_entries[titleKey]?.cached ?? false);
        await _save();
        return keepData;
      });

  Future<void> _pinAll() async {
    try {
      await backend.pin(_pins);
    } catch (_) {}
  }

  /// Deletes [infoHash]'s data unless another remembered title still uses
  /// it (the episodes of one season pack share a torrent). The engine only
  /// unpins a torrent that is streaming right now; its data goes when that
  /// playback stops.
  Future<int> _purge(String infoHash, {String? except}) async {
    if (_entries.values.any(
        (e) => e.cached && e.infoHash == infoHash && e.titleKey != except)) {
      return 0;
    }
    try {
      return await backend.purge(infoHash);
    } catch (_) {
      return 0;
    }
  }

  /// Drops expired, finished and over-budget entries.
  Future<void> sweep() => _serial(() async {
        await prefs.ensureLoaded();
        await _load();
        await _sweepLocked();
        await _save();
      });

  Future<void> _sweepLocked() async {
    var free = -1;
    try {
      free = await backend.freeBytes();
    } catch (_) {}
    final cached =
        _entries.values.fold<int>(0, (n, e) => n + (e.cached ? e.bytes : 0));
    final budget = ResumeCachePolicy.budget(
        limitBytes: limitBytes, freeBytes: free, cachedBytes: cached);
    final drop = ResumeCachePolicy.evictions(_entries.values,
        now: _now(), budgetBytes: budget, protect: playing);
    if (drop.isEmpty) return;
    for (final e in drop) {
      _entries.remove(e.titleKey);
    }
    await _pinAll();
    for (final e in drop) {
      if (e.cached && e.infoHash != null) await _purge(e.infoHash!);
    }
  }

  /// Removes one title (its cached data too).
  Future<void> remove(String titleKey) => _serial(() async {
        await _load();
        final e = _entries.remove(titleKey);
        if (e == null) return;
        await _pinAll();
        if (e.cached && e.infoHash != null) await _purge(e.infoHash!);
        await _save();
      });

  /// Empties the cache. Returns bytes freed.
  Future<int> clear() => _serial(() async {
        await _load();
        final all = _entries.values.toList();
        _entries.clear();
        await _pinAll();
        var freed = 0;
        for (final e in all) {
          if (e.cached && e.infoHash != null) {
            freed += await _purge(e.infoHash!);
          }
        }
        await _save();
        return freed;
      });

  Future<ResumeCacheUsage> usage() => _serial(() async {
        await prefs.ensureLoaded();
        await _load();
        var free = -1;
        try {
          free = await backend.freeBytes();
        } catch (_) {}
        final cached = _entries.values
            .fold<int>(0, (n, e) => n + (e.cached ? e.bytes : 0));
        return ResumeCacheUsage(
          entries: entries,
          cachedBytes: cached,
          freeBytes: free,
          limitBytes: limitBytes,
          budgetBytes: ResumeCachePolicy.budget(
              limitBytes: limitBytes, freeBytes: free, cachedBytes: cached),
        );
      });

  @visibleForTesting
  void resetForTest() {
    _entries.clear();
    _loaded = false;
    playing.clear();
  }
}
