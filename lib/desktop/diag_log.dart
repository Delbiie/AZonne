// 4.7.9: a timestamped diagnostics log on the PC, so a freeze can be looked
// at after the fact: window resize / maximise / full screen events, window
// metrics changes, slow frames around a resize, Dart UI stalls (a periodic
// timer firing late) and the controller (raw HID start / stop / devices /
// native log lines / slow polls). Windows only; a no-op everywhere else.
//
// <userdata>\logs\window-pad.log (portable) or <app support>\logs. The
// native runner writes window-native.log next to it (window messages and a
// watchdog for the platform thread).
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';

import 'portable.dart';

class DiagLog with WidgetsBindingObserver {
  DiagLog._();
  static final DiagLog instance = DiagLog._();

  /// Tests: lines are collected here instead of a file.
  @visibleForTesting
  List<String>? debugLines;

  /// Tests: pretend to be on Windows.
  @visibleForTesting
  static bool? debugEnabledOverride;

  static bool get enabled =>
      debugEnabledOverride ??
      (!kIsWeb &&
          Platform.isWindows &&
          Platform.environment['FQ_NO_DIAG_LOG'] != '1');

  /// The bigger a log gets before it is rotated (to .1) at start-up.
  static const rotateAt = 1 << 20;

  /// Lines one session writes at most.
  static const sessionCap = 20000;

  IOSink? _sink;
  final List<String> _pending = <String>[];
  bool _started = false;
  bool _opening = false;
  int _count = 0;
  String? path;

  Timer? _stallTimer;
  final Stopwatch _stallClock = Stopwatch();
  int _lastTick = 0;
  DateTime? _lastResize;
  DateTime? _lastMetricsLog;
  int _metricsSkipped = 0;

  /// Writes one line (timestamped, local time).
  void log(String message) {
    if (!enabled) return;
    if (++_count > sessionCap) {
      if (_count == sessionCap + 1) _write('-- log cap reached --');
      return;
    }
    _write(message);
  }

  void _write(String message) {
    final line = '${_stamp(DateTime.now())} $message';
    final test = debugLines;
    if (test != null) {
      test.add(line);
      return;
    }
    final sink = _sink;
    if (sink == null) {
      if (_pending.length < 500) _pending.add(line);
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
    if (_opening || _sink != null || debugLines != null) return;
    _opening = true;
    try {
      final root = PortableDirs.current?.root ??
          (await getApplicationSupportDirectory()).path;
      final dir = Directory('$root${Platform.pathSeparator}logs');
      await dir.create(recursive: true);
      final file = File('${dir.path}${Platform.pathSeparator}window-pad.log');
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
      debugPrint('[diag] log unavailable: $e');
      _pending.clear();
    } finally {
      _opening = false;
    }
  }

  /// Starts the stall detector, frame timings and metrics logging. Call
  /// once the binding exists.
  void start({String version = ''}) {
    if (!enabled || _started) return;
    _started = true;
    final env = debugLines == null ? Platform.environment : const {};
    log('==== session start $version, FQ_NO_RAWHID=${env['FQ_NO_RAWHID'] ?? ''}'
        ', FQ_MERGED_THREADS=${env['FQ_MERGED_THREADS'] ?? ''} ====');
    final binding = WidgetsBinding.instance;
    binding.addObserver(this);
    binding.addTimingsCallback(_onTimings);
    _logMetrics(force: true);
    _stallClock.start();
    _lastTick = 0;
    _stallTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      final now = _stallClock.elapsedMilliseconds;
      final gap = now - _lastTick;
      _lastTick = now;
      // A 250 ms timer that fires a second late: the Dart thread was busy
      // (or blocked) for that long.
      if (gap > 1250) {
        log('STALL: Dart UI thread did not run for ~${gap - 250} ms'
            '${_nearResize ? ' (during/after a resize)' : ''}');
      }
    });
  }

  @visibleForTesting
  void debugReset() {
    _stallTimer?.cancel();
    _stallTimer = null;
    _stallClock
      ..stop()
      ..reset();
    if (_started) {
      WidgetsBinding.instance.removeObserver(this);
      WidgetsBinding.instance.removeTimingsCallback(_onTimings);
    }
    _started = false;
    _count = 0;
    _lastResize = null;
    _lastMetricsLog = null;
    _metricsSkipped = 0;
  }

  bool get _nearResize {
    final r = _lastResize;
    return r != null && DateTime.now().difference(r).inSeconds < 5;
  }

  /// A window event (resize, maximise, full screen, ...).
  void window(String event) {
    if (!enabled) return;
    _lastResize = DateTime.now();
    log('window: $event');
  }

  void _onTimings(List<ui.FrameTiming> timings) {
    final limit = _nearResize ? 250 : 1000;
    for (final t in timings) {
      final total = t.totalSpan.inMilliseconds;
      if (total < limit) continue;
      log('slow frame: total $total ms (build ${t.buildDuration.inMilliseconds}'
          ', raster ${t.rasterDuration.inMilliseconds} ms)');
    }
  }

  @override
  void didChangeMetrics() {
    _lastResize = DateTime.now();
    _logMetrics();
  }

  void _logMetrics({bool force = false}) {
    final now = DateTime.now();
    final last = _lastMetricsLog;
    // At most twice a second while a window edge is dragged.
    if (!force && last != null && now.difference(last).inMilliseconds < 500) {
      _metricsSkipped++;
      return;
    }
    _lastMetricsLog = now;
    final views = WidgetsBinding.instance.platformDispatcher.views;
    if (views.isEmpty) return;
    final v = views.first;
    final skipped = _metricsSkipped;
    _metricsSkipped = 0;
    log('metrics: ${v.physicalSize.width.round()}x'
        '${v.physicalSize.height.round()} px @${v.devicePixelRatio}'
        '${skipped > 0 ? ' (+$skipped changes)' : ''}');
  }
}
