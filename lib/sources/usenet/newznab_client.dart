import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import '../debrid/debrid_service.dart' show sanitizeDebridText;

/// One release returned by a Newznab indexer (treasure-maps.com).
class NewznabItem {
  const NewznabItem({
    required this.title,
    required this.id,
    this.sizeBytes,
    this.pubDate,
    this.grabs,
    this.categories = const <int>[],
    this.link,
  });

  final String title;

  /// The release id (`t=get&id=`).
  final String id;
  final int? sizeBytes;
  final DateTime? pubDate;
  final int? grabs;
  final List<int> categories;

  /// The indexer's own download URL (already carries the API key).
  final String? link;

  bool get looksGerman {
    final t = title.toLowerCase();
    return t.contains('german') ||
        t.contains('deutsch') ||
        RegExp(r'(?<![a-z])(?:ger|deu)(?![a-z])').hasMatch(t) ||
        t.contains('.dl.') ||
        t.contains(' omu');
  }
}

/// A Newznab indexer's connection settings.
class NewznabIndexer {
  const NewznabIndexer({
    required this.name,
    required this.baseUrl,
    required this.apiKey,
  });

  final String name;
  final String baseUrl;
  final String apiKey;

  /// Non-reversible signature for search cache keys (never the raw key).
  String get signature {
    var h = 0;
    for (final c in apiKey.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return '$name:${h.toRadixString(16)}';
  }
}

class NewznabException implements Exception {
  NewznabException(String message, {this.statusCode, String? redactSecret})
      : message = sanitizeDebridText(message, redactSecret);

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

/// Newznab client (treasure-maps.com, previously SceneNZBs): XML search plus
/// the NZB download URL for the native TorBox Usenet resolver.
class NewznabClient {
  NewznabClient({
    required NewznabIndexer indexer,
    http.Client? client,
    this.timeout = const Duration(seconds: 10),
  })  : _indexer = indexer,
        _client = client ?? http.Client();

  static const List<int> movieCategories = <int>[2000, 2040, 2045];
  static const List<int> tvCategories = <int>[5000, 5040, 5045];

  final NewznabIndexer _indexer;
  final http.Client _client;
  final Duration timeout;

  String get indexerName => _indexer.name;

  Uri _endpoint(Map<String, String> params) {
    final base = _indexer.baseUrl.endsWith('/')
        ? _indexer.baseUrl.substring(0, _indexer.baseUrl.length - 1)
        : _indexer.baseUrl;
    return Uri.parse('$base/api').replace(queryParameters: <String, String>{
      'apikey': _indexer.apiKey,
      ...params,
    });
  }

  /// `t=caps`: verifies the key and the indexer's reachability.
  Future<void> verify() async {
    final body = await _get(<String, String>{'t': 'caps'});
    if (!body.toLowerCase().contains('<caps')) {
      throw _error('Indexer did not answer with capabilities');
    }
  }

  /// Series search: `t=tvsearch` with the season/episode.
  Future<List<NewznabItem>> searchSeries({
    required String title,
    int? season,
    int? episode,
    String? imdbId,
    int limit = 60,
  }) async {
    final numericImdb = (imdbId ?? '').replaceAll(RegExp('[^0-9]'), '');
    final base = <String, String>{
      't': 'tvsearch',
      if (title.isNotEmpty) 'q': title,
      if (numericImdb.isNotEmpty) 'imdbid': numericImdb,
      if (season != null) 'season': '$season',
      if (episode != null) 'ep': '$episode',
      'cat': tvCategories.join(','),
      'limit': '$limit',
    };
    if (title.isNotEmpty || numericImdb.isNotEmpty) {
      final items = await _search(base);
      if (items.isNotEmpty) return items;
    }
    if (title.isEmpty) return const <NewznabItem>[];
    return _search(<String, String>{
      't': 'search',
      'q': '$title${season == null ? '' : ' S${season.toString().padLeft(2, '0')}'}',
      'cat': tvCategories.join(','),
      'limit': '$limit',
    });
  }

