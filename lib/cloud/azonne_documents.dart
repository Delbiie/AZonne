import 'profile_storage.dart';
import 'dart:convert';
import 'azonne_account.dart';
import 'rest_http.dart';

/// Compatibility transport for existing sync providers. No Firebase requests.
/// Only the document representation is retained; storage is AZonne/Postgres.
class AzonneDocuments extends RestClient {
  final account = AzonneAccount.instance;
  final Map<String, Map<String, Map<String, dynamic>?>> _transactions = {};
  String get _profile =>
      account.activeProfileId ??
      (throw RestApiError(401, 'Sign in required', 'UNAUTHENTICATED'));
  String _path(String name) {
    final marker = '/documents/';
    final i = name.indexOf(marker);
    return i < 0 ? '' : Uri.decodeComponent(name.substring(i + marker.length));
  }

  void _checkProfile(String profile) {
    ProfileStorage.requireCurrent();
    if (profile != account.activeProfileId)
      throw RestApiError(409, 'Profile changed', 'ABORTED');
  }

  void _checkPath(String path, String profile) {
    final parts = path.split('/');
    if (parts.length < 2 || parts[1] != profile)
      throw RestApiError(403, 'Wrong profile', 'PERMISSION_DENIED');
  }

  Map<String, dynamic> _snapshot(String name, Map<String, dynamic> row) => {
        'name': name,
        'fields': row['data'] ?? {},
        'updateTime': row['updated_at'],
      };
  Future<Map<String, dynamic>?> _read(String profile, String path) async {
    _checkPath(path, profile);
    final rows = await account.request(
      'GET',
      '/rest/v1/sync_documents',
      query: {
        'profile_id': 'eq.$profile',
        'path': 'eq.$path',
        'select': 'path,data,version,updated_at,deleted',
        'limit': '1',
      },
    ) as List;
    _checkProfile(profile);
    return rows.isEmpty ? null : Map<String, dynamic>.from(rows.first as Map);
  }

  Future<T> _guard<T>(Future<T> Function() action) async {
    try {
      return await action();
    } on AzonneCloudException catch (e) {
      throw RestApiError(
        e.code == '40001' ? 409 : e.status,
        e.message,
        e.code == '40001' ? 'ABORTED' : null,
      );
    }
  }

  @override
  Future<dynamic> getJson(Uri url, {Map<String, String> headers = const {}}) =>
      _guard(() async {
        ProfileStorage.requireCurrent();
        final profile = _profile, path = _path(url.path);
        final row = await _read(profile, path);
        final tx = url.queryParameters['transaction'];
        if (tx != null) {
          final reads = _transactions[tx];
          if (reads == null)
            throw RestApiError(409, 'Expired transaction', 'ABORTED');
          reads[path] = row;
        }
        if (row == null || row['deleted'] == true)
          throw RestApiError(404, 'Missing document', 'NOT_FOUND');
        return _snapshot(url.path.replaceFirst('/v1/', ''), row);
      });

  @override
  Future<dynamic> postJson(
    Uri url,
    Object? body, {
    Map<String, String> headers = const {},
  }) =>
      _guard(() async {
        ProfileStorage.requireCurrent();
        final profile = _profile;
        final input = Map<String, dynamic>.from(body as Map);
        if (url.path.endsWith(':beginTransaction')) {
          final id = azonneUuid();
          _transactions[id] = {};
          return {'transaction': id};
        }
        if (url.path.endsWith(':rollback')) {
          _transactions.remove(input['transaction']);
          return <String, dynamic>{};
        }
        if (url.path.endsWith(':commit')) return _commit(profile, input);
        if (url.path.endsWith(':runQuery')) return _query(profile, url, input);
        throw RestApiError(
          400,
          'Unsupported document operation',
          'INVALID_ARGUMENT',
        );
      });

