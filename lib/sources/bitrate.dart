/// Bitrate and throughput estimates for the source list and auto-pick:
/// what a stream needs (size over runtime, else a per-resolution norm) and
/// what this connection / swarm can deliver (seeders and peers, refined by
/// measured speeds), so Play picks the best stream that will not buffer.
library;

import 'dart:math' as math;

import 'source_candidate.dart';
import 'source_ranking.dart';
import 'stream_quality.dart';

import '../l10n/number_format.dart';

/// Typical video bitrates (kbit/s) by height, for (efficient codec, H.264).
const _nominal = <int, (int, int)>{
  2160: (16000, 28000),
  1440: (9000, 14000),
  1080: (5000, 8500),
  720: (2500, 4000),
  576: (1600, 2400),
  480: (1100, 1800),
  0: (900, 1400),
};

/// What a stream needs, in kbit/s. [fromSize]: worked out from the file
/// size and a runtime (else a norm for its resolution and codec).
class BitrateEstimate {
  const BitrateEstimate(this.kbps, {this.fromSize = false});
  final int kbps;
  final bool fromSize;

  String get label {
    final m = kbps / 1000;
    return '${fromSize ? '' : '~'}${m >= 10 ? m.round() : m.toLocalFixed(1)} Mbps';
  }
}

int nominalKbps(StreamQuality q) {
  final h = q.height ?? 0;
  final key = _nominal.keys.firstWhere((k) => h >= k, orElse: () => 0);
  final (eff, avc) = _nominal[key]!;
  final efficient = q.codec == VideoCodec.hevc ||
      q.codec == VideoCodec.av1 ||
      q.codec == VideoCodec.vp9;
  var k = efficient ? eff : avc;
  if (q.source == ReleaseSource.remux) k = (k * 2.2).round();
  return k;
}

/// [runtime]: the title's runtime when known (default 100 min for films;
/// a size estimate is kept within 1/4-4x of the norm so a pack or a
/// mislabelled size cannot run away).
BitrateEstimate estimateBitrate(SourceCandidate c, {Duration? runtime}) {
  final q = c.quality;
  final norm = nominalKbps(q);
  final size = q.sizeBytes;
  if (size != null && size > 0) {
    final secs = (runtime ?? const Duration(minutes: 100)).inSeconds;
    if (secs > 0) {
      final k = (size * 8 / secs / 1000).round();
      return BitrateEstimate(k.clamp(norm ~/ 4, norm * 4), fromSize: true);
    }
  }
  return BitrateEstimate(norm);
}

/// What a swarm can deliver, kbit/s, before any measurement: grows with
/// the log of seeders (peers count a quarter), ~2.8 Mbps for one seeder,
/// ~15 Mbps for 45, ~25 Mbps for 500.
int swarmKbps({int? seeders, int? peers}) {
  final s = (seeders ?? 0) + (peers ?? 0) * .25;
  if (s <= 0) return 1500;
  return (4000 * math.log(1 + s)).round();
}

/// Measured download speeds, smoothed (EWMA): the link as a whole and
/// the torrent engine. Fed by prebuffering, the torrent buffering screen
/// and playback.
class NetworkMeter {
  NetworkMeter({this.alpha = .35});

  static NetworkMeter instance = NetworkMeter();

  final double alpha;
  double? _link;
  double? _torrent;
  DateTime? _at;

  /// The background speed test (4.7.0 item S), kbit/s; set only while
  /// "Limit quality to my connection" is on. The link until playback
  /// measures one itself.
  int? baselineKbps;

  /// kbit/s; null until measured (or a speed test result).
  int? get linkKbps => _link?.round() ?? baselineKbps;
  int? get torrentKbps => _torrent?.round();
  DateTime? get measuredAt => _at;

  void _put(bool torrent, double kbps) {
    if (!(kbps > 0) || kbps.isInfinite) return;
    if (torrent) {
      _torrent =
          _torrent == null ? kbps : _torrent! + alpha * (kbps - _torrent!);
    }
    // A torrent at full tilt is a floor for the link (a slow swarm never
    // pulls the speed test result down).
    final link = _link;
    final floor = link ?? baselineKbps?.toDouble();
    if (!torrent || floor == null || kbps > floor) {
      _link = link == null ? kbps : link + alpha * (kbps - link);
    }
    _at = DateTime.now();
  }

  /// [bytes] arrived in [elapsed] over a direct link.
  void recordDirect(int bytes, Duration elapsed) {
    if (elapsed.inMicroseconds <= 0 || bytes < 64 << 10) return;
    _put(false, bytes * 8 / elapsed.inMicroseconds * 1000);
  }

  /// The engine's download speed, bytes per second.
  void recordTorrent(num bytesPerSecond) =>
      _put(true, bytesPerSecond * 8 / 1000);

  void reset() {
    _link = null;
    _torrent = null;
    _at = null;
    baselineKbps = null;
  }
}

/// What [c] could get, kbit/s; null when unknown (assume it fits).
int? throughputKbps(SourceCandidate c, NetworkMeter m) {
  final link = m.linkKbps;
  // Usenet and Debrid (incl. native TorBox) stream over the plain link.
  if (c.isTorrent && !c.isDebrid && !c.isUsenet) {
    final swarm = swarmKbps(seeders: c.quality.seeders);
    // Measured engine speed is for some other swarm: blend it in.
    final measured = m.torrentKbps;
    final est = measured == null ? swarm : ((swarm + measured) / 2).round();
    return link == null ? est : math.min(est, link);
  }
  return link;
}

