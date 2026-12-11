// Account-free sync through a folder the user already keeps in a cloud
// (Google Drive, OneDrive, Nextcloud, …). The document transport of
// AzonneAccount is answered locally from JSON snapshots instead of a server.
//
// Layout inside the chosen folder:
//   AZonne-Sync/account.json          shared: account id, profiles, devices
//   AZonne-Sync/devices/<device>.json snapshot of the documents this device knows
//
// Every device writes only its own snapshot, so two machines plus a cloud
// client never fight over one file. Reads merge all snapshots: per document the
// newest `updatedAt` wins, deletions are tombstones that travel the same way.
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

/// A failure the caller maps onto [AzonneCloudException].
class FolderSyncFailure implements Exception {
  const FolderSyncFailure(this.status, this.code, this.message);

  final int status;
  final String code;
  final String message;

  @override
  String toString() => message;
}

String _uuid() {
  final random = Random.secure();
  final b = List<int>.generate(16, (_) => random.nextInt(256));
  b[6] = (b[6] & 15) | 64;
  b[8] = (b[8] & 63) | 128;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

class _Doc {
  _Doc({
    required this.data,
    required this.version,
    required this.updatedAt,
    required this.deleted,
  });

  Map<String, dynamic> data;
  int version;
  int updatedAt;
  bool deleted;

  Map<String, dynamic> toJson() => {
        'data': data,
        'version': version,
        'updatedAt': updatedAt,
        'deleted': deleted,
      };

  static _Doc? fromJson(Object? raw) {
    if (raw is! Map) return null;
    return _Doc(
      data: raw['data'] is Map
          ? Map<String, dynamic>.from(raw['data'] as Map)
          : <String, dynamic>{},
      version: (raw['version'] as num?)?.toInt() ?? 0,
      updatedAt: (raw['updatedAt'] as num?)?.toInt() ?? 0,
      deleted: raw['deleted'] == true,
    );
  }

  _Doc copy() => _Doc(
        data: Map<String, dynamic>.from(
          jsonDecode(jsonEncode(data)) as Map,
        ),
        version: version,
        updatedAt: updatedAt,
        deleted: deleted,
      );
}

/// One folder-backed sync store. Not thread safe on its own; every public
/// mutating call is serialised through [_queue].
class FolderSync {
  FolderSync._(
    this.root,
    this.deviceId,
    this.deviceName, {
    required DateTime Function() clock,
  }) : _clock = clock;

  static const folderName = 'AZonne-Sync';

  /// Creates (or reopens) the store and ensures `account.json` exists.
  static Future<FolderSync> open(
    String directory, {
    required String deviceId,
    required String deviceName,
    DateTime Function()? clock,
  }) async {
    final root = Directory(p.join(directory, folderName));
    final store = FolderSync._(
      root,
      deviceId,
      deviceName,
      clock: clock ?? DateTime.now,
    );
    await store._load();
    return store;
  }

  final Directory root;
  final String deviceId;
  final String deviceName;
  final DateTime Function() _clock;

  Map<String, dynamic> _account = <String, dynamic>{};
  final Map<String, _Doc> _docs = <String, _Doc>{};
  bool _loaded = false;
  Future<void> _queue = Future<void>.value();

  String get directory => root.path;
  String get accountId => '${_account['accountId'] ?? ''}';

  Directory get _devices => Directory(p.join(root.path, 'devices'));
  File get _accountFile => File(p.join(root.path, 'account.json'));
  File get _ownFile => File(p.join(_devices.path, '$deviceId.json'));

  Future<T> _locked<T>(Future<T> Function() action) {
    final next = _queue.then((_) => action());
    _queue = next.then((_) {}, onError: (Object _) {});
    return next;
  }

  T _io<T>(T Function() action) {
    try {
      return action();
    } on FolderSyncFailure {
      rethrow;
    } on FileSystemException catch (e) {
      throw FolderSyncFailure(
        503,
        'sync_folder_unavailable',
        'Der Synchronisationsordner ist nicht erreichbar: ${e.message}',
      );
    }
  }

  int get _now => _clock().millisecondsSinceEpoch;
  String get _nowIso =>
      _clock().toUtc().toIso8601String();

  // ---------------------------------------------------------------- load/save

  Future<void> _load() => _locked(() async {
        _io(() => root.createSync(recursive: true));
        _io(() => _devices.createSync(recursive: true));
        _account = _readAccount();
        _docs
          ..clear()
          ..addAll(_readSnapshots());
        _loaded = true;
      });

  Future<void> _ensureLoaded() async {
    if (!_loaded) await _load();
  }

  Map<String, dynamic> _readAccount() {
    final file = _accountFile;
    if (!file.existsSync()) {
      final created = <String, dynamic>{
        'format': 1,
        'accountId': _uuid(),
        'createdAt': _nowIso,
        'profiles': <Map<String, dynamic>>[],
        'devices': <Map<String, dynamic>>[],
      };
      _writeJson(file, created);
      return created;
    }
    final decoded = _decode(file);
    if (decoded is! Map) {
      throw const FolderSyncFailure(
        500,
        'sync_folder_corrupt',
        'Die Kontodatei im Synchronisationsordner ist beschädigt.',
      );
    }
    return Map<String, dynamic>.from(decoded);
  }

  Object? _decode(File file) {
    try {
      final text = utf8.decode(file.readAsBytesSync());
      if (text.trim().isEmpty) return null;
      return jsonDecode(text);
    } on FormatException {
      throw const FolderSyncFailure(
        500,
        'sync_folder_corrupt',
        'Eine Datei im Synchronisationsordner ist beschädigt.',
      );
    }
  }

  void _writeJson(File file, Object value) {
    final tmp = File('${file.path}.tmp');
    tmp.writeAsStringSync(
      const JsonEncoder.withIndent('  ').convert(value),
      flush: true,
    );
    if (file.existsSync()) {
      try {
        file.deleteSync();
      } on FileSystemException {
        // Windows keeps the target locked for a moment right after a read.
      }
    }
    tmp.renameSync(file.path);
  }

  Map<String, _Doc> _readSnapshots() {
    final merged = <String, _Doc>{};
    if (!_devices.existsSync()) return merged;
    for (final entity in _devices.listSync()) {
      if (entity is! File || !entity.path.endsWith('.json')) continue;
      final decoded = _decode(entity);
      if (decoded is! Map) continue;
      final docs = decoded['docs'];
      if (docs is! Map) continue;
      for (final entry in docs.entries) {
        final doc = _Doc.fromJson(entry.value);
        if (doc == null) continue;
        final key = '${entry.key}';
        final current = merged[key];
        if (current == null ||
            doc.updatedAt > current.updatedAt ||
            (doc.updatedAt == current.updatedAt && doc.version > current.version)) {
          merged[key] = doc;
        }
      }
    }
    return merged;
  }

  Future<void> _flush() async {
    _io(() {
      _devices.createSync(recursive: true);
      _writeJson(_ownFile, <String, dynamic>{
        'format': 1,
        'deviceId': deviceId,
        'deviceName': deviceName,
        'updatedAt': _nowIso,
        'docs': <String, dynamic>{
          for (final entry in _docs.entries) entry.key: entry.value.toJson(),
        },
      });
    });
  }

  /// Re-reads what other devices wrote. Called before every request so version
  /// checks see their work.
  Future<void> refresh() => _locked(() async {
        _account = _readAccount();
        _docs
          ..clear()
          ..addAll(_readSnapshots());
        _loaded = true;
      });

  // ------------------------------------------------------------------ account

  Future<Map<String, dynamic>> accountInfo() async {
    await _ensureLoaded();
    return Map<String, dynamic>.from(_account);
  }

  List<Map<String, dynamic>> _profiles() => [
        for (final raw in (_account['profiles'] as List? ?? const []))
          if (raw is Map) Map<String, dynamic>.from(raw),
      ];

  List<Map<String, dynamic>> _devicesList() => [
        for (final raw in (_account['devices'] as List? ?? const []))
          if (raw is Map) Map<String, dynamic>.from(raw),
      ];

  Future<List<Map<String, dynamic>>> profiles() async {
    await _ensureLoaded();
    final list = _profiles()
      ..sort((a, b) => '${a['created_at']}'.compareTo('${b['created_at']}'));
    return list;
  }

  Future<Map<String, dynamic>> ensureDefaultProfile() async {
    await _ensureLoaded();
    final existing = _profiles();
    if (existing.isNotEmpty) return existing.first;
    return createProfile({
      'name': 'Nutzer 1',
      'is_child': false,
      'avatar': 'sun',
    });
  }

  Future<Map<String, dynamic>> createProfile(Map<String, dynamic> body) =>
      _locked(() async {
        await _ensureLoaded();
        final name = '${body['name'] ?? ''}'.trim();
        if (name.isEmpty) {
          throw const FolderSyncFailure(
            400,
            'invalid_profile',
            'Bitte gib einen Profilnamen ein.',
          );
        }
        final avatar = '${body['avatar'] ?? 'sun'}';
        final profile = <String, dynamic>{
          'id': _uuid(),
          'name': name,
          'is_child': body['is_child'] == true,
          'avatar': avatar,
          'created_at': _nowIso,
          'updated_at': _nowIso,
          'deleted_at': null,
        };
        final profiles = _profiles()..add(profile);
        _account['profiles'] = profiles;
        _io(() => _writeJson(_accountFile, _account));
        return profile;
      });

  Future<void> updateProfile(String id, Map<String, dynamic> body) =>
      _locked(() async {
        await _ensureLoaded();
        final profiles = _profiles();
        final index = profiles.indexWhere((x) => x['id'] == id);
        if (index < 0) {
          throw const FolderSyncFailure(
            400,
            'invalid_profile',
            'Dieses Zuschauerprofil existiert nicht mehr.',
          );
        }
        final next = Map<String, dynamic>.from(profiles[index]);
        if (body['name'] != null) {
          final name = '${body['name']}'.trim();
          if (name.isEmpty) {
            throw const FolderSyncFailure(
              400,
              'invalid_profile',
              'Bitte gib einen Profilnamen ein.',
            );
          }
          next['name'] = name;
        }
        if (body['is_child'] != null) next['is_child'] = body['is_child'] == true;
        if (body['avatar'] != null) next['avatar'] = '${body['avatar']}';
        next['updated_at'] = _nowIso;
        profiles[index] = next;
        _account['profiles'] = profiles;
        _io(() => _writeJson(_accountFile, _account));
      });

  Future<String> registerDevice() => _locked(() async {
        await _ensureLoaded();
        final devices = _devicesList();
        final now = _nowIso;
        final index = devices.indexWhere((d) => d['id'] == deviceId);
        final record = index >= 0
            ? Map<String, dynamic>.from(devices[index])
            : <String, dynamic>{
                'id': deviceId,
                'created_at': now,
              };
        record
          ..['name'] = deviceName
          ..['platform'] = Platform.operatingSystem
          ..['last_seen_at'] = now
          ..['revoked_at'] = null;
        if (index >= 0) {
          devices[index] = record;
        } else {
          devices.add(record);
        }
        _account['devices'] = devices;
        _io(() => _writeJson(_accountFile, _account));
        return deviceId;
      });

  Future<List<Map<String, dynamic>>> devices() async {
    await _ensureLoaded();
    final list = _devicesList()
      ..sort((a, b) =>
          '${b['last_seen_at']}'.compareTo('${a['last_seen_at']}'));
    return list;
  }

  Future<void> revokeDevice(String id) => _locked(() async {
        await _ensureLoaded();
        final devices = _devicesList();
        devices.removeWhere((d) => d['id'] == id);
        _account['devices'] = devices;
        _io(() => _writeJson(_accountFile, _account));
        if (id == deviceId) {
          _io(() {
            if (_ownFile.existsSync()) _ownFile.deleteSync();
          });
        }
      });

  // ---------------------------------------------------------------- documents

  Future<Map<String, dynamic>?> readDoc(String scope, String path) async {
    await _ensureLoaded();
    final doc = _docs['$scope|$path'];
    if (doc == null) return null;
    return {
      'path': path,
      'data': doc.data,
      'version': doc.version,
      'updated_at': _iso(doc.updatedAt),
      'deleted': doc.deleted,
    };
  }

  Future<List<Map<String, dynamic>>> listDocs(
    String scope,
    String prefix, {
    bool includeDeleted = true,
  }) async {
    await _ensureLoaded();
    final marker = '$scope|';
    final rows = <Map<String, dynamic>>[];
    for (final entry in _docs.entries) {
      if (!entry.key.startsWith(marker)) continue;
      final path = entry.key.substring(marker.length);
      if (prefix.isNotEmpty && !path.startsWith(prefix)) continue;
      if (!includeDeleted && entry.value.deleted) continue;
      rows.add({
        'path': path,
        'data': entry.value.data,
        'version': entry.value.version,
        'updated_at': _iso(entry.value.updatedAt),
        'deleted': entry.value.deleted,
      });
    }
    rows.sort((a, b) => '${a['path']}'.compareTo('${b['path']}'));
    return rows;
  }

  String _iso(int milliseconds) =>
      DateTime.fromMillisecondsSinceEpoch(milliseconds, isUtc: true)
          .toIso8601String();

  /// Applies one versioned write of a whole document (or a tombstone).
  Future<Map<String, dynamic>> writeDoc({
    required String scope,
    required String path,
    required Map<String, dynamic>? data,
    required int expectedVersion,
    required bool deleted,
  }) =>
      _locked(() async {
        await _ensureLoaded();
        final key = '$scope|$path';
        final current = _docs[key];
        final version = current?.version ?? 0;
        if (current != null && current.version != expectedVersion) {
          throw const FolderSyncFailure(
            409,
            '40001',
            'Die Daten wurden gleichzeitig geändert. Der Abgleich wird wiederholt.',
          );
        }
        if (current == null && expectedVersion != 0) {
          throw const FolderSyncFailure(
            409,
            '40001',
            'Die Daten wurden gleichzeitig geändert. Der Abgleich wird wiederholt.',
          );
        }
        _docs[key] = _Doc(
          data: data == null
              ? <String, dynamic>{}
              : Map<String, dynamic>.from(data),
          version: version + 1,
          updatedAt: _now,
          deleted: deleted,
        );
        await _flush();
        return {'version': version + 1};
      });

  /// Path-based merge used by the account-wide documents (add-ons, sources).
  Future<Map<String, dynamic>> writeAccountDoc({
    required String path,
    required Map<String, dynamic>? data,
    required int expectedVersion,
  }) =>
      writeDoc(
        scope: 'a:$accountId',
        path: path,
        data: data,
        expectedVersion: expectedVersion,
        deleted: data == null,
      );

  // ------------------------------------------------------------------ routing

  Future<dynamic> handle(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
  }) async {
    await refresh();
    final input = body is Map
        ? Map<String, dynamic>.from(body)
        : const <String, dynamic>{};
    final q = query ?? const <String, String>{};

    if (path.startsWith('/auth/v1/')) {
      if (path.endsWith('/logout')) return <String, dynamic>{};
      return <String, dynamic>{};
    }

    if (path.endsWith('/rpc/register_device')) return registerDevice();

    if (path.endsWith('/rpc/sync_write')) return _syncWrite(input);
    if (path.endsWith('/rpc/account_sync_write')) return _accountSyncWrite(input);
    if (path.endsWith('/rpc/revoke_device')) {
      final id = '${input['p_session_id'] ?? ''}';
      if (id.isNotEmpty) await revokeDevice(id);
      return <String, dynamic>{};
    }

    if (path.endsWith('/rest/v1/viewer_profiles') ||
        path.endsWith('/rest/v1/viewer_profiles/')) {
      switch (method) {
        case 'GET':
          final rows = await profiles();
          final id = _eq(q['id']);
          if (id != null) return rows.where((r) => r['id'] == id).toList();
          return rows;
        case 'POST':
          return createProfile(input);
        case 'PATCH':
          final id = _eq(q['id']);
          if (id == null) {
            throw const FolderSyncFailure(
              400,
              'invalid_profile',
              'Es wurde kein Profil angegeben.',
            );
          }
          await updateProfile(id, input);
          return <String, dynamic>{};
      }
    }

    if (path.endsWith('/rest/v1/device_sessions')) return devices();

    if (path.endsWith('/rest/v1/sync_documents')) {
      final profile = _eq(q['profile_id']) ?? _firstProfileId();
      final scope = 'p:$profile';
      final exact = _eq(q['path']);
      if (exact != null) {
        final row = await readDoc(scope, exact);
        return row == null ? <dynamic>[] : <dynamic>[row];
      }
      final like = _like(q['path']);
      final rows = await listDocs(
        scope,
        like ?? '',
        includeDeleted: _eq(q['deleted']) != 'false',
      );
      return _window(rows, q);
    }

    if (path.endsWith('/rest/v1/account_documents')) {
      final scope = 'a:$accountId';
      final exact = _eq(q['path']);
      if (exact != null) {
        final row = await readDoc(scope, exact);
        return row == null ? <dynamic>[] : <dynamic>[row];
      }
      final like = _like(q['path']);
      final rows = await listDocs(
        scope,
        like ?? '',
        includeDeleted: _eq(q['deleted']) != 'false',
      );
      return _window(rows, q);
    }

    throw FolderSyncFailure(
      404,
      'not_supported',
      'Dieser Dienst ist im Ordner-Modus nicht verfügbar ($path).',
    );
  }

  String _firstProfileId() {
    final list = _profiles();
    if (list.isEmpty) {
      throw const FolderSyncFailure(
        401,
        'profile_missing',
        'Bitte lege zuerst ein Zuschauerprofil an.',
      );
    }
    return '${list.first['id']}';
  }

  static String? _eq(String? value) =>
      value != null && value.startsWith('eq.') ? value.substring(3) : null;

  static String? _like(String? value) {
    if (value == null || !value.startsWith('like.')) return null;
    final raw = value.substring(5);
    return raw.endsWith('*') ? raw.substring(0, raw.length - 1) : raw;
  }

  List<Map<String, dynamic>> _window(
    List<Map<String, dynamic>> rows,
    Map<String, String> q,
  ) {
    final offset = int.tryParse(q['offset'] ?? '') ?? 0;
    final limit = int.tryParse(q['limit'] ?? '') ?? rows.length;
    if (offset >= rows.length) return const [];
    final end = (offset + limit).clamp(0, rows.length);
    return rows.sublist(offset, end);
  }

  Future<dynamic> _syncWrite(Map<String, dynamic> input) async {
    final profile = '${input['p_profile'] ?? ''}';
    if (profile.isEmpty) {
      throw const FolderSyncFailure(
        400,
        'profile_missing',
        'Es wurde kein Zuschauerprofil angegeben.',
      );
    }
    final writes = (input['p_writes'] as List? ?? const [])
        .whereType<Map>()
        .map((w) => Map<String, dynamic>.from(w))
        .toList();
    for (final write in writes) {
      final path = '${write['path'] ?? ''}';
      if (path.isEmpty) continue;
      await writeDoc(
        scope: 'p:$profile',
        path: path,
        data: write['data'] is Map
            ? Map<String, dynamic>.from(write['data'] as Map)
            : <String, dynamic>{},
        expectedVersion: (write['expected_version'] as num?)?.toInt() ?? 0,
        deleted: write['deleted'] == true,
      );
    }
    return <String, dynamic>{'ok': true};
  }

  Future<dynamic> _accountSyncWrite(Map<String, dynamic> input) async {
    final path = '${input['p_path'] ?? ''}';
    if (path.isEmpty) {
      throw const FolderSyncFailure(
        400,
        'invalid_path',
        'Es wurde kein Dokumentpfad angegeben.',
      );
    }
    return writeAccountDoc(
      path: path,
      data: input['p_data'] is Map
          ? Map<String, dynamic>.from(input['p_data'] as Map)
          : null,
      expectedVersion: (input['p_expected'] as num?)?.toInt() ?? 0,
    );
  }
}
