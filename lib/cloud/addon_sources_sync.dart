import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../addons/addon_runtime.dart';
import '../addons/addon_store.dart';
import '../constants/app_constants.dart' show sharedPrefsSingleton;
import 'account_documents.dart';
import 'azonne_account.dart';
import 'profile_storage.dart';
import 'sync_preferences.dart';

/// Discovery URLs are account data too. Independent records preserve edits
/// to different sources, and removals survive an offline device reconnect.
abstract final class AddonSourcesSync {
  static String get _key => ProfileStorage.preferenceKey(
        'azonne.sources.journal.v1',
        accountWide: true,
      );
  static Map<String, dynamic> _read() {
    try {
      return Map<String, dynamic>.from(
        jsonDecode(sharedPrefsSingleton.getString(_key) ?? '{}') as Map,
      );
    } catch (_) {
      return {};
    }
  }

  static List<String> _urls(String? raw) {
    try {
      return (jsonDecode(raw ?? '[]') as List).whereType<String>().toList();
    } catch (_) {
      return [];
    }
  }

  static Future<void> _queue = Future<void>.value();
  static Future<T> _serial<T>(Future<T> Function() action) {
    final next = _queue.catchError((Object _) {}).then((_) => action());
    _queue = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  static Future<void> record(String? before, String after) =>
      ProfileStorage.run(
        () => _serial(() async {
          final old = _urls(before).toSet(), next = _urls(after).toSet();
          final journal = _read();
          for (final url in {...old, ...next}) {
            if (old.contains(url) == next.contains(url)) continue;
            final previous = (journal[url] as Map?)?['stamp'] as int? ?? 0;
            final now = DateTime.now().millisecondsSinceEpoch;
            journal[url] = {
              'url': url,
              'deleted': !next.contains(url),
              'stamp': now > previous ? now : previous + 1,
              'operation': azonneUuid(),
              'dirty': true,
            };
          }
          await sharedPrefsSingleton.setString(_key, jsonEncode(journal));
        }),
      );

  static Future<void> sync() => ProfileStorage.run(
        () => _serial(() async {
          if (!AzonneAccount.instance.signedIn) return;
          final storage = ProfileStorage.preferenceKey(
            AddonStore.sourcesKey,
            accountWide: true,
          );
          final before = sharedPrefsSingleton.getString(storage);
          final journal = _read();
          for (final url in _urls(before)) {
            journal.putIfAbsent(
              url,
              () => {
                'url': url,
                'deleted': false,
                'stamp': 0,
                'operation': 'legacy',
                'dirty': true,
              },
            );
          }
          final documents = AccountDocuments();
          final cloud = await documents.list('addon-sources/');
          for (final row in cloud) {
            final value = Map<String, dynamic>.from(row['data'] as Map);
            final url = value['url'];
            if (url is! String ||
                !['https', 'http'].contains(Uri.tryParse(url)?.scheme))
              continue;
            final local = journal[url] as Map?;
            if (local == null || SyncedPreferences.compare(value, local) >= 0)
              journal[url] = {...value, 'dirty': false};
          }
          for (final item in journal.entries) {
            final local = Map<String, dynamic>.from(item.value as Map);
            if (local['dirty'] != true) continue;
            Map<String, dynamic>? winner;
            await documents.merge(
              'addon-sources/${sha256.convert(utf8.encode(item.key))}',
              (remote) {
                winner = remote != null &&
                        SyncedPreferences.compare(remote, local) >= 0
                    ? remote
                    : (Map<String, dynamic>.from(local)..remove('dirty'));
                return identical(winner, remote) ? null : winner;
              },
            );
            if (winner != null)
              journal[item.key] = {...winner!, 'dirty': false};
          }
          ProfileStorage.requireCurrent();
          final after = jsonEncode([
            for (final record in journal.values.whereType<Map>())
              if (record['deleted'] != true) record['url'],
          ]);
          await sharedPrefsSingleton.setString(_key, jsonEncode(journal));
          if (after != before) {
            await sharedPrefsSingleton.setString(storage, after);
            await addonStore.load();
          }
        }),
      );
}
