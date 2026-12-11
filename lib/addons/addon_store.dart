import '../cloud/profile_storage.dart';
import '../desktop/platform.dart';
import '../l10n/tx.dart';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../design/app_design.dart';
import 'addon_config.dart';
import 'flixquest_addon.dart';
import 'stremio_client.dart';
import 'stremio_models.dart';

enum AddonKind { stremio, flixquest }

/// One installed add-on as persisted: its kind, where it came from, whether
/// it is on, and the manifest / add-on JSON as fetched.
class InstalledAddon {
  InstalledAddon({
    required this.kind,
    required this.json,
    this.url,
    this.enabled = true,
    this.setup,
    this.activatedAt,
    int? installedAt,
  }) : installedAt = installedAt ?? DateTime.now().millisecondsSinceEpoch {
    // Parse eagerly so a broken record fails at load, not mid-build.
    if (kind == AddonKind.stremio) {
      _stremio = StremioManifest.fromJson(json);
    } else {
      _flixquest = AZonneAddon.fromJson(json);
    }
  }

  factory InstalledAddon.fromJson(Map<String, dynamic> m) => InstalledAddon(
        kind:
            m['kind'] == 'flixquest' ? AddonKind.flixquest : AddonKind.stremio,
        json: Map<String, dynamic>.from(m['json'] as Map),
        url: m['url'] as String?,
        enabled: m['enabled'] != false,
        setup: AddonSetup.fromJson(m['setup']),
        installedAt: m['installedAt'] as int?,
        activatedAt: m['activatedAt'] as int?,
      );

  final AddonKind kind;
  final Map<String, dynamic> json;
  final String? url;
  bool enabled;
  final int installedAt;

  /// When it last became the active add-on for its [lookSlot]; the most
  /// recent inactive one is what "Revert" goes back to.
  int? activatedAt;

  /// The look slot this add-on fills, if any: a design (or colour theme),
  /// a home layout, or a sound pack. Only one add-on per slot is on.
  LookSlot? get lookSlot {
    final f = _flixquest;
    if (f == null) return null;
    if (f.design != null || !f.theme.isEmpty) return LookSlot.design;
    if (!f.layout.isEmpty) return LookSlot.layout;
    if (!f.sounds.isEmpty) return LookSlot.sounds;
    return null;
  }

  /// How it was set up in the app, so it can be changed later.
  final AddonSetup? setup;

  /// True when its settings hold a password or key: the URL (which carries
  /// them) and the answers are kept in secure storage, not preferences.
  bool get hasSecrets => setup?.secret ?? false;

  /// Can be set up (again) in the app.
  bool get configurable =>
      kind == AddonKind.stremio &&
      (setup != null ||
          (_stremio?.configurable ?? false) ||
          (_stremio?.configFields.isNotEmpty ?? false));

  /// Stremio add-on with no usable URL: its secret settings were lost.
  bool get needsSetupAgain => kind == AddonKind.stremio && url == null;
  StremioManifest? _stremio;
  AZonneAddon? _flixquest;

  StremioManifest? get stremio => _stremio;
  AZonneAddon? get flixquest => _flixquest;

  String get id => _stremio?.id ?? _flixquest!.id;
  String get name => _stremio?.name ?? _flixquest!.name;
  String get version => _stremio?.version ?? _flixquest!.version;
  String get description => _stremio?.description ?? _flixquest!.description;
  String? get logo => _stremio?.logo ?? _flixquest?.logo;

  /// Unique per install: Stremio add-ons with the same id but different
  /// configuration (URL) can sit side by side.
  String get key => kind == AddonKind.stremio && url != null
      ? 'stremio:$url'
      : '${kind.name}:$id';

  String? get baseUrl => url == null ? null : addonBaseUrl(url!);

  Map<String, dynamic> toJson({bool forPrefs = false}) => <String, dynamic>{
        'kind': kind.name,
        'json': json,
        if (url != null && !(forPrefs && hasSecrets)) 'url': url,
        'enabled': enabled,
        'installedAt': installedAt,
        if (activatedAt != null) 'activatedAt': activatedAt,
        if (setup != null)
          'setup': forPrefs && hasSecrets
              ? setup!.withoutSecrets().toJson()
              : setup!.toJson(),
        if (forPrefs && hasSecrets) 'vault': vaultKey,
      };

