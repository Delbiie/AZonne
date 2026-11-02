// Firebase Remote Config for desktop over the client fetch REST endpoint
// (the same call the Android SDK makes). The last activated values are kept
// in a JSON file so an offline start still has the TMDB key and API
// instances.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_remote_config_platform_interface/firebase_remote_config_platform_interface.dart';

import 'rest_http.dart';

class RestRemoteConfig extends FirebaseRemoteConfigPlatform {
  RestRemoteConfig({
    super.appInstance,
    RestClient? client,
    this.cacheFile,
    this.appVersion = '',
    this.languageCode = 'en',
  }) : _client = client ?? RestClient();

  final RestClient _client;

  /// Where fetched/activated values and the instance id are kept.
  final String? cacheFile;
  final String appVersion;
  final String languageCode;

  static final Map<String, RestRemoteConfig> _byApp = {};

  Map<String, String> _defaults = {};
  Map<String, String> _active = {};
  Map<String, String>? _fetched;
  String? _instanceId;
  DateTime _lastFetchTime = DateTime.fromMillisecondsSinceEpoch(0);
  RemoteConfigFetchStatus _status = RemoteConfigFetchStatus.noFetchYet;
  RemoteConfigSettings _settings = RemoteConfigSettings(
    fetchTimeout: const Duration(seconds: 60),
    minimumFetchInterval: const Duration(hours: 12),
  );
  bool _loaded = false;
  final _updates = StreamController<RemoteConfigUpdate>.broadcast();

  @override
  FirebaseRemoteConfigPlatform delegateFor({required FirebaseApp app}) =>
      _byApp.putIfAbsent(
        app.name,
        () => RestRemoteConfig(
          appInstance: app,
          client: _client,
          cacheFile: cacheFile,
          appVersion: appVersion,
          languageCode: languageCode,
        ),
      );

  @override
  FirebaseRemoteConfigPlatform setInitialValues({
    required Map<dynamic, dynamic> remoteConfigValues,
  }) =>
      this;

  @override
  DateTime get lastFetchTime => _lastFetchTime;
  @override
  RemoteConfigFetchStatus get lastFetchStatus => _status;
  @override
  RemoteConfigSettings get settings => _settings;

  @override
  Future<void> setConfigSettings(
    RemoteConfigSettings remoteConfigSettings,
  ) async =>
      _settings = remoteConfigSettings;

  @override
  Future<void> setDefaults(Map<String, dynamic> defaultParameters) async {
    _defaults = {
      for (final e in defaultParameters.entries) e.key: '${e.value}',
    };
  }

  @override
  Future<void> setCustomSignals(Map<String, Object?> customSignals) async {}

  @override
  Future<void> ensureInitialized() async {
    if (_loaded) return;
    _loaded = true;
    final f = cacheFile == null ? null : File(cacheFile!);
    if (f == null || !f.existsSync()) return;
    try {
      final j = jsonDecode(await f.readAsString()) as Map;
      _active = Map<String, String>.from(j['active'] as Map? ?? const {});
      _instanceId = j['instanceId'] as String?;
      _lastFetchTime = DateTime.fromMillisecondsSinceEpoch(
        (j['lastFetch'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {}
  }

  Future<void> _save() async {
    final path = cacheFile;
    if (path == null) return;
    try {
      final f = File(path)..parent.createSync(recursive: true);
      await f.writeAsString(
        jsonEncode({
          'active': _active,
          'instanceId': _instanceId,
          'lastFetch': _lastFetchTime.millisecondsSinceEpoch,
        }),
      );
    } catch (_) {}
  }

  String get _id {
    final existing = _instanceId;
    if (existing != null) return existing;
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final r = Random.secure();
    return _instanceId =
        'fqdesktop${List.generate(13, (_) => chars[r.nextInt(chars.length)]).join()}';
  }

  @override
  Future<void> fetch() async {
    // Offline configuration remains available. This build no longer contacts
    // the inherited Firebase project or accepts its remote logo/update flags.
    await ensureInitialized();
    _lastFetchTime = DateTime.now();
    _status = RemoteConfigFetchStatus.success;
  }

  @override
  Future<bool> activate() async {
    final f = _fetched;
    if (f == null) return false;
    _fetched = null;
    final changed = <String>{
      for (final k in {...f.keys, ..._active.keys})
        if (f[k] != _active[k]) k,
    };
    _active = f;
    await _save();
    if (changed.isNotEmpty) _updates.add(RemoteConfigUpdate(changed));
    return changed.isNotEmpty;
  }

  @override
  Future<bool> fetchAndActivate() async {
    await fetch();
    return activate();
  }

  @override
  Map<String, RemoteConfigValue> getAll() => {
        for (final k in {..._defaults.keys, ..._active.keys}) k: getValue(k),
      };

  @override
  RemoteConfigValue getValue(String key) {
    final remote = _active[key];
    if (remote != null) {
      // ignore: invalid_use_of_protected_member
      return RemoteConfigValue(utf8.encode(remote), ValueSource.valueRemote);
    }
    final d = _defaults[key];
    if (d != null) {
      // ignore: invalid_use_of_protected_member
      return RemoteConfigValue(utf8.encode(d), ValueSource.valueDefault);
    }
    // ignore: invalid_use_of_protected_member
    return RemoteConfigValue(null, ValueSource.valueStatic);
  }

  @override
  bool getBool(String key) => getValue(key).asBool();
  @override
  int getInt(String key) => getValue(key).asInt();
  @override
  double getDouble(String key) => getValue(key).asDouble();
  @override
  String getString(String key) => getValue(key).asString();

  /// Remote Config's real-time stream needs a persistent connection; on
  /// desktop updates arrive with the regular fetches (app start, resume).
  @override
  Stream<RemoteConfigUpdate> get onConfigUpdated => _updates.stream;
}
