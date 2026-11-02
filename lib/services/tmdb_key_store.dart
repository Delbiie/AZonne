import 'package:http/http.dart' as http;
import 'dart:convert';
import 'dart:io';
import '../desktop/dpapi.dart';
import '../desktop/portable.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/api_constants.dart';

/// Keeps the TMDB key working offline and lets the user bring their own.
///
/// The Remote Config key is cached on every successful fetch so the next
/// launch has it before (or without) the network; a user key, when set, wins
/// over both the remote and the bundled one.
class TmdbKeyStore {
  TmdbKeyStore._();

  static const cachedRemoteKey = 'pro.tmdb.remoteKey';
  static const userKey = 'pro.tmdb.userKey';

  /// Private installation configuration is never part of a distributable build.
  /// Existing explicit user/cached/bundled configuration keeps precedence.
  static Future<void> restorePrivateConfiguration() async {
    if (TMDB_API_KEY.trim().isNotEmpty) return;
    final support = PortableDirs.current?.support;
    if (support == null) return;
    try {
      final file = File('$support${Platform.pathSeparator}azonne-metadata.bin');
      if (!await file.exists()) return;
      final value =
          jsonDecode(utf8.decode(dpapiUnprotect(await file.readAsBytes())));
      if (value is Map && value['tmdbApiKey'] is String) {
        TMDB_API_KEY = value['tmdbApiKey'] as String;
      }
    } catch (_) {
      // A different Windows user must supply their own configuration.
    }
  }

  /// Applies the cached remote key and the user key to [TMDB_API_KEY].
  static void restore(SharedPreferences prefs) {
    final cached = normalizeTmdbKey(prefs.getString(cachedRemoteKey));
    if (cached != null) TMDB_API_KEY = cached;
    userTmdbApiKey = prefs.getString(userKey);
  }

  /// Records a freshly fetched remote key and applies it.
  static Future<void> cacheRemote(SharedPreferences prefs, String key) async {
    final trimmed = normalizeTmdbKey(key);
    if (trimmed == null) return;
    TMDB_API_KEY = trimmed;
    if (prefs.getString(cachedRemoteKey) != trimmed) {
      await prefs.setString(cachedRemoteKey, trimmed);
    }
  }

  /// Sets (or, with a blank value, clears) the user's own key.
  static Future<void> setUserKey(SharedPreferences prefs, String? key) async {
    final trimmed = normalizeTmdbKey(key) ?? '';
    userTmdbApiKey = trimmed;
    if (trimmed.isEmpty) {
      await prefs.remove(userKey);
    } else {
      await prefs.setString(userKey, trimmed);
    }
  }

  /// True when TMDB accepts [key] as a v3 API key.
  static Future<bool> validate(String key, {http.Client? client}) async {
    final trimmed = normalizeTmdbKey(key);
    if (trimmed == null) return false;
    final c = client ?? http.Client();
    try {
      final uri = Uri.parse('$TMDB_API_BASE_URL/configuration'
          '?api_key=${Uri.encodeQueryComponent(trimmed)}');
      final res = await c.get(uri).timeout(const Duration(seconds: 10));
      return res.statusCode == 200;
    } catch (_) {
      return false;
    } finally {
      if (client == null) c.close();
    }
  }
}
