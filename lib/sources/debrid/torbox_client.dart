import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../torrent/torrent_engine.dart';
import '../../torrent/video_file_failsafe.dart';
import '../torrent_aggregator.dart';
import 'debrid_service.dart';

class _CachedLookup {
  const _CachedLookup(this.hit, this.expiresAt);
  final DebridCacheHit hit;
  final DateTime expiresAt;
}

/// Native TorBox API v1 client supporting both Torrents and Usenet (NZB).
class TorBoxClient implements DebridProvider {
  TorBoxClient({
    required String apiKey,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
    this.cacheCheckTimeout = const Duration(seconds: 3),
    String baseUrl = 'https://api.torbox.app/v1/api',
    DateTime Function()? now,
  })  : _apiKey = apiKey.trim(),
        _client = client ?? http.Client(),
        _baseUrl = baseUrl.endsWith('/')
            ? baseUrl.substring(0, baseUrl.length - 1)
            : baseUrl,
        _now = now ?? DateTime.now;

  static const Duration cacheTtl = Duration(minutes: 5);
  static const int maxCacheBatchSize = 80;

  final String _apiKey;
  final http.Client _client;
  final Duration timeout;
  final Duration cacheCheckTimeout;
  final String _baseUrl;
  final DateTime Function() _now;

  final Map<String, _CachedLookup> _torrentCache = <String, _CachedLookup>{};
  final Map<String, _CachedLookup> _usenetCache = <String, _CachedLookup>{};

  @override
  DebridProviderId get id => DebridProviderId.torbox;

  @override
  String get displayName => 'TorBox';

  Map<String, String> get _authHeaders => <String, String>{
        'Authorization': 'Bearer $_apiKey',
        'Accept': 'application/json',
      };

  static String _planLabel(int planTier) => switch (planTier) {
        0 => 'Free',
        1 => 'Essential',
        2 => 'Pro',
        3 => 'Standard',
        _ => 'Plan $planTier',
      };

  DebridException _error(String message, {int? statusCode}) =>
      DebridException(message, statusCode: statusCode, redactSecret: _apiKey);

  Future<Map<String, dynamic>> _decodeResponse(
    http.Response res,
  ) async {
    dynamic decoded;
    try {
      decoded = jsonDecode(res.body);
    } catch (_) {
      throw _error(
        'TorBox returned an invalid response (HTTP ${res.statusCode})',
        statusCode: res.statusCode,
      );
    }
    if (decoded is! Map<String, dynamic>) {
      throw _error(
        'TorBox returned an unexpected payload (HTTP ${res.statusCode})',
        statusCode: res.statusCode,
      );
    }
    final ok = decoded['success'] == true;
    if (res.statusCode < 200 || res.statusCode >= 300 || !ok) {
      final detail = (decoded['detail'] ??
              decoded['error'] ??
              'HTTP ${res.statusCode}')
          .toString();
      throw _error('TorBox error: $detail', statusCode: res.statusCode);
    }
    return decoded;
  }

  Future<Map<String, dynamic>> _getJson(
    Uri uri, {
    Duration? requestTimeout,
    bool bearerAuth = true,
  }) async {
    try {
      final res = await _client
          .get(uri, headers: bearerAuth ? _authHeaders : const {'Accept': 'application/json'})
          .timeout(requestTimeout ?? timeout);
      return _decodeResponse(res);
    } on DebridException {
      rethrow;
    } on TimeoutException {
      throw _error('TorBox request timed out');
    } catch (e) {
      throw _error('TorBox network error: $e');
    }
  }

  Future<Map<String, dynamic>> _postMultipart(
    Uri uri,
    Map<String, String> fields,
  ) async {
    try {
      final req = http.MultipartRequest('POST', uri)
        ..headers.addAll(_authHeaders)
        ..fields.addAll(fields);
      final streamed = await _client.send(req).timeout(timeout);
      final res = await http.Response.fromStream(streamed);
      return _decodeResponse(res);
    } on DebridException {
      rethrow;
    } on TimeoutException {
      throw _error('TorBox upload timed out');
    } catch (e) {
      throw _error('TorBox network error: $e');
    }
  }

