import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'debrid_service.dart';
import 'torbox_client.dart';

/// Abstraction over encrypted key-value storage so tests can run in memory.
abstract class DebridSecretStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class _SecureStorageBackend implements DebridSecretStorage {
  _SecureStorageBackend() : _storage = const FlutterSecureStorage();
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } catch (_) {}
  }

  @override
  Future<void> delete(String key) async {
    try {
      await _storage.delete(key: key);
    } catch (_) {}
  }
}

/// In-memory storage useful for unit tests.
class MemoryDebridSecretStorage implements DebridSecretStorage {
  final Map<String, String> _values = <String, String>{};

  @override
  Future<String?> read(String key) async => _values[key];

  @override
  Future<void> write(String key, String value) async => _values[key] = value;

  @override
  Future<void> delete(String key) async => _values.remove(key);
}

typedef DebridProviderBuilder = DebridProvider? Function(
  DebridProviderId id,
  String apiKey,
);

/// Manages encrypted Debrid credentials and the active native [DebridProvider].
class DebridStore {
  DebridStore({
    DebridSecretStorage? storage,
    DebridProviderBuilder? providerBuilder,
  })  : _storage = storage ?? _SecureStorageBackend(),
        _providerBuilder = providerBuilder ?? _defaultBuilder;

  static const String _providerKey = 'azonne_debrid_provider';
  static const String _torboxApiKey = 'azonne_debrid_torbox_key';

  static final DebridStore instance = DebridStore();

  final DebridSecretStorage _storage;
  final DebridProviderBuilder _providerBuilder;

  bool _loaded = false;
  DebridProviderId _providerId = DebridProviderId.none;
  String? _torboxKey;
  DebridAccountInfo? _lastAccount;
  DebridProvider? _cachedProvider;

  static DebridProvider? _defaultBuilder(DebridProviderId id, String apiKey) {
    final trimmed = apiKey.trim();
    if (trimmed.isEmpty) return null;
    return switch (id) {
      DebridProviderId.torbox => TorBoxClient(apiKey: trimmed),
      DebridProviderId.none => null,
    };
  }

  DebridProviderId get providerId => _providerId;
  bool get hasApiKey => (_torboxKey ?? '').trim().isNotEmpty;
  DebridAccountInfo? get lastAccount => _lastAccount;

  /// The encrypted backend, shared with the NZB indexer key store.
  DebridSecretStorage get storageBackend => _storage;

  /// Non-reversible key signature safe for cache keys (`searchKey`); never raw key.
  String? get activeKeySignature {
    if (_providerId == DebridProviderId.none) return null;
    final key = _torboxKey?.trim();
    if (key == null || key.isEmpty) return null;
    final digest = sha256.convert(utf8.encode('${_providerId.name}:$key'));
    return '${_providerId.name}:${digest.toString().substring(0, 12)}';
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    final storedProvider = await _storage.read(_providerKey);
    final storedKey = await _storage.read(_torboxApiKey);
    _torboxKey = storedKey?.trim().isEmpty ?? true ? null : storedKey!.trim();
    _providerId = DebridProviderId.fromStorage(storedProvider);
    if (_providerId == DebridProviderId.none && _torboxKey != null) {
      _providerId = DebridProviderId.torbox;
    }
    _cachedProvider = null;
  }

  Future<void> setProviderId(DebridProviderId id) async {
    await ensureLoaded();
    _providerId = id;
    _cachedProvider = null;
    await _storage.write(_providerKey, id.name);
  }

  Future<void> saveTorBoxKey(String apiKey) async {
    await ensureLoaded();
    final trimmed = apiKey.trim();
    if (trimmed.isEmpty) {
      await clearTorBoxKey();
      return;
    }
    _torboxKey = trimmed;
    _providerId = DebridProviderId.torbox;
    _lastAccount = null;
    _cachedProvider = null;
    await _storage.write(_torboxApiKey, trimmed);
    await _storage.write(_providerKey, DebridProviderId.torbox.name);
  }

  Future<void> clearTorBoxKey() async {
    await ensureLoaded();
    _torboxKey = null;
    _lastAccount = null;
    _cachedProvider = null;
    if (_providerId == DebridProviderId.torbox) {
      _providerId = DebridProviderId.none;
      await _storage.write(_providerKey, DebridProviderId.none.name);
    }
    await _storage.delete(_torboxApiKey);
  }

  void setLastAccount(DebridAccountInfo? account) {
    _lastAccount = account;
  }

  DebridProvider? activeProvider() {
    if (_providerId == DebridProviderId.none) return null;
    final key = _torboxKey;
    if (key == null || key.isEmpty) return null;
    return _cachedProvider ??= _providerBuilder(_providerId, key);
  }
}
