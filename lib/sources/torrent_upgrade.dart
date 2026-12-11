/// AZonne 4.5.0 item 2: built-in first, then a seamless torrent
/// upgrade.
///
/// Play starts the best built-in AZonne stream at once. Alongside, the
/// best torrent in the same (app-preferred) language with a higher
/// resolution and enough seeders starts downloading from the current play
/// position. Once it holds at least 60 s ahead of the position and the
/// measured download rate is over 1.3x the file's bitrate (three samples
/// in a row), a hidden second player prepares it at that spot; the visible
/// player then switches source at the same timestamp, keeping the audio
/// language and subtitles, and "Upgraded to 1080p/4K" shows. A torrent
/// that stalls is dropped and the built-in stream simply keeps playing.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'bitrate.dart';
import 'language_alternatives.dart';
import 'source_candidate.dart';
import 'source_ranking.dart' as ranking show candidateLanguages;
import 'source_ranking.dart' hide candidateLanguages;

/// One line per upgrade decision (4.5.1 item 6), in logcat as
/// `[Upgrade] ...`. Tests swap it to collect the lines.
void Function(String message) upgradeLog = (m) => debugPrint('[Upgrade] $m');

/// What the host and the visible player share: the player writes its
/// position and play state every second; the host can ask it to switch
/// source in place.
class PlayerHandle {
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  bool playing = false;

  /// Content time actually played this session (seeks do not count).
  Duration watched = Duration.zero;
  Duration? _last;

  /// Set by the player: switches to [target] at the current position,
  /// keeping audio and subtitles. Returns whether the new source runs.
  Future<bool> Function(UpgradeTarget target)? switcher;

  /// Set by the player (4.5.1): true while it cannot switch right now (a
  /// provider switch or the pre-roll runs); the upgrader waits instead of
  /// giving up.
  bool Function()? switchBusy;

  /// Set by the host (4.5.1 item 3): the best source per other audio
  /// language, for the player's Language sheet.
  List<LanguageAlternative> Function()? languageAlternatives;

  /// Set by the host: plays [candidateId] from the current position.
  Future<void> Function(String candidateId)? playAlternative;

  /// Set by the host: opens the full source list.
  void Function()? chooseSource;

  /// Called by the player's one-second monitor.
  void report(Duration pos, Duration dur, {required bool isPlaying}) {
    final last = _last;
    if (isPlaying && last != null) {
      final d = pos - last;
      // A normal second of play; seeks and stalls do not count.
      if (d > Duration.zero && d <= const Duration(seconds: 3)) watched += d;
    }
    _last = pos;
    position = pos;
    if (dur > Duration.zero) duration = dur;
    playing = isPlaying;
  }
}

/// The source the visible player switches to.
class UpgradeTarget {
  const UpgradeTarget({
    required this.url,
    required this.label,
    required this.qualityLabel,
    this.headers = const <String, String>{},
  });
  final String url;
  final Map<String, String> headers;

  /// "Torrentio · 4K" (the player's source label).
  final String label;

  /// "1080p", "4K".
  final String qualityLabel;
}

/// 4.7.5: the audio language a candidate is chosen for: the first
/// preferred one it has, else its first known one, else null (unknown).
String? primaryLanguageOf(SourceCandidate c, RankingPrefs prefs) {
  final langs = ranking.candidateLanguages(c, prefs.originalLanguage);
  for (final l in prefs.preferredLanguages) {
    if (langs.contains(l)) return l;
  }
  if (langs.isEmpty) return null;
  return (langs.toList()..sort()).first;
}

/// 4.7.5 rule: an upgrade keeps the audio language of what plays; the one
/// exception is the English fallback upgrading to the app language.
bool upgradeLanguageAllowed(
    SourceCandidate playing, SourceCandidate upgrade, RankingPrefs prefs) {
  final p = primaryLanguageOf(playing, prefs);
  final u = primaryLanguageOf(upgrade, prefs);
  if (p == u) return true;
  final app =
      prefs.preferredLanguages.isEmpty ? null : prefs.preferredLanguages.first;
  return p == 'en' && u != null && u == app;
}

String qualityLabelOf(int height) => height >= 2000 ? '4K' : '${height}p';