/// Safety margin on a stream's bitrate (4.7.0: 1.3, was 1.25).
const fitHeadroom = 1.3;

/// Fits the measured link alone (no swarm guess): true when nothing has
/// been measured.
bool fitsLink(SourceCandidate c, NetworkMeter m,
    {Duration? runtime, double headroom = fitHeadroom}) {
  final link = m.linkKbps;
  if (link == null) return true;
  return estimateBitrate(c, runtime: runtime).kbps * headroom <= link;
}

/// Plays without buffering: needs [headroom]x its bitrate.
bool fitsThroughput(SourceCandidate c, NetworkMeter m,
    {Duration? runtime, double headroom = fitHeadroom}) {
  final t = throughputKbps(c, m);
  if (t == null) return true;
  return estimateBitrate(c, runtime: runtime).kbps * headroom <= t;
}

/// The auto-play pick: the best-ranked fit stream that will not buffer;
/// when none fits, the fit stream with the most headroom (lowest need
/// against what it could get); else [bestCandidate].
///
/// With [prefs], only streams in the best language on offer are
/// considered (4.5.1: a German stream that may buffer still beats an
/// English one that would not; before, the throughput check skipped the
/// German torrents and an unmeasured built-in English stream "fit").
RankedCandidate? smartBest(
  List<RankedCandidate> ranked, {
  NetworkMeter? meter,
  Duration? runtime,
  RankingPrefs? prefs,
}) {
  final m = meter ?? NetworkMeter.instance;
  final fit = <RankedCandidate>[
    for (final r in ranked)
      if (r.autoPlayable) r,
  ];
  if (prefs != null && fit.isNotEmpty) {
    int lang(RankedCandidate r) => languageRankOf(
        r.candidate, prefs.preferredLanguages, prefs.originalLanguage);
    var top = lang(fit.first);
    for (final r in fit) {
      final l = lang(r);
      if (l < top) top = l;
    }
    fit.retainWhere((r) => lang(r) == top);
  }
  for (final r in fit) {
    if (fitsThroughput(r.candidate, m, runtime: runtime)) return r;
  }
  if (fit.isNotEmpty) {
    double ratio(RankedCandidate r) {
      final t = throughputKbps(r.candidate, m) ?? 1 << 30;
      return t / estimateBitrate(r.candidate, runtime: runtime).kbps;
    }

    return fit.reduce((a, b) => ratio(b) > ratio(a) ? b : a);
  }
  return bestCandidate(ranked);
}

/// After buffering on [current]: the best fit stream needing at most
/// [factor] of its bitrate (so it really is lighter), not yet [failed].
/// With [prefs], never one in a less wanted language than [current]
/// (4.5.1: buffering on a German stream must not switch to English).
RankedCandidate? lowerBitrateFallback(
  List<RankedCandidate> ranked,
  SourceCandidate current, {
  Set<String> failed = const <String>{},
  Duration? runtime,
  double factor = .7,
  RankingPrefs? prefs,
}) {
  final need = estimateBitrate(current, runtime: runtime).kbps;
  final langNow = prefs == null
      ? null
      : languageRankOf(
          current, prefs.preferredLanguages, prefs.originalLanguage);
  for (final r in fallbackOrder(ranked, failed: failed)) {
    if (r.candidate.id == current.id) continue;
    if (prefs != null &&
        languageRankOf(
                r.candidate, prefs.preferredLanguages, prefs.originalLanguage) >
            langNow!) {
      continue;
    }
    if (estimateBitrate(r.candidate, runtime: runtime).kbps <= need * factor) {
      return r;
    }
  }
  return null;
}

/// Whether a player failure reason is about bandwidth (buffering) rather
/// than a dead link.
bool isBufferingReason(String reason) =>
    RegExp(r'buffer|puffer', caseSensitive: false).hasMatch(reason);

/// Counts rebuffers once playback started: [limit] buffering starts within
/// [window] (each lasting at least [minStall]) means the stream is too
/// heavy for the connection.
class RebufferMonitor {
  RebufferMonitor({
    this.limit = 3,
    this.window = const Duration(minutes: 2),
    this.minStall = const Duration(milliseconds: 1500),
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now;

  /// 4.7.5 W: for torrents a swarm's rate dips now and then; only real,
  /// repeated stalls hand over: [torrentLimit] stalls of at least
  /// [torrentMinStall] within [torrentWindow].
  RebufferMonitor.torrent({DateTime Function()? clock})
      : this(
            limit: torrentLimit,
            window: torrentWindow,
            minStall: torrentMinStall,
            clock: clock);

  static const torrentLimit = 4;
  static const torrentWindow = Duration(minutes: 3);
  static const torrentMinStall = Duration(seconds: 4);

  final int limit;
  final Duration window;
  final Duration minStall;
  final DateTime Function() _now;
  final List<DateTime> _stalls = <DateTime>[];
  DateTime? _since;

  int get count => _stalls.length;

  void bufferingStart() => _since ??= _now();

  /// Returns true when the limit is reached.
  bool bufferingEnd() {
    final s = _since;
    _since = null;
    if (s == null) return false;
    final now = _now();
    if (now.difference(s) < minStall) return false;
    _stalls
      ..add(now)
      ..removeWhere((t) => now.difference(t) > window);
    return _stalls.length >= limit;
  }

  void reset() {
    _stalls.clear();
    _since = null;
  }
}
