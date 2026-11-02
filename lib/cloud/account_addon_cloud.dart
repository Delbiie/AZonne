import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../addons/addon_sync_merge.dart';
import '../services/addon_sync_service.dart' show AddonCloud;
import 'account_documents.dart';
import 'azonne_account.dart';

/// One private document per configured add-on, shared by viewers of an account.
class AccountAddonCloud implements AddonCloud {
  final documents = AccountDocuments();
  void _owner(String uid) {
    if (uid != AzonneAccount.instance.userId)
      throw StateError('Account changed');
  }

  @override
  Future<List<Map<String, dynamic>>> fetch(String uid) async {
    _owner(uid);
    final rows = await documents.list('addons/');
    _owner(uid);
    return [
      for (final row in rows) Map<String, dynamic>.from(row['data'] as Map),
    ];
  }

  @override
  Future<void> write(String uid, List<AddonSyncRecord> records) async {
    for (final record in records) {
      _owner(uid);
      final path = 'addons/${sha256.convert(utf8.encode(record.key))}';
      await documents.merge(path, (remote) {
        final stamp = (remote?['updatedAtUtc'] as num?)?.toInt() ?? -1;
        return stamp >= record.updatedAt ? null : record.toCloud();
      });
    }
  }

  @override
  Future<void> deleteAll(String uid) async {
    final rows = await fetch(uid);
    final now = DateTime.now().millisecondsSinceEpoch;
    await write(uid, [
      for (final row in rows)
        AddonSyncRecord.tombstone(
          row['key'] as String,
          now > ((row['updatedAtUtc'] as num?)?.toInt() ?? 0)
              ? now
              : ((row['updatedAtUtc'] as num?)?.toInt() ?? 0) + 1,
        ),
    ]);
  }
}
