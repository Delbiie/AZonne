// Cloud Firestore for desktop over the Firestore REST API (v1).
// Covers what AZonne uses: documents (get/set/merge/update/delete),
// sub-collections, queries with filters/order/limit, batched writes,
// transactions, server timestamps and snapshots (polled every
// [RestFirestore.pollInterval] and refreshed right after local writes).
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore_platform_interface/cloud_firestore_platform_interface.dart';
import 'package:firebase_core/firebase_core.dart';

import 'rest_auth.dart';
import 'rest_http.dart';

/// FieldValue sentinels (serverTimestamp, delete, increment, arrays).
class RestFieldValue {
  const RestFieldValue(this.kind, [this.value]);
  final String
      kind; // serverTimestamp | delete | increment | arrayUnion | arrayRemove
  final Object? value;
  @override
  bool operator ==(Object other) =>
      other is RestFieldValue && other.kind == kind && other.value == value;
  @override
  int get hashCode => Object.hash(kind, value);
  @override
  String toString() => 'RestFieldValue($kind)';
}

class RestFieldValueFactory extends FieldValueFactoryPlatform {
  @override
  dynamic arrayUnion(List<dynamic> elements) =>
      RestFieldValue('arrayUnion', elements);
  @override
  dynamic arrayRemove(List<dynamic> elements) =>
      RestFieldValue('arrayRemove', elements);
  @override
  dynamic delete() => const RestFieldValue('delete');
  @override
  dynamic serverTimestamp() => const RestFieldValue('serverTimestamp');
  @override
  dynamic increment(num value) => RestFieldValue('increment', value);
}

FirebaseException firestoreExceptionFrom(Object e) {
  if (e is FirebaseException) return e;
  if (e is RestApiError) {
    final status = e.status ??
        switch (e.httpStatus) {
          0 => 'UNAVAILABLE',
          401 => 'UNAUTHENTICATED',
          403 => 'PERMISSION_DENIED',
          404 => 'NOT_FOUND',
          409 => 'ABORTED',
          429 => 'RESOURCE_EXHAUSTED',
          _ => 'UNKNOWN',
        };
    return FirebaseException(
      plugin: 'cloud_firestore',
      code: status.toLowerCase().replaceAll('_', '-'),
      message: e.message,
    );
  }
  return FirebaseException(
    plugin: 'cloud_firestore',
    code: 'unknown',
    message: '$e',
  );
}

final _simpleSegment = RegExp(r'^[a-zA-Z_][a-zA-Z_0-9]*$');

/// A field path as the REST API writes it (`a.b`, `` `odd key`.c ``).
String encodeFieldPath(List<String> components) => components
    .map(
      (c) => _simpleSegment.hasMatch(c)
          ? c
          : '`${c.replaceAll(r'\', r'\\').replaceAll('`', r'\`')}`',
    )
    .join('.');

String _rfc3339(Timestamp t) {
  final d = DateTime.fromMillisecondsSinceEpoch(t.seconds * 1000, isUtc: true);
  final base = d.toIso8601String().split('.').first;
  return '$base.${t.nanoseconds.toString().padLeft(9, '0')}Z';
}

Timestamp _parseTimestamp(String s) {
  final m = RegExp(r'^(.*?)(?:\.(\d+))?(Z|[+-]\d\d:\d\d)$').firstMatch(s);
  if (m == null) return Timestamp.fromDate(DateTime.parse(s));
  final whole = DateTime.parse('${m.group(1)}${m.group(3)}');
  final frac = (m.group(2) ?? '').padRight(9, '0').substring(0, 9);
  return Timestamp(whole.millisecondsSinceEpoch ~/ 1000, int.parse(frac));
}

class RestFirestore extends FirebaseFirestorePlatform {
  RestFirestore({
    super.appInstance,
    String databaseId = '(default)',
    RestClient? client,
    this.tokenProvider,
    this.pollInterval = const Duration(seconds: 30),
  })  : _client = client ?? RestClient(),
        super(databaseChoice: databaseId);

  final RestClient _client;

  /// Defaults to the signed-in user's ID token from [RestFirebaseAuth].
  final Future<String?> Function()? tokenProvider;
  final Duration pollInterval;

  static final Map<String, RestFirestore> _instances = {};

  Settings _settings = const Settings();
  final _changed = StreamController<String>.broadcast();

