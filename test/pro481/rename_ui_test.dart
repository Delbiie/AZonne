// 4.8.1 S4: the naming settings (switches, preview) and "Rückgängig" in
// the file sheet and for the last run.
import 'dart:io';

import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/local/ai/oauth.dart';
import 'package:flixquest/local/ai/secret_store.dart';
import 'package:flixquest/local/local_library.dart';
import 'package:flixquest/local/local_models.dart';
import 'package:flixquest/local/local_renamer.dart';
import 'package:flixquest/local/local_resolver.dart';
import 'package:flixquest/local/local_settings.dart';
import 'package:flixquest/local/recognition_log.dart';
import 'package:flixquest/local/ui/local_ai_settings_screen.dart';
import 'package:flixquest/local/ui/local_files_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../pro480/recognition_test.dart' show FakeTmdb;

void main() {
  late Directory tmp;
  late LocalSettings settings;
  LocalLibrary? testLibrary;

  setUp(() async {
    debugIsDesktopOverride = true;
    RecognitionLog.instance.debugLines = <String>[];
    tmp = await Directory.systemTemp.createTemp('fq_renui');
    settings = LocalSettings(path: '${tmp.path}/settings.json');
  });
  tearDown(() async {
    debugIsDesktopOverride = null;
    RecognitionLog.instance.debugLines = null;
    LocalResolver.instance = LocalResolver(LocalLibrary.instance);
    testLibrary?.dispose();
    testLibrary = null;
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  void big(WidgetTester t) {
    t.view.physicalSize = const Size(1400, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  testWidgets('settings: rename on, folders off, preview follows', (t) async {
    big(t);
    expect(settings.renameFiles, isTrue);
    expect(settings.renameFolders, isFalse);
    expect(settings.writeNfo, isTrue);
    expect(settings.mkvTags, isFalse);
    final secrets = MemorySecretStore();
    await t.pumpWidget(MaterialApp(
        home: LocalAiSettingsScreen(
            settings: settings,
            secrets: secrets,
            signIn: OpenAiSignIn(store: secrets))));
    await t.pumpAndSettle();
    final group = find.byKey(const ValueKey<String>('local-naming'));
    await t.scrollUntilVisible(group, 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Die Verurteilten (1994).mkv'), findsOneWidget);
    expect(find.text('Breaking Bad (2008) - S02E03 - Bit by a Dead Bee.mkv'),
        findsOneWidget);
    await t.tap(find.descendant(
        of: find.byKey(const ValueKey<String>('local-rename-folders')),
        matching: find.byType(Switch)));
    await t.pumpAndSettle();
    expect(settings.renameFolders, isTrue);
    expect(
        find.text(
            r'Movies\Die Verurteilten (1994)\Die Verurteilten (1994).mkv'),
        findsOneWidget);
    await t.tap(find.descendant(
        of: find.byKey(const ValueKey<String>('local-rename-files')),
        matching: find.byType(Switch)));
    await t.pumpAndSettle();
    expect(settings.renameFiles, isFalse);
    expect(find.byKey(const ValueKey<String>('local-naming-preview')),
        findsNothing);
    final j = settings.toJson();
    final back = LocalSettings()..fromJson(j);
    expect((back.renameFiles, back.renameFolders, back.writeNfo, back.mkvTags),
        (false, true, true, false));
    // Older settings without the keys: the defaults.
    final old = LocalSettings()..fromJson(<String, Object?>{'v': 1});
    expect((old.renameFiles, old.renameFolders, old.writeNfo, old.mkvTags),
        (true, false, true, false));
  });

  testWidgets('file sheet and last run: undo', (t) async {
    big(t);
    late LocalLibrary lib;
    late LocalRenamer r;
    late String a, b;
    await t.runAsync(() async {
      Future<String> put(String n) async {
        final f = File('${tmp.path}/media/$n');
        await f.create(recursive: true);
        await f.writeAsBytes(List<int>.filled(4000, n.length));
        return f.path;
      }

      a = await put('hp2.mkv');
      b = await put('inc.mkv');
      lib = LocalLibrary(storePath: '${tmp.path}/lib.json', minBytes: 1);
      testLibrary = lib;
      await lib.addFiles(<String>[a, b]);
      r = LocalRenamer(
          library: lib,
          journal: RenameJournal(path: '${tmp.path}/renames.json'),
          settings: () => const RenameSettings());
      lib.assignManual(
          a,
          const LocalMatch(
              tmdbId: 672,
              type: 'movie',
              title: 'Harry Potter and the Chamber of Secrets',
              year: 2002,
              confidence: 1,
              method: MatchMethod.manual));
      lib.assignManual(
          b,
          const LocalMatch(
              tmdbId: 27205,
              type: 'movie',
              title: 'Inception',
              year: 2010,
              confidence: 1,
              method: MatchMethod.manual));
      await r.process(a);
      await r.process(b);
    });
    LocalResolver.instance = LocalResolver(lib);
    await t.pumpWidget(MaterialApp(
        home: LocalFilesScreen(
            library: lib,
            settings: settings,
            tmdb: FakeTmdb(),
            renamer: r,
            pickFiles: () async => const <String>[])));
    await t.pumpAndSettle();
    expect(find.text('Undo the 2 renames of the last run'), findsOneWidget);

    await t.tap(find.text('Inception').first);
    await t.pumpAndSettle();
    expect(find.text('Undo rename (back to "inc.mkv")'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('local-action-undo-rename')));
    for (var i = 0;
        i < 60 && r.journal.undoable(r.journal.entries.first.batch).length > 1;
        i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
    }
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    expect(File(b).existsSync(), isTrue);
    expect(find.text('Undo the 1 renames of the last run'), findsOneWidget);

    await t.tap(find.byKey(const ValueKey<String>('local-undo-batch')));
    for (var i = 0; i < 60 && r.journal.lastBatch != null; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
    }
    await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pumpAndSettle();
    expect(File(a).existsSync(), isTrue);
    expect(
        find.byKey(const ValueKey<String>('local-undo-batch')), findsNothing);
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 5));
    var flushed = false;
    lib.save().then((_) => flushed = true);
    for (var i = 0; i < 60 && !flushed; i++) {
      await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await t.pump();
    }
    expect(flushed, isTrue,
        reason: 'Drain real file IO before removing fixture');
  });
}
