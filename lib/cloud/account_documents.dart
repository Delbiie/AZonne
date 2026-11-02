import 'azonne_account.dart';
import 'profile_storage.dart';

class AccountDocuments {
  final account = AzonneAccount.instance;

  Future<List<Map<String, dynamic>>> list(String prefix) async {
    final owner = account.userId;
    final output = <Map<String, dynamic>>[];
    for (var offset = 0;; offset += 1000) {
      final rows = await account.request(
        'GET',
        '/rest/v1/account_documents',
        query: {
          'user_id': 'eq.$owner',
          'path': 'like.$prefix*',
          'select': 'path,data,version,deleted',
          'order': 'path.asc',
          'limit': '1000',
          'offset': '$offset',
        },
      ) as List;
      ProfileStorage.requireCurrent();
      if (owner != account.userId) throw StateError('Account changed');
      output.addAll(rows.map((r) => Map<String, dynamic>.from(r as Map)));
      if (rows.length < 1000) return output;
    }
  }

  Future<Map<String, dynamic>?> read(String path) async {
    final owner = account.userId;
    final rows = await account.request(
      'GET',
      '/rest/v1/account_documents',
      query: {
        'user_id': 'eq.$owner',
        'path': 'eq.$path',
        'select': 'path,data,version,deleted',
        'limit': '1',
      },
    ) as List;
    if (owner != account.userId) throw StateError('Account changed');
    return rows.isEmpty ? null : Map<String, dynamic>.from(rows.first as Map);
  }

  /// Re-read after a concurrent write and recompute the merge, never blindly
  /// retry a stale whole-document overwrite.
  Future<void> merge(
    String path,
    Map<String, dynamic>? Function(Map<String, dynamic>?) resolve,
  ) async {
    final owner = account.userId;
    for (var attempt = 0; attempt < 5; attempt++) {
      final current = await read(path);
      final next = resolve(
        current?['data'] is Map
            ? Map<String, dynamic>.from(current!['data'] as Map)
            : null,
      );
      if (next == null) return;
      ProfileStorage.requireCurrent();
      if (owner != account.userId) throw StateError('Account changed');
      try {
        await account.request(
          'POST',
          '/rest/v1/rpc/account_sync_write',
          body: {
            'p_path': path,
            'p_data': next,
            'p_expected': current?['version'] ?? 0,
          },
        );
        return;
      } on AzonneCloudException catch (e) {
        if (e.code != '40001' || attempt == 4) rethrow;
      }
    }
  }
}
