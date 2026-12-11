import '../debrid/debrid_store.dart';
import 'newznab_client.dart';

/// The NZB indexer AZonne searches natively: treasure-maps.com (formerly
/// SceneNZBs), a standard Newznab indexer with a large German catalogue.
class UsenetIndexerSettings {
  const UsenetIndexerSettings({
    required this.apiKey,
    this.baseUrl = defaultBaseUrl,
  });

  static const String defaultBaseUrl = 'https://treasure-maps.com';
  static const String name = 'Treasure Maps';

  final String apiKey;
  final String baseUrl;

  NewznabIndexer get indexer => NewznabIndexer(
        name: name,
        baseUrl: baseUrl,
        apiKey: apiKey,
      );
}

/// Encrypted storage for the NZB indexer key (same backend as Debrid).
class UsenetStore {
  UsenetStore({DebridSecretStorage? storage})
      : _storage = storage ?? DebridStore.instance.storageBackend;

  static const String _keyKey = 'azonne_usenet_treasuremaps_key';
  static const String _baseKey = 'azonne_usenet_treasuremaps_base';
  static const String _enabledKey = 'azonne_usenet_treasuremaps_enabled';

  static final UsenetStore instance = UsenetStore();

  final DebridSecretStorage _storage;
  bool _loaded = false;
  String? _apiKey;
  String _baseUrl = UsenetIndexerSettings.defaultBaseUrl;
  bool _enabled = true;

  String get baseUrl => _baseUrl;
  bool get hasApiKey => (_apiKey ?? '').trim().isNotEmpty;
  bool get enabled => _enabled;

  /// Search-cache signature (never the raw key).
  String? get signature {
    if (!_enabled || !hasApiKey) return null;
    var h = 0;
    for (final c in _apiKey!.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return 'tm:${h.toRadixString(16)}';
  }

  UsenetIndexerSettings? get settings {
    if (!_enabled || !hasApiKey) return null;
    return UsenetIndexerSettings(apiKey: _apiKey!, baseUrl: _baseUrl);
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    final key = (await _storage.read(_keyKey))?.trim();
    _apiKey = (key == null || key.isEmpty) ? null : key;
    final base = (await _storage.read(_baseKey))?.trim();
    if (base != null && base.isNotEmpty) _baseUrl = base;
    final en = await _storage.read(_enabledKey);
    if (en != null) _enabled = en != 'false';
  }

  Future<void> saveApiKey(String key) async {
    await ensureLoaded();
    final trimmed = key.trim();
    if (trimmed.isEmpty) {
      await clearApiKey();
      return;
    }
    _apiKey = trimmed;
    await _storage.write(_keyKey, trimmed);
  }

  Future<void> clearApiKey() async {
    await ensureLoaded();
    _apiKey = null;
    await _storage.delete(_keyKey);
  }

  Future<void> setEnabled(bool value) async {
    await ensureLoaded();
    _enabled = value;
    await _storage.write(_enabledKey, value ? 'true' : 'false');
  }

  Future<void> setBaseUrl(String url) async {
    await ensureLoaded();
    final clean =
        url.trim().isEmpty ? UsenetIndexerSettings.defaultBaseUrl : url.trim();
    _baseUrl = clean;
    await _storage.write(_baseKey, clean);
  }
}