  String get _projectId => app.options.projectId;
  String get _db => databaseChoice ?? '(default)';
  String get documentsRoot => 'projects/$_projectId/databases/$_db/documents';

  @override
  FirebaseFirestorePlatform delegateFor({
    required FirebaseApp app,
    required String databaseId,
  }) =>
      _instances.putIfAbsent(
        '${app.name}/$databaseId',
        () => RestFirestore(
          appInstance: app,
          databaseId: databaseId,
          client: _client,
          tokenProvider: tokenProvider,
          pollInterval: pollInterval,
        ),
      );

  @override
  Settings get settings => _settings;
  @override
  set settings(Settings settings) => _settings = settings;

  @override
  CollectionReferencePlatform collection(String collectionPath) =>
      RestCollectionReference(this, _trim(collectionPath));

  @override
  QueryPlatform collectionGroup(String collectionPath) =>
      RestQuery(this, '', collectionPath, null, allDescendants: true);

  @override
  DocumentReferencePlatform doc(String documentPath) =>
      RestDocumentReference(this, _trim(documentPath));

  @override
  WriteBatchPlatform batch() => RestWriteBatch(this);

  @override
  Future<void> clearPersistence() async {}
  @override
  Future<void> enableNetwork() async {}
  @override
  Future<void> disableNetwork() async {}
  @override
  Future<void> terminate() async {}
  @override
  Future<void> waitForPendingWrites() async {}
  @override
  Future<void> setLoggingEnabled(bool enabled) async {}
  @override
  void useEmulator(String host, int port) {}
  @override
  Stream<void> snapshotsInSync() => _changed.stream.map((_) {});

  static String _trim(String p) => p.replaceAll(RegExp(r'^/+|/+$'), '');

  // ---------------------------------------------------------------- http

  Uri url(String path, [Map<String, String>? query]) =>
      Uri.https('azonne.documents.invalid', '/v1/$path', query);

  Future<Map<String, String>> headers() async {
    final p = tokenProvider ??
        () async => RestFirebaseAuth.forApp(app.name)?.idToken();
    final t = await p();
    return {if (t != null) 'Authorization': 'Bearer $t'};
  }

