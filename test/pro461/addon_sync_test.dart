import 'dart:convert';

import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/addon_sync_merge.dart';
import 'package:flixquest/services/addon_sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> manifest(String id) => <String, dynamic>{
      'id': id,
      'name': id,
      'version': '1.0.0',
      'description': '',
      'resources': <Object>['stream'],
      'types': <Object>['movie'],
      'catalogs': <Object>[],
    };

InstalledAddon stremio(String id, {String? url, AddonSetup? setup}) =>
    InstalledAddon(
      kind: AddonKind.stremio,
      json: manifest(id),
      url: url ?? 'https://$id.example/manifest.json',
      setup: setup,
    );

AddonSyncRecord rec(String key,
        {int at = 1, bool enabled = true, int order = 0, bool deleted = false}) =>
    deleted
        ? AddonSyncRecord.tombstone(key, at)
        : AddonSyncRecord(
            key: key,
            kind: 'stremio',
            url: key.substring('stremio:'.length),
            manifest: manifest(key),
            enabled: enabled,
            order: order,
            updatedAt: at,
          );

/// The AZonne account's documents, shared by both "devices".
class FakeCloud implements AddonCloud {
  /// uid -> the user's `bookmarks-v2.0/{uid}` document, laid out exactly as
  /// FirestoreAddonCloud writes it (bookmarks next to the `proAddons` map).
  final Map<String, Map<String, dynamic>> users =
      <String, Map<String, dynamic>>{};
  bool offline = false;
  int fetches = 0;
  int writes = 0;

  Map<String, dynamic> _docOf(String uid) => users.putIfAbsent(
      uid,
      () => <String, dynamic>{
            'movies': <Object>[
              <String, dynamic>{'id': 550}
            ],
            'tvShows': <Object>[],
          });

  @override
  Future<List<Map<String, dynamic>>> fetch(String uid) async {
    if (offline) throw StateError('offline');
    fetches++;
    // Through a JSON round trip, like a real read.
    return FirestoreAddonCloud.recordsOf(
        jsonDecode(jsonEncode(_docOf(uid))) as Map<String, dynamic>);
  }

  @override
  Future<void> write(String uid, List<AddonSyncRecord> records) async {
    if (offline) throw StateError('offline');
    writes++;
    final w = FirestoreAddonCloud.writeOf(records);
    final doc = _docOf(uid);
    final into = (doc[FirestoreAddonCloud.field] as Map<String, dynamic>?) ??
        <String, dynamic>{};
    final entries = w.data[FirestoreAddonCloud.field] as Map<String, dynamic>;
    // mergeFields: exactly proAddons.<id> is replaced, nothing else touched.
    for (final fp in w.mask) {
      expect(fp.components.first, FirestoreAddonCloud.field);
      final id = fp.components[1];
      into[id] = entries[id];
    }
    doc[FirestoreAddonCloud.field] = into;
  }

  @override
  Future<void> deleteAll(String uid) async =>
      users[uid]?.remove(FirestoreAddonCloud.field);

  Map<String, dynamic>? doc(String uid, String key) {
    final raw = (_docOf(uid)[FirestoreAddonCloud.field]
        as Map<String, dynamic>?)?[FirestoreAddonCloud.docId(key)];
    if (raw == null) return null;
    return FirestoreAddonCloud.recordsOf(<String, dynamic>{
      FirestoreAddonCloud.field: <String, dynamic>{'x': raw}
    }).first;
  }
}

class Device {
  Device(this.name, this.cloud, this.clock);
  final String name;
  final FakeCloud cloud;
  final int Function() clock;
  final AddonStore store = AddonStore(MemoryAddonStorage(),
      secrets: MemorySecretStore());
  final MemoryAddonSyncPrefs prefs = MemoryAddonSyncPrefs();
  String? user = 'u1';
  late final AddonSyncService sync = AddonSyncService(
    store: store,
    cloud: cloud,
    prefs: prefs,
    uid: () => user,
    clock: clock,
    pushDelay: const Duration(hours: 1),
    pullInterval: const Duration(hours: 1),
  );

  Future<void> start() async {
    await store.load();
    await sync.init();
    await pump();
  }

  List<String> get keys => store.syncable.map((a) => a.key).toList();
}

