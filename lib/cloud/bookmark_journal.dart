import 'dart:convert';
import 'package:sqflite/sqflite.dart';
import 'package:cloud_firestore/cloud_firestore.dart' hide Transaction;
import 'azonne_account.dart' show azonneUuid;
import 'profile_storage.dart';

/// A durable operation accompanies each bookmark mutation, including removals.
/// Tombstones are retained so an old offline installation cannot restore them.
abstract final class BookmarkJournal {
  static const journal = 'azonne_bookmark_journal';

  static Future<void> initialize(Database db) => db.execute('''
    CREATE TABLE IF NOT EXISTS $journal (
      id INTEGER PRIMARY KEY, stamp INTEGER NOT NULL, operation TEXT NOT NULL,
      deleted INTEGER NOT NULL, payload TEXT NOT NULL, dirty INTEGER NOT NULL
    )''');

  static Future<int> mutate(
    Database db,
    String table,
    int id,
    bool deleted,
    Future<int> Function(Transaction) operation,
  ) =>
      db.transaction((txn) async {
        final result = await operation(txn);
        final previous =
            await txn.query(journal, where: 'id = ?', whereArgs: [id]);
        final oldStamp = (previous.firstOrNull?['stamp'] as num?)?.toInt() ?? 0;
        final now = DateTime.now().toUtc().millisecondsSinceEpoch;
        final row = await txn.query(table, where: 'id = ?', whereArgs: [id]);
        await txn.insert(
            journal,
            {
              'id': id,
              'stamp': now > oldStamp ? now : oldStamp + 1,
              'operation': azonneUuid(),
              'deleted': deleted ? 1 : 0,
              'payload': jsonEncode(row.firstOrNull ?? {}),
              'dirty': 1,
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
        return result;
      });

  static Map<String, dynamic> _cloud(Map<String, Object?> row) => {
        'stamp': row['stamp'],
        'operation': row['operation'],
        'deleted': row['deleted'] == 1,
        'row': jsonDecode(row['payload'] as String),
      };

  static int _compare(Map a, Map b) {
    final stamp = ((a['stamp'] as num?)?.toInt() ?? 0).compareTo(
      (b['stamp'] as num?)?.toInt() ?? 0,
    );
    return stamp == 0
        ? '${a['operation'] ?? ''}'.compareTo('${b['operation'] ?? ''}')
        : stamp;
  }

  static Future<void> synchronize(
    Database db,
    String table,
    String kind,
    String profile,
  ) async {
    // Seed pre-AZonne rows once; genuine cloud edits win against legacy data.
    await db.transaction((txn) async {
      for (final row in await txn.query(table)) {
        await txn.insert(
            journal,
            {
              'id': row['id'],
              'stamp': 0,
              'operation': 'legacy',
              'deleted': 0,
              'payload': jsonEncode(row),
              'dirty': 1,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore);
      }
    });
    ProfileStorage.requireCurrent();
    final collection = FirebaseFirestore.instance
        .collection('library-v1')
        .doc(profile)
        .collection(kind);
    final remote = await collection.get();
    for (final doc in remote.docs) {
      final id = int.tryParse(doc.id);
      if (id != null) await _apply(db, table, id, doc.data());
    }
    final pending = await db.query(journal, where: 'dirty = 1');
    for (final local in pending) {
      ProfileStorage.requireCurrent();
      final id = local['id'] as int;
      final payload = _cloud(local);
      final ref = collection.doc('$id');
      final winner = await FirebaseFirestore.instance
          .runTransaction<Map<String, dynamic>>((transaction) async {
        final snapshot = await transaction.get(ref);
        final cloud = snapshot.data();
        if (cloud == null || _compare(payload, cloud) > 0) {
          transaction.set(ref, payload);
          return payload;
        }
        return cloud;
      });
      await _apply(db, table, id, winner);
    }
  }

  static Future<void> _apply(
    Database db,
    String table,
    int id,
    Map<String, dynamic> remote,
  ) =>
      db.transaction((txn) async {
        final records =
            await txn.query(journal, where: 'id = ?', whereArgs: [id]);
        final local = records.firstOrNull;
        if (local != null && _compare(_cloud(local), remote) > 0) return;
        final deleted = remote['deleted'] == true;
        final row = Map<String, Object?>.from(remote['row'] as Map? ?? {});
        if (!deleted && row['id'] != id) return;
        if (deleted) {
          await txn.delete(table, where: 'id = ?', whereArgs: [id]);
        } else {
          final columns = (await txn.rawQuery(
            'PRAGMA table_info($table)',
          ))
              .map((c) => c['name'])
              .toSet();
          row.removeWhere((key, _) => !columns.contains(key));
          await txn.insert(
            table,
            row,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        await txn.insert(
            journal,
            {
              'id': id,
              'stamp': remote['stamp'] ?? 0,
              'operation': remote['operation'] ?? '',
              'deleted': deleted ? 1 : 0,
              'payload': jsonEncode(row),
              'dirty': 0,
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      });
}
