import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flixquest/desktop/legacy_import.dart';
import 'package:flixquest/desktop/portable.dart';
import 'package:flixquest/desktop/dpapi.dart';
import 'package:flixquest/desktop/platform.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:flixquest/controllers/bookmark_database_controller.dart';

Map<String, dynamic> addon(String url, {bool enabled = true}) => {
      'kind': 'stremio',
      'url': url,
      'enabled': enabled,
      'installedAt': 1,
      'json': {
        'id': 'test.provider',
        'name': 'Provider',
        'version': '1.0.0',
        'resources': ['stream'],
        'types': ['movie'],
        'catalogs': []
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
      'private original manifests remain valid and preserve both configurations',
      () async {
    final path = Platform.environment['AZONNE_IMPORT_TEST_PAYLOAD'];
    if (path == null) return;
    final payload =
        jsonDecode(utf8.decode(dpapiUnprotect(await File(path).readAsBytes())))
            as Map;
    final old =
        jsonDecode((payload['preferences'] as Map)['fqpro_addons_v1'] as String)
            as List;
    final merged = mergeLegacyAddons([], old);
    expect(merged.length, old.length);
    expect(mergeLegacyAddons(merged, old), merged);
  });
  test(
      'same provider with distinct configurations survives; existing disable wins',
      () {
    final now = [addon('https://example.org/a/manifest.json', enabled: false)];
    final old = [
      addon('https://example.org/a/manifest.json'),
      addon('https://example.org/b/manifest.json')
    ];
    final merged = mergeLegacyAddons(now, old);
    expect(merged, hasLength(2));
    expect(merged.first['enabled'], false);
    expect(mergeLegacyAddons(merged, old), merged);
  });

  test('private import is additive, respects deletions and completes once',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('azonne-import-test-');
    final dirs = PortableDirs(directory.path);
    await Directory(dirs.support).create(recursive: true);
    await Directory(dirs.databases).create(recursive: true);
    PortableDirs.current = dirs;
    debugIsDesktopOverride = true;
    PathProviderPlatform.instance = portablePathProviderFor(dirs);
    await installDesktopSqlite(databasesPath: dirs.databases);
    SharedPreferences.setMockInitialValues({
      'flixquestAPIURL': 'https://current.example',
      'fqpro_addons_v1': jsonEncode(
          [addon('https://example.org/a/manifest.json', enabled: false)]),
    });
    final prefs = await SharedPreferences.getInstance();
    final db = await MovieDatabaseController().database;
    await db.insert('movie_bookmark_table', {'id': 1, 'title': 'Current'});
    await db.insert('azonne_bookmark_journal', {
      'id': 2,
      'stamp': 20,
      'operation': 'delete',
      'deleted': 1,
      'payload': '{}',
      'dirty': 1,
    });
    final payload = {
      'version': 1,
      'preferences': {
        'fqpro_addons_v1': jsonEncode([
          addon('https://example.org/a/manifest.json'),
          addon('https://example.org/b/manifest.json')
        ]),
        'flixquestAPIURL': 'https://old.example',
        'flixquestAPIInstances': ['https://old.example'],
      },
      'tables': {
        'movie_bookmark_table': [
          {'id': 1, 'title': 'Old'},
          {'id': 2, 'title': 'Deleted'},
          {'id': 3, 'title': 'Imported'},
        ]
      },
    };
    await File('${dirs.support}/azonne-legacy-import.bin')
        .writeAsBytes(dpapiProtect(utf8.encode(jsonEncode(payload))));
    await LegacyImport.run(prefs);
    expect(prefs.getBool(LegacyImport.marker), true);
    expect(prefs.getString('flixquestAPIURL'), 'https://current.example');
    expect(
        prefs.getStringList('flixquestAPIInstances'), ['https://old.example']);
    expect(
        (await db.query('movie_bookmark_table', orderBy: 'id'))
            .map((r) => r['title']),
        ['Current', 'Imported']);
    expect(jsonDecode(prefs.getString('fqpro_addons_v1')!), hasLength(2));
    await db.delete('movie_bookmark_table', where: 'id = 3');
    await LegacyImport.run(prefs);
    expect(await db.query('movie_bookmark_table'), hasLength(1));
    // SQLite handles are shared by application controllers. The fixture stays
    // in the workspace's temp folder until the test process has released them.
    PortableDirs.current = null;
  });
}