  Future<T> guard<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (e) {
      throw firestoreExceptionFrom(e);
    }
  }

  String nameOf(String path) => '$documentsRoot/$path';

  String pathOfName(String name) {
    final i = name.indexOf('/documents/');
    return i < 0 ? name : name.substring(i + '/documents/'.length);
  }

  /// Reads one document; null data when it does not exist.
  Future<DocumentSnapshotPlatform> getDocument(
    String path, {
    String? transaction,
  }) async {
    return guard(() async {
      try {
        final r = await _client.getJson(
          url(nameOf(path), {
            if (transaction != null) 'transaction': transaction,
          }),
          headers: await headers(),
        );
        return snapshotFromJson(r as Map, path: path);
      } on RestApiError catch (e) {
        if (e.httpStatus == 404 || e.status == 'NOT_FOUND') {
          return RestDocumentSnapshot(this, path, null, null);
        }
        rethrow;
      }
    });
  }

  RestDocumentSnapshot snapshotFromJson(Map doc, {String? path}) {
    final p = path ?? pathOfName(doc['name'] as String);
    final fields = (doc['fields'] as Map?) ?? const {};
    return RestDocumentSnapshot(
        this,
        p,
        {
          for (final e in fields.entries) e.key as String: decodeValue(e.value),
        },
        doc['updateTime'] as String?);
  }

  Future<void> commit(
    List<Map<String, Object?>> writes, {
    String? transaction,
  }) async {
    if (writes.isEmpty) return;
    await guard(() async {
      await _client.postJson(
          url('$documentsRoot:commit'),
          {
            'writes': writes,
            if (transaction != null) 'transaction': transaction,
          },
          headers: await headers());
    });
    for (final w in writes) {
      final name = (w['update'] as Map?)?['name'] ?? w['delete'];
      if (name is String) _changed.add(pathOfName(name));
    }
  }

  /// Streams documents changed by this app's own writes.
  Stream<String> get localChanges => _changed.stream;

  // ---------------------------------------------------------------- codec

  Map<String, Object?> encodeValue(Object? v) {
    if (v == null) return {'nullValue': null};
    if (v is bool) return {'booleanValue': v};
    if (v is int) return {'integerValue': '$v'};
    if (v is double) {
      if (v.isNaN) return {'doubleValue': 'NaN'};
      if (v.isInfinite) {
        return {'doubleValue': v > 0 ? 'Infinity' : '-Infinity'};
      }
      return {'doubleValue': v};
    }
    if (v is String) return {'stringValue': v};
    if (v is Timestamp) return {'timestampValue': _rfc3339(v)};
    if (v is DateTime)
      return {'timestampValue': _rfc3339(Timestamp.fromDate(v))};
    if (v is GeoPoint) {
      return {
        'geoPointValue': {'latitude': v.latitude, 'longitude': v.longitude},
      };
    }
    if (v is Blob) return {'bytesValue': base64Encode(v.bytes)};
    if (v is DocumentReferencePlatform) {
      return {'referenceValue': nameOf(v.path)};
    }
    if (v is Iterable) {
      return {
        'arrayValue': {
          'values': [for (final e in v) encodeValue(e)],
        },
      };
    }
    if (v is Map) {
      return {
        'mapValue': {
          'fields': {
            for (final e in v.entries) '${e.key}': encodeValue(e.value),
          },
        },
      };
    }
    if (v is FieldValuePlatform) {
      throw ArgumentError('FieldValue $v is only allowed as a field value');
    }
    throw ArgumentError('Unsupported Firestore value: ${v.runtimeType}');
  }

  Object? decodeValue(Object? json) {
    if (json is! Map) return null;
    if (json.containsKey('nullValue')) return null;
    if (json.containsKey('booleanValue')) return json['booleanValue'] == true;
    if (json.containsKey('integerValue')) {
      return int.parse('${json['integerValue']}');
    }
    if (json.containsKey('doubleValue')) {
      final d = json['doubleValue'];
      if (d is num) return d.toDouble();
      return switch ('$d') {
        'NaN' => double.nan,
        'Infinity' => double.infinity,
        '-Infinity' => double.negativeInfinity,
        _ => double.parse('$d'),
      };
    }
    if (json.containsKey('stringValue')) return json['stringValue'] as String;
    if (json.containsKey('timestampValue')) {
      return _parseTimestamp(json['timestampValue'] as String);
    }
    if (json.containsKey('geoPointValue')) {
      final g = json['geoPointValue'] as Map;
      return GeoPoint(
        (g['latitude'] as num? ?? 0).toDouble(),
        (g['longitude'] as num? ?? 0).toDouble(),
      );
    }
    if (json.containsKey('bytesValue')) {
      return Blob(base64Decode(json['bytesValue'] as String));
    }
    if (json.containsKey('referenceValue')) {
      return doc(pathOfName(json['referenceValue'] as String));
    }
    if (json.containsKey('arrayValue')) {
      final vs = ((json['arrayValue'] as Map)['values'] as List?) ?? const [];
      return [for (final e in vs) decodeValue(e)];
    }
    if (json.containsKey('mapValue')) {
      final f = ((json['mapValue'] as Map)['fields'] as Map?) ?? const {};
      return <String, dynamic>{
        for (final e in f.entries) e.key as String: decodeValue(e.value),
      };
    }
    return null;
  }

  // --------------------------------------------------------------- writes

  /// One REST write for set(). [merge]/[mergeFields] follow the SDK:
  /// merge writes only the given leaves, mergeFields only those paths.
  Map<String, Object?> setWrite(
    String path,
    Map<String, dynamic> data, [
    SetOptions? options,
  ]) {
    final fields = <String, Object?>{};
    final transforms = <Map<String, Object?>>[];
    final leafMask = <String>[];
    void walk(
      Map<dynamic, dynamic> m,
      List<String> prefix,
      Map<String, Object?> into,
    ) {
      m.forEach((k, v) {
        final p = [...prefix, '$k'];
        final fv = v is FieldValuePlatform
            ? FieldValuePlatform.getDelegate(v)
            : v is RestFieldValue
                ? v
                : null;
        if (fv is RestFieldValue) {
          if (fv.kind == 'delete') {
            leafMask.add(encodeFieldPath(p));
          } else {
            transforms.add(_transform(p, fv));
          }
          return;
        }
        if (v is Map && v.isNotEmpty) {
          final child = <String, Object?>{};
          walk(v, p, child);
          into['$k'] = {
            'mapValue': {'fields': child},
          };
          return;
        }
        into['$k'] = encodeValue(v);
        leafMask.add(encodeFieldPath(p));
      });
    }

    walk(data, const [], fields);
    final mergeFields = options?.mergeFields;
    final merge = options?.merge == true;
    return {
      'update': {'name': nameOf(path), 'fields': fields},
      if (mergeFields != null)
        'updateMask': {
          'fieldPaths': [
            for (final f in mergeFields) encodeFieldPath(f.components),
          ],
        }
      else if (merge)
        'updateMask': {'fieldPaths': leafMask},
      if (transforms.isNotEmpty) 'updateTransforms': transforms,
    };
  }

  /// update(): replaces exactly the given paths; the document must exist.
  Map<String, Object?> updateWrite(String path, Map<FieldPath, dynamic> data) {
    final fields = <String, Object?>{};
    final transforms = <Map<String, Object?>>[];
    final mask = <String>[];
    data.forEach((fp, v) {
      final fv =
          v is FieldValuePlatform ? FieldValuePlatform.getDelegate(v) : v;
      if (fv is RestFieldValue) {
        if (fv.kind == 'delete') {
          mask.add(encodeFieldPath(fp.components));
        } else {
          transforms.add(_transform(fp.components, fv));
        }
        return;
      }
      mask.add(encodeFieldPath(fp.components));
      var node = fields;
      final c = fp.components;
      for (var i = 0; i < c.length - 1; i++) {
        final next = node.putIfAbsent(
          c[i],
          () => {
            'mapValue': {'fields': <String, Object?>{}},
          },
        );
        node = ((next as Map)['mapValue'] as Map)['fields']
            as Map<String, Object?>;
      }
      node[c.last] = encodeValue(v);
    });
    return {
      'update': {'name': nameOf(path), 'fields': fields},
      'updateMask': {'fieldPaths': mask},
      if (transforms.isNotEmpty) 'updateTransforms': transforms,
      'currentDocument': {'exists': true},
    };
  }

  Map<String, Object?> deleteWrite(String path) => {'delete': nameOf(path)};

  Map<String, Object?> _transform(List<String> path, RestFieldValue fv) {
    final fp = encodeFieldPath(path);
    switch (fv.kind) {
      case 'serverTimestamp':
        return {'fieldPath': fp, 'setToServerValue': 'REQUEST_TIME'};
      case 'increment':
        return {'fieldPath': fp, 'increment': encodeValue(fv.value)};
      case 'arrayUnion':
        return {
          'fieldPath': fp,
          'appendMissingElements': {
            'values': [for (final e in fv.value as List) encodeValue(e)],
          },
        };
      case 'arrayRemove':
        return {
          'fieldPath': fp,
          'removeAllFromArray': {
            'values': [for (final e in fv.value as List) encodeValue(e)],
          },
        };
    }
    throw ArgumentError('Unsupported FieldValue ${fv.kind}');
  }

  // ---------------------------------------------------------- transactions

  @override
  Future<T?> runTransaction<T>(
    TransactionHandler<T> transactionHandler, {
    Duration timeout = const Duration(seconds: 30),
    int maxAttempts = 5,
  }) async {
    Object? lastError;
    for (var attempt = 0; attempt < max(1, maxAttempts); attempt++) {
      final begin = await guard(
        () async => await _client.postJson(
            url('$documentsRoot:beginTransaction'),
            {
              'options': {'readWrite': <String, Object?>{}},
            },
            headers: await headers()) as Map,
      );
      final id = begin['transaction'] as String;
      final tx = RestTransaction(this, id);
      try {
        final result = await transactionHandler(tx)!.timeout(timeout);
        await commit(tx.writes, transaction: id);
        return result;
      } on FirebaseException catch (e) {
        lastError = e;
        await _rollback(id);
        if (e.code != 'aborted') rethrow;
        await Future<void>.delayed(Duration(milliseconds: 200 * (attempt + 1)));
      } catch (e) {
        await _rollback(id);
        rethrow;
      }
    }
    throw lastError ??
        FirebaseException(plugin: 'cloud_firestore', code: 'aborted');
  }

  Future<void> _rollback(String id) async {
    try {
      await _client.postJson(
          url('$documentsRoot:rollback'),
          {
            'transaction': id,
          },
          headers: await headers());
    } catch (_) {}
  }

  // ----------------------------------------------------------- snapshots

  /// Polls [read] and emits when the result changes, and right after this
  /// app writes something [affects] says is relevant.
  Stream<T> poll<T>(
    Future<T> Function() read,
    String Function(T) signature,
    bool Function(String changedPath) affects,
  ) {
    late StreamController<T> c;
    Timer? timer;
    StreamSubscription<String>? local;
    String? last;
    var busy = false;
    var again = false;
    Future<void> tick() async {
      if (busy) {
        again = true;
        return;
      }
      busy = true;
      try {
        final v = await read();
        final sig = signature(v);
        if (sig != last && !c.isClosed) {
          last = sig;
          c.add(v);
        }
      } catch (e, s) {
        if (!c.isClosed) c.addError(e, s);
      } finally {
        busy = false;
        if (again) {
          again = false;
          unawaited(tick());
        }
      }
    }

    c = StreamController<T>(
      onListen: () {
        unawaited(tick());
        timer = Timer.periodic(pollInterval, (_) => tick());
        local = _changed.stream.where(affects).listen((_) => tick());
      },
      onCancel: () async {
        timer?.cancel();
        await local?.cancel();
      },
    );
    return c.stream;
  }
}