/// The torrent worth upgrading [current] (a built-in stream) to, or null:
/// fit to auto-play and in a more wanted language (any quality), or in a
/// language as wanted as the current one with a higher resolution tier, seeders enough for its bitrate and (when
/// measured) a connection that carries it with 1.3x headroom.
RankedCandidate? pickUpgrade(
  List<RankedCandidate> ranked,
  RankedCandidate current,
  RankingPrefs prefs, {
  NetworkMeter? meter,
  Duration? runtime,
  Set<String> exclude = const <String>{},
}) {
  final m = meter ?? NetworkMeter.instance;
  if (!prefs.allowTorrents) {
    upgradeLog('no upgrade: torrents are off');
    return null;
  }
  // Never trade a Usenet or Debrid stream for a P2P torrent.
  if (current.candidate.isUsenet || current.candidate.isDebrid) {
    upgradeLog('no upgrade: Usenet/Debrid stream already playing');
    return null;
  }
  var lower = 0, sameTier = 0, fewSeeders = 0, slow = 0, tried = 0;
  String name(RankedCandidate r) =>
      '${r.candidate.originName} ${r.candidate.quality.summary()}';
  final langNow = languageRankOf(
      current.candidate, prefs.preferredLanguages, prefs.originalLanguage);
  final tierNow = qualityTier(current.effectiveHeight);
  for (final r in ranked) {
    final c = r.candidate;
    if (!c.isTorrent || c.isDebrid || !r.autoPlayable) continue;
    if (c.quality.height == null) continue;
    if (exclude.contains(c.id)) {
      tried++;
      continue;
    }
    final lang =
        languageRankOf(c, prefs.preferredLanguages, prefs.originalLanguage);
    if (lang > langNow ||
        !upgradeLanguageAllowed(current.candidate, c, prefs)) {
      lower++;
      continue;
    }
    if (lang < langNow) {
      // 4.5.1: a stream in a more wanted language (German torrent while
      // an English built-in plays) is an upgrade at any fit quality; the
      // gate still waits until it has buffered enough to switch.
      final seeders = c.quality.seeders;
      if (seeders != null && seeders < prefs.minSeeders) {
        fewSeeders++;
        continue;
      }
      // 4.7.0 item S: only to a stream the measured link can carry
      // (a lighter one in that language comes next in the ranking).
      if (!fitsLink(c, m, runtime: runtime)) {
        slow++;
        continue;
      }
      upgradeLog('pick ${name(r)}: more wanted language than '
          '${name(current)}');
      return r;
    }
    if (qualityTier(r.effectiveHeight) <= tierNow) {
      sameTier++;
      continue;
    }
    final seeders = c.quality.seeders;
    if (seeders == null || seeders < seedersNeeded(c, prefs.minSeeders)) {
      fewSeeders++;
      continue;
    }
    if (!fitsThroughput(c, m, runtime: runtime, headroom: 1.3)) {
      slow++;
      continue;
    }
    upgradeLog('pick ${name(r)}: higher tier than ${name(current)}');
    return r;
  }
  upgradeLog('no upgrade for ${name(current)}: $lower lower language, '
      '$sameTier same tier or lower, $fewSeeders too few seeders, '
      '$slow too heavy for the connection, $tried already tried');
  return null;
}

/// One look at the upgrade torrent.
class UpgradeSample {
  const UpgradeSample({
    required this.at,
    required this.aheadBytes,
    required this.bytesPerSecond,
    required this.fileSize,
    this.hasInfo = true,
  });
  final DateTime at;

  /// Complete bytes in a row from the play position.
  final int aheadBytes;
  final double bytesPerSecond;
  final int fileSize;
  final bool hasInfo;
}

enum UpgradeVerdict { wait, ready, stalled }

/// Decides when the torrent is safe to switch to, and when to give up.
class UpgradeGate {
  UpgradeGate({
    this.minAhead = const Duration(seconds: 60),
    this.rateFactor = 1.3,
    this.stableSamples = 3,
    this.stallAfter = const Duration(seconds: 90),
    this.metadataTimeout = const Duration(seconds: 90),
    this.planned = false,
  });

  /// 4.7.5: ready once the buffer ahead covers the prebuffer formula for
  /// the rest of the title at the median rate (a slower swarm is fine
  /// when enough is ahead), instead of demanding 1.3x the bitrate.
  final bool planned;
  final List<double> _rates = <double>[];

  /// The seconds that must be ahead of [position] at the median rate.
  double requiredAhead(
      double rate, int fileSize, Duration duration, Duration position) {
    final min = minAhead.inMilliseconds / 1000;
    final bitrate = fileRate(fileSize, duration);
    if (!bitrate.isFinite || bitrate <= 0) return min;
    final left = math.max(0, (duration - position).inMilliseconds / 1000);
    final deficit = math.max(0.0, 1 - rate / bitrate);
    return math.max(min, left * deficit * rateFactor);
  }

  double get medianRate {
    if (_rates.isEmpty) return 0;
    final s = List<double>.of(_rates)..sort();
    return s[s.length ~/ 2];
  }

  final Duration minAhead;
  final double rateFactor;
  final int stableSamples;

  /// No progress ahead of the position for this long: give up (4.7.5 W:
  /// 90 s, a swarm needs time to ramp up).
  final Duration stallAfter;
  final Duration metadataTimeout;

