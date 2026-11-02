// AZonne desktop: FlutterFire over REST, driven through the same
// app-facing APIs the app uses (FirebaseAuth.instance, FirebaseFirestore).
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cloud_firestore_platform_interface/cloud_firestore_platform_interface.dart'
    show FieldValueFactoryPlatform, FirebaseFirestorePlatform;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart'
    show FirebaseAuthPlatform;
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_core_platform_interface/firebase_core_platform_interface.dart'
    show FirebasePlatform;
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:firebase_remote_config_platform_interface/firebase_remote_config_platform_interface.dart'
    show FirebaseRemoteConfigPlatform;
import 'package:flixquest/cloud/rest_auth.dart';
import 'package:flixquest/cloud/rest_core.dart';
import 'package:flixquest/cloud/rest_firestore.dart';
import 'package:flixquest/cloud/rest_http.dart';
import 'package:flixquest/cloud/rest_remote_config.dart';
import 'package:flixquest/addons/addon_sync_merge.dart';
import 'package:flixquest/services/addon_sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class FakeGoogle {
  final List<http.Request> requests = [];
  final Map<String, Map<String, Object?>> docs = {}; // path -> fields json
  int refreshes = 0;
  int tokenSerial = 1;
  String password = 'secret1';

  String get root => 'projects/demo/databases/(default)/documents';

  Future<http.Response> handle(http.Request r) async {
    requests.add(r);
    final u = r.url;
    Map body() => r.body.isEmpty ? {} : jsonDecode(r.body) as Map;
    http.Response json(Object o, [int code = 200]) =>
        http.Response(jsonEncode(o), code,
            headers: {'content-type': 'application/json'});
    http.Response err(int code, String msg, [String? status]) => json({
          'error': {
            'code': code,
            'message': msg,
            if (status != null) 'status': status
          }
        }, code);

    if (u.host == 'identitytoolkit.googleapis.com') {
      final m = u.path.split(':').last;
      final b = body();
      switch (m) {
        case 'signInWithPassword':
          if (b['email'] != 'win@example.com') {
            return err(400, 'INVALID_LOGIN_CREDENTIALS');
          }
          if (b['password'] != password) return err(400, 'INVALID_PASSWORD');
          return json({
            'localId': 'uid1',
            'email': 'win@example.com',
            'idToken': 'id${tokenSerial++}',
            'refreshToken': 'r1',
            'expiresIn': '3600',
          });
        case 'signUp':
          if ((b['password'] as String? ?? 'x').length < 6) {
            return err(400,
                'WEAK_PASSWORD : Password should be at least 6 characters');
          }
          return json({
            'localId': 'uid2',
            'email': b['email'],
            'idToken': 'new',
            'refreshToken': 'r2',
            'expiresIn': '3600',
          });
        case 'lookup':
          return json({
            'users': [
              {
                'localId': 'uid1',
                'email': 'win@example.com',
                'emailVerified': true,
                'displayName': 'Winston',
                'createdAt': '1700000000000',
                'lastLoginAt': '1760000000000',
                'providerUserInfo': [
                  {'providerId': 'password'}
                ],
              }
            ]
          });
        case 'update':
          if (b['password'] != null) password = b['password'] as String;
          return json({
            'localId': 'uid1',
            'email': b['email'] ?? 'win@example.com',
            'displayName': b['displayName'],
            'idToken': 'upd',
            'refreshToken': 'r3',
            'expiresIn': '3600',
          });
        case 'sendOobCode':
          return json({'email': b['email'] ?? 'win@example.com'});
        case 'delete':
          return json({});
      }
    }
    if (u.host == 'securetoken.googleapis.com') {
      refreshes++;
      if (!r.body.contains('refresh_token=')) return err(400, 'MISSING');
      return json({
        'id_token': 'refreshed$refreshes',
        'refresh_token': 'r9',
        'expires_in': '3600',
        'user_id': 'uid1',
      });
    }
    if (u.host == 'firestore.googleapis.com') {
      final p = Uri.decodeComponent(u.path.substring('/v1/'.length));
      if (p.endsWith(':commit')) {
        for (final w in (body()['writes'] as List)) {
          w as Map;
          if (w['delete'] != null) {
            docs.remove((w['delete'] as String).split('/documents/').last);
            continue;
          }
          final upd = w['update'] as Map;
          final path = (upd['name'] as String).split('/documents/').last;
          final mask = (w['updateMask'] as Map?)?['fieldPaths'] as List?;
          final pre = w['currentDocument'] as Map?;
          if (pre?['exists'] == true && !docs.containsKey(path)) {
            return err(404, 'No document to update', 'NOT_FOUND');
          }
          final fields = Map<String, Object?>.from(upd['fields'] as Map);
          if (mask == null) {
            docs[path] = fields;
          } else {
            final cur = docs.putIfAbsent(path, () => {});
            for (final f in mask) {
              final top = (f as String).split('.').first;
              if (fields.containsKey(top)) {
                cur[top] = fields[top];
              } else {
                cur.remove(top);
              }
            }
          }
          for (final t in (w['updateTransforms'] as List? ?? const [])) {
            docs[path]![(t as Map)['fieldPath'] as String] = {
              'timestampValue': '2026-10-18T00:00:00.123456789Z'
            };
          }
        }
        return json({'writeResults': []});
      }
      if (p.endsWith(':beginTransaction')) return json({'transaction': 'tx1'});
      if (p.endsWith(':rollback')) return json({});
      if (p.endsWith(':runQuery')) {
        final q = body()['structuredQuery'] as Map;
        final coll = ((q['from'] as List).first as Map)['collectionId'];
        final parent = p.substring(0, p.length - ':runQuery'.length);
        final prefix = parent == root
            ? '$coll/'
            : '${parent.split('/documents/').last}/$coll/';
        final out = [
          for (final e in docs.entries)
            if (e.key.startsWith(prefix) &&
                !e.key.substring(prefix.length).contains('/'))
              {
                'document': {
                  'name': '$root/${e.key}',
                  'fields': e.value,
                  'updateTime': '2026-10-18T00:00:00Z'
                },
                'readTime': 'x'
              }
        ];
        final limit = q['limit'] as int?;
        return json([
          ...(limit == null ? out : out.take(limit)),
          if (out.isEmpty) {'readTime': 'x'}
        ]);
      }
      final path = p.split('/documents/').last;
      final d = docs[path];
      if (d == null) return err(404, 'not found', 'NOT_FOUND');
      return json({
        'name': '$root/$path',
        'fields': d,
        'updateTime': '2026-10-18T00:00:00Z'
      });
    }
    if (u.host == 'firebaseremoteconfig.googleapis.com') {
      return json({
        'state': 'UPDATE',
        'entries': {'tmdb_api_key': 'abc', 'enable_stream': 'true'}
      });
    }
    return http.Response('unexpected ${r.url}', 500);
  }
}