class RestDocumentSnapshot extends DocumentSnapshotPlatform {
  RestDocumentSnapshot(
    RestFirestore firestore,
    String path,
    Map<String, dynamic>? data,
    this.updateTime,
  ) : super(
          firestore,
          path,
          data,
          InternalSnapshotMetadata(hasPendingWrites: false, isFromCache: false),
        );

  final String? updateTime;
}

class RestDocumentReference extends DocumentReferencePlatform {
  RestDocumentReference(RestFirestore super.firestore, super.path)
      : _fs = firestore;

  final RestFirestore _fs;

  @override
  Future<void> delete() => _fs.commit([_fs.deleteWrite(path)]);

  @override
  Future<DocumentSnapshotPlatform> get([
    GetOptions options = const GetOptions(),
  ]) =>
      _fs.getDocument(path);

  @override
  Future<void> set(Map<String, dynamic> data, [SetOptions? options]) =>
      _fs.commit([_fs.setWrite(path, data, options)]);

  @override
  Future<void> update(Map<FieldPath, dynamic> data) =>
      _fs.commit([_fs.updateWrite(path, data)]);

  @override
  Stream<DocumentSnapshotPlatform> snapshots({
    bool includeMetadataChanges = false,
    required ListenSource listenSource,
  }) =>
      _fs.poll<DocumentSnapshotPlatform>(
        () => _fs.getDocument(path),
        (s) => s.exists
            ? '${(s as RestDocumentSnapshot).updateTime}|${jsonEncode(_plain(s.data()))}'
            : 'missing',
        (changed) => changed == path,
      );
}

