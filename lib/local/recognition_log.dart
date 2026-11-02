// 4.8.1: what recognition did, file by file, on the PC: every AI call
// (provider, model, purpose, HTTP status, a shortened error body), the
// TMDB look-ups of an AI answer and the outcome. Never a key or a token:
// every line goes through [redactSecrets] first.
//
// <userdata>\logs\local-recognition.log (portable) or <app support>\logs.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../desktop/portable.dart';

final _secretPatterns = <RegExp>[
  RegExp(r'Bearer\s+[A-Za-z0-9._\-~+/=]+', caseSensitive: false),
  RegExp(r'\bsk-[A-Za-z0-9_\-]{8,}'),
  RegExp(r'\bxai-[A-Za-z0-9_\-]{8,}'),
  RegExp(r'\beyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{4,}\.[A-Za-z0-9_\-]*'),
  RegExp(
      r'("?(?:api[_-]?key|access_token|refresh_token|id_token|x-api-key|authorization|code_verifier|client_secret)"?\s*[:=]\s*)("[^"]*"|[^\s,&}]+)',
      caseSensitive: false),
];

/// Removes anything that looks like a key or token.
String redactSecrets(String s) {
  var out = s;
  for (final p in _secretPatterns) {
    out = out.replaceAllMapped(p, (m) {
      if (m.groupCount >= 2 && m.group(1) != null) return '${m.group(1)}***';
      return '***';
    });
  }
  return out;
}

/// [s] on one line and at most [max] characters.
String shortBody(String s, [int max = 300]) {
  final one = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  return one.length > max ? '${one.substring(0, max)}…' : one;
}

class RecognitionLog {
  RecognitionLog._();
  static final RecognitionLog instance = RecognitionLog._();

  /// Tests: lines are collected here instead of a file.
  @visibleForTesting
  List<String>? debugLines;

  static bool get enabled =>
      !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

  static const rotateAt = 2 << 20;

  IOSink? _sink;
  final List<String> _pending = <String>[];
  bool _opening = false;
  String? path;

  void log(String message) {
    final line = '${_stamp(DateTime.now())} ${redactSecrets(message)}';
    final test = debugLines;
    if (test != null) {
      test.add(line);
      return;
    }
    if (!enabled) return;
    debugPrint('[Local] $message');
    final sink = _sink;
    if (sink == null) {
      if (_pending.length < 1000) _pending.add(line);
      unawaited(_open());
      return;
    }
    sink.writeln(line);
  }

  static String _two(int v) => v.toString().padLeft(2, '0');
  static String _stamp(DateTime t) =>
      '${t.year}-${_two(t.month)}-${_two(t.day)} ${_two(t.hour)}:'
      '${_two(t.minute)}:${_two(t.second)}.'
      '${t.millisecond.toString().padLeft(3, '0')}';

  Future<void> _open() async {
    if (_opening || _sink != null) return;
    _opening = true;
    try {
      final root = PortableDirs.current?.root ??
          (await getApplicationSupportDirectory()).path;
      final dir = Directory('$root${Platform.pathSeparator}logs');
      await dir.create(recursive: true);
      final file =
          File('${dir.path}${Platform.pathSeparator}local-recognition.log');
      if (await file.exists() && await file.length() > rotateAt) {
        await file.rename('${file.path}.1');
      }
      path = file.path;
      final sink = file.openWrite(mode: FileMode.append);
      for (final l in _pending) {
        sink.writeln(l);
      }
      _pending.clear();
      _sink = sink;
    } catch (e) {
      debugPrint('[Local] recognition log unavailable: $e');
      _pending.clear();
    } finally {
      _opening = false;
    }
  }
}
