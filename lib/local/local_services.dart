// 4.8.0: wires the local files library up at desktop start (Windows only;
// the Android build never calls this).
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import 'ai/oauth.dart';
import 'ai/secret_store.dart';
import 'file_diagnostics.dart';
import 'local_library.dart';
import 'files_in_use.dart';
import 'local_models.dart';
import 'local_renamer.dart';
import 'local_resolver.dart';
import 'local_settings.dart';
import 'media_probe.dart';
import 'recognition_queue.dart';
import 'recognition_log.dart';
import 'recognizer.dart';
import 'tmdb_lookup.dart';

class LocalServices {
  LocalServices._();

  static SecretStore secrets = DpapiSecretStore();
  static bool _started = false;
  static Timer? _retryTimer;

  /// mkvpropedit (MKVToolNix) when installed / next to the exe.
  static MkvTagger? mkvTagger() {
    final dir = LocalSettings.instance.ffmpegDir.trim();
    final p = ToolLocator()
        .lookup('mkvpropedit', configured: dir.isEmpty ? null : dir)
        .path;
    return p == null ? null : MkvTagger(p);
  }

  /// The probe/frame grabber: ffmpeg when found (tools\ next to the exe,
  /// the configured folder, or PATH), otherwise the bundled mpv.
  static ChainedMediaTools mediaTools() {
    final dir = LocalSettings.instance.ffmpegDir.trim();
    final ff = FfmpegTools.find(dir: dir.isEmpty ? null : dir);
    return ChainedMediaTools([if (ff != null) ff, MediaKitTools()]);
  }

  /// 4.8.1 "Datei testen": where ffmpeg/ffprobe were looked for, probe,
  /// one frame and whether libmpv opens it. Tests replace [diagnoser].
  static Future<FileDiagnosis> Function(String path) diagnoser = _diagnose;

  static Future<FileDiagnosis> _diagnose(String path) async {
    final dir = LocalSettings.instance.ffmpegDir.trim();
    final conf = dir.isEmpty ? null : dir;
    final l = ToolLocator();
    final lp = l.lookup('ffprobe', configured: conf);
    final lm = l.lookup('ffmpeg', configured: conf);
    final ff = (lp.path == null && lm.path == null)
        ? null
        : FfmpegTools(ffprobe: lp.path, ffmpeg: lm.path);
    final mpv = MediaKitTools();
    try {
      return await diagnoseFile(path,
          ffmpeg: ff,
          lookups: <ToolLookup>[lp, lm],
          mpv: mpv, playCheck: (p) async {
        final check = MediaKitTools();
        try {
          return await check.playCheck(p);
        } finally {
          await check.close();
        }
      });
    } finally {
      await mpv.close();
    }
  }

  static Future<Recognizer> recognizer() async {
    final s = LocalSettings.instance;
    final ai = await s.buildRouter(secrets, signIn: OpenAiSignIn.instance);
    final tools = mediaTools();
    return Recognizer(
        tmdb: HttpTmdbLookup(),
        probe: tools,
        frames: tools,
        ai: ai,
        settings: s.recognizer)
      ..aiOffReason = ai == null
          ? await s.aiOffReason(secrets, signIn: OpenAiSignIn.instance)
          : null;
  }

  /// 4.8.1: files the name could not place and the AI never looked at
  /// (it was off, not set up, or the run stopped early): worth a run as
  /// soon as an AI provider is usable.
  static bool waitsForAi(LocalFile f) =>
      !f.missing &&
      f.aiCalls == 0 &&
      (f.status == MatchStatus.unmatched ||
          f.status == MatchStatus.needsReview);

  /// The files "Recognise all with AI" takes: unmatched and needs-review.
  static List<String> aiCandidates(Iterable<LocalFile> files) => [
        for (final f in files)
          if (!f.missing &&
              (f.status == MatchStatus.unmatched ||
                  f.status == MatchStatus.needsReview))
            f.path
      ];

  /// "Mit KI erkennen": runs recognition (with frames and AI) again for
  /// [paths]; a remembered AI error is cleared first.
  static void recognizeWithAi(Iterable<String> paths) {
    RecognitionQueue.instance?.clearAiError();
    rerun(paths);
  }

  static Future<void> start() async {
    if (_started) return;
    _started = true;
    try {
      OpenAiSignIn.instance ??= OpenAiSignIn(
          store: secrets,
          openBrowser: (u) =>
              launchUrl(u, mode: LaunchMode.externalApplication));
      await LocalSettings.instance.load();
      final lib = LocalLibrary.instance;
      LocalResolver.instance.tmdb = HttpTmdbLookup();
      final q = RecognitionQueue.instance ??= RecognitionQueue(lib, recognizer);
      lib.onNeedsRecognition = q.enqueue;
      // 4.8.1 S4: identified files get their name, an .nfo, tags.
      final tm = HttpTmdbLookup();
      final journal = RenameJournal();
      await journal.ensureLoaded();
      final r = LocalRenamer.instance ??= LocalRenamer(
        library: lib,
        journal: journal,
        settings: () => LocalSettings.instance.rename,
        details: tm,
        inUse: FilesInUse.instance.contains,
      )..mkvFinder = mkvTagger;
      q.onRunStart = r.beginBatch;
      lib.onAssigned = (p) => unawaited(r.enqueue(p));
      lib.onScanned = () => unawaited(r.retryPending());
      _retryTimer ??= Timer.periodic(
          const Duration(minutes: 2), (_) => unawaited(r.retryPending()));
      await lib.start();
      // Files found before but never looked at (the app was closed early).
      q.enqueue(lib.files
          .where((f) =>
              f.match == null &&
              f.note == null &&
              !f.missing &&
              f.status == MatchStatus.unmatched)
          .map((f) => f.path));
      // 4.8.1: files the AI never saw ("nothing on TMDB", a garbage name,
      // AI was off) once a provider is usable now.
      final ai = await LocalSettings.instance
          .buildRouter(secrets, signIn: OpenAiSignIn.instance);
      if (ai != null) {
        final wait = lib.files.where(waitsForAi).map((f) => f.path).toList();
        if (wait.isNotEmpty) {
          RecognitionLog.instance.log(
              'start: ${wait.length} file(s) the AI has not looked at yet');
          rerun(wait);
        }
      }
    } catch (e) {
      debugPrint('[Local] start failed: $e');
    }
  }

  /// Re-run recognition for files the user picked (editor / bulk).
  static void rerun(Iterable<String> paths) {
    final q = RecognitionQueue.instance;
    if (q == null) return;
    for (final p in paths) {
      final f = LocalLibrary.instance.file(p);
      if (f == null || f.status == MatchStatus.manual) continue;
      f.note = null;
    }
    q.forget(paths);
    q.enqueue(paths);
  }
}