  @override
  Future<DebridAccountInfo> verifyAccount() async {
    if (_apiKey.isEmpty) {
      throw _error('TorBox API key is empty', statusCode: 401);
    }
    final decoded = await _getJson(Uri.parse('$_baseUrl/user/me'));
    final data = decoded['data'];
    if (data is! Map) {
      throw _error('TorBox account payload missing');
    }
    final tier = (data['plan'] as num?)?.toInt() ?? 0;
    final email = (data['email'] ?? '').toString();
    final expiresRaw = data['premium_expires_at']?.toString();
    final expiresAt =
        expiresRaw == null ? null : DateTime.tryParse(expiresRaw);
    // TorBox plan 2 = Pro (includes Usenet). Also respect explicit flag if present.
    final supportsUsenet = tier == 2 || data['usenet_enabled'] == true;
    return DebridAccountInfo(
      email: email,
      planLabel: _planLabel(tier),
      planTier: tier,
      supportsUsenet: supportsUsenet,
      expiresAt: expiresAt,
    );
  }

  @override
  Future<Map<String, DebridCacheHit>> checkTorrentCache(List<String> hashes) =>
      _checkCacheBatch(
        hashes: hashes,
        endpoint: 'torrents/checkcached',
        memoryCache: _torrentCache,
        isUsenet: false,
      );

  @override
  Future<Map<String, DebridCacheHit>> checkUsenetCache(List<String> hashes) =>
      _checkCacheBatch(
        hashes: hashes,
        endpoint: 'usenet/checkcached',
        memoryCache: _usenetCache,
        isUsenet: true,
      );

  Future<Map<String, DebridCacheHit>> _checkCacheBatch({
    required List<String> hashes,
    required String endpoint,
    required Map<String, _CachedLookup> memoryCache,
    required bool isUsenet,
  }) async {
    if (_apiKey.isEmpty) return const <String, DebridCacheHit>{};
    final now = _now();
    final results = <String, DebridCacheHit>{};
    final toFetch = <String>[];
    final seen = <String>{};

    for (final raw in hashes) {
      final h = isUsenet ? raw.trim().toLowerCase() : normalizeInfoHash(raw);
      if (h == null || h.isEmpty || !seen.add(h)) continue;
      final cachedEntry = memoryCache[h];
      if (cachedEntry != null && now.isBefore(cachedEntry.expiresAt)) {
        results[h] = cachedEntry.hit;
      } else {
        toFetch.add(h);
      }
    }

    for (var i = 0; i < toFetch.length; i += maxCacheBatchSize) {
      final chunk = toFetch.sublist(
        i,
        i + maxCacheBatchSize > toFetch.length
            ? toFetch.length
            : i + maxCacheBatchSize,
      );
      final uri = Uri.parse('$_baseUrl/$endpoint').replace(
        queryParameters: <String, String>{
          'hash': chunk.join(','),
          'format': 'object',
          if (!isUsenet) 'list_files': 'true',
        },
      );
      final decoded = await _getJson(uri, requestTimeout: cacheCheckTimeout);
      final parsed = _parseCacheData(decoded['data'], chunk, isUsenet: isUsenet);
      final exp = _now().add(cacheTtl);
      for (final h in chunk) {
        final hit = parsed[h] ??
            DebridCacheHit(hash: h, cached: false, isUsenet: isUsenet);
        memoryCache[h] = _CachedLookup(hit, exp);
        results[h] = hit;
      }
    }
    return results;
  }

  Map<String, DebridCacheHit> _parseCacheData(
    Object? data,
    List<String> requested, {
    required bool isUsenet,
  }) {
    final out = <String, DebridCacheHit>{};
    void addEntry(String key, Object? value) {
      final h = key.trim().toLowerCase();
      if (h.isEmpty) return;
      if (value is Map) {
        final files = _parseFiles(value['files']);
        out[h] = DebridCacheHit(
          hash: h,
          cached: true,
          isUsenet: isUsenet,
          name: value['name']?.toString(),
          sizeBytes: (value['size'] as num?)?.toInt(),
          files: files,
        );
      } else if (value == true) {
        out[h] = DebridCacheHit(hash: h, cached: true, isUsenet: isUsenet);
      } else {
        out[h] = DebridCacheHit(hash: h, cached: false, isUsenet: isUsenet);
      }
    }

    if (data is Map) {
      for (final entry in data.entries) {
        addEntry('${entry.key}', entry.value);
      }
    } else if (data is List) {
      for (final item in data) {
        if (item is Map) {
          final h = (item['hash'] ?? '').toString();
          if (h.isNotEmpty) addEntry(h, item);
        }
      }
    }
    for (final h in requested) {
      out.putIfAbsent(
        h,
        () => DebridCacheHit(hash: h, cached: false, isUsenet: isUsenet),
      );
    }
    return out;
  }