  DateTime? _started;
  DateTime? _progressAt;
  int _bestAhead = -1;
  int _good = 0;

  /// Seconds of video ready ahead in [s] for a title of [duration].
  static double aheadSeconds(UpgradeSample s, Duration duration) {
    if (s.fileSize <= 0 || duration.inMilliseconds <= 0) return 0;
    final bytesPerSec = s.fileSize / (duration.inMilliseconds / 1000);
    return s.aheadBytes / bytesPerSec;
  }

  /// The file's bitrate, bytes per second.
  static double fileRate(int fileSize, Duration duration) =>
      duration.inMilliseconds <= 0
          ? double.infinity
          : fileSize / (duration.inMilliseconds / 1000);

  UpgradeVerdict feed(UpgradeSample s, Duration duration,
      {Duration position = Duration.zero}) {
    _started ??= s.at;
    if (!s.hasInfo) {
      return s.at.difference(_started!) > metadataTimeout
          ? UpgradeVerdict.stalled
          : UpgradeVerdict.wait;
    }
    if (s.aheadBytes > _bestAhead) {
      _bestAhead = s.aheadBytes;
      _progressAt = s.at;
    }
    _progressAt ??= s.at;
    final ahead = aheadSeconds(s, duration);
    _rates.add(s.bytesPerSecond);
    if (_rates.length > 10) _rates.removeAt(0);
    final fast = planned
        ? ahead >= requiredAhead(medianRate, s.fileSize, duration, position)
        : s.bytesPerSecond >= rateFactor * fileRate(s.fileSize, duration);
    if (ahead >= minAhead.inMilliseconds / 1000 && fast) {
      _good++;
      if (_good >= stableSamples) return UpgradeVerdict.ready;
    } else {
      _good = 0;
    }
    // 4.5.1 item 6: with a minute or more ready the torrent is not
    // stalled, it just has nothing left to fetch (paused, or the focus
    // window is complete); only count a stall short of that.
    if (ahead < minAhead.inMilliseconds / 1000 &&
        s.at.difference(_progressAt!) > stallAfter) {
      return UpgradeVerdict.stalled;
    }
    return UpgradeVerdict.wait;
  }

  /// The play position moved past what was ready (a seek): count afresh.
  void resetProgress() {
    _bestAhead = -1;
    _good = 0;
    _progressAt = null;
  }
}

/// The byte offset of [position] in a file of [fileSize] (bitrate taken
/// as even), a little before it so the switch lands inside ready data.
int byteOffsetOf(Duration position, Duration duration, int fileSize,
    {Duration margin = const Duration(seconds: 4)}) {
  if (duration.inMilliseconds <= 0 || fileSize <= 0) return 0;
  final p = math.max(0, (position - margin).inMilliseconds);
  return (fileSize * (p / duration.inMilliseconds)).floor().clamp(0, fileSize);
}

/// The torrent side the upgrader drives (the engine through a session in
/// the app, a simulation in tests).
abstract class UpgradeTorrent {
  /// Adds the torrent and waits for its first pieces; returns the URL.
  Future<String> start();

  /// Downloads [bytes] from [offset] first.
  Future<void> focus(int offset, int bytes);

  /// A sample at byte [offset].
  Future<UpgradeSample> sample(int offset);
  Future<void> close();
}

enum UpgradePhase { idle, warming, probing, switching, done, abandoned }

/// Runs one upgrade attempt: warm the torrent at the play position, wait
/// for [UpgradeGate], prepare it in the hidden player ([probe]), then
/// switch the visible one through [handle].
class TorrentUpgrader {
  TorrentUpgrader({
    required this.candidate,
    required this.torrent,
    required this.handle,
    required this.probe,
    UpgradeGate? gate,
    this.tick = const Duration(seconds: 1),
    this.minRemaining = const Duration(minutes: 4),
  }) : gate = gate ?? UpgradeGate();

  final RankedCandidate candidate;
  final UpgradeTorrent torrent;
  final PlayerHandle handle;

  /// The hidden second player: prepares [url] at [at]; true once it could
  /// play there.
  final Future<bool> Function(String url, Duration at) probe;
  final UpgradeGate gate;
  final Duration tick;

  /// Not worth it this close to the end.
  final Duration minRemaining;

  UpgradePhase phase = UpgradePhase.idle;
  String? reason;
  String? url;
  bool _cancelled = false;
  int _focusedAt = -1;
  UpgradeVerdict? _lastVerdict;

  /// How long the switch waits for a busy player before giving up.
  Duration busyWait = const Duration(seconds: 30);

  void cancel() => _cancelled = true;
  bool get cancelled => _cancelled;

  String get qualityLabel => qualityLabelOf(candidate.effectiveHeight);

