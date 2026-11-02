// 4.8.1 S1: "Datei testen" in the file sheet: steps, frame, copy report.
import 'dart:io';

import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/local/file_diagnostics.dart';
import 'package:flixquest/local/local_library.dart';
import 'package:flixquest/local/local_resolver.dart';
import 'package:flixquest/local/local_services.dart';
import 'package:flixquest/local/local_settings.dart';
import 'package:flixquest/local/ui/local_files_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import '../pro480/recognition_test.dart' show FakeTmdb;

void main() {
  late Directory tmp;
  late LocalLibrary lib;
  late String path;
  final original = LocalServices.diagnoser;

  setUp(() async {
    debugIsDesktopOverride = true;
    tmp = await Directory.systemTemp.createTemp('fq_diag');
    lib = LocalLibrary(storePath: '${tmp.path}/lib.json', minBytes: 1000);
    LocalResolver.instance = LocalResolver(lib);
    final f = File('${tmp.path}/media/ddqwdwq.webm');
    await f.create(recursive: true);
    await f.writeAsBytes(List<int>.filled(4000, 1));
    path = f.path;
    await lib.ensureLoaded();
    await lib.addFiles(<String>[path]);
  });
  tearDown(() async {
    debugIsDesktopOverride = null;
    LocalServices.diagnoser = original;
    LocalResolver.instance = LocalResolver(LocalLibrary.instance);
    // The library saves 600 ms after a change (a real timer from setUp).
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  testWidgets('Test file shows the steps, the frame and copies the report',
      (t) async {
    t.view.physicalSize = const Size(1400, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final jpg =
        Uint8List.fromList(img.encodeJpg(img.Image(width: 32, height: 18)));
    String? asked;
    LocalServices.diagnoser = (p) async {
      asked = p;
      return FileDiagnosis(
          p,
          const <DiagStep>[
            DiagStep('file', DiagState.ok, '300.0 MB'),
            DiagStep('ffprobe', DiagState.ok,
                r'C:\Users\x\AppData\Local\Microsoft\WinGet\Links\ffprobe.exe'),
            DiagStep('probe (ffprobe)', DiagState.ok,
                'matroska,webm · vp9 · 1920x1080 · 634.0 s'),
            DiagStep('frame (ffmpeg)', DiagState.ok, '9000 bytes at 190 s'),
            DiagStep('play (libmpv)', DiagState.ok, 'opens'),
          ],
          frame: jpg);
    };
    String? copied;
    t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied = (call.arguments as Map)['text'] as String?;
      }
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    await t.pumpWidget(MaterialApp(
        home: LocalFilesScreen(
      library: lib,
      settings: LocalSettings(path: '${tmp.path}/settings.json'),
      tmdb: FakeTmdb(),
      pickFiles: () async => const <String>[],
    )));
    await t.pumpAndSettle();
    await t.tap(find.text('ddqwdwq.webm'));
    await t.pumpAndSettle();
    await t.tap(find.text('Test file'));
    await t.pumpAndSettle();
    expect(asked, path);
    expect(find.text('The file plays and frames can be read.'), findsOneWidget);
    expect(find.textContaining('vp9 · 1920x1080'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('diag-frame')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('diag-copy')));
    await t.pumpAndSettle();
    expect(copied, contains('OK   probe (ffprobe): matroska,webm'));
    expect(copied, startsWith(path));
    await t.tap(find.text('Close'));
    await t.pumpAndSettle();
    expect(find.text('Test file'), findsNothing);
  });

  testWidgets('a file the player cannot open says so', (t) async {
    LocalServices.diagnoser = (p) async => FileDiagnosis(p, const <DiagStep>[
          DiagStep('file', DiagState.ok, '1 MB'),
          DiagStep('probe (ffprobe)', DiagState.fail,
              'ffprobe exit 1: Invalid data'),
          DiagStep('play (libmpv)', DiagState.fail, 'no duration'),
        ]);
    await t.pumpWidget(MaterialApp(
        home: Builder(
            builder: (c) => TextButton(
                onPressed: () => showFileDiagnosis(c, path),
                child: const Text('go')))));
    await t.tap(find.text('go'));
    await t.pumpAndSettle();
    expect(find.text('The player could not open this file.'), findsOneWidget);
    expect(find.textContaining('Invalid data'), findsOneWidget);
  });
}
