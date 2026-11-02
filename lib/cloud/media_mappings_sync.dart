import 'dart:async';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../constants/app_constants.dart' show sharedPrefsSingleton;
import '../local/local_library.dart';
import '../local/local_models.dart';
import 'account_documents.dart';
import 'azonne_account.dart';
import 'profile_storage.dart';
import 'sync_preferences.dart';

/// Recognition metadata follows the content fingerprint, never a drive letter
/// or file path. Media, folders, renaming rules and AI credentials stay local.
class MediaMappingsSync {
  MediaMappingsSync._();
  static final instance = MediaMappingsSync._();
  final library = LocalLibrary.instance;
  bool _started = false, _applying = false, _baseline = false;
  String? _owner;
  Map<String, Map<String, Object?>?> _known = {};
  Future<void> _queue = Future<void>.value();
  String get _key => ProfileStorage.preferenceKey('azonne.media-mappings.v1',
      accountWide: true);
  Map<String, dynamic> _journal() {
    try {
      return Map<String, dynamic>.from(
          jsonDecode(sharedPrefsSingleton.getString(_key) ?? '{}') as Map);
    } catch (_) {
      return {};
    }
  }

  static String? contentKey(LocalFile file) {
    final fp = file.fingerprint;
    if (fp == null) return null;
    final parts = fp.split('-');
    if (parts.length < 3) return null;
    return sha256
        .convert(utf8.encode('${parts.first}-${parts.last}'))
        .toString();
  }

  Map<String, Map<String, Object?>?> _snapshot() => {
        for (final file in library.files)
          if (contentKey(file) case final key?)
            key: file.assigned ? file.match?.toJson() : null,
      };
  Future<T> _serial<T>(Future<T> Function() action) {
    final next = _queue.catchError((Object _) {}).then((_) => action());
    _queue = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  void start() {
    if (_started) return;
    _started = true;
    library.addListener(_changed);
    _changed();
  }

  void _changed() {
    if (_applying || !library.loaded) return;
    final owner = AzonneAccount.instance.userId;
    final next = _snapshot();
    if (!_baseline || _owner != owner) {
      _baseline = true;
      _owner = owner;
      _known = next;
      return;
    }
    final edits = <String, Map<String, Object?>?>{};
    for (final item in next.entries) {
      if (jsonEncode(item.value) != jsonEncode(_known[item.key]))
        edits[item.key] = item.value;
    }
    _known = next;
    if (owner != null && edits.isNotEmpty) unawaited(_record(edits));
  }

  Future<void> _record(Map<String, Map<String, Object?>?> edits) =>
      ProfileStorage.run(() => _serial(() async {
            final journal = _journal();
            for (final entry in edits.entries) {
              final previous =
                  (journal[entry.key] as Map?)?['stamp'] as int? ?? 0;
              final now = DateTime.now().millisecondsSinceEpoch;
              journal[entry.key] = {
                'fingerprint': entry.key,
                'match': entry.value,
                'deleted': entry.value == null,
                'stamp': now > previous ? now : previous + 1,
                'operation': azonneUuid(),
                'dirty': true
              };
            }
            await sharedPrefsSingleton.setString(_key, jsonEncode(journal));
          }));

  Future<void> importExisting() async {
    await library.ensureLoaded();
    final journal = _journal();
    await _record({
      for (final entry in _snapshot().entries)
        if (entry.value != null && !journal.containsKey(entry.key))
          entry.key: entry.value
    });
  }

  Future<void> sync() => ProfileStorage.run(() => _serial(() async {
        if (!AzonneAccount.instance.signedIn) return;
        await library.ensureLoaded();
        _changed();
        final journal = _journal();
        final documents = AccountDocuments();
        final remote = await documents.list('media-mappings/');
        for (final row in remote) {
          final record = Map<String, dynamic>.from(row['data'] as Map);
          final key = record['fingerprint'];
          if (key is! String) continue;
          final here = journal[key] as Map?;
          if (here == null || SyncedPreferences.compare(record, here) >= 0)
            journal[key] = {...record, 'dirty': false};
        }
        for (final entry in journal.entries) {
          final local = Map<String, dynamic>.from(entry.value as Map);
          if (local['dirty'] != true) continue;
          Map<String, dynamic>? winner;
          await documents.merge('media-mappings/${entry.key}', (cloud) {
            winner =
                cloud != null && SyncedPreferences.compare(cloud, local) >= 0
                    ? cloud
                    : (Map<String, dynamic>.from(local)..remove('dirty'));
            return identical(winner, cloud) ? null : winner;
          });
          if (winner != null) journal[entry.key] = {...winner!, 'dirty': false};
        }
        ProfileStorage.requireCurrent();
        await sharedPrefsSingleton.setString(_key, jsonEncode(journal));
        var changed = false;
        _applying = true;
        try {
          for (final file in library.files) {
            final record = journal[contentKey(file)] as Map?;
            if (record == null || file.status == MatchStatus.ignored) continue;
            final match = record['deleted'] == true
                ? null
                : LocalMatch.fromJson(record['match']);
            if (record['deleted'] != true && match == null) continue;
            if (jsonEncode(file.match?.toJson()) == jsonEncode(match?.toJson()))
              continue;
            file.match = match;
            file.status = match == null
                ? MatchStatus.unmatched
                : match.method == MatchMethod.manual
                    ? MatchStatus.manual
                    : MatchStatus.auto;
            changed = true;
          }
          if (changed) library.changed();
          _known = _snapshot();
        } finally {
          _applying = false;
        }
      }));
}
