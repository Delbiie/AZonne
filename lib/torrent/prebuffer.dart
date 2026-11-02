/// AZonne 4.7.5 item T2: how much of a torrent to download before
/// playback starts, from live measurements.
///
///   required = max(minBuffer, remaining × (1 − rate / bitrate) × safety)
///
/// in seconds of video, where `rate` is the median of the measured
/// download rates and `bitrate` the file's real average (size over
/// runtime). With rate >= bitrate only [minBuffer] is needed; with a slow
/// swarm the deficit over the whole remaining runtime is fetched up
/// front, so playback never catches up with the download.
library;

import 'dart:math' as math;

/// Median of the measured download rates (bytes/s), from cumulative byte
/// counters sampled about once a second.
class RateMeter {
  RateMeter(
      {this.keep = 12, this.minInterval = const Duration(milliseconds: 600)});

  /// How many recent intervals the median covers.
  final int keep;
  final Duration minInterval;

  final List<double> _rates = <double>[];
  DateTime? _lastAt;
  int _lastBytes = 0;
  int _firstBytes = -1;
  DateTime? _firstAt;

  /// Feeds the cumulative [bytes] counter at [now].
  void add(int bytes, DateTime now) {
    if (_lastAt == null) {
      _lastAt = now;
      _lastBytes = bytes;
      _firstBytes = bytes;
      _firstAt = now;
      return;
    }
    final dt = now.difference(_lastAt!);
    if (dt < minInterval) return;
    final r = math.max(0, bytes - _lastBytes) / (dt.inMilliseconds / 1000);
    _rates.add(r.toDouble());
    if (_rates.length > keep) _rates.removeAt(0);
    _lastAt = now;
    _lastBytes = bytes;
  }

  int get samples => _rates.length;

  /// Seconds since the first sample.
  double elapsed(DateTime now) =>
      _firstAt == null ? 0 : now.difference(_firstAt!).inMilliseconds / 1000;

  /// Bytes received since the first sample.
  int get received => _firstBytes < 0 ? 0 : _lastBytes - _firstBytes;

  /// The median rate, bytes/s (0 before two samples).
  double get median {
    if (_rates.isEmpty) return 0;
    final s = List<double>.of(_rates)..sort();
    final m = s.length ~/ 2;
    return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
  }

  /// The median of the last [n] intervals (recent trend during playback).
  double recentMedian(int n) {
    if (_rates.isEmpty) return 0;
    final s = List<double>.of(_rates.sublist(math.max(0, _rates.length - n)))
      ..sort();
    final m = s.length ~/ 2;
    return s.length.isOdd ? s[m] : (s[m - 1] + s[m]) / 2;
  }
}

/// The prebuffer decision for one file.
class PrebufferPlan {
  const PrebufferPlan({
    required this.requiredBytes,
    required this.requiredSeconds,
    required this.bitrate,
    required this.rate,
    required this.fileSize,
  });

  /// Bytes from the start (play position) that must be complete.
  final int requiredBytes;

  /// The same in seconds of video.
  final double requiredSeconds;

  /// The file's average bitrate, bytes/s.
  final double bitrate;

  /// The median measured download rate, bytes/s.
  final double rate;
  final int fileSize;

  /// The download keeps up with playback on its own.
  bool get keepsUp => rate >= bitrate;

  /// Seconds still to wait with [have] bytes ready (infinite at rate 0).
  double etaSeconds(int have) {
    final left = math.max(0, requiredBytes - have);
    if (left == 0) return 0;
    if (rate <= 0) return double.infinity;
    return left / rate;
  }

  /// 0..1 of the required buffer.
  double fraction(int have) =>
      requiredBytes <= 0 ? 1 : (have / requiredBytes).clamp(0.0, 1.0);

  @override
  String toString() =>
      'need ${(requiredBytes / 1048576).toStringAsFixed(1)} MB '
      '(${requiredSeconds.toStringAsFixed(0)} s) at '
      '${(rate / 1048576).toStringAsFixed(2)} MB/s for a '
      '${(bitrate / 1048576).toStringAsFixed(2)} MB/s file';
}

/// The plan for a file of [fileSize] bytes and [duration], with
/// [remaining] still to play (the whole film from the start, less after a
/// resume) and a measured median [rate] (bytes/s).
PrebufferPlan planPrebuffer({
  required int fileSize,
  required Duration duration,
  Duration? remaining,
  required double rate,
  Duration minBuffer = const Duration(seconds: 12),
  int minBytes = 4 << 20,
  double safety = 1.3,
}) {
  final secs = math.max(1, duration.inMilliseconds / 1000);
  final bitrate = fileSize / secs;
  final left = (remaining ?? duration).inMilliseconds / 1000;
  final deficit = bitrate <= 0 ? 0.0 : math.max(0.0, 1 - rate / bitrate);
  // 4.7.6: a download far faster than playback refills any gap at once:
  // the minimum buffer shrinks from [minBuffer] at [safety] x the
  // bitrate to half of it at 3 x (a 12 s floor at 20 MB/s for a 1.75
  // MB/s film only delayed the start).
  final ratio = bitrate <= 0 ? 0.0 : rate / bitrate;
  final fast = safety >= 3
      ? (ratio >= 3 ? 1.0 : 0.0)
      : ((ratio - safety) / (3 - safety)).clamp(0.0, 1.0);
  final floorSecs = minBuffer.inMilliseconds / 1000 * (1 - .5 * fast);
  final need = math.max(floorSecs, math.max(0.0, left) * deficit * safety);
  final bytes = math.max(minBytes.toDouble(), need * bitrate);
  return PrebufferPlan(
    requiredBytes: math.min(fileSize, bytes.ceil()),
    requiredSeconds: bitrate <= 0 ? 0 : math.min(left, bytes / bitrate),
    bitrate: bitrate,
    rate: rate,
    fileSize: fileSize,
  );
}

/// Simulated playback against a download: plays [duration] of a file of
/// [fileSize] bytes starting once [prebuffer] bytes are in, while bytes
/// arrive at [rateAt] (bytes/s as a function of wall-clock seconds).
/// Returns the stall time and the number of stalls (tests and the real
/// torrent bench use it with measured rates).
({double stalledSeconds, int stalls, double waitSeconds}) simulatePlayback({
  required int fileSize,
  required Duration duration,
  required int prebuffer,
  required double Function(double t) rateAt,
  double step = .25,
  int initialBytes = 0,
}) {
  final secs = duration.inMilliseconds / 1000;
  final bitrate = fileSize / secs;
  var t = 0.0, have = initialBytes.toDouble(), pos = 0.0;
  while (have < prebuffer && t < 36000) {
    have += rateAt(t) * step;
    t += step;
  }
  final wait = t;
  var stalled = 0.0, stalls = 0;
  var inStall = false;
  while (pos < secs && t < 360000) {
    have = math.min(fileSize.toDouble(), have + rateAt(t) * step);
    final needed = math.min(fileSize.toDouble(), (pos + step) * bitrate);
    if (have >= needed) {
      pos += step;
      inStall = false;
    } else {
      stalled += step;
      if (!inStall) stalls++;
      inStall = true;
    }
    t += step;
  }
  return (stalledSeconds: stalled, stalls: stalls, waitSeconds: wait);
}
