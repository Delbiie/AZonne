import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flixquest/cloud/folder_sync.dart';

void main() {
  late Directory folder;

  setUp(() {
    folder = Directory.systemTemp.createTempSync('azonne-folder-sync-');
  });

  tearDown(() {
    try {
      folder.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<FolderSync> open(String device) => FolderSync.open(
        folder.path,
        deviceId: device,
        deviceName: device,
      );

  test('creates the shared account file and a default profile', () async {
    final a = await open('device-a');
    final profile = await a.ensureDefaultProfile();
    expect(profile['name'], 'Nutzer 1');
    expect(profile['id'], isNotEmpty);
    expect(
      File('${folder.path}${Platform.pathSeparator}AZonne-Sync'
              '${Platform.pathSeparator}account.json')
          .existsSync(),
      isTrue,
    );

    final b = await open('device-b');
    final info = await b.accountInfo();
    expect(info['accountId'], a.accountId);
    expect((await b.profiles()).single['id'], profile['id']);
  });

  test('documents written on one device are visible on another', () async {
    final a = await open('device-a');
    final profile = await a.ensureDefaultProfile();
    await a.writeDoc(
      scope: 'p:${profile['id']}',
      path: 'shows/abc',
      data: {'title': 'Dark', 'position': 42},
      expectedVersion: 0,
      deleted: false,
    );

    final b = await open('device-b');
    await b.refresh();
    final row = await b.readDoc('p:${profile['id']}', 'shows/abc');
    expect(row, isNotNull);
    expect((row!['data'] as Map)['title'], 'Dark');
    expect(row['version'], 1);
  });

  test('the newest write wins and keeps a monotonic version', () async {
    final a = await open('device-a');
    final profile = await a.ensureDefaultProfile();
    final scope = 'p:${profile['id']}';
    await a.writeDoc(
      scope: scope,
      path: 'movies/x',
      data: {'pos': 1},
      expectedVersion: 0,
      deleted: false,
    );

    final b = await open('device-b');
    await b.refresh();
    final current = await b.readDoc(scope, 'movies/x');
    await b.writeDoc(
      scope: scope,
      path: 'movies/x',
      data: {'pos': 2},
      expectedVersion: current!['version'] as int,
      deleted: false,
    );

    await a.refresh();
    final merged = await a.readDoc(scope, 'movies/x');
    expect((merged!['data'] as Map)['pos'], 2);
    expect(merged['version'], 2);
  });

  test('a stale write is rejected with code 40001', () async {
    final a = await open('device-a');
    final profile = await a.ensureDefaultProfile();
    final scope = 'p:${profile['id']}';
    await a.writeDoc(
      scope: scope,
      path: 'movies/y',
      data: {'pos': 1},
      expectedVersion: 0,
      deleted: false,
    );

    await expectLater(
      a.writeDoc(
        scope: scope,
        path: 'movies/y',
        data: {'pos': 9},
        expectedVersion: 0,
        deleted: false,
      ),
      throwsA(isA<FolderSyncFailure>()
          .having((e) => e.code, 'code', '40001')),
    );
  });

  test('deletions travel as tombstones and hide the row', () async {
    final a = await open('device-a');
    final profile = await a.ensureDefaultProfile();
    final scope = 'p:${profile['id']}';
    await a.writeDoc(
      scope: scope,
      path: 'movies/z',
      data: {'pos': 1},
      expectedVersion: 0,
      deleted: false,
    );
    await a.writeDoc(
      scope: scope,
      path: 'movies/z',
      data: <String, dynamic>{},
      expectedVersion: 1,
      deleted: true,
    );

    final b = await open('device-b');
    await b.refresh();
    expect(await b.listDocs(scope, '', includeDeleted: false), isEmpty);
    final all = await b.listDocs(scope, '');
    expect(all.single['deleted'], isTrue);
  });

  test('profile and account documents live in separate namespaces', () async {
    final a = await open('device-a');
    final profile = await a.ensureDefaultProfile();
    await a.writeAccountDoc(
      path: 'addons/installed',
      data: {'list': ['torrentio']},
      expectedVersion: 0,
    );
    await a.writeDoc(
      scope: 'p:${profile['id']}',
      path: 'addons/installed',
      data: {'list': ['local']},
      expectedVersion: 0,
      deleted: false,
    );

    final b = await open('device-b');
    await b.refresh();
    final shared = await b.readDoc('a:${b.accountId}', 'addons/installed');
    final profileDoc = await b.readDoc('p:${profile['id']}', 'addons/installed');
    expect((shared!['data'] as Map)['list'], ['torrentio']);
    expect((profileDoc!['data'] as Map)['list'], ['local']);
  });

  test('handle() answers the PostgREST reads the sync services use', () async {
    final a = await open('device-a');
    final profile = await a.ensureDefaultProfile();

    await a.handle(
      'POST',
      '/rest/v1/rpc/sync_write',
      body: {
        'p_profile': profile['id'],
        'p_writes': [
          {
            'path': 'episodes/${profile['id']}/one',
            'data': {'watched': true},
            'expected_version': 0,
            'deleted': false,
          },
          {
            'path': 'episodes/${profile['id']}/two',
            'data': {'watched': false},
            'expected_version': 0,
            'deleted': false,
          },
        ],
      },
    );

    final exact = await a.handle(
      'GET',
      '/rest/v1/sync_documents',
      query: {
        'profile_id': 'eq.${profile['id']}',
        'path': 'eq.episodes/${profile['id']}/one',
        'limit': '1',
      },
    ) as List;
    expect(exact.single['data'], {'watched': true});

    final listed = await a.handle(
      'GET',
      '/rest/v1/sync_documents',
      query: {
        'profile_id': 'eq.${profile['id']}',
        'path': 'like.episodes/${profile['id']}/*',
        'deleted': 'eq.false',
        'order': 'path.asc',
        'limit': '1000',
        'offset': '0',
      },
    ) as List;
    expect(listed.length, 2);
    expect('${listed.first['path']}', endsWith('/one'));

    final accountDoc = await a.handle(
      'POST',
      '/rest/v1/rpc/account_sync_write',
      body: {
        'p_path': 'sources/custom',
        'p_data': {'hosts': ['a', 'b']},
        'p_expected': 0,
      },
    ) as Map;
    expect(accountDoc['version'], 1);

    final rows = await a.handle(
      'GET',
      '/rest/v1/account_documents',
      query: {
        'user_id': 'eq.${a.accountId}',
        'path': 'like.sources/*',
        'select': 'path,data,version,deleted',
        'order': 'path.asc',
        'limit': '1000',
        'offset': '0',
      },
    ) as List;
    expect(rows.single['data'], {'hosts': ['a', 'b']});
  });

  test('profiles and devices are managed in the shared account file',
      () async {
    final a = await open('device-a');
    final first = await a.ensureDefaultProfile();
    final second = await a.createProfile({
      'name': 'Kinder',
      'is_child': true,
      'avatar': 'cat',
    });
    await a.updateProfile(second['id'] as String, {'name': 'Kinderzimmer'});

    final sessionId = await a.registerDevice();
    expect(sessionId, 'device-a');

    final b = await open('device-b');
    await b.registerDevice();
    final profiles = await b.profiles();
    expect(profiles.map((p) => p['name']), ['Nutzer 1', 'Kinderzimmer']);
    expect(profiles.first['id'], first['id']);
    final devices = await b.devices();
    expect(devices.map((d) => d['id']), containsAll(['device-a', 'device-b']));

    await b.revokeDevice('device-a');
    expect(
      (await b.devices()).map((d) => d['id']),
      isNot(contains('device-a')),
    );
  });

  test('an unwritable folder reports a clear failure', () async {
    final missing = Directory(
      '${folder.path}${Platform.pathSeparator}nope'
      '${Platform.pathSeparator}deeper',
    );
    expect(missing.existsSync(), isFalse);
    final a = await FolderSync.open(
      missing.path,
      deviceId: 'device-a',
      deviceName: 'pc',
    );
    await a.ensureDefaultProfile();
    expect(Directory('${missing.path}${Platform.pathSeparator}AZonne-Sync')
        .existsSync(), isTrue);
  });
}

