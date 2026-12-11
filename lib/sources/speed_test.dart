/// 4.7.0 item S: a background download speed test at app start, so stream
/// selection knows what this connection can carry before the first Play.
///
/// ~15 s against a large-file CDN (Cloudflare's speed endpoint, Hetzner
/// and OVH test files as fallbacks), a few parallel connections, the
/// first ~2 s of ramp-up thrown away, a trimmed mean of the 1 s samples.
/// The result (Mbit/s, time, network type) is stored and reused; it runs
/// again on a new session or when the network type changes. On mobile
/// data it is capped (~25 MB) or off by setting.
library;

import 'dart:async';
import 'dart:convert';

import 'package:clock/clock.dart' as clk;
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/number_format.dart';
import '../l10n/tx.dart';
import '../desktop/playback_activity.dart';
import 'bitrate.dart';
import 'playback_prefs.dart';
import 'pro_device.dart';

/// Hosts, in order; each answers a plain GET with a big body.
final speedTestHosts = <Uri Function(int bytes)>[
  (b) => Uri.parse('https://speed.cloudflare.com/__down?bytes=$b'),
  (_) => Uri.parse('https://fsn1-speed.hetzner.com/100MB.bin'),
  (_) => Uri.parse('https://proof.ovh.net/files/100Mb.dat'),
  (_) => Uri.parse('https://ash-speed.hetzner.com/100MB.bin'),
];

/// Robust average of per-second samples (Mbit/s): the first
/// [discardFirst] (TCP ramp-up) dropped, then the mean of what is left
/// after trimming the top and bottom [trim] share (a median for 1-2
/// samples). Null with nothing left.
double? robustMbps(List<double> samples,
    {int discardFirst = 2, double trim = .2}) {
  final s = <double>[
    for (final v in samples.skip(discardFirst))
      if (v.isFinite && v >= 0) v,
  ]..sort();
  if (s.isEmpty) return null;
  if (s.length < 3) {
    return s.length == 1 ? s.first : (s.first + s.last) / 2;
  }
  final cut = (s.length * trim).floor();
  final kept = s.sublist(cut, s.length - cut);
  return kept.reduce((a, b) => a + b) / kept.length;
}

class SpeedTestResult {
  const SpeedTestResult({
    required this.mbps,
    required this.at,
    required this.networkType,
    this.bytes = 0,
    this.capped = false,
  });

  final double mbps;
  final DateTime at;
  final String networkType;
  final int bytes;

  /// Stopped at the mobile-data byte cap.
  final bool capped;

  int get kbps => (mbps * 1000).round();

  Map<String, Object?> toJson() => <String, Object?>{
        'mbps': mbps,
        'at': at.toIso8601String(),
        'net': networkType,
        'bytes': bytes,
        'capped': capped,
      };

  static SpeedTestResult? fromJson(Object? j) {
    if (j is! Map) return null;
    final m = j['mbps'];
    final at = DateTime.tryParse('${j['at']}');
    if (m is! num || !(m > 0) || at == null) return null;
    return SpeedTestResult(
      mbps: m.toDouble(),
      at: at,
      networkType: '${j['net'] ?? 'unknown'}',
      bytes: (j['bytes'] as num?)?.toInt() ?? 0,
      capped: j['capped'] == true,
    );
  }
}

/// One measurement.
class SpeedTest {
  SpeedTest({
    http.Client Function()? client,
    this.duration = const Duration(seconds: 15),
    this.connections = 4,
    this.maxBytes,
    this.sampleEvery = const Duration(seconds: 1),
    List<Uri Function(int bytes)>? hosts,
  })  : _client = client ?? http.Client.new,
        hosts = hosts ?? speedTestHosts;

  final http.Client Function() _client;
  final Duration duration;
  final int connections;
  final int? maxBytes;
  final Duration sampleEvery;
  final List<Uri Function(int bytes)> hosts;

  /// Per-request body; connections that finish start another.
  static const chunkBytes = 50 * 1000 * 1000;

  /// Mbit/s per [sampleEvery], for tests.
  final List<double> samples = <double>[];

  int _bytes = 0;
  int _host = 0;
  bool _stop = false;
  bool _cancelled = false;
  Completer<void>? _done;

  /// Ends the run at once; [run] returns null.
  void cancel() {
    _cancelled = true;
    _stop = true;
    final d = _done;
    if (d != null && !d.isCompleted) d.complete();
  }

  Future<double?> run() async {
    final client = _client();
    final done = _done = Completer<void>();
    var last = 0;
    final watch = Stopwatch()..start();
    void finish() {
      _stop = true;
      if (!done.isCompleted) done.complete();
    }

    final tick = Timer.periodic(sampleEvery, (_) {
      final n = _bytes - last;
      last = _bytes;
      samples.add(n * 8 / 1e6 / (sampleEvery.inMicroseconds / 1e6));
      if (watch.elapsed >= duration) finish();
    });
    final cap = maxBytes;
    Future<void> worker() async {
      while (!_stop && _host < hosts.length) {
        final host = _host;
        final want = cap ?? chunkBytes;
        try {
          final res = await client
              .send(http.Request('GET', hosts[host](want)))
              .timeout(const Duration(seconds: 6));
          if (res.statusCode != 200) {
            throw http.ClientException('HTTP ${res.statusCode}');
          }
          await for (final chunk in res.stream) {
            _bytes += chunk.length;
            if (cap != null && _bytes >= cap) finish();
            if (_stop) break;
          }
        } catch (_) {
          if (_stop) break;
          // This host is out: the next, for every connection.
          if (_host == host) _host++;
        }
      }
      if (_host >= hosts.length) finish();
    }

    final workers = <Future<void>>[
      for (var i = 0; i < connections; i++) worker(),
    ];
    await done.future;
    tick.cancel();
    final secs = watch.elapsedMicroseconds / 1e6;
    client.close();
    await Future.wait(workers)
        .timeout(const Duration(seconds: 2), onTimeout: () => const <void>[]);
    if (_cancelled || _bytes < 256 * 1024) return null;
    // A capped run on a fast link can end before any steady sample: the
    // plain average then (a floor; ramp-up included).
    return robustMbps(samples) ?? _bytes * 8 / 1e6 / secs;
  }

