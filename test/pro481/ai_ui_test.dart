// 4.8.1 S2 UI: "Mit KI erkennen" for all unmatched / unsure files, the
// per-file action, the AI error banner and the progress texts.
import 'dart:io';

import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/local/ai/ai_provider.dart';
import 'package:flixquest/local/local_library.dart';
import 'package:flixquest/local/local_resolver.dart';
import 'package:flixquest/local/local_services.dart';
import 'package:flixquest/local/local_settings.dart';
import 'package:flixquest/local/recognition_queue.dart';
import 'package:flixquest/local/recognizer.dart';
import 'package:flixquest/local/ui/local_files_screen.dart';
import 'package:flixquest/local/ui/recognition_status.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ai_open_test.dart' show Ai, Frames, Probe, Tmdb, inception;

void main() {
  late Directory tmp;
  late LocalLibrary lib;
  late String path;

  setUp(() async {
    debugIsDesktopOverride = true;
    tmp = await Directory.systemTemp.createTemp('fq_aiui');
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
    LocalResolver.instance = LocalResolver(LocalLibrary.instance);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  RecognitionQueue queue(Ai ai) => RecognitionQueue(
      lib,
      () => Recognizer(
          tmdb: Tmdb(),
          probe: Probe(const Duration(seconds: 634)),
          frames: Frames(),
          ai: ai,
          // 4.8.1: no real .nfo IO inside the widget test's fake zone.
          readText: (_) async => null)
        ..log = (_) {},
      aiMinInterval: Duration.zero);

  Widget screen(RecognitionQueue q) => MaterialApp(
          home: LocalFilesScreen(
        library: lib,
        settings: LocalSettings(path: '${tmp.path}/settings.json'),
        tmdb: Tmdb(),
        queue: q,
        pickFiles: () async => const <String>[],
      ));

  void big(WidgetTester t) {
    t.view.physicalSize = const Size(1400, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  testWidgets(
      '"Recognise all with AI" runs the AI; an auth error shows a banner',
      (t) async {
    big(t);
    final ai = Ai(open: [
      classifyAiError(401, '{"error":{"code":"invalid_user","message":"x"}}')
    ]);
    final q = queue(ai);
    expect(LocalServices.aiCandidates(lib.files), [path]);
    await t.pumpWidget(screen(q));
    await t.pumpAndSettle();
    final all = find.byKey(const ValueKey<String>('local-ai-all'));
    expect(all, findsOneWidget);
    expect(find.text('Recognise 1 unmatched or unsure files with AI'),
        findsOneWidget);
    await t.tap(all);
    await t.runAsync(() => q.idle());
    await t.pumpAndSettle();
    expect(ai.openCalls, 1);
    expect(
        find.byKey(const ValueKey<String>('local-ai-error')), findsOneWidget);
    expect(
        find.text(
            'The AI sign-in or key was refused. Sign in again or check the key.'),
        findsOneWidget);
    await t.tap(find.byKey(const ValueKey<String>('local-ai-error-dismiss')));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('local-ai-error')), findsNothing);
  });

  testWidgets('"Recognise with AI" in the file sheet assigns the AI match',
      (t) async {
    big(t);
    final ai = Ai(open: [inception]);
    final q = queue(ai);
    await t.pumpWidget(screen(q));
    await t.pumpAndSettle();
    await t.tap(find.text('ddqwdwq.webm'));
    await t.pumpAndSettle();
    await t.tap(find.text('Recognise with AI'));
    await t.pumpAndSettle();
    await t.runAsync(() => q.idle());
    await t.pumpAndSettle();
    expect(ai.openCalls, greaterThanOrEqualTo(2));
    expect(lib.file(path)!.match?.tmdbId, 27205);
    expect(LocalServices.aiCandidates(lib.files), isEmpty);
    expect(find.byKey(const ValueKey<String>('local-ai-all')), findsNothing);
  });

  test('stage texts and error headlines', () {
    expect(
        recognitionStageText(const RecognitionProgress(RecognitionStage.frames,
            frame: 3, maxFrames: 20)),
        'Frame 3/20 – AI is checking…');
    expect(
        aiErrorHeadline(
            classifyAiError(404, '{"error":{"code":"model_not_found"}}')),
        startsWith('The AI model was not found'));
    expect(
        aiErrorHeadline(
            classifyAiError(429, '{"error":{"code":"usage_limit_exceeded"}}')),
        'The AI usage limit is reached.');
  });
}