  /// Movie search: `t=movie` by IMDb id, else a text search.
  Future<List<NewznabItem>> searchMovie({
    required String title,
    int? year,
    String? imdbId,
    int limit = 60,
  }) async {
    final numericImdb = (imdbId ?? '').replaceAll(RegExp('[^0-9]'), '');
    if (numericImdb.isNotEmpty) {
      final byId = await _search(<String, String>{
        't': 'movie',
        'imdbid': numericImdb,
        'cat': movieCategories.join(','),
        'limit': '$limit',
      });
      if (byId.isNotEmpty) return byId;
    }
    return _search(<String, String>{
      't': 'search',
      'q': '$title${year == null ? '' : ' $year'}',
      'cat': movieCategories.join(','),
      'limit': '$limit',
    });
  }

  /// A German-targeted second query (treasure-maps carries many German
  /// releases that a bare title search pushes past the result limit).
  Future<List<NewznabItem>> searchGerman(String title, {int limit = 40}) =>
      _search(<String, String>{
        't': 'search',
        'q': '$title German',
        'limit': '$limit',
      });

  /// The `.nzb` download URL for [item] (carries the API key; never logged).
  String nzbUrlFor(NewznabItem item) {
    final direct = item.link;
    if (direct != null &&
        (direct.startsWith('http://') || direct.startsWith('https://')) &&
        direct.contains('t=get')) {
      return direct;
    }
    return _endpoint(<String, String>{'t': 'get', 'id': item.id}).toString();
  }

  Future<List<NewznabItem>> _search(Map<String, String> params) async =>
      _parseRss(await _get(params));

  Future<String> _get(Map<String, String> params) async {
    try {
      final res = await _client.get(_endpoint(params)).timeout(timeout);
      final body = res.body;
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw _error('Indexer error (HTTP ${res.statusCode})',
            statusCode: res.statusCode);
      }
      final error = _xmlError(body);
      if (error != null) throw _error('Indexer error: $error');
      return body;
    } on NewznabException {
      rethrow;
    } on TimeoutException {
      throw _error('Indexer request timed out');
    } catch (e) {
      throw _error('Indexer network error: $e');
    }
  }

  NewznabException _error(String message, {int? statusCode}) =>
      NewznabException(message,
          statusCode: statusCode, redactSecret: _indexer.apiKey);

  static String? _xmlError(String body) {
    if (!body.contains('<error')) return null;
    try {
      final e = XmlDocument.parse(body).findAllElements('error').firstOrNull;
      return e?.getAttribute('description') ?? 'unknown error';
    } catch (_) {
      return 'unknown error';
    }
  }

  List<NewznabItem> _parseRss(String body) {
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(body);
    } catch (_) {
      return const <NewznabItem>[];
    }
    final out = <NewznabItem>[];
    final seen = <String>{};
    for (final item in doc.findAllElements('item')) {
      String? child(String name) =>
          item.findElements(name).firstOrNull?.innerText.trim();
      final title = child('title') ?? '';
      if (title.isEmpty) continue;
      final link = child('link');
      final guid = child('guid') ?? link ?? title;
      final id = _idOf(guid) ?? _idOf(link) ?? title.hashCode.toRadixString(16);
      if (!seen.add(id)) continue;

      int? size;
      int? grabs;
      final cats = <int>[];
      for (final attr in item.findAllElements('newznab:attr')) {
        final name = attr.getAttribute('name')?.toLowerCase();
        final value = attr.getAttribute('value');
        if (value == null) continue;
        switch (name) {
          case 'size':
            size ??= int.tryParse(value);
          case 'grabs':
            grabs ??= int.tryParse(value);
          case 'category':
            final c = int.tryParse(value);
            if (c != null) cats.add(c);
        }
      }
      size ??= int.tryParse(
          item.findElements('enclosure').firstOrNull?.getAttribute('length') ??
              '');

      out.add(NewznabItem(
        title: title,
        id: id,
        sizeBytes: size,
        pubDate: DateTime.tryParse(child('pubDate') ?? ''),
        grabs: grabs,
        categories: cats,
        link: link,
      ));
    }
    return out;
  }

  static String? _idOf(String? raw) {
    if (raw == null) return null;
    final q = RegExp(r'[?&]id=([^&\s]+)').firstMatch(raw);
    if (q != null) return q.group(1);
    final tail = RegExp(r'/([A-Za-z0-9._-]{6,})\s*$').firstMatch(raw.trim());
    return tail?.group(1);
  }
}