  String get vaultKey => 'fqpro_vault_$installedAt';

  /// The add-on JSON exactly as it was served to this install, pretty-printed
  /// for sharing. For a Stremio add-on that is the manifest returned by the
  /// *configured* address, so the catalogs, languages and options chosen during
  /// setup are already baked in - not the generic manifest of the bare add-on.
  ///
  /// The configured URL and the setup answers are deliberately left out: they
  /// can carry API keys or passwords, which must never end up in a shared file.
  /// "Copy URL" hands out the address for a re-install instead.
  String get shareManifestJson =>
      const JsonEncoder.withIndent('  ').convert(json);

  /// The link this add-on was installed from, as one URL that ends in `.json`.
  ///
  /// For a Stremio add-on the address already points at the configured
  /// manifest (`…/manifest.json`), which is what another AZonne (or Stremio)
  /// needs to install exactly this setup. A link that stops at the
  /// configuration page - or carries a query/fragment after the file - is
  /// trimmed to the manifest itself, so the shared link always opens JSON.
  ///
  /// It may contain the keys the user configured (that is what makes it the
  /// *same* setup), so the UI only offers it behind a clear label. A AZonne
  /// add-on is pasted JSON with no address: null.
  String? get installUrl {
    if (kind != AddonKind.stremio) return null;
    final raw = url?.trim();
    if (raw == null || raw.isEmpty) return null;
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty) return null;
    final path = uri.path.toLowerCase().endsWith('.json')
        ? uri.path
        : '${uri.path.isEmpty || uri.path.endsWith('/') ? uri.path : '${uri.path}/'}manifest.json';
    // A clean address: the manifest itself, without a query or fragment
    // behind it, so the link ends in .json on every share.
    return Uri(
      scheme: uri.scheme.isEmpty ? 'https' : uri.scheme,
      userInfo: uri.userInfo.isEmpty ? null : uri.userInfo,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: path,
    ).toString();
  }

  InstalledAddon copyWith({String? url, AddonSetup? setup}) => InstalledAddon(
        kind: kind,
        json: json,
        url: url ?? this.url,
        enabled: enabled,
        setup: setup ?? this.setup,
        activatedAt: activatedAt,
        installedAt: installedAt,
      );
}

/// What a AZonne add-on changes about the app's look and feel. Each slot
/// has at most one active add-on.
enum LookSlot {
  design('Design'),
  layout('Layout'),
  sounds('Sounds');

  const LookSlot(this.label);
  final String label;
}

/// Answers given in the app's setup form, and the add-on's own manifest URL
/// they were applied to.
class AddonSetup {
  const AddonSetup({
    required this.baseManifestUrl,
    this.values = const <String, String>{},
    this.secretKeys = const <String>{},
    this.encoding = ConfigEncoding.uriJson,
    this.viaWebPage = false,
  });

  static AddonSetup? fromJson(Object? json) {
    if (json is! Map) return null;
    final base = json['base']?.toString();
    if (base == null || base.isEmpty) return null;
    final v = json['values'];
    return AddonSetup(
      baseManifestUrl: base,
      values: v is Map
          ? <String, String>{
              for (final e in v.entries) '${e.key}': '${e.value}'
            }
          : const <String, String>{},
      secretKeys: <String>{
        if (json['secretKeys'] is List)
          for (final k in json['secretKeys'] as List) '$k',
      },
      encoding: json['encoding'] == 'base64'
          ? ConfigEncoding.base64Json
          : ConfigEncoding.uriJson,
      viaWebPage: json['web'] == true,
    );
  }

  final String baseManifestUrl;
  final Map<String, String> values;
  final Set<String> secretKeys;
  final ConfigEncoding encoding;

  /// Set up on the add-on's own page: values unknown, URL holds them.
  final bool viaWebPage;