  List<DebridFileInfo> _parseFiles(Object? rawFiles) {
    if (rawFiles is! List) return const <DebridFileInfo>[];
    final files = <DebridFileInfo>[];
    for (var i = 0; i < rawFiles.length; i++) {
      final item = rawFiles[i];
      if (item is! Map) continue;
      final id = (item['id'] as num?)?.toInt() ?? i;
      final rawName =
          (item['short_name'] ?? item['name'] ?? 'file_$id').toString();
      final size = (item['size'] as num?)?.toInt() ?? 0;
      files.add(DebridFileInfo(id: id, name: rawName, size: size));
    }
    return files;
  }

  @override
  Future<DebridResolvedStream> resolveTorrent({
    required String infoHash,
    String? magnet,
    int? fileIdx,
    String? fileName,
    int? season,
    int? episode,
    Duration? runtime,
    int? height,
    bool instantOnly = false,
  }) async {
    if (_apiKey.isEmpty) {
      throw _error('TorBox API key is not configured', statusCode: 401);
    }
    final hash =
        normalizeInfoHash(infoHash) ?? extractInfoHashFromMagnet(magnet);
    if (hash == null) {
      throw _error('Invalid torrent info-hash');
    }
    final magnetUri =
        (magnet != null && magnet.trim().toLowerCase().startsWith('magnet:'))
            ? magnet.trim()
            : 'magnet:?xt=urn:btih:$hash';

    final created = await _postMultipart(
      Uri.parse('$_baseUrl/torrents/createtorrent'),
      <String, String>{
        'magnet': magnetUri,
        'seed': '1',
        'allow_zip': 'false',
        if (instantOnly) 'add_only_if_cached': 'true',
      },
    );
    final cData = created['data'];
    final torrentId = cData is Map
        ? ((cData['torrent_id'] ?? cData['id']) as num?)?.toInt()
        : null;
    if (torrentId == null) {
      throw _error('TorBox did not return a torrent_id');
    }

    final files = await _waitForFiles(
      listEndpoint: 'torrents/mylist',
      itemId: torrentId,
      instantOnly: instantOnly,
    );
    final selected = _selectVideoFile(
      files,
      fileIdx: fileIdx,
      fileName: fileName,
      season: season,
      episode: episode,
      runtime: runtime,
      height: height,
    );

    final dlUri = Uri.parse('$_baseUrl/torrents/requestdl').replace(
      queryParameters: <String, String>{
        'token': _apiKey,
        'torrent_id': '$torrentId',
        'file_id': '${selected.id}',
        'zip_link': 'false',
      },
    );
    final dlDecoded = await _getJson(dlUri, bearerAuth: false);
    final streamUrl = _extractDownloadUrl(dlDecoded['data']);
    return DebridResolvedStream(
      url: streamUrl,
      fileName: selected.name,
      sizeBytes: selected.size > 0 ? selected.size : null,
      providerName: displayName,
      isUsenet: false,
    );
  }

