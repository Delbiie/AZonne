import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../addons/addon_store.dart';
import '../cloud/profile_storage.dart';
import '../controllers/bookmark_database_controller.dart';
import '../controllers/recently_watched_database_controller.dart';
import '../controllers/wellness_database_controller.dart';
import 'dpapi.dart';
import 'portable.dart';

/// Adds missing installations without replacing newly edited settings. A URL
/// identifies a configured installation: two Torrentio configurations coexist.
List<dynamic> mergeLegacyAddons(List<dynamic> current, List<dynamic> previous) {
  final result = [...current];
  final keys = <String>{};
  for (final item in current) {
    final addon =
        InstalledAddon.fromJson(Map<String, dynamic>.from(item as Map));
    keys.add(addon.key);
  }
  for (final item in previous) {
    final record = Map<String, dynamic>.from(item as Map);
    final addon = InstalledAddon.fromJson(record);
    if (!keys.add(addon.key)) continue;
    // An imported look must never replace the user's current appearance.
    if (addon.lookSlot != null) record['enabled'] = false;
    result.add(record);
  }
  return result;
}

/// One-time, local upgrade payload. The packaging/build never contains it.
/// Runs before stores load; never opens or writes the previous installation.
abstract final class LegacyImport {
  static const marker = 'azonne.legacyImport.v1';

  static Future<void> run(SharedPreferences prefs) async {
    final dirs = PortableDirs.current;
    if (dirs == null || prefs.getBool(marker) == true) return;
    final file = File('${dirs.support}/azonne-legacy-import.bin');
    if (!await file.exists()) return;
    try {
      final payload =
          jsonDecode(utf8.decode(dpapiUnprotect(await file.readAsBytes())))
              as Map;
      if (payload['version'] != 1)
        throw const FormatException('Import version');
      // Store a protected pre-import snapshot exactly once, including retries.
      final backup = File('${dirs.support}/azonne-before-import.bin');
      if (!await backup.exists()) {
        await backup.writeAsBytes(
            dpapiProtect(utf8.encode(jsonEncode({
              for (final key in prefs.getKeys()) key: prefs.get(key),
            }))),
            flush: true);
      }
      final old = Map<String, dynamic>.from(payload['preferences'] as Map);
      final previous =
          jsonDecode(old.remove(AddonStore.storageKey) as String) as List;
      final current =
          jsonDecode(prefs.getString(AddonStore.storageKey) ?? '[]') as List;
      final merged = mergeLegacyAddons(current, previous);
      if (!await prefs.setString(AddonStore.storageKey, jsonEncode(merged))) {
        throw const FileSystemException('Add-on import could not be saved');
      }
      for (final entry in old.entries) {
        // Existing choices, including false, blank and empty lists, win.
        if (prefs.containsKey(entry.key)) continue;
        final value = entry.value;
        final saved = switch (value) {
          String v => await prefs.setString(entry.key, v),
          bool v => await prefs.setBool(entry.key, v),
          int v => await prefs.setInt(entry.key, v),
          double v => await prefs.setDouble(entry.key, v),
          List v => await prefs.setStringList(entry.key, v.cast<String>()),
          _ => throw const FormatException('Preference type'),
        };
        if (!saved) throw const FileSystemException('Preference import failed');
      }
      await ProfileStorage.readGuest(() async {
        final tables = Map<String, dynamic>.from(payload['tables'] as Map);
        final destinations = <String, Future<Database>>{
          'movie_bookmark_table': MovieDatabaseController().database,
          'tv_bookmark_table': TVDatabaseController().database,
          'recently_watched_movies_table':
              RecentlyWatchedMoviesController().database,
          'recently_watched_tv_shows_table':
              RecentlyWatchedEpisodeController().database,
          'wellness_sessions': WellnessDatabaseController.instance.database,
        };
        for (final entry in destinations.entries) {
          final db = await entry.value;
          final rows = tables[entry.key] as List? ?? [];
          await db.transaction((tx) async {
            for (final raw in rows) {
              final row = Map<String, Object?>.from(raw as Map);
              if (entry.key == 'wellness_sessions') row['owner_id'] = 'guest';
              if (row.containsKey('synced')) row['synced'] = 0;
              if (entry.key.endsWith('_bookmark_table')) {
                final edits = await tx.query('azonne_bookmark_journal',
                    columns: ['id'], where: 'id = ?', whereArgs: [row['id']]);
                if (edits.isNotEmpty) continue; // Includes newer deletions.
              }
              await tx.insert(entry.key, row,
                  conflictAlgorithm: ConflictAlgorithm.ignore);
            }
          });
        }
        await WellnessDatabaseController.instance
            .rebuildDailySummaries('guest');
      });
      // Local recognition configuration stays local. Never overwrite new setup.
      final local = File('${dirs.databases}/local_files_settings.json');
      if (!await local.exists() && payload['localSettings'] is Map) {
        await local.writeAsString(jsonEncode(payload['localSettings']),
            flush: true);
      }
      final secrets = File('${dirs.databases}/ai_secrets.bin');
      if (!await secrets.exists() && payload['aiSecrets'] is String) {
        await secrets.writeAsBytes(base64Decode(payload['aiSecrets'] as String),
            flush: true);
      }
      if (!await prefs.setBool(marker, true))
        throw const FileSystemException('Import marker failed');
    } catch (_) {
      // Payload stays available for an idempotent retry. Never log private URLs.
      debugPrint(
          '[AZonne] Previous installation import incomplete; retry on next start.');
    }
  }
}
