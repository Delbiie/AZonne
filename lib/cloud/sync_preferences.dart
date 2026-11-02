import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'azonne_account.dart';
import 'profile_storage.dart';

/// An explicit allowlist prevents window geometry, themes, caches and paths
/// from accidentally traveling to another installation.
abstract final class SyncedPreferenceKeys {
  static const keys = <String>{
    'adultStatus-v2',
    'US',
    'w500/',
    'rpdbPostersStatus',
    'seek',
    'video_quality',
    'default_subtitle_v2',
    'subtitle_foreground_color',
    'subtitle_background_color',
    'subtitle_font_size',
    'subtitle_mode',
    'en',
    'stream_provider_order_v1',
    'use_proxy',
    'subtitle_text_style',
    'enable_next_episode_button',
    'enable_introdb_skip_buttons',
    'auto_load_sources_v1',
    'recent_searches',
    'defaultHome.v2',
    'pro.ratings.prefs.v1',
    'fqpro_audio_choice_v1',
    'azonne.playback.personal.v1',
    'up_next.v1',
  };
  static bool contains(String key) =>
      keys.contains(key) ||
      (key.startsWith('fqpro_resume_') && !key.contains('://'));
}

/// Retains the SharedPreferences API used throughout the app while giving
/// personal preferences a viewer partition and a persistent change journal.
class SyncedPreferences implements SharedPreferences {
  SyncedPreferences(this.local);
  final SharedPreferences local;
  bool tracking = false;
  static final Object _hydrating = Object();
  static Future<T> withoutTracking<T>(Future<T> Function() action) =>
      runZoned(action, zoneValues: {_hydrating: true});
  static Future<void> _writes = Future<void>.value();
  String? _fixedPrefix;
  SyncedPreferences scoped() => SyncedPreferences(local)
    ..tracking = tracking
    .._fixedPrefix = ProfileStorage.preferenceKey('');
  String _profileKey(String key) => _fixedPrefix == null
      ? ProfileStorage.preferenceKey(key)
      : '$_fixedPrefix$key';
  String physical(String key) =>
      SyncedPreferenceKeys.contains(key) ? _profileKey(key) : key;
  String get _journalKey => _profileKey('azonne.preferences.journal.v1');
  Map<String, dynamic> get journal {
    try {
      return Map<String, dynamic>.from(
        jsonDecode(local.getString(_journalKey) ?? '{}') as Map,
      );
    } catch (_) {
      return {};
    }
  }

  Future<T> _serial<T>(Future<T> Function() task) {
    final run = _writes.catchError((Object _) {}).then((_) => task());
    _writes = run.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return run;
  }

  static bool _same(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);
  static const _structured = {
    'fqpro_audio_choice_v1',
    'azonne.playback.personal.v1',
    'pro.ratings.prefs.v1',
    'up_next.v1',
  };
  static String recordId(Map record) => record['field'] is String
      ? jsonEncode([record['key'], record['field']])
      : '${record['key']}';
  static Map<String, dynamic> _fields(String key, Object? raw) {
    if (raw == null) return {};
    final decoded = raw is String ? jsonDecode(raw) : raw;
    if (key == 'up_next.v1' && decoded is List) {
      return {
        for (final row in decoded.whereType<Map>())
          if (row['seriesId'] is int) '${row['seriesId']}': row
      };
    }
    return Map<String, dynamic>.from(decoded as Map);
  }

  static String _encodeFields(String key, Map<String, dynamic> fields) =>
      jsonEncode(key == 'up_next.v1' ? fields.values.toList() : fields);
  bool hasRecordedEdit(String key) => journal.values
      .whereType<Map>()
      .any((r) => r['key'] == key && ((r['stamp'] as num?)?.toInt() ?? 0) > 0);

  static Iterable<Map<String, dynamic>> _changes(
      String key, Object? before, Object? after) sync* {
    if (!_structured.contains(key)) {
      yield {'key': key, 'value': after, 'deleted': after == null};
      return;
    }
    final old = _fields(key, before), next = _fields(key, after);
    for (final field in {...old.keys, ...next.keys}) {
      if (old.containsKey(field) == next.containsKey(field) &&
          _same(old[field], next[field])) continue;
      yield {
        'key': key,
        'field': field,
        'value': next[field],
        'deleted': !next.containsKey(field)
      };
    }
  }

  Future<bool> _write(String key, Object? value) => ProfileStorage.run(() {
        final track = tracking &&
            Zone.current[_hydrating] != true &&
            SyncedPreferenceKeys.contains(key);
        return _serial(() async {
          final before = local.get(physical(key));
          if (track && !_same(before, value)) {
            final entries = journal;
            final now = DateTime.now().millisecondsSinceEpoch;
            for (final change in _changes(key, before, value)) {
              final id = recordId(change);
              final previous = (entries[id] as Map?)?['stamp'] as int? ?? 0;
              entries[id] = {
                ...change,
                'stamp': now > previous ? now : previous + 1,
                'operation': azonneUuid(),
                'dirty': true,
              };
            }
            if (!await local.setString(_journalKey, jsonEncode(entries)))
              return false;
          }
          // Persist the outbox first: after a crash the intended edit can be
          // replayed, instead of leaving a value with no synchronization record.
          return _raw(physical(key), value);
        });
      });
  Future<bool> _raw(String key, Object? value) => switch (value) {
        null => local.remove(key),
        bool v => local.setBool(key, v),
        int v => local.setInt(key, v),
        double v => local.setDouble(key, v),
        String v => local.setString(key, v),
        List v => local.setStringList(key, v.cast<String>()),
        _ => throw ArgumentError('Unsupported preference type'),
      };