Object? _plain(Object? v) {
  if (v is Map) return {for (final e in v.entries) '${e.key}': _plain(e.value)};
  if (v is List) return [for (final e in v) _plain(e)];
  if (v is Timestamp) return 't${v.microsecondsSinceEpoch}';
  if (v is DocumentReferencePlatform) return 'ref:${v.path}';
  if (v is num || v is String || v is bool || v == null) return v;
  return '$v';
}

class RestQuery extends QueryPlatform {
  RestQuery(
    RestFirestore firestore,
    this.parentPath,
    this.collectionId,
    Map<String, dynamic>? params, {
    this.allDescendants = false,
  })  : _fs = firestore,
        super(firestore, params);

  final RestFirestore _fs;

  /// The document the collection hangs off ('' for root collections).
  final String parentPath;
  final String collectionId;
  final bool allDescendants;

  RestQuery _copy(Map<String, dynamic> changes) => RestQuery(
        _fs,
        parentPath,
        collectionId,
        {...parameters, ...changes},
        allDescendants: allDescendants,
      );

  @override
  bool get isCollectionGroupQuery => allDescendants;

  @override
  QueryPlatform where(List<List<dynamic>> conditions) =>
      // cloud_firestore hands over the full list (previous + new).
      _copy({'where': conditions});