/// Lets the store listener's async bookkeeping finish.
Future<void> pump() async {
  for (var i = 0; i < 20; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  group('mergeAddonRecords', () {
    test('union: each side gets what only the other has', () {
      final plan = mergeAddonRecords(
        local: <String, AddonSyncRecord>{'stremio:a': rec('stremio:a')},
        cloud: <String, AddonSyncRecord>{'stremio:b': rec('stremio:b')},
      );
      expect(plan.merged.keys, containsAll(<String>['stremio:a', 'stremio:b']));
      expect(plan.push, <String>{'stremio:a'});
      expect(plan.pull, <String>{'stremio:b'});
    });

    test('last write wins for config, order and on/off', () {
      final plan = mergeAddonRecords(
        local: <String, AddonSyncRecord>{
          'stremio:a': rec('stremio:a', at: 10, enabled: false),
          'stremio:b': rec('stremio:b', at: 5, order: 3),
        },
        cloud: <String, AddonSyncRecord>{
          'stremio:a': rec('stremio:a', at: 7, enabled: true),
          'stremio:b': rec('stremio:b', at: 9, order: 0),
        },
      );
      expect(plan.merged['stremio:a']!.enabled, isFalse);
      expect(plan.push, <String>{'stremio:a'});
      expect(plan.merged['stremio:b']!.order, 0);
      expect(plan.pull, <String>{'stremio:b'});
    });

    test('a newer tombstone removes; a newer install brings it back', () {
      final removed = mergeAddonRecords(
        local: <String, AddonSyncRecord>{'stremio:a': rec('stremio:a', at: 5)},
        cloud: <String, AddonSyncRecord>{
          'stremio:a': rec('stremio:a', at: 8, deleted: true)
        },
      );
      expect(removed.pull, <String>{'stremio:a'});
      expect(removed.live, isEmpty);

      final reinstalled = mergeAddonRecords(
        local: <String, AddonSyncRecord>{'stremio:a': rec('stremio:a', at: 9)},
        cloud: <String, AddonSyncRecord>{
          'stremio:a': rec('stremio:a', at: 8, deleted: true)
        },
      );
      expect(reinstalled.push, <String>{'stremio:a'});
      expect(reinstalled.live.single.key, 'stremio:a');
    });

    test('a local tombstone newer than the cloud copy is pushed', () {
      final plan = mergeAddonRecords(
        local: <String, AddonSyncRecord>{
          'stremio:a': rec('stremio:a', at: 9, deleted: true)
        },
        cloud: <String, AddonSyncRecord>{'stremio:a': rec('stremio:a', at: 4)},
      );
      expect(plan.push, <String>{'stremio:a'});
      expect(plan.live, isEmpty);
    });

    test('a cloud tombstone for something never here changes nothing', () {
      final plan = mergeAddonRecords(
        local: const <String, AddonSyncRecord>{},
        cloud: <String, AddonSyncRecord>{
          'stremio:a': rec('stremio:a', at: 4, deleted: true)
        },
      );
      expect(plan.pull, isEmpty);
      expect(plan.push, isEmpty);
    });

    test('a tie with different content goes to the cloud', () {
      final plan = mergeAddonRecords(
        local: <String, AddonSyncRecord>{
          'stremio:a': rec('stremio:a', at: 5, enabled: false)
        },
        cloud: <String, AddonSyncRecord>{'stremio:a': rec('stremio:a', at: 5)},
      );
      expect(plan.pull, <String>{'stremio:a'});
      expect(plan.push, isEmpty);
    });

    test('live records sort by place, ties by key', () {
      final list = orderedLive(<AddonSyncRecord>[
        rec('stremio:c', order: 1),
        rec('stremio:b', order: 0),
        rec('stremio:a', order: 1),
        rec('stremio:d', deleted: true),
      ]);
      expect(list.map((r) => r.key),
          <String>['stremio:b', 'stremio:a', 'stremio:c']);
    });

    test('cloud document round trip; secrets never in toString', () {
      final a = stremio('secret',
          url: 'https://x.example/eyJrZXkiOiJTRUNSRVQifQ/manifest.json',
          setup: const AddonSetup(
            baseManifestUrl: 'https://x.example/manifest.json',
            values: <String, String>{'key': 'SECRET'},
            secretKeys: <String>{'key'},
          ));
      final r = AddonSyncRecord.fromAddon(a, order: 2, updatedAt: 42);
      final back = AddonSyncRecord.fromCloud(r.toCloud())!;
      expect(back.url, a.url);
      expect(back.setup!['values'], <String, dynamic>{'key': 'SECRET'});
      expect(back.order, 2);
      expect(back.updatedAt, 42);
      expect(back.fingerprint, r.fingerprint);
      final rebuilt = back.toAddon()!;
      expect(rebuilt.key, a.key);
      expect(rebuilt.hasSecrets, isTrue);
      expect('$r', isNot(contains('SECRET')));
      expect('$r', isNot(contains('x.example')));
    });
  });

  group('AddonSyncService between Android and Windows', () {
    late FakeCloud cloud;
    late int now;
    late Device android;
    late Device windows;

    setUp(() async {
      cloud = FakeCloud();
      now = 1000000;
      int tick() => now += 1000;
      android = Device('android', cloud, tick);
      windows = Device('windows', cloud, tick);
      await android.start();
      await windows.start();
    });

    tearDown(() async {
      await android.sync.dispose();
      await windows.sync.dispose();
    });

    test('install with its config on Android shows up on Windows and back',
        () async {
      await android.store.put(stremio('torrentio',
          url: 'https://torrentio.example/lang=german|sort=qualitysize/manifest.json',
          setup: const AddonSetup(
              baseManifestUrl: 'https://torrentio.example/manifest.json',
              values: <String, String>{'lang': 'german', 'token': 'abc'},
              secretKeys: <String>{'token'})));
      await pump();
      expect(await android.sync.syncNow(), isTrue);
      expect(await windows.sync.syncNow(), isTrue);
      final w = windows.store.syncable.single;
      expect(w.url, contains('lang=german'));
      expect(w.setup!.values['token'], 'abc');
      expect(w.hasSecrets, isTrue);

      await windows.store.put(stremio('cinemeta'));
      await pump();
      await windows.sync.syncNow();
      await android.sync.syncNow();
      expect(android.keys, windows.keys);
      expect(android.keys.length, 2);
    });

    test('an add-on removed on Windows does not come back from Android',
        () async {
      await android.store.put(stremio('a'));
      await android.store.put(stremio('b'));
      await pump();
      await android.sync.syncNow();
      await windows.sync.syncNow();
      expect(windows.keys.length, 2);

      await windows.store.remove(stremio('a').key);
      await pump();
      await windows.sync.syncNow();
      await android.sync.syncNow();
      expect(android.keys, <String>[stremio('b').key]);
      // And not on the next rounds either.
      await android.sync.syncNow();
      await windows.sync.syncNow();
      expect(windows.keys, <String>[stremio('b').key]);
      expect(cloud.doc('u1', stremio('a').key)!['deleted'], isTrue);
    });

    test('reinstalling after the removal wins over the tombstone', () async {
      await android.store.put(stremio('a'));
      await pump();
      await android.sync.syncNow();
      await windows.sync.syncNow();
      await windows.store.remove(stremio('a').key);
      await pump();
      await windows.sync.syncNow();
      await android.sync.syncNow();
      expect(android.keys, isEmpty);
      await android.store.put(stremio('a'));
      await pump();
      await android.sync.syncNow();
      await windows.sync.syncNow();
      expect(windows.keys, <String>[stremio('a').key]);
    });

    test('conflicting offline changes: the later one wins on both', () async {
      await android.store.put(stremio('a'));
      await pump();
      await android.sync.syncNow();
      await windows.sync.syncNow();

      cloud.offline = true;
      await windows.store.setEnabled(stremio('a').key, false); // earlier
      await pump();
      await android.store.setEnabled(stremio('a').key, false);
      await pump();
      await android.store.setEnabled(stremio('a').key, true); // later
      await pump();
      expect(await windows.sync.syncNow(), isFalse);
      expect(windows.sync.statusNotifier.value, AddonSyncStatus.error);

      cloud.offline = false;
      await windows.sync.syncNow();
      await android.sync.syncNow();
      await windows.sync.syncNow();
      expect(android.store.syncable.single.enabled, isTrue);
      expect(windows.store.syncable.single.enabled, isTrue);
    });

    test('load order travels', () async {
      for (final id in <String>['a', 'b', 'c']) {
        await android.store.put(stremio(id));
      }
      await pump();
      await android.sync.syncNow();
      await windows.sync.syncNow();
      await windows.store.reorder(2, 0); // c first
      await pump();
      await windows.sync.syncNow();
      await android.sync.syncNow();
      expect(android.keys,
          <String>[stremio('c').key, stremio('a').key, stremio('b').key]);
      expect(windows.keys, android.keys);
    });

    test('a device joining the account keeps its own add-ons too', () async {
      await android.store.put(stremio('a'));
      await pump();
      await android.sync.syncNow();
      final tv = Device('tv', cloud, () => now += 1000);
      await tv.store.load();
      await tv.store.put(stremio('z'));
      await tv.sync.init();
      await tv.sync.syncNow();
      expect(tv.keys.toSet(), <String>{stremio('a').key, stremio('z').key});
      await android.sync.syncNow();
      expect(android.keys.toSet(), tv.keys.toSet());
      await tv.sync.dispose();
    });

    test('off in settings: nothing is read or written', () async {
      await android.sync.setEnabled(false);
      final before = cloud.fetches + cloud.writes;
      await android.store.put(stremio('a'));
      await pump();
      expect(await android.sync.syncNow(), isFalse);
      expect(cloud.fetches + cloud.writes, before);
      expect(android.sync.statusNotifier.value, AddonSyncStatus.off);
      // Turned back on, the change made meanwhile goes out.
      await android.sync.setEnabled(true);
      await android.sync.syncNow();
      expect(cloud.doc('u1', stremio('a').key), isNotNull);
    });

    test('signed out: status says so and nothing is sent', () async {
      android.user = null;
      expect(await android.sync.syncNow(), isFalse);
      expect(android.sync.statusNotifier.value, AddonSyncStatus.signedOut);
    });

    test('a design keeps each device\'s own on/off', () async {
      final design = InstalledAddon(
        kind: AddonKind.flixquest,
        url: 'https://looks.example/neon.json',
        json: <String, dynamic>{
          'flixquest': 1,
          'id': 'neon',
          'name': 'Neon',
          'version': '1.0.0',
          'theme': <String, dynamic>{'accent': '#ff00ff'},
        },
      );
      expect(design.lookSlot, isNotNull);
      await android.store.put(design);
      await pump();
      await android.sync.syncNow();
      await windows.sync.syncNow();
      expect(windows.store.syncable.single.key, design.key);
      // Installed on the PC but not switched on there.
      expect(windows.store.syncable.single.enabled, isFalse);
      expect(android.store.syncable.single.enabled, isTrue);
    });
  });
}