  @override
  Future<DebridResolvedStream> resolveUsenet({
    required String nzbUrl,
    String? password,
    String? fileName,
    int? season,
    int? episode,
    Duration? runtime,
    int? height,
    bool instantOnly = false,
  }) async {
    if (_apiKey.isEmpty) {
      throw _error('TorBox API key is not configured', statusCode: 401);
    }
    final cleanNzb = nzbUrl.trim();
    if (cleanNzb.isEmpty) {
      throw _error('Missing NZB URL');
    }
    final created = await _postMultipart(
      Uri.parse('$_baseUrl/usenet/createusenetdownload'),
      <String, String>{
        'link': cleanNzb,
        'post_processing': '-1',
        if (password != null && password.isNotEmpty) 'password': password,
        if (instantOnly) 'add_only_if_cached': 'true',
      },
    );
    final cData = created['data'];
    final usenetId = cData is Map
        ? ((cData['usenet_id'] ?? cData['usenetdownload_id'] ?? cData['id'])
                as num?)
            ?.toInt()
        : null;
    if (usenetId == null) {
      throw _error('TorBox did not return a usenet_id');
    }

    final files = await _waitForFiles(
      listEndpoint: 'usenet/mylist',
      itemId: usenetId,
      instantOnly: instantOnly,
    );
    final selected = _selectVideoFile(
      files,
      fileName: fileName,
      season: season,
      episode: episode,
      runtime: runtime,
      height: height,
    );

    final dlUri = Uri.parse('$_baseUrl/usenet/requestdl').replace(
      queryParameters: <String, String>{
        'token': _apiKey,
        'usenet_id': '$usenetId',
        'file_id': '${selected.id}',
        'zip_link': 'false',
      },
    );
    final dlDecoded = await _getJson(dlUri, bearerAuth: false);
    final streamUrl = _extractDownloadUrl(dlDecoded['data']);
    return DebridResolvedStream(
      url: streamUrl,
      fileName: selected.name,
      sizeBytes: selected.size > 0 ? selected.size : null,
      providerName: displayName,
      isUsenet: true,
    );
  }

  Future<List<DebridFileInfo>> _waitForFiles({
    required String listEndpoint,
    required int itemId,
    required bool instantOnly,
  }) async {
    const delays = <Duration>[
      Duration.zero,
      Duration(milliseconds: 500),
      Duration(milliseconds: 1000),
      Duration(milliseconds: 1500),
      Duration(milliseconds: 2000),
      Duration(milliseconds: 2500),
    ];
    for (final d in delays) {
      if (d > Duration.zero) await Future<void>.delayed(d);
      final uri = Uri.parse('$_baseUrl/$listEndpoint').replace(
        queryParameters: <String, String>{
          'id': '$itemId',
          'bypass_cache': 'true',
        },
      );
      final decoded = await _getJson(uri);
      final raw = decoded['data'];
      Map<dynamic, dynamic>? item;
      if (raw is Map) {
        item = raw;
      } else if (raw is List && raw.isNotEmpty && raw.first is Map) {
        item = raw.first as Map;
      }
      if (item != null) {
        final files = _parseFiles(item['files']);
        if (files.isNotEmpty) return files;
      }
      if (instantOnly && d >= const Duration(seconds: 1)) break;
    }
    throw _error('No playable files available in TorBox item');
  }

  DebridFileInfo _selectVideoFile(
    List<DebridFileInfo> files, {
    int? fileIdx,
    String? fileName,
    int? season,
    int? episode,
    Duration? runtime,
    int? height,
  }) {
    final mappedHint = (fileIdx != null && fileIdx >= 0 && fileIdx < files.length)
        ? files[fileIdx].id
        : null;
    final infoList = <TorrentFileInfo>[
      for (final f in files) TorrentFileInfo(f.id, f.name, f.size),
    ];
    final verdict = pickVideoFile(
      infoList,
      fileIdxHint: mappedHint,
      fileNameHint: fileName,
      season: season,
      episode: episode,
      runtime: runtime,
      height: height,
    );
    if (!verdict.ok || verdict.file == null) {
      throw _error(verdict.reason);
    }
    final pickedId = verdict.file!.index;
    return files.firstWhere(
      (f) => f.id == pickedId,
      orElse: () => files.first,
    );
  }

  String _extractDownloadUrl(Object? data) {
    final url = data is String ? data.trim() : '';
    final parsed = Uri.tryParse(url);
    if (parsed == null ||
        (parsed.scheme != 'http' && parsed.scheme != 'https') ||
        parsed.host.isEmpty) {
      throw _error('TorBox returned an invalid stream URL');
    }
    return url;
  }
}