  /// A web-page setup may hold anything, so it counts as secret too.
  bool get secret => secretKeys.isNotEmpty || viaWebPage;

  AddonSetup withoutSecrets() => AddonSetup(
        baseManifestUrl: baseManifestUrl,
        values: <String, String>{
          for (final e in values.entries)
            if (!secretKeys.contains(e.key)) e.key: e.value,
        },
        secretKeys: secretKeys,
        encoding: encoding,
        viaWebPage: viaWebPage,
      );

  Map<String, dynamic> toJson() => <String, dynamic>{
        'base': baseManifestUrl,
        'values': values,
        if (secretKeys.isNotEmpty) 'secretKeys': secretKeys.toList(),
        if (encoding == ConfigEncoding.base64Json) 'encoding': 'base64',
        if (viaWebPage) 'web': true,
      };
}

/// Where passwords and keys go: the platform keystore in the app
/// (flutter_secure_storage), a map in tests.
abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class MemorySecretStore implements SecretStore {
  final Map<String, String> values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
  @override
  Future<void> delete(String key) async => values.remove(key);
}

/// Where the store keeps its one string. Shared preferences in the app, a map
/// in tests.
abstract class AddonStorage {
  Future<String?> read();
  Future<void> write(String value);
}

class MemoryAddonStorage implements AddonStorage {
  MemoryAddonStorage([this.value]);
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String v) async => value = v;
}

class AddonInstallException implements Exception {
  AddonInstallException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The add-on has to be set up before it can do anything: install it with
/// the in-app form ([fields]) or its own setup page ([configurePage]).
class AddonNeedsSetupException extends AddonInstallException {
  AddonNeedsSetupException(
    super.message, {
    required this.manifestUrl,
    this.manifest,
    this.configurePage,
  });

  final String manifestUrl;
  final Map<String, dynamic>? manifest;
  final String? configurePage;

  List<AddonConfigField> get fields =>
      manifest == null ? const <AddonConfigField>[] : configFieldsOf(manifest!);

  /// It does list resources, so it might work without setup.
  bool get canInstallAnyway {
    final m = manifest;
    if (m == null) return false;
    final r = m['resources'], c = m['catalogs'];
    return (r is List && r.isNotEmpty) || (c is List && c.isNotEmpty);
  }
}

/// The installed add-ons, in load order (first = highest priority), with
/// install/remove/enable/reorder, persisted after every change.
class AddonStore extends ChangeNotifier {
  AddonStore(this._storage,
      {StremioClient? client,
      AddonStorage? sourceStorage,
      SecretStore? secrets})
      : _client = client ?? StremioClient(),
        _sourceStorage = sourceStorage ?? MemoryAddonStorage(),
        _secrets = secrets ?? MemorySecretStore();

  final SecretStore _secrets;

  static const storageKey = 'fqpro_addons_v1';
  static const sourcesKey = 'fqpro_sources_v1';

  final AddonStorage _sourceStorage;
  final List<String> _customSources = <String>[];

  /// Discovery source URLs the user added, in the order added.
  List<String> get customSources => List.unmodifiable(_customSources);

  Future<void> addCustomSource(String url) async {
    final u = url.trim();
    final scheme = Uri.tryParse(u)?.scheme;
    if (scheme != 'http' && scheme != 'https') {
      throw AddonInstallException('A source must be an http(s) URL.');
    }
    if (_customSources.contains(u)) return;
    _customSources.add(u);
    await _saveSources();
  }

  Future<void> removeCustomSource(String url) async {
    _customSources.remove(url);
    await _saveSources();
  }

  Future<void> _saveSources() async {
    notifyListeners();
    await _sourceStorage.write(jsonEncode(_customSources));
  }

  final AddonStorage _storage;
  StremioClient _client;
  final List<InstalledAddon> _addons = <InstalledAddon>[];
  bool _loaded = false;

  /// Records that failed to parse on load, kept so they are not lost.
  final List<Object?> corrupt = <Object?>[];

  StremioClient get client => _client;