late FakeGoogle google;
late MemoryAuthSessionStore store;

void main() {
  setUpAll(() async {
    google = FakeGoogle();
    store = MemoryAuthSessionStore();
    final client = RestClient(client: MockClient(google.handle));
    FirebasePlatform.instance = RestFirebase(const FirebaseOptions(
      apiKey: 'KEY',
      appId: '1:296:android:abc',
      projectId: 'demo',
      messagingSenderId: '296',
    ));
    FirebaseAuthPlatform.instance =
        RestFirebaseAuth.registry(storeFor: (_) => store, client: client);
    FieldValueFactoryPlatform.instance = RestFieldValueFactory();
    FirebaseFirestorePlatform.instance = RestFirestore(client: client);
    FirebaseRemoteConfigPlatform.instance = RestRemoteConfig(client: client);
    await Firebase.initializeApp();
  });

  group('auth', () {
    test('wrong credentials map to the codes the login screen handles',
        () async {
      await expectLater(
        FirebaseAuth.instance
            .signInWithEmailAndPassword(email: 'x@y.z', password: 'a'),
        throwsA(isA<FirebaseAuthException>()
            .having((e) => e.code, 'code', 'invalid-credential')),
      );
      await expectLater(
        FirebaseAuth.instance
            .createUserWithEmailAndPassword(email: 'n@y.z', password: '123'),
        throwsA(isA<FirebaseAuthException>()
            .having((e) => e.code, 'code', 'weak-password')
            .having((e) => e.message, 'message', contains('6 characters'))),
      );
      expect(FirebaseAuth.instance.currentUser, isNull);
    });

    test('sign in fills the user, stores the session, emits auth state',
        () async {
      final states = <String?>[];
      final sub = FirebaseAuth.instance
          .authStateChanges()
          .listen((u) => states.add(u?.uid));
      final cred = await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: 'win@example.com', password: 'secret1');
      final u = cred.user!;
      expect(u.uid, 'uid1');
      expect(u.email, 'win@example.com');
      expect(u.emailVerified, isTrue);
      expect(u.displayName, 'Winston');
      expect(u.isAnonymous, isFalse);
      expect(u.metadata.creationTime!.year, 2023);
      expect(u.providerData.single.providerId, 'password');
      expect(FirebaseAuth.instance.currentUser!.uid, 'uid1');
      expect(store.value!.refreshToken, 'r1');
      await Future<void>.delayed(Duration.zero);
      expect(states, [null, 'uid1']);
      await sub.cancel();
    });

    test('an expired token is refreshed once for concurrent callers', () async {
      store.value = store.value!.copyWith(
          expiresAt: DateTime.now().subtract(const Duration(minutes: 1)));
      await RestFirebaseAuth.restoreFor('[DEFAULT]');
      final before = google.refreshes;
      final tokens = await Future.wait([
        FirebaseAuth.instance.currentUser!.getIdToken(),
        FirebaseAuth.instance.currentUser!.getIdToken(),
      ]);
      expect(google.refreshes, before + 1);
      expect(tokens.toSet().single, startsWith('refreshed'));
      expect(store.value!.refreshToken, 'r9');
    });

    test('password change and reauthentication', () async {
      final user = FirebaseAuth.instance.currentUser!;
      await user.reauthenticateWithCredential(EmailAuthProvider.credential(
          email: 'win@example.com', password: 'secret1'));
      await user.updatePassword('secret2');
      expect(google.password, 'secret2');
      await expectLater(
        FirebaseAuth.instance.currentUser!.reauthenticateWithCredential(
            EmailAuthProvider.credential(
                email: 'win@example.com', password: 'secret1')),
        throwsA(isA<FirebaseAuthException>()
            .having((e) => e.code, 'code', 'wrong-password')),
      );
      await FirebaseAuth.instance.currentUser!
          .verifyBeforeUpdateEmail('new@example.com');
      final oob = google.requests.last;
      expect(jsonDecode(oob.body)['requestType'], 'VERIFY_AND_CHANGE_EMAIL');
      expect(jsonDecode(oob.body)['newEmail'], 'new@example.com');
    });
  });

  group('firestore', () {
    FirebaseFirestore db() => FirebaseFirestore.instance;

    test('set, get, merge, update and delete a document', () async {
      final ref = db().collection('bookmarks-v2.0').doc('uid1');
      expect((await ref.get()).exists, isFalse);
      await ref.set({
        'movies': [
          {'id': 603, 'title': 'The Matrix', 'rating': 8.7}
        ],
        'tvShows': <Object>[],
        'createdAt': FieldValue.serverTimestamp(),
      });
      final auth = google.requests.last.headers['Authorization'];
      expect(auth, startsWith('Bearer '));
      var snap = await ref.get();
      expect(snap.exists, isTrue);
      expect(snap.data()!['movies'], [
        {'id': 603, 'title': 'The Matrix', 'rating': 8.7}
      ]);
      expect(snap.get('createdAt'), isA<Timestamp>());
      expect((snap.get('createdAt') as Timestamp).nanoseconds, 123456789);

      await ref.set({'note': 'hi'}, SetOptions(merge: true));
      final commit = jsonDecode(google.requests.last.body) as Map;
      expect(((commit['writes'] as List).single as Map)['updateMask'], {
        'fieldPaths': ['note']
      });
      snap = await ref.get();
      expect(snap.data()!.keys, containsAll(['movies', 'note', 'createdAt']));

      await ref.update({
        'tvShows': [1, 2]
      });
      snap = await ref.get();
      expect(snap.get('tvShows'), [1, 2]);
      await expectLater(
        db().collection('bookmarks-v2.0').doc('nobody').update({'a': 1}),
        throwsA(isA<FirebaseException>()
            .having((e) => e.code, 'code', 'not-found')),
      );
      await ref.delete();
      expect((await ref.get()).exists, isFalse);
    });

    test('add-on sync lives in the bookmarks document, bookmarks untouched',
        () async {
      final ref = db().collection('bookmarks-v2.0').doc('uid1');
      await ref.set({
        'movies': [
          {'id': 603}
        ],
        'tvShows': <Object>[],
      });
      final cloud = FirestoreAddonCloud(db());
      final big = <String, dynamic>{
        'id': 'big',
        'catalogs': [
          for (var i = 0; i < 200; i++) {'id': 'c$i', 'type': 'movie'}
        ],
      };
      final rec = AddonSyncRecord(
        key: 'stremio:https://big.example/manifest.json',
        kind: 'stremio',
        updatedAt: 5,
        url: 'https://big.example/manifest.json',
        manifest: big,
        enabled: true,
        order: 0,
      );
      await cloud.write('uid1', [rec]);
      final commit = jsonDecode(google.requests.last.body) as Map;
      final w = (commit['writes'] as List).single as Map;
      expect((w['update'] as Map)['name'],
          endsWith('/documents/bookmarks-v2.0/uid1'));
      final mask = (w['updateMask'] as Map)['fieldPaths'] as List;
      expect(mask.single, startsWith('proAddons.'));
      expect(mask.single, contains(FirestoreAddonCloud.docId(rec.key)));
      final snap = await ref.get();
      expect(snap.data()!['movies'], [
        {'id': 603}
      ]);
      final back = await cloud.fetch('uid1');
      final r = AddonSyncRecord.fromCloud(back.single)!;
      expect(r.manifest, big);
      expect(back.single['manifestGz'], isNull);
      await cloud.deleteAll('uid1');
      expect((await ref.get()).data()!.containsKey('proAddons'), isFalse);
      expect((await ref.get()).data()!['movies'], isNotEmpty);
      // An account that never synced: nothing to remove, no error.
      await cloud.deleteAll('nobody');
      expect(await cloud.fetch('nobody'), isEmpty);
    });

    test('batch writes into sub-collections and queries them', () async {
      final col = db()
          .collection('recently-watched-v1')
          .doc('uid1')
          .collection('movies');
      final batch = db().batch();
      for (var i = 0; i < 3; i++) {
        batch.set(col.doc('$i'), {'id': i, 'deletedAtUtc': i},
            SetOptions(merge: true));
      }
      await batch.commit();
      final all = await col.get();
      expect(all.docs.map((d) => d.id), ['0', '1', '2']);
      expect(
          all.docs.first.reference.path, 'recently-watched-v1/uid1/movies/0');
      final q = col
          .where('deletedAtUtc', isGreaterThan: 0)
          .where('deletedAtUtc', isLessThan: 99)
          .limit(450);
      await q.get();
      final sent = jsonDecode(google.requests.last.body)['structuredQuery'];
      expect(sent['from'], [
        {'collectionId': 'movies'}
      ]);
      expect(sent['limit'], 450);
      final filters = sent['where']['compositeFilter']['filters'] as List;
      expect(filters.map((f) => f['fieldFilter']['op']),
          ['GREATER_THAN', 'LESS_THAN']);
      expect(google.requests.last.url.path,
          contains('/documents/recently-watched-v1/uid1:runQuery'));
      final empty = await db().collection('nothing').get();
      expect(empty.docs, isEmpty);
    });

    test('transaction reads then writes with the transaction id', () async {
      await db().runTransaction((t) async {
        final ref = db().collection('usernames').doc('winston');
        final s = await t.get(ref);
        expect(s.exists, isFalse);
        t.set(ref, {'uid': 'uid1'});
      });
      final commit = jsonDecode(google.requests.last.body) as Map;
      expect(commit['transaction'], 'tx1');
      expect(google.docs['usernames/winston'], isNotNull);
    });

    test('document snapshots emit now and after a local write', () async {
      final ref = db().collection('users').doc('uid1');
      await ref.set({'name': 'Win'});
      final seen = <String?>[];
      final sub = ref.snapshots().listen((s) => seen.add(s.data()?['name']));
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await ref.update({'name': 'Winston'});
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await sub.cancel();
      expect(seen, ['Win', 'Winston']);
    });
  });

  group('codec', () {
    test('values round-trip', () async {
      await Firebase.initializeApp();
      final f = FirebaseFirestorePlatform.instance as RestFirestore;
      final v = {
        'i': 9007199254740991,
        'd': 1.5,
        'nan': double.nan,
        's': 'ü',
        'b': false,
        'n': null,
        'l': [
          1,
          'a',
          {'x': true}
        ],
        't': Timestamp(1760000000, 42),
      };
      final back = f.decodeValue(f.encodeValue(v)) as Map;
      expect(back['i'], 9007199254740991);
      expect(back['d'], 1.5);
      expect((back['nan'] as double).isNaN, isTrue);
      expect(back['l'], [
        1,
        'a',
        {'x': true}
      ]);
      expect((back['t'] as Timestamp).nanoseconds, 42);
      expect(encodeFieldPath(['a', 'b c', 'd`e']), r'a.`b c`.`d\`e`');
    });
  });

  group('remote config', () {
    test('fetch, activate and read values with sources', () async {
      final rc = FirebaseRemoteConfig.instance;
      await rc.setDefaults({'enable_stream': false, 'other': 'x'});
      expect(rc.getValue('enable_stream').source, ValueSource.valueDefault);
      expect(await rc.fetchAndActivate(), isTrue);
      expect(rc.lastFetchStatus, RemoteConfigFetchStatus.success);
      expect(rc.getString('tmdb_api_key'), 'abc');
      expect(rc.getBool('enable_stream'), isTrue);
      expect(rc.getValue('enable_stream').source, ValueSource.valueRemote);
      expect(rc.getValue('other').asString(), 'x');
      expect(rc.getValue('missing').source, ValueSource.valueStatic);
    });
  });

  test('sign out clears the stored session', () async {
    await FirebaseAuth.instance.signOut();
    expect(FirebaseAuth.instance.currentUser, isNull);
    expect(store.value, isNull);
  });
}
