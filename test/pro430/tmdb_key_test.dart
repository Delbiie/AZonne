import 'package:flixquest/constants/api_constants.dart';
import 'package:flixquest/services/tmdb_key_store.dart';
import 'package:flixquest/sources/ui/tmdb_key_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:io';
import 'dart:convert';
import 'package:flixquest/desktop/dpapi.dart';
import 'package:flixquest/desktop/portable.dart';

void main() {
  setUp(() {
    dotenv.testLoad(fileInput: 'TMDB_API_KEY=bundled');
    TMDB_API_KEY = '';
    userTmdbApiKey = null;
  });

  test('user key beats the cached remote key, which beats the bundled one',
      () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    expect(TMDB_API_KEY, 'bundled');
    await TmdbKeyStore.cacheRemote(prefs, ' remote ');
    expect(TMDB_API_KEY, 'remote');
    await TmdbKeyStore.setUserKey(prefs, 'mine');
    expect(TMDB_API_KEY, 'mine');

    // A fresh launch restores both from prefs, before any fetch.
    TMDB_API_KEY = '';
    userTmdbApiKey = null;
    TmdbKeyStore.restore(prefs);
    expect(TMDB_API_KEY, 'mine');
    await TmdbKeyStore.setUserKey(prefs, '  ');
    expect(TMDB_API_KEY, 'remote');
    expect(prefs.getString(TmdbKeyStore.userKey), isNull);
  });

  test('validate asks TMDB /configuration with the key', () async {
    final client = MockClient((req) async {
      expect(req.url.path, '/3/configuration');
      return http.Response(
          '{}', req.url.queryParameters['api_key'] == 'good' ? 200 : 401);
    });
    expect(await TmdbKeyStore.validate('good', client: client), isTrue);
    expect(await TmdbKeyStore.validate('bad', client: client), isFalse);
    expect(await TmdbKeyStore.validate('', client: client), isFalse);
  });

  test(
      'quoted empty dotenv values do not mask private installation credentials',
      () async {
    dotenv.testLoad(fileInput: 'TMDB_API_KEY=""');
    expect(TMDB_API_KEY, isEmpty);
    final root = await Directory.systemTemp.createTemp('azonne-key-test-');
    final dirs = PortableDirs(root.path);
    await Directory(dirs.support).create(recursive: true);
    PortableDirs.current = dirs;
    await File('${dirs.support}/azonne-metadata.bin').writeAsBytes(
      dpapiProtect(utf8.encode(jsonEncode({'tmdbApiKey': 'private-test-key'}))),
    );
    await TmdbKeyStore.restorePrivateConfiguration();
    expect(TMDB_API_KEY, 'private-test-key');
    userTmdbApiKey = 'explicit-user-key';
    await TmdbKeyStore.restorePrivateConfiguration();
    expect(TMDB_API_KEY, 'explicit-user-key');
    userTmdbApiKey = null;
    PortableDirs.current = null;
    await root.delete(recursive: true);
  });

  test('quote wrappers and whitespace normalize without inventing credentials',
      () {
    for (final value in ['', '  ', '""', "''", '"  "', "'  '"]) {
      expect(normalizeTmdbKey(value), isNull);
    }
    expect(normalizeTmdbKey(' "test-key" '), 'test-key');
    expect(normalizeTmdbKey('test-key'), 'test-key');
  });

  testWidgets('the tile saves a key TMDB accepts and rejects one it does not',
      (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final client = MockClient((req) async => http.Response(
        '{}', req.url.queryParameters['api_key'] == 'abcd1234' ? 200 : 401));
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: TmdbKeyTile(client: client))));
    expect(find.text('Lokale Metadaten-Konfiguration aktiv'), findsOneWidget);

    await tester.tap(find.text('TMDB API key'));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('tmdb-key-field')), 'nope');
    await tester.runAsync(() async {
      await tester.tap(find.text('Save'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.text('TMDB did not accept this key'), findsOneWidget);

    await tester.enterText(
        find.byKey(const ValueKey('tmdb-key-field')), 'abcd1234');
    await tester.runAsync(() async {
      await tester.tap(find.text('Save'));
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await tester.pumpAndSettle();
    expect(find.text('Using your key (…1234)'), findsOneWidget);
    expect(TMDB_API_KEY, 'abcd1234');
  });
}