  @override
  QueryPlatform orderBy(Iterable<List<dynamic>> orders) =>
      _copy({'orderBy': orders.toList()});

  @override
  QueryPlatform limit(int limit) =>
      _copy({'limit': limit, 'limitToLast': null});

  @override
  QueryPlatform limitToLast(int limit) =>
      _copy({'limitToLast': limit, 'limit': null});

  static String _fieldName(Object? f) {
    if (f == FieldPath.documentId || f is FieldPathType) return '__name__';
    if (f is FieldPath) return encodeFieldPath(f.components);
    return '$f';
  }

  static const _ops = {
    '<': 'LESS_THAN',
    '<=': 'LESS_THAN_OR_EQUAL',
    '>': 'GREATER_THAN',
    '>=': 'GREATER_THAN_OR_EQUAL',
    '==': 'EQUAL',
    '!=': 'NOT_EQUAL',
    'array-contains': 'ARRAY_CONTAINS',
    'array-contains-any': 'ARRAY_CONTAINS_ANY',
    'in': 'IN',
    'not-in': 'NOT_IN',
  };

  Map<String, Object?> structuredQuery() {
    final filters = <Map<String, Object?>>[];
    for (final c in (parameters['where'] as List? ?? const [])) {
      final cond = c as List;
      final field = _fieldName(cond[0]);
      final op = '${cond[1]}';
      var value = cond[2];
      if (field == '__name__') {
        value = value is String ? _fs.doc(_childPath(value)) : value;
      }
      if (value == null && (op == '==' || op == '!=')) {
        filters.add({
          'unaryFilter': {
            'field': {'fieldPath': field},
            'op': op == '==' ? 'IS_NULL' : 'IS_NOT_NULL',
          },
        });
        continue;
      }
      if (value is double && value.isNaN && (op == '==' || op == '!=')) {
        filters.add({
          'unaryFilter': {
            'field': {'fieldPath': field},
            'op': op == '==' ? 'IS_NAN' : 'IS_NOT_NAN',
          },
        });
        continue;
      }
      final restOp = _ops[op];
      if (restOp == null) throw ArgumentError('Unsupported operator $op');
      filters.add({
        'fieldFilter': {
          'field': {'fieldPath': field},
          'op': restOp,
          'value': _fs.encodeValue(value),
        },
      });
    }
    final limitToLast = parameters['limitToLast'] as int?;
    final orders = [
      for (final o in (parameters['orderBy'] as List? ?? const []))
        {
          'field': {'fieldPath': _fieldName((o as List)[0])},
          'direction': (o.length > 1 && o[1] == true) != (limitToLast != null)
              ? 'DESCENDING'
              : 'ASCENDING',
        },
    ];
    return {
      'from': [
        {
          'collectionId': collectionId,
          if (allDescendants) 'allDescendants': true,
        },
      ],
      if (filters.length == 1) 'where': filters.single,
      if (filters.length > 1)
        'where': {
          'compositeFilter': {'op': 'AND', 'filters': filters},
        },
      if (orders.isNotEmpty) 'orderBy': orders,
      if (parameters['limit'] != null) 'limit': parameters['limit'],
      if (limitToLast != null) 'limit': limitToLast,
    };
  }

  String _childPath(String id) =>
      [if (parentPath.isNotEmpty) parentPath, collectionId, id].join('/');

  Future<QuerySnapshotPlatform> _run() => _fs.guard(() async {
        final parent =
            parentPath.isEmpty ? _fs.documentsRoot : _fs.nameOf(parentPath);
        final r = await _fs._client.postJson(
            _fs.url('$parent:runQuery'),
            {
              'structuredQuery': structuredQuery(),
            },
            headers: await _fs.headers());
        var docs = <DocumentSnapshotPlatform>[
          for (final row in (r as List? ?? const []))
            if (row is Map && row['document'] is Map)
              _fs.snapshotFromJson(row['document'] as Map),
        ];
        if (parameters['limitToLast'] != null) docs = docs.reversed.toList();
        return QuerySnapshotPlatform(
            docs,
            [
              for (var i = 0; i < docs.length; i++)
                DocumentChangePlatform(
                    DocumentChangeType.added, -1, i, docs[i]),
            ],
            SnapshotMetadataPlatform(false, false));
      });

