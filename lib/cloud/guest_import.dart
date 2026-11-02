import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:sqflite/sqflite.dart';
import '../addons/addon_runtime.dart';
import '../addons/addon_store.dart';
import '../constants/app_constants.dart' show sharedPrefsSingleton;
import '../controllers/bookmark_database_controller.dart';
import '../controllers/recently_watched_database_controller.dart';
import '../controllers/wellness_database_controller.dart';
import '../main.dart' show wellnessProvider;
import 'azonne_account.dart';
import 'profile_storage.dart';
import 'sync_preferences.dart';
import 'sync_coordinator.dart';
import 'media_mappings_sync.dart';

/// Additive and repeatable: preserves the guest originals, existing profile
/// records (including tombstones), and already imported session identities.
abstract final class GuestImport {
  static Future<void> intoCurrentProfile() => ProfileStorage.run(() async {
        final profile = AzonneAccount.instance.activeProfileId;
        if (profile == null) throw StateError('Bitte zuerst anmelden.');
        final movie = MovieDatabaseController();
        final series = TVDatabaseController();
        final recentMovie = RecentlyWatchedMoviesController();
        final recentEpisode = RecentlyWatchedEpisodeController();
        for (final source
            in <({Future<Database> Function() open, String table})>[
          (open: () => movie.database, table: movie.tableName),
          (open: () => series.database, table: series.tableName),
          (open: () => recentMovie.database, table: recentMovie.tableName),
          (open: () => recentEpisode.database, table: recentEpisode.tableName),
        ]) {
          final rows = await ProfileStorage.readGuest(
            () async => (await source.open()).query(source.table),
          );
          ProfileStorage.requireCurrent();
          final target = await source.open();
          await target.transaction((tx) async {
            for (final row in rows) {
              if (source.table == movie.tableName ||
                  source.table == series.tableName) {
                final known = await tx.query(
                  'azonne_bookmark_journal',
                  columns: ['id'],
                  where: 'id = ?',
                  whereArgs: [row['id']],
                );
                if (known.isNotEmpty) continue;
              }
              await tx.insert(
                  source.table,
                  {
                    ...row,
                    if (row.containsKey('synced')) 'synced': 0,
                  },
                  conflictAlgorithm: ConflictAlgorithm.ignore);
            }
          });
        }
        final db = await WellnessDatabaseController.instance.database;
        final history = await db.query(
          'wellness_sessions',
          where: 'owner_id = ?',
          whereArgs: ['guest'],
        );
        await db.transaction((tx) async {
          for (final row in history) {
            final id = sha256
                .convert(utf8.encode('guest-import:$profile:${row['id']}'))
                .toString();
            await tx.insert(
                'wellness_sessions',
                {
                  ...row,
                  'id': id,
                  'owner_id': 'user:$profile',
                  'synced': 0,
                },
                conflictAlgorithm: ConflictAlgorithm.ignore);
          }
        });
        await WellnessDatabaseController.instance.rebuildDailySummaries(
          'user:$profile',
        );

        final prefs = sharedPrefsSingleton;
        if (prefs is SyncedPreferences) {
          for (final key in prefs.local.getKeys().where(
                SyncedPreferenceKeys.contains,
              )) {
            if (prefs.hasRecordedEdit(key)) continue;
            final value = prefs.local.get(key);
            switch (value) {
              case String v:
                await prefs.setString(key, v);
              case bool v:
                await prefs.setBool(key, v);
              case int v:
                await prefs.setInt(key, v);
              case double v:
                await prefs.setDouble(key, v);
              case List<String> v:
                await prefs.setStringList(key, v);
            }
          }
        }
        final raw = sharedPrefsSingleton.getString(AddonStore.storageKey);
        final merged = <String, InstalledAddon>{
          for (final a in addonStore.all) a.key: a,
        };
        if (raw != null) {
          for (final row in jsonDecode(raw) as List) {
            final record = Map<String, dynamic>.from(row as Map);
            final vault = record['vault'];
            if (vault is String) {
              final secret = await ProfileStorage.readGuest(
                () => KeystoreSecretStore().read(vault),
              );
              if (secret == null)
                throw StateError(
                  'Eine lokale Add-on-Konfiguration konnte nicht entschlüsselt werden.',
                );
              final values = jsonDecode(secret) as Map;
              record['url'] = values['url'];
              if (values['setup'] != null) record['setup'] = values['setup'];
            }
            final addon = InstalledAddon.fromJson(record);
            if (AddonStore.isSyncable(addon))
              merged.putIfAbsent(addon.key, () => addon);
          }
        }
        ProfileStorage.requireCurrent();
        await addonStore.applySync(merged.values.toList());
        final sources = sharedPrefsSingleton.getString(AddonStore.sourcesKey);
        if (sources != null) {
          for (final url in (jsonDecode(sources) as List).whereType<String>()) {
            await addonStore.addCustomSource(url);
          }
        }
        await wellnessProvider.reload();
        await MediaMappingsSync.instance.importExisting();
        await AzonneSyncCoordinator.instance.reloadPreferences();
        await AzonneSyncCoordinator.instance.syncNow();
      });
}
