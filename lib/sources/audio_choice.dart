import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'language_policy.dart';
import '../constants/app_constants.dart' show sharedPrefsSingleton;
import '../cloud/sync_preferences.dart';
import '../desktop/platform.dart';

/// The audio language the viewer picked by hand, per title (a movie, or a
/// whole series so the next episode keeps it). Survives restarts.
class AudioChoiceStore {
  AudioChoiceStore._();
  static AudioChoiceStore instance = AudioChoiceStore._();
  static void changeProfile() => instance = AudioChoiceStore._();

  /// A store that never touches SharedPreferences (tests).
  factory AudioChoiceStore.memory() => AudioChoiceStore._().._loaded = true;

  /// A store backed by SharedPreferences, not yet loaded (tests).
  @visibleForTesting
  factory AudioChoiceStore.fresh() => AudioChoiceStore._();

  static const prefsKey = 'fqpro_audio_choice_v1';

  /// At most this many titles are kept (oldest dropped).
  static const maxTitles = 300;

  final Map<String, String> _choices = <String, String>{};
  bool _loaded = false;
  Future<void>? _loading;
  SharedPreferences? _preferences;
  Future<SharedPreferences> _prefs() async => _preferences ??= isDesktop
      ? (sharedPrefsSingleton is SyncedPreferences
          ? (sharedPrefsSingleton as SyncedPreferences).scoped()
          : sharedPrefsSingleton)
      : await SharedPreferences.getInstance();

  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loading ??= () async {
      try {
        final p = await _prefs();
        final raw = p.getString(prefsKey);
        if (raw != null) {
          final m = jsonDecode(raw);
          if (m is Map) {
            for (final e in m.entries) {
              if (e.value is String) _choices['${e.key}'] = e.value as String;
            }
          }
        }
      } catch (_) {}
      _loaded = true;
    }();
  }

  /// `movie:603`, `tv:1399`, `addon:` plus a resume key.
  void _mergeLatest() {
    // An open player's policy may retain this store while another instance
    // receives remote choices. Rebase before changing one title.
    final p = _preferences;
    if (p == null) return;
    try {
      final raw = p.getString(prefsKey);
      final latest = raw == null ? <String, dynamic>{} : jsonDecode(raw) as Map;
      _choices
        ..clear()
        ..addAll({
          for (final e in latest.entries)
            if (e.value is String) '${e.key}': e.value as String
        });
    } catch (_) {}
  }

  static String keyForMovie(int id) => 'movie:$id';
  static String keyForSeries(int id) => 'tv:$id';

  static const _labelPrefix = 'label:';

  /// The ISO 639-1 code picked for [titleKey], if any.
  String? remembered(String? titleKey) {
    final v = titleKey == null ? null : _choices[titleKey];
    return v == null || v.startsWith(_labelPrefix) ? null : v;
  }

  /// The title of an untagged track picked for [titleKey] ("Track 2",
  /// "Original", "Synchro"), when it had no language to remember.
  String? rememberedLabel(String? titleKey) {
    final v = titleKey == null ? null : _choices[titleKey];
    return v != null && v.startsWith(_labelPrefix)
        ? v.substring(_labelPrefix.length)
        : null;
  }

  /// Remembers [language] for [titleKey]; a track without a language is
  /// remembered by its [label] instead.
  Future<void> remember(
    String? titleKey,
    String? language, {
    String? label,
  }) async {
    final code = normalizeLanguage(language);
    final title = label?.trim() ?? '';
    final value = code ??
        (title.isEmpty
            ? null
            : '$_labelPrefix${title.substring(0, title.length.clamp(0, 120))}');
    if (titleKey == null || value == null) return;
    // Loaded first: a pick made before the saved choices were read was
    // never written (and the load could overwrite it).
    await ensureLoaded();
    _mergeLatest();
    _choices.remove(titleKey);
    _choices[titleKey] = value;
    while (_choices.length > maxTitles) {
      _choices.remove(_choices.keys.first);
    }
    try {
      final p = await _prefs();
      await p.setString(prefsKey, jsonEncode(_choices));
    } catch (_) {}
  }

  Future<void> forget(String titleKey) async {
    await ensureLoaded();
    _mergeLatest();
    if (_choices.remove(titleKey) == null) return;
    try {
      final p = await _prefs();
      await p.setString(prefsKey, jsonEncode(_choices));
    } catch (_) {}
  }
}