  /// Tests swap in a client backed by canned responses.
  @visibleForTesting
  set client(StremioClient c) => _client = c;
  bool get loaded => _loaded;
  List<InstalledAddon> get all => List.unmodifiable(_addons);
  List<InstalledAddon> get enabled =>
      _addons.where((a) => a.enabled).toList(growable: false);
  List<InstalledAddon> get enabledStremio => enabled
      .where((a) => a.kind == AddonKind.stremio && a.baseUrl != null)
      .toList(growable: false);
  List<AZonneAddon> get enabledAZonne => enabled
      .map((a) => a.flixquest)
      .whereType<AZonneAddon>()
      .toList(growable: false);

  Future<void> load() => ProfileStorage.run(_loadScoped);

  Future<void> _loadScoped() async {
    _addons.clear();
    corrupt.clear();
    final raw = await _storage.read();
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw);
        if (list is List) {
          for (final item in list) {
            try {
              final m = Map<String, dynamic>.from(item as Map);
              final vault = m['vault'];
              if (vault is String) {
                // url and full answers live in secure storage.
                try {
                  final secret = await _secrets.read(vault);
                  if (secret != null) {
                    final v = jsonDecode(secret) as Map;
                    m['url'] = v['url'];
                    if (v['setup'] != null) m['setup'] = v['setup'];
                  }
                } catch (_) {}
              }
              ProfileStorage.requireCurrent();
              _addons.add(InstalledAddon.fromJson(m));
            } catch (_) {
              corrupt.add(item);
            }
          }
        }
      } on FormatException {
        corrupt.add(raw);
      }
    }
    _customSources.clear();
    try {
      final raw = await _sourceStorage.read();
      final list = raw == null ? null : jsonDecode(raw);
      if (list is List) _customSources.addAll(list.whereType<String>());
    } catch (_) {}
    ProfileStorage.requireCurrent();
    _loaded = true;
    if (_enforceExclusiveLooks()) {
      await _save();
    } else {
      notifyListeners();
    }
  }

  /// Older installs could have several designs, sound packs or layouts on at
  /// once. Keeps the first of each (the one that won) and turns the rest
  /// off; they stay installed for one-tap switching. True if it changed any.
  bool _enforceExclusiveLooks() {
    var changed = false;
    final seen = <LookSlot>{};
    var demoted = 0;
    for (final a in _addons) {
      final slot = a.lookSlot;
      if (slot == null || !a.enabled) continue;
      if (seen.add(slot)) continue;
      a.enabled = false;
      // Older ones rank lower, so Revert offers the runner-up first.
      a.activatedAt ??= 1000 - demoted++;
      changed = true;
    }
    if (changed) {
      for (final slot in seen) {
        final w = activeFor(slot);
        if (w != null) w.activatedAt ??= _clock();
      }
    }
    return changed;
  }

  /// The add-on now filling [slot], if any.
  InstalledAddon? activeFor(LookSlot slot) {
    for (final a in _addons) {
      if (a.enabled && a.lookSlot == slot) return a;
    }
    return null;
  }

  /// Installed but inactive add-ons for [slot], most recently active first.
  List<InstalledAddon> inactiveFor(LookSlot slot) {
    final list = _addons
        .where((a) => !a.enabled && a.lookSlot == slot)
        .toList(growable: false);
    list.sort((a, b) => (b.activatedAt ?? 0).compareTo(a.activatedAt ?? 0));
    return list;
  }

  /// What "Revert" would switch [slot] back to.
  InstalledAddon? previousFor(LookSlot slot) {
    final inactive = inactiveFor(slot);
    if (inactive.isEmpty) return null;
    final p = inactive.first;
    return p.activatedAt == null ? null : p;
  }

  int _clock() {
    // Strictly increasing, so two switches in the same millisecond still
    // order correctly.
    final now = DateTime.now().millisecondsSinceEpoch;
    _lastActivation = now > _lastActivation ? now : _lastActivation + 1;
    return _lastActivation;
  }

  int _lastActivation = 0;

  /// Turns [a] on as the only add-on in its slot; returns the ones turned off.
  List<InstalledAddon> _activate(InstalledAddon a) {
    final off = <InstalledAddon>[];
    final slot = a.lookSlot;
    if (slot != null) {
      for (final o in _addons) {
        if (o != a && o.enabled && o.lookSlot == slot) {
          o.enabled = false;
          off.add(o);
        }
      }
      a.activatedAt = _clock();
    }
    a.enabled = true;
    return off;
  }

  /// Makes [key] the active add-on of its slot. Returns what it replaced.
  Future<List<InstalledAddon>> activate(String key) async {
    final i = _addons.indexWhere((a) => a.key == key);
    if (i < 0) return const <InstalledAddon>[];
    final off = _activate(_addons[i]);
    await _save();
    return off;
  }

  /// Switches [slot] back to the add-on that was active before; null when
  /// there is none.
  Future<InstalledAddon?> revert(LookSlot slot) async {
    final p = previousFor(slot);
    if (p == null) return null;
    await activate(p.key);
    return p;
  }

  /// Turns [slot] off entirely (back to the built-in look/sounds/layout).
  Future<void> deactivateSlot(LookSlot slot) async {
    for (final a in _addons) {
      if (a.enabled && a.lookSlot == slot) a.enabled = false;
    }
    await _save();
  }

  Future<void> _save() => ProfileStorage.run(_saveScoped);

  Future<void> _saveScoped() async {
    ProfileStorage.requireCurrent();
    notifyListeners();
    for (final a in _addons) {
      if (!a.hasSecrets || a.url == null) continue;
      try {
        await _secrets.write(
            a.vaultKey,
            jsonEncode(<String, Object?>{
              'url': a.url,
              'setup': a.setup?.toJson(),
            }));
      } catch (_) {}
    }
    await _storage.write(jsonEncode(<Object?>[
      for (final a in _addons) a.toJson(forPrefs: true),
      ...corrupt,
    ]));
  }

  /// Puts [fresh] where [oldKey] was (same place and on/off), as when an
  /// add-on is set up again with new answers.
  Future<InstalledAddon> replace(String oldKey, InstalledAddon fresh) async {
    final i = _addons.indexWhere((a) => a.key == oldKey);
    if (i < 0) return put(fresh);
    final old = _addons[i];
    fresh.enabled = old.enabled;
    _addons.removeWhere((a) => a.key == fresh.key && a != old);
    final j = _addons.indexOf(old);
    fresh.activatedAt ??= old.activatedAt;
    _addons[j] = fresh;
    if (fresh.enabled && fresh.lookSlot != null) _activate(fresh);
    if (old.hasSecrets && old.vaultKey != fresh.vaultKey) {
      try {
        await _secrets.delete(old.vaultKey);
      } catch (_) {}
    }
    await _save();
    return fresh;
  }

  /// Travels to the user's other devices with add-on sync: Stremio add-ons
  /// with a URL, AZonne bundles, and designs, layouts and sound packs that
  /// were added by URL. The built-in design presets (and a Stremio add-on
  /// whose settings were lost) stay on this device.
  static bool isSyncable(InstalledAddon a) {
    if (isDesktop && a.lookSlot == LookSlot.design) return false;
    if (a.kind == AddonKind.stremio) return a.url != null;
    if (a.lookSlot != null) return a.url != null;
    return true;
  }

  /// Synced add-ons in load order.
  List<InstalledAddon> get syncable =>
      _addons.where(isSyncable).toList(growable: false);

  /// Puts the synced add-ons from another device in place: [synced] (in
  /// load order) replaces every syncable add-on; the others stay. A design,
  /// layout or sound pack keeps this device's on/off, so a look picked on
  /// the phone does not switch the PC's.
  Future<void> applySync(List<InstalledAddon> synced) async {
    final old = <String, InstalledAddon>{
      for (final a in _addons)
        if (isSyncable(a)) a.key: a,
    };
    final keep = _addons.where((a) => !isSyncable(a)).toList();
    final next = <InstalledAddon>[];
    final seen = <String>{};
    for (final s in synced) {
      if (!isSyncable(s) || !seen.add(s.key)) continue;
      final o = old[s.key];
      if (s.lookSlot != null) s.enabled = o?.enabled ?? false;
      s.activatedAt ??= o?.activatedAt;
      next.add(s);
    }
    final liveVaults = <String>{
      for (final a in <InstalledAddon>[...keep, ...next])
        if (a.hasSecrets) a.vaultKey,
    };
    for (final o in old.values) {
      if (!o.hasSecrets || liveVaults.contains(o.vaultKey)) continue;
      try {
        await _secrets.delete(o.vaultKey);
      } catch (_) {}
    }
    _addons
      ..clear()
      ..addAll(keep)
      ..addAll(next);
    _enforceExclusiveLooks();
    await _save();
  }

  bool isInstalled(String key) => _addons.any((a) => a.key == key);

  bool isUrlInstalled(String url) {
    final n = _tryNormalize(url);
    return _addons.any((a) => a.url != null && a.url == n);
  }

  String? _tryNormalize(String url) {
    try {
      return normalizeManifestUrl(url);
    } catch (_) {
      return null;
    }
  }

  /// Adds or replaces (same [InstalledAddon.key]) keeping its place and
  /// enabled state.
  Future<InstalledAddon> put(InstalledAddon addon) async {
    final i = _addons.indexWhere((a) => a.key == addon.key);
    if (i >= 0) {
      addon.enabled = _addons[i].enabled;
      addon.activatedAt ??= _addons[i].activatedAt;
      _addons[i] = addon;
      // An update that turns it into a look add-on must not leave two on.
      if (addon.enabled && addon.lookSlot != null) _activate(addon);
    } else {
      _addons.add(addon);
      // A newly installed design, layout or sound pack is the one you want:
      // it becomes active and the previous one waits for a Revert.
      if (addon.enabled && addon.lookSlot != null) _activate(addon);
    }
    await _save();
    return addon;
  }

  /// Fetches [input] (a manifest URL, `stremio://` link, setup page or
  /// AZonne add-on URL) and installs whatever it is. A Stremio add-on
  /// that has to be set up first throws [AddonNeedsSetupException] unless
  /// [force].
  Future<InstalledAddon> installFromUrl(
    String input, {
    bool force = false,
    AddonSetup? setup,
    String? replacing,
  }) async {
    final String url;
    try {
      url = normalizeManifestUrl(input);
    } catch (_) {
      throw AddonInstallException('That is not a valid URL.');
    }
    final Object? json;
    try {
      json = await _client.getJson(url);
    } on AddonHttpException catch (e) {
      if (e.reason == 'not JSON' &&
          input.trim().split(RegExp(r'[?#]')).first.endsWith('manifest.json')) {
        // Asked for a manifest by name and got a page: moved or retired.
        throw AddonInstallException(
            'That address answers with a web page, not an add-on manifest. '
            'The add-on may have moved or been retired.');
      }
      if (e.reason == 'not JSON') {
        // A web page: most often the add-on's own setup page.
        throw AddonNeedsSetupException(
          'That address is a web page, not an add-on manifest. If it is the '
          "add-on's setup page, set it up there.",
          manifestUrl: url,
          configurePage: input.trim().startsWith('http') ? input.trim() : url,
        );
      }
      throw AddonInstallException(switch (e.statusCode) {
        404 => 'No add-on at that address (404). It may have moved or closed.',
        401 || 403 => 'The add-on refused the request (${e.statusCode}). '
            'Its setup or key may be wrong.',
        402 ||
        410 ||
        530 ||
        521 ||
        522 ||
        525 =>
          'The add-on\'s server is down or closed (${e.statusCode}).',
        final int code when code >= 500 =>
          'The add-on\'s server failed ($code). Try again later.',
        _ => 'Could not load the add-on (${e.statusCode ?? e.reason}).',
      });
    }
    return installJson(json,
        url: url, force: force, setup: setup, replacing: replacing);
  }

  /// Installs pasted or fetched JSON.
  Future<InstalledAddon> installJson(
    Object? json, {
    String? url,
    bool force = false,
    AddonSetup? setup,
    String? replacing,
  }) async {
    if (json is String) {
      try {
        json = jsonDecode(json);
      } on FormatException catch (e) {
        throw AddonInstallException('Not valid JSON: ${e.message}');
      }
    }
    if (json is! Map) {
      throw AddonInstallException('The add-on must be a JSON object.');
    }
    final map = Map<String, dynamic>.from(json);
    try {
      if (AZonneAddon.looksLike(map)) {
        final addon = await put(
            InstalledAddon(kind: AddonKind.flixquest, json: map, url: url));
        for (final bundled in addon.flixquest!.stremioAddons) {
          if (isUrlInstalled(bundled)) continue;
          try {
            await installFromUrl(bundled);
          } catch (_) {
            // A dead bundled add-on doesn't undo the one asked for.
          }
        }
        return addon;
      }
      final manifest = StremioManifest.fromJson(map);
      if (url == null) {
        throw AddonInstallException(
            'A Stremio manifest needs its URL; add it by URL instead.');
      }
      final configured = splitConfiguredUrl(url).$2 != null || setup != null;
      final empty = manifest.resources.isEmpty && manifest.catalogs.isEmpty;
      if (empty && (manifest.configurable || manifest.configurationRequired)) {
        throw AddonNeedsSetupException(
          '${manifest.name} has to be set up before it can do anything.',
          manifestUrl: url,
          manifest: map,
          configurePage: configurePageFor(map, url),
        );
      }
      if (empty) {
        throw AddonInstallException(
            '${manifest.name} lists nothing it can do (no resources or '
            'catalogs). It may be broken or retired.');
      }
      if (manifest.configurationRequired && !configured && !force) {
        throw AddonNeedsSetupException(
          '${manifest.name} needs to be set up first.',
          manifestUrl: url,
          manifest: map,
          configurePage: configurePageFor(map, url),
        );
      }
      final addon = InstalledAddon(
          kind: AddonKind.stremio, json: map, url: url, setup: setup);
      return replacing == null
          ? await put(addon)
          : await replace(replacing, addon);
    } on ManifestFormatException catch (e) {
      throw AddonInstallException('Invalid manifest: ${e.message}');
    } on AZonneAddonFormatException catch (e) {
      throw AddonInstallException('Invalid AZonne add-on: ${e.message}');
    }
  }

  Future<void> remove(String key) async {
    for (final a in _addons.where((a) => a.key == key).toList()) {
      if (a.hasSecrets) {
        try {
          await _secrets.delete(a.vaultKey);
        } catch (_) {}
      }
    }
    _addons.removeWhere((a) => a.key == key);
    await _save();
  }

  /// Turns [key] on or off. Turning on a design, layout or sound pack turns
  /// off the one it replaces; those are returned (for an Undo).
  Future<List<InstalledAddon>> setEnabled(String key, bool enabled) async {
    final off = <InstalledAddon>[];
    for (final a in _addons) {
      if (a.key != key) continue;
      if (enabled) {
        off.addAll(_activate(a));
      } else {
        a.enabled = false;
      }
    }
    await _save();
    return off;
  }

  /// Puts a design preset add-on ([addonJson]) on top and enabled, and
  /// turns the other presets ([presetKeys]) off; null turns them all off.
  ///
  /// Designs are exclusive: whatever design was on (preset or not) is turned
  /// off but stays installed, so [revert] can bring it back.
  Future<void> chooseDesign(
      Map<String, dynamic>? addonJson, Set<String> presetKeys) async {
    for (final a in _addons) {
      if (presetKeys.contains(a.key) || a.lookSlot == LookSlot.design) {
        if (a.enabled) a.activatedAt ??= _clock();
        a.enabled = false;
      }
    }
    if (addonJson != null) {
      final fresh = InstalledAddon(kind: AddonKind.flixquest, json: addonJson);
      _addons.removeWhere((a) => a.key == fresh.key);
      _addons.insert(0, fresh);
      _activate(fresh);
    }
    await _save();
  }

  /// ReorderableListView semantics: [newIndex] counts the moved item.
  Future<void> reorder(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _addons.length) return;
    if (newIndex > oldIndex) newIndex -= 1;
    newIndex = newIndex.clamp(0, _addons.length - 1);
    final a = _addons.removeAt(oldIndex);
    _addons.insert(newIndex, a);
    await _save();
  }

  /// Re-fetches every Stremio manifest that has a URL; failures keep the old.
  Future<int> refreshAll() async {
    var updated = 0;
    for (var i = 0; i < _addons.length; i++) {
      final a = _addons[i];
      if (a.url == null) continue;
      try {
        final json = await _client.getJson(a.url!);
        if (json is! Map) continue;
        final fresh = InstalledAddon(
          kind: a.kind,
          json: Map<String, dynamic>.from(json),
          url: a.url,
          enabled: a.enabled,
          setup: a.setup,
          activatedAt: a.activatedAt,
          installedAt: a.installedAt,
        );
        _addons[i] = fresh;
        updated++;
      } catch (_) {}
    }
    await _save();
    return updated;
  }

  // ---- Merged AZonne add-on settings (first in load order wins). ----

  /// The whole-app design: the active design add-on's `design` section.
  AppDesign get design {
    final d = activeFor(LookSlot.design)?.flixquest?.design;
    return d != null ? AppDesign.fromJson(d) : AppDesign.classic;
  }

  /// Colours from the active design add-on.
  AddonTheme get theme =>
      activeFor(LookSlot.design)?.flixquest?.theme ?? const AddonTheme();

  /// The active sound pack; without one, sounds a design or layout add-on
  /// bundles.
  AddonSounds get sounds {
    final own = activeFor(LookSlot.sounds)?.flixquest?.sounds;
    if (own != null && !own.isEmpty) return own;
    for (final slot in const [LookSlot.layout, LookSlot.design]) {
      final s = activeFor(slot)?.flixquest?.sounds;
      if (s != null && !s.isEmpty) return s;
    }
    return const AddonSounds();
  }

  /// The active layout; without one, the layout a design bundles.
  AddonLayout get layout {
    final own = activeFor(LookSlot.layout)?.flixquest?.layout;
    if (own != null && !own.isEmpty) return own;
    return activeFor(LookSlot.design)?.flixquest?.layout ?? const AddonLayout();
  }

  /// Every browsable catalog of the enabled Stremio add-ons, in load order.
  List<AddonCatalogRef> catalogs({Set<String>? types}) => <AddonCatalogRef>[
        for (final a in enabledStremio)
          for (final c in a.stremio!.catalogs)
            if (c.isBrowsable && (types == null || types.contains(c.type)))
              AddonCatalogRef(a, c),
      ];

  /// Catalogs that take a search, in load order.
  List<AddonCatalogRef> searchCatalogs({Set<String>? types}) =>
      <AddonCatalogRef>[
        for (final a in enabledStremio)
          for (final c in a.stremio!.catalogs)
            if (c.supportsSearch &&
                !c.requiresExtraOtherThan(const {'search'}) &&
                (types == null || types.contains(c.type)))
              AddonCatalogRef(a, c),
      ];

  List<InstalledAddon> serving(String resource, String type, String id) =>
      enabledStremio
          .where((a) => a.stremio!.supports(resource, type, id))
          .toList(growable: false);
}

@immutable
class AddonCatalogRef {
  const AddonCatalogRef(this.addon, this.catalog);
  final InstalledAddon addon;
  final ManifestCatalog catalog;

  String get rowId => HomeRowIds.addonRow(addon.id, catalog.type, catalog.id);

  String get title {
    final kind = switch (catalog.type) {
      'movie' => 'Movies',
      'series' => 'Series',
      _ => catalog.type,
    };
    final name = tx(catalog.name);
    return catalog.name.toLowerCase().contains(kind.toLowerCase()) ||
            name != catalog.name
        ? name
        : '$name · ${tx(kind)}';
  }

  Future<List<StremioMeta>> load(
    StremioClient client, {
    Map<String, String> extra = const <String, String>{},
  }) =>
      client.catalog(addon.baseUrl!, catalog.type, catalog.id,
          extra: <String, String>{...catalog.defaultExtra, ...extra});
}