  /// Resolves to whether the player now plays the torrent.
  Future<bool> run() async {
    phase = UpgradePhase.warming;
    upgradeLog('warming ${candidate.candidate.originName} $qualityLabel '
        'at ${handle.position}');
    try {
      url = await torrent.start();
    } catch (e) {
      return _abandon('$e');
    }
    if (_cancelled) return _abandon('cancelled');
    var fileSize = 0;
    while (!_cancelled) {
      final d = handle.duration;
      if (d > Duration.zero && d - handle.position < minRemaining) {
        return _abandon('near the end');
      }
      UpgradeSample s;
      try {
        if (fileSize <= 0) fileSize = (await torrent.sample(0)).fileSize;
        final size = fileSize;
        final offset = byteOffsetOf(handle.position, d, size);
        // Download from the play position (re-aim after a seek or when
        // playback ran past the window).
        final rate = UpgradeGate.fileRate(size, d);
        // 4.7.5: a planned gate wants what the formula needs ahead.
        final secs = gate.planned
            ? math.max(150.0,
                gate.requiredAhead(gate.medianRate, size, d, handle.position))
            : 150.0;
        final window = (rate * secs).isFinite
            ? math.min((rate * secs).round(), math.max(0, size - offset))
            : 64 << 20;
        if (size > 0 &&
            d > Duration.zero &&
            (_focusedAt < 0 ||
                offset < _focusedAt ||
                offset > _focusedAt + window ~/ 2)) {
          if (_focusedAt >= 0) gate.resetProgress();
          upgradeLog('focus at byte $offset (${handle.position}), '
              '${window >> 20} MB window');
          _focusedAt = offset;
          await torrent.focus(offset, window);
        }
        s = await torrent.sample(offset);
      } catch (e) {
        return _abandon('$e');
      }
      // Cancelled while the sample was on its way (the player closed or
      // another source was chosen): no probe, no switch.
      if (_cancelled) break;
      if (d <= Duration.zero) {
        await Future<void>.delayed(tick);
        continue;
      }
      final verdict = gate.feed(s, d, position: handle.position);
      if (verdict != _lastVerdict) {
        upgradeLog('gate $verdict: '
            '${UpgradeGate.aheadSeconds(s, d).toStringAsFixed(0)} s ahead, '
            '${(s.bytesPerSecond / 1048576).toStringAsFixed(1)} MB/s for a '
            '${(UpgradeGate.fileRate(s.fileSize, d) / 1048576).toStringAsFixed(1)}'
            ' MB/s file');
        _lastVerdict = verdict;
      }
      switch (verdict) {
        case UpgradeVerdict.stalled:
          return _abandon('stalled');
        case UpgradeVerdict.ready:
          return _switch();
        case UpgradeVerdict.wait:
          await Future<void>.delayed(tick);
      }
    }
    return _abandon('cancelled');
  }

  Future<bool> _switch() async {
    final u = url!;
    // The player is mid provider switch or pre-roll: wait for it rather
    // than give up a ready torrent (4.5.1 item 6).
    final busy = handle.switchBusy;
    if (busy != null && busy()) {
      upgradeLog('player busy, waiting to switch');
      var waited = Duration.zero;
      while (busy() && !_cancelled && waited < busyWait) {
        await Future<void>.delayed(tick);
        waited += tick;
      }
      if (_cancelled) return _abandon('cancelled');
      if (busy()) return _abandon('the player stayed busy');
    }
    phase = UpgradePhase.probing;
    upgradeLog('probing at ${handle.position}');
    bool ok;
    try {
      ok = await probe(u, handle.position);
    } catch (_) {
      ok = false;
    }
    if (_cancelled) return _abandon('cancelled');
    if (!ok) return _abandon('the hidden player could not play it');
    final sw = handle.switcher;
    if (sw == null) return _abandon('no player');
    phase = UpgradePhase.switching;
    final c = candidate.candidate;
    final switched = await sw(UpgradeTarget(
      url: u,
      label: '${c.originName} · $qualityLabel',
      qualityLabel: qualityLabel,
    ));
    if (!switched) return _abandon('switch failed');
    // Cancelled during the switch: the host is moving on (the player is
    // rebuilt or gone), so the torrent must not stay open.
    if (_cancelled) return _abandon('cancelled');
    phase = UpgradePhase.done;
    upgradeLog('switched to ${c.originName} $qualityLabel at '
        '${handle.position}');
    return true;
  }

  Future<bool> _abandon(String why) async {
    phase = UpgradePhase.abandoned;
    reason = why;
    upgradeLog('abandoned ${candidate.candidate.originName} $qualityLabel: '
        '$why');
    try {
      await torrent.close();
    } catch (_) {}
    return false;
  }
}

/// [SourceCandidate] helpers for the host.
extension UpgradeCandidateX on SourceCandidate {
  bool get isBuiltIn => origin == CandidateOrigin.builtIn;
}