  Future<dynamic> _commit(String profile, Map input) async {
    final tx = input['transaction'] as String?;
    final reads = tx == null ? null : _transactions[tx];
    if (tx != null && reads == null)
      throw RestApiError(409, 'Expired transaction', 'ABORTED');
    final operations = (input['writes'] as List).cast<Map>();
    for (var attempt = 0; attempt < 5; attempt++) {
      _checkProfile(profile);
      final rows = <String, Map<String, dynamic>?>{...?reads};
      final payload = <String, Map<String, dynamic>>{};
      for (final op in operations) {
        final update = op['update'] as Map?;
        final path = _path('${update?['name'] ?? op['delete']}');
        _checkPath(path, profile);
        if (!rows.containsKey(path)) rows[path] = await _read(profile, path);
        final row = rows[path];
        final exists = row != null && row['deleted'] != true;
        final condition = op['currentDocument'] as Map?;
        if (condition?['exists'] != null && condition!['exists'] != exists)
          throw RestApiError(409, 'Document changed', 'ABORTED');
        if (condition?['updateTime'] != null &&
            condition!['updateTime'] != row?['updated_at'])
          throw RestApiError(409, 'Document changed', 'ABORTED');
        final previous =
            payload[path]?['data'] ?? row?['data'] ?? <String, dynamic>{};
        final data = Map<String, dynamic>.from(
          jsonDecode(jsonEncode(previous)) as Map,
        );
        final deleted = op.containsKey('delete');
        if (update != null) {
          final incoming = Map<String, dynamic>.from(
            update['fields'] as Map? ?? {},
          );
          final mask = (op['updateMask'] as Map?)?['fieldPaths'] as List?;
          if (mask == null) {
            data
              ..clear()
              ..addAll(incoming);
          } else {
            for (final name in mask) {
              final parts = fieldPath('$name');
              _set(
                data,
                parts,
                _get(incoming, parts),
                remove: !_contains(incoming, parts),
              );
            }
          }
          for (final t in op['updateTransforms'] as List? ?? []) {
            final transform = t as Map, parts = fieldPath('${t['fieldPath']}');
            final current = _get(data, parts);
            if (transform.containsKey('setToServerValue'))
              _set(data, parts, {'__azonne_server_time__': true});
            else if (transform.containsKey('increment')) {
              final a = _number(current), b = _number(transform['increment']);
              final value = a + b;
              _set(
                data,
                parts,
                value is int
                    ? {'integerValue': '$value'}
                    : {'doubleValue': value},
              );
            } else {
              final arrayValue = current is Map ? current['arrayValue'] : null;
              final rawValues = arrayValue is Map ? arrayValue['values'] : null;
              final values = List<dynamic>.of(
                rawValues is List ? rawValues : const [],
              );
              final add = (transform['appendMissingElements']
                  as Map?)?['values'] as List?;
              final remove =
                  (transform['removeAllFromArray'] as Map?)?['values'] as List?;
              if (add != null) {
                for (final value in add) {
                  if (!values.any((e) => _equal(e, value))) values.add(value);
                }
              }
              if (remove != null)
                values.removeWhere((e) => remove.any((v) => _equal(e, v)));
              _set(data, parts, {
                'arrayValue': {'values': values},
              });
            }
          }
        }
        payload[path] = {
          'path': path,
          'data': data,
          'expected_version': row?['version'] ?? 0,
          'deleted': deleted,
        };
      }
      // Validate read-only dependencies in the same atomic write transaction.
      if (reads != null) {
        for (final entry in reads.entries) {
          payload.putIfAbsent(
            entry.key,
            () => {
              'path': entry.key,
              'data': entry.value?['data'] ?? {},
              'expected_version': entry.value?['version'] ?? 0,
              'deleted': entry.value == null || entry.value?['deleted'] == true,
            },
          );
        }
      }
      try {
        final result = await account.request(
          'POST',
          '/rest/v1/rpc/sync_write',
          body: {'p_profile': profile, 'p_writes': payload.values.toList()},
        );
        if (tx != null) _transactions.remove(tx);
        return result;
      } on AzonneCloudException catch (e) {
        if (e.code != '40001' || tx != null || attempt == 4) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 100 * (attempt + 1)));
      }
    }
  }

  Future<List<Map<String, dynamic>>> _query(
    String profile,
    Uri url,
    Map input,
  ) async {
    final q = input['structuredQuery'] as Map;
    final from = (q['from'] as List).first as Map;
    final parent = _path(url.path.replaceFirst(RegExp(r':runQuery$'), ''));
    final collection = '${from['collectionId']}';
    final prefix =
        parent.isEmpty ? '$collection/$profile' : '$parent/$collection/';
    if (parent.isNotEmpty) _checkPath(parent, profile);
    final rows = <Map<String, dynamic>>[];
    for (var offset = 0;; offset += 1000) {
      final batch = await account.request(
        'GET',
        '/rest/v1/sync_documents',
        query: {
          'profile_id': 'eq.$profile',
          'deleted': 'eq.false',
          'path': 'like.$prefix*',
          'select': 'path,data,version,updated_at,deleted',
          'order': 'path.asc',
          'offset': '$offset',
          'limit': '1000',
        },
      ) as List;
      rows.addAll(batch.map((x) => Map<String, dynamic>.from(x as Map)));
      if (batch.length < 1000) break;
    }
    _checkProfile(profile);
    final root = url.path.replaceFirst('/v1/', '').split('/documents').first +
        '/documents/';
    final docs = <Map<String, dynamic>>[
      for (final r in rows)
        if (from['allDescendants'] == true ||
            '${r['path']}'.split('/').length ==
                (parent.isEmpty ? 2 : parent.split('/').length + 2))
          _snapshot('$root${r['path']}', r),
    ];
    docs.removeWhere((d) => !_matches(d, q['where']));
    final orders = q['orderBy'] as List? ?? [];
    docs.sort((a, b) {
      for (final order in orders) {
        final field = '${order['field']['fieldPath']}';
        final result = _compare(_field(a, field), _field(b, field));
        if (result != 0)
          return order['direction'] == 'DESCENDING' ? -result : result;
      }
      return '${a['name']}'.compareTo('${b['name']}');
    });
    final limit = q['limit'] as int?;
    return [
      for (final d in limit == null ? docs : docs.take(limit)) {'document': d},
    ];
  }

  static Object? _field(Map doc, String field) => field == '__name__'
      ? doc['name']
      : _plain(_get(doc['fields'] as Map, fieldPath(field)));
  static bool _matches(Map doc, Object? filter) {
    if (filter is! Map) return true;
    final composite = filter['compositeFilter'] as Map?;
    if (composite != null) {
      final filters = composite['filters'] as List;
      return composite['op'] == 'OR'
          ? filters.any((f) => _matches(doc, f))
          : filters.every((f) => _matches(doc, f));
    }
    final f = (filter['fieldFilter'] ?? filter['unaryFilter']) as Map;
    final actual = _field(doc, '${f['field']['fieldPath']}'),
        expected = _plain(f['value']);
    final cmp = _compare(actual, expected);
    return switch (f['op']) {
      'EQUAL' => _equal(actual, expected),
      'NOT_EQUAL' => !_equal(actual, expected),
      'LESS_THAN' => cmp < 0,
      'LESS_THAN_OR_EQUAL' => cmp <= 0,
      'GREATER_THAN' => cmp > 0,
      'GREATER_THAN_OR_EQUAL' => cmp >= 0,
      'IS_NULL' => actual == null,
      'IS_NOT_NULL' => actual != null,
      'IS_NAN' => actual is double && actual.isNaN,
      'IS_NOT_NAN' => actual is! double || !actual.isNaN,
      'ARRAY_CONTAINS' =>
        actual is List && actual.any((x) => _equal(x, expected)),
      'ARRAY_CONTAINS_ANY' => actual is List &&
          expected is List &&
          actual.any((x) => expected.any((y) => _equal(x, y))),
      'IN' => expected is List && expected.any((x) => _equal(x, actual)),
      'NOT_IN' => expected is List && !expected.any((x) => _equal(x, actual)),
      _ => throw RestApiError(400, 'Unsupported filter', 'INVALID_ARGUMENT'),
    };
  }

  static int _compare(Object? a, Object? b) {
    if (a == null) return b == null ? 0 : -1;
    if (b == null) return 1;
    if (a is num && b is num) return a.compareTo(b);
    return '$a'.compareTo('$b');
  }

  static bool _equal(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);
  static num _number(Object? x) => x is Map
      ? num.tryParse('${x['integerValue'] ?? x['doubleValue'] ?? 0}') ?? 0
      : 0;
  static Object? _plain(Object? value) {
    if (value is! Map) return value;
    if (value.containsKey('integerValue') || value.containsKey('doubleValue'))
      return _number(value);
    if (value.containsKey('arrayValue'))
      return [
        for (final x in (value['arrayValue'] as Map)['values'] as List? ?? [])
          _plain(x),
      ];
    if (value.containsKey('mapValue'))
      return {
        for (final e in ((value['mapValue'] as Map)['fields'] as Map).entries)
          '${e.key}': _plain(e.value),
      };
    return value.values.firstOrNull;
  }

  static List<String> fieldPath(String name) {
    final result = <String>[];
    final buffer = StringBuffer();
    var quoted = false, escape = false;
    for (final c in name.split('')) {
      if (escape) {
        buffer.write(c);
        escape = false;
      } else if (c == r'\') {
        escape = true;
      } else if (c == '`') {
        quoted = !quoted;
      } else if (c == '.' && !quoted) {
        result.add(buffer.toString());
        buffer.clear();
      } else {
        buffer.write(c);
      }
    }
    result.add(buffer.toString());
    return result;
  }

  static Object? _get(Map data, List<String> parts) {
    Map current = data;
    for (var i = 0; i < parts.length; i++) {
      final value = current[parts[i]];
      if (i == parts.length - 1) return value;
      if (value is! Map || value['mapValue'] is! Map) return null;
      current = (value['mapValue'] as Map)['fields'] as Map? ?? {};
    }
    return null;
  }

  static bool _contains(Map data, List<String> parts) =>
      _get(data, parts) != null;
  static void _set(
    Map data,
    List<String> parts,
    Object? value, {
    bool remove = false,
  }) {
    Map current = data;
    for (var i = 0; i < parts.length - 1; i++) {
      var entry = current[parts[i]];
      if (entry is! Map || entry['mapValue'] is! Map) {
        if (remove) return;
        entry = {
          'mapValue': {'fields': <String, dynamic>{}},
        };
        current[parts[i]] = entry;
      }
      current = (entry['mapValue'] as Map).putIfAbsent(
        'fields',
        () => <String, dynamic>{},
      ) as Map;
    }
    if (remove)
      current.remove(parts.last);
    else
      current[parts.last] = value;
  }
}