  /// Existing local values start at version zero; a fresh device's defaults
  /// cannot overwrite established preferences downloaded from the account.
  Future<void> seedJournal() => ProfileStorage.run(() => _serial(() async {
        final entries = journal;
        for (final key in getKeys().where(SyncedPreferenceKeys.contains)) {
          for (final change in _changes(key, null, get(key))) {
            final id = recordId(change);
            if (!entries.containsKey(id))
              entries[id] = {
                ...change,
                'stamp': 0,
                'operation': 'legacy',
                'dirty': true,
              };
          }
        }
        await local.setString(_journalKey, jsonEncode(entries));
      }));

  static int compare(Map a, Map b) {
    final order = ((a['stamp'] as num?)?.toInt() ?? 0).compareTo(
      (b['stamp'] as num?)?.toInt() ?? 0,
    );
    return order == 0
        ? '${a['operation'] ?? ''}'.compareTo('${b['operation'] ?? ''}')
        : order;
  }

  Future<bool> applyRemote(Map<String, dynamic> record) =>
      ProfileStorage.run(() => _serial(() async {
            ProfileStorage.requireCurrent();
            final key = record['key'];
            if (key is! String || !SyncedPreferenceKeys.contains(key))
              return false;
            final entries = journal;
            final id = recordId(record);
            final here = entries[id] as Map?;
            if (here != null && compare(here, record) > 0) return false;
            Object? value = record['deleted'] == true ? null : record['value'];
            final field = record['field'];
            if (field != null) {
              if (field is! String || !_structured.contains(key)) return false;
              final fields = _fields(key, get(key));
              if (record['deleted'] == true) {
                fields.remove(field);
              } else {
                fields[field] = record['value'];
              }
              value = _encodeFields(key, fields);
            }
            final changed = !_same(get(key), value);
            await _raw(physical(key), value);
            entries[id] = {...record, 'dirty': false};
            await local.setString(_journalKey, jsonEncode(entries));
            return changed;
          }));

  @override
  Object? get(String key) => local.get(physical(key));
  @override
  bool? getBool(String key) => local.getBool(physical(key));
  @override
  int? getInt(String key) => local.getInt(physical(key));
  @override
  double? getDouble(String key) => local.getDouble(physical(key));
  @override
  String? getString(String key) => local.getString(physical(key));
  @override
  List<String>? getStringList(String key) => local.getStringList(physical(key));
  @override
  bool containsKey(String key) => local.containsKey(physical(key));
  @override
  Set<String> getKeys() {
    final prefix = _profileKey('');
    return {
      for (final key in local.getKeys())
        if (prefix.isNotEmpty && key.startsWith(prefix))
          key.substring(prefix.length)
        else if (!key.startsWith('azonne.profile.') &&
            (!SyncedPreferenceKeys.contains(key) || prefix.isEmpty))
          key,
    };
  }

  @override
  Future<bool> setBool(String key, bool value) => _write(key, value);
  @override
  Future<bool> setInt(String key, int value) => _write(key, value);
  @override
  Future<bool> setDouble(String key, double value) => _write(key, value);
  @override
  Future<bool> setString(String key, String value) => _write(key, value);
  @override
  Future<bool> setStringList(String key, List<String> value) =>
      _write(key, value);
  @override
  Future<bool> remove(String key) => _write(key, null);
  @override
  Future<void> reload() => local.reload();
  @override
  Future<bool> clear() async {
    for (final key in getKeys()) {
      if (!key.startsWith('azonne.account.') && !key.contains('journal'))
        await remove(key);
    }
    return true;
  }

  @override
  Future<bool> commit() async => true;
}

class ProfilePreferencesSync {
  ProfilePreferencesSync(this.preferences);
  final SyncedPreferences preferences;
  Future<bool> sync() => ProfileStorage.run(() async {
        final profile = AzonneAccount.instance.activeProfileId;
        if (profile == null) return false;
        await preferences.seedJournal();
        final collection = FirebaseFirestore.instance
            .collection('preferences-v1')
            .doc(profile)
            .collection('entries');
        var changed = false;
        final remote = await collection.get();
        ProfileStorage.requireCurrent();
        for (final doc in remote.docs) {
          changed = await preferences.applyRemote(doc.data()) || changed;
        }
        final entries = preferences.journal;
        for (final record in entries.values.whereType<Map>().where(
              (e) => e['dirty'] == true,
            )) {
          ProfileStorage.requireCurrent();
          final data = Map<String, dynamic>.from(record)..remove('dirty');
          final ref = collection.doc(
            sha256
                .convert(utf8.encode(SyncedPreferences.recordId(data)))
                .toString(),
          );
          final winner = await FirebaseFirestore.instance
              .runTransaction<Map<String, dynamic>>((tx) async {
            final stored = (await tx.get(ref)).data();
            if (stored == null || SyncedPreferences.compare(data, stored) > 0) {
              tx.set(ref, data);
              return data;
            }
            return stored;
          });
          changed = await preferences.applyRemote(winner) || changed;
        }
        return changed;
      });
}
