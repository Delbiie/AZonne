// AI provider secrets (API keys, sign-in tokens) for the local files
// library: one JSON map, encrypted with Windows DPAPI for the current user,
// in app support\databases\ai_secrets.bin. Never logged, never synced,
// never in settings exports.
import 'dart:convert';
import 'dart:io';

import '../../desktop/db_path.dart';
import '../../desktop/dpapi.dart';

abstract class SecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String? value);
}

class DpapiSecretStore implements SecretStore {
  DpapiSecretStore({this.path});
  final String? path;
  Map<String, String>? _cache;

  Future<File> _file() async =>
      File(path ?? await localDatabasePath('ai_secrets.bin'));

  Future<Map<String, String>> _load() async {
    final c = _cache;
    if (c != null) return c;
    final m = <String, String>{};
    try {
      final f = await _file();
      if (await f.exists()) {
        final plain = utf8.decode(dpapiUnprotect(await f.readAsBytes()));
        final j = jsonDecode(plain);
        if (j is Map) {
          for (final e in j.entries) {
            if (e.value is String) m['${e.key}'] = e.value as String;
          }
        }
      }
    } catch (_) {
      // Another Windows user or PC: the secrets can't be read; sign in again.
    }
    return _cache = m;
  }

  @override
  Future<String?> read(String key) async => (await _load())[key];

  @override
  Future<void> write(String key, String? value) async {
    final m = await _load();
    if (value == null || value.isEmpty) {
      m.remove(key);
    } else {
      m[key] = value;
    }
    final f = await _file();
    await f.parent.create(recursive: true);
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsBytes(dpapiProtect(utf8.encode(jsonEncode(m))));
    await tmp.rename(f.path);
  }
}

/// For tests.
class MemorySecretStore implements SecretStore {
  final Map<String, String> values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String? value) async {
    if (value == null || value.isEmpty) {
      values.remove(key);
    } else {
      values[key] = value;
    }
  }
}