  int get bytes => _bytes;
}

/// Runs the test in the background and keeps the latest result.
class SpeedTestService {
  SpeedTestService({
    PlaybackPrefs? prefs,
    NetworkMeter? meter,
    Future<NetworkInfo> Function()? network,
    SpeedTest Function({int? maxBytes})? factory,
  })  : _prefs = prefs ?? PlaybackPrefs.instance,
        _meter = meter ?? NetworkMeter.instance,
        _network = network ?? ProDevice.instance.network,
        _factory =
            factory ?? (({int? maxBytes}) => SpeedTest(maxBytes: maxBytes));

  static SpeedTestService instance = SpeedTestService();

  static const _key = 'fq_speed_test_v1';

  /// Cap on mobile data.
  static const mobileMaxBytes = 25 * 1000 * 1000;

  final PlaybackPrefs _prefs;
  final NetworkMeter _meter;
  final Future<NetworkInfo> Function() _network;
  final SpeedTest Function({int? maxBytes}) _factory;

  final ValueNotifier<SpeedTestResult?> result =
      ValueNotifier<SpeedTestResult?>(null);
  final ValueNotifier<bool> running = ValueNotifier<bool>(false);

  final DateTime _session = clk.clock.now();
  String? _lastType;
  bool _loaded = false;
  Timer? _poll;
  SpeedTest? _current;
  int _busy = 0;

  /// Playback is starting or running: a test in flight is dropped (it
  /// would steal bandwidth and measure wrong) and none starts until
  /// [idle].
  void busy() {
    _busy++;
    _current?.cancel();
  }

  void idle() {
    if (_busy > 0) _busy--;
  }

  /// The stored result (from an earlier start) and the meter baseline.
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final sp = await SharedPreferences.getInstance();
      final raw = sp.getString(_key);
      if (raw != null) result.value = SpeedTestResult.fromJson(jsonDecode(raw));
    } catch (_) {}
    _prefs.addListener(apply);
    apply();
  }

  /// Puts the result into the meter (or takes it out when the limit is
  /// off).
  void apply() {
    final r = result.value;
    _meter.baselineKbps =
        _prefs.limitQualityToConnection && r != null ? r.kbps : null;
  }

  /// Whether a new test is due on [net].
  bool due(NetworkInfo net) {
    final r = result.value;
    if (r == null) return true;
    if (r.at.isBefore(_session)) return true;
    return r.networkType != net.type;
  }

  /// After the first frame: runs when due, low priority (in the
  /// background; never awaited by the UI). Then watches for a network
  /// type change every [pollEvery].
  Future<void> start({
    Duration delay = const Duration(seconds: 3),
    Duration pollEvery = const Duration(minutes: 1),
  }) async {
    await load();
    await Future<void>.delayed(delay);
    await maybeRun();
    _poll ??= Timer.periodic(pollEvery, (_) => unawaited(maybeRun()));
  }

  void stop() {
    _poll?.cancel();
    _poll = null;
  }

  /// Runs if due (or [force]); null when skipped or failed.
  Future<SpeedTestResult?> maybeRun({bool force = false}) async {
    // Measuring the line downloads megabytes at full speed; not while a
    // video is playing. The test runs on the next idle minute instead.
    if (!force && PlaybackActivity.playing) return null;
    if (running.value || _busy > 0) return null;
    await load();
    await _prefs.ensureLoaded();
    final net = await _network();
    if (net.type == 'none') return null;
    final changed = _lastType != null && _lastType != net.type;
    _lastType = net.type;
    if (!force && !changed && !due(net)) return null;
    final mobile = net.isMobileData;
    if (mobile && !_prefs.speedTestOnMobile && !force) return null;
    running.value = true;
    try {
      final t = _current = _factory(maxBytes: mobile ? mobileMaxBytes : null);
      final mbps = await t.run();
      if (mbps == null) return null;
      final r = SpeedTestResult(
        mbps: mbps,
        at: clk.clock.now(),
        networkType: net.type,
        bytes: t.bytes,
        capped: mobile,
      );
      result.value = r;
      apply();
      try {
        final sp = await SharedPreferences.getInstance();
        await sp.setString(_key, jsonEncode(r.toJson()));
      } catch (_) {}
      return r;
    } catch (_) {
      return null;
    } finally {
      _current = null;
      running.value = false;
    }
  }

  @visibleForTesting
  void resetForTest() {
    stop();
    result.value = null;
    running.value = false;
    _lastType = null;
    _loaded = false;
    _busy = 0;
    _current = null;
    _prefs.removeListener(apply);
    _meter.baselineKbps = null;
  }
}

/// "Measured speed: 48.2 Mbit/s (20:14)"; the day too when not today.
String speedTestLabel(SpeedTestResult? r, {DateTime? now}) {
  if (r == null) return tx('Not measured yet');
  final n = now ?? clk.clock.now();
  final t = r.at.toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  final hm = '${two(t.hour)}:${two(t.minute)}';
  final sameDay = t.year == n.year && t.month == n.month && t.day == n.day;
  final when = sameDay ? hm : '${t.day}.${t.month}. $hm';
  final m = r.mbps;
  final v = m >= 100 ? m.round().toString() : m.toLocalFixed(1);
  return tx('Measured speed: {0} Mbit/s ({1})', [v, when]);
}