  @override
  Future<QuerySnapshotPlatform> get([
    GetOptions options = const GetOptions(),
  ]) =>
      _run();

  @override
  Stream<QuerySnapshotPlatform> snapshots({
    bool includeMetadataChanges = false,
    required ListenSource listenSource,
  }) {
    final prefix = _childPath('');
    return _fs.poll<QuerySnapshotPlatform>(
      _run,
      (q) => [
        for (final d in q.docs)
          '${d.id}@${(d as RestDocumentSnapshot).updateTime}',
      ].join(','),
      (changed) => allDescendants
          ? changed.split('/').reversed.skip(1).first == collectionId
          : changed.startsWith(prefix) &&
              !changed.substring(prefix.length).contains('/'),
    );
  }
}

class RestCollectionReference extends CollectionReferencePlatform {
  RestCollectionReference(RestFirestore super.firestore, super.path)
      : _fs = firestore,
        _query = RestQuery(
          firestore,
          path.contains('/') ? path.substring(0, path.lastIndexOf('/')) : '',
          path.split('/').last,
          null,
        );

  final RestFirestore _fs;
  final RestQuery _query;

  static const _idChars =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
  static final _random = Random.secure();

  @override
  DocumentReferencePlatform doc([String? path]) {
    final id = path ??
        List.generate(
          20,
          (_) => _idChars[_random.nextInt(_idChars.length)],
        ).join();
    return RestDocumentReference(_fs, '${this.path}/$id');
  }

  @override
  bool get isCollectionGroupQuery => false;
  @override
  Map<String, dynamic> get parameters => _query.parameters;
  @override
  QueryPlatform where(List<List<dynamic>> conditions) =>
      _query.where(conditions);
  @override
  QueryPlatform orderBy(Iterable<List<dynamic>> orders) =>
      _query.orderBy(orders);
  @override
  QueryPlatform limit(int limit) => _query.limit(limit);
  @override
  QueryPlatform limitToLast(int limit) => _query.limitToLast(limit);
  @override
  Future<QuerySnapshotPlatform> get([
    GetOptions options = const GetOptions(),
  ]) =>
      _query.get(options);
  @override
  Stream<QuerySnapshotPlatform> snapshots({
    bool includeMetadataChanges = false,
    required ListenSource listenSource,
  }) =>
      _query.snapshots(
        includeMetadataChanges: includeMetadataChanges,
        listenSource: listenSource,
      );
}

class RestWriteBatch extends WriteBatchPlatform {
  RestWriteBatch(this._fs);
  final RestFirestore _fs;
  final List<Map<String, Object?>> _writes = [];
  bool _committed = false;

  void _check() {
    if (_committed) {
      throw StateError('This batch has already been committed.');
    }
  }

  @override
  Future<void> commit() async {
    _check();
    _committed = true;
    await _fs.commit(_writes);
  }

  @override
  void delete(String documentPath) {
    _check();
    _writes.add(_fs.deleteWrite(documentPath));
  }

  @override
  void set(
    String documentPath,
    Map<String, dynamic> data, [
    SetOptions? options,
  ]) {
    _check();
    _writes.add(_fs.setWrite(documentPath, data, options));
  }

  @override
  void update(String documentPath, Map<FieldPath, dynamic> data) {
    _check();
    _writes.add(_fs.updateWrite(documentPath, data));
  }
}

class RestTransaction extends TransactionPlatform {
  RestTransaction(this._fs, this.id);
  final RestFirestore _fs;
  final String id;
  final List<Map<String, Object?>> writes = [];

  @override
  Future<DocumentSnapshotPlatform> get(String documentPath) {
    if (writes.isNotEmpty) {
      throw StateError('Transactions require all reads before writes.');
    }
    return _fs.getDocument(documentPath, transaction: id);
  }

  @override
  TransactionPlatform delete(String documentPath) {
    writes.add(_fs.deleteWrite(documentPath));
    return this;
  }

  @override
  TransactionPlatform set(
    String documentPath,
    Map<String, dynamic> data, [
    SetOptions? options,
  ]) {
    writes.add(_fs.setWrite(documentPath, data, options));
    return this;
  }

  @override
  TransactionPlatform update(
    String documentPath,
    Map<FieldPath, dynamic> data,
  ) {
    writes.add(_fs.updateWrite(documentPath, data));
    return this;
  }
}
