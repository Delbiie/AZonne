// 4.8.0 B2: recognition in the background, one file at a time: AI calls
// spaced out (rate limit), cancellable, with progress for the UI. A file
// whose fingerprint (size + mtime + partial hash) was recognised before
// takes that answer without asking anyone again.
import 'dart:async';

import 'package:flutter/foundation.dart';

import 'ai/ai_provider.dart';
import 'local_library.dart';
import 'local_models.dart';
import 'recognizer.dart';

class RecognitionQueue extends ChangeNotifier {
  RecognitionQueue(this.library, this.recognizer,
      {this.aiMinInterval = const Duration(milliseconds: 1500),
      DateTime Function()? now})
      : _now = now ?? DateTime.now;

  static RecognitionQueue? instance;

  final LocalLibrary library;

  /// Built fresh per run (settings may have changed).
  final FutureOr<Recognizer> Function() recognizer;
  final Duration aiMinInterval;
  final DateTime Function() _now;

  final List<String> _pending = <String>[];
  final Map<String, RecognitionResult> _byFingerprint =
      <String, RecognitionResult>{};
  CancelToken? _token;
  DateTime? _lastAi;
  Future<void>? _running;

  int total = 0;
  int done = 0;
  int aiCalls = 0;
  String? current;
  String? lastError;

  /// 4.8.1: the current file's live progress (frame i/n, best guess).
  RecognitionProgress? live;

  /// The last AI error the user has to fix (sign-in, model, limit). While
  /// set, the rest of the run goes without AI (no point in failing again
  /// for every file); cleared by [clearAiError] and every new run.
  AiError? aiError;

  void clearAiError() {
    aiError = null;
    notifyListeners();
  }

  /// 4.8.1: a new run starts (the renamer opens a new undo batch).
  void Function()? onRunStart;

  bool get busy => _running != null;
  double get progress => total == 0 ? 0 : done / total;
  List<String> get pending => List<String>.unmodifiable(_pending);

  void enqueue(Iterable<String> paths) {
    var added = false;
    for (final p in paths) {
      if (_pending.contains(p) || p == current) continue;
      _pending.add(p);
      total++;
      added = true;
    }
    if (!added) return;
    if (_running == null) {
      aiError = null; // a new run tries again
      onRunStart?.call();
    }
    notifyListeners();
    _running ??= _run().whenComplete(() {
      _running = null;
      if (_pending.isEmpty) {
        total = 0;
        done = 0;
      }
      notifyListeners();
    });
  }

  /// Drops remembered answers for [paths] (re-run asks again).
  void forget(Iterable<String> paths) {
    for (final p in paths) {
      final fp = library.file(p)?.fingerprint;
      if (fp != null) _byFingerprint.remove(contentKey(fp));
    }
  }

  /// Stops the current file and drops the rest.
  void cancel() {
    _pending.clear();
    _token?.cancel();
    total = done;
    notifyListeners();
  }

  /// Waits until the queue is empty (tests, the "scan now" button).
  Future<void> idle() async {
    while (_running != null) {
      await _running;
    }
  }

  Future<void> _throttle() async {
    final last = _lastAi;
    if (last != null) {
      final wait = last.add(aiMinInterval).difference(_now());
      if (wait > Duration.zero) await Future<void>.delayed(wait);
    }
    _lastAi = _now();
    aiCalls++;
  }

  Future<void> _run() async {
    while (_pending.isNotEmpty) {
      final path = _pending.removeAt(0);
      current = path;
      notifyListeners();
      final f = library.file(path);
      if (f != null &&
          f.status != MatchStatus.manual &&
          f.status != MatchStatus.ignored &&
          !f.missing) {
        try {
          await _one(f);
        } on RecognitionCancelled {
          // the user stopped it
        } catch (e) {
          lastError = '$e';
          debugPrint('[Local] recognition failed: $e');
        }
      }
      done++;
      current = null;
      live = null;
      notifyListeners();
    }
  }

  Future<void> _one(LocalFile f) async {
    final fp = f.fingerprint;
    final cached = fp == null ? null : _cachedFor(f, fp);
    if (cached != null) {
      library.applyRecognition(f.path, cached,
          autoThreshold: 0.9, note: 'same file as before');
      return;
    }
    final token = _token = CancelToken();
    final r = await recognizer();
    final RecognitionResult rr;
    final blocked = aiError;
    final rec = Recognizer(
      tmdb: r.tmdb,
      probe: r.probe,
      frames: r.frames,
      ai: blocked == null ? r.ai : null,
      settings: r.settings,
      beforeAiCall: _throttle,
      readText: r.readText,
    )
      ..aiOffReason =
          blocked == null ? r.aiOffReason : 'AI error: ${blocked.message}'
      ..log = r.log
      ..onProgress = (p) {
        live = p;
        notifyListeners();
      };
    try {
      rr = await rec.recognize(f, cancel: token);
    } finally {
      try {
        await r.frames?.close();
      } catch (_) {}
    }
    final pi = rr.probe;
    if (pi != null) {
      library.updateProbe(f.path,
          durationMs: pi.duration?.inMilliseconds,
          width: pi.width,
          height: pi.height,
          videoCodec: pi.videoCodec,
          audioLanguages: pi.audioLanguages);
    }
    library.applyRecognition(f.path, rr.match,
        autoThreshold: r.settings.autoThreshold,
        note: rr.note,
        aiCalls: rr.aiCalls);
    if (rr.aiError != null) aiError = rr.aiError;
    if (fp != null && rr.match != null) _byFingerprint[contentKey(fp)] = rr;
  }

  /// Fingerprints are "size-mtime-hash". Unchanged files (same size and
  /// mtime) are never re-queued by the scan; for the answer cache the
  /// content decides: size + partial hash, so a copy with a new modified
  /// time still reuses the answer.
  static String contentKey(String fp) {
    final parts = fp.split('-');
    return parts.length < 3 ? fp : '${parts.first}-${parts.last}';
  }

  LocalMatch? _cachedFor(LocalFile f, String fp) {
    final key = contentKey(fp);
    final mem = _byFingerprint[key]?.match;
    if (mem != null) return mem;
    for (final o in library.files) {
      final ofp = o.fingerprint;
      if (o.path == f.path || ofp == null || contentKey(ofp) != key) continue;
      if (o.match != null &&
          (o.status == MatchStatus.auto || o.status == MatchStatus.manual)) {
        return o.match;
      }
    }
    return null;
  }
}
