import '../desktop/experience/adaptive_sheet.dart';
import '../desktop/platform.dart';
import 'speed_test.dart';
import '../desktop/player/desktop_probe.dart';
import 'dart:async';
import '../l10n/tx.dart';

import 'package:flutter/material.dart';

import 'package:better_player_plus/better_player_plus.dart';

import '../torrent/torrent_runtime.dart';
import '../torrent/torrent_session.dart';
import 'bitrate.dart';
import 'audio_evidence.dart';
import 'debrid/debrid_store.dart';
import 'playback_prefs.dart';
import 'resume_cache.dart';
import 'source_candidate.dart';
import 'source_gatherer.dart';
import 'source_ranking.dart';
import 'source_list.dart' show languageLabel;
import 'torrent_aggregator.dart'
    show extractInfoHashFromMagnet, normalizeInfoHash;
import 'language_alternatives.dart';
import 'torrent_health.dart';
import 'prebuffer.dart';
import 'torrent_upgrade.dart';
import 'ui/player_toast.dart';
import '../design/toast.dart';
import 'ui/source_chooser.dart';
import 'ui/torrent_buffering_view.dart';
import 'ui/torrent_notice.dart';

/// What the host hands the app's player for one candidate.
class PlayerLaunch {
  const PlayerLaunch({
    required this.candidate,
    required this.onSourceFailure,
    this.url,
    this.resumeAt,
    this.attempt = 0,
    this.handle,
    this.startupTimeout,
  });

  /// 4.7.0 item T: the player's start watchdog for this launch (null:
  /// the setting). Torrents get a long one: the host itself gives up on a
  /// real stall (no peers, no bytes), never on a fixed timer.
  final Duration? startupTimeout;

  /// 4.7.5 W: torrents count only real, repeated stalls (short dips of
  /// the swarm's rate do not switch the source).
  RebufferMonitor get rebufferMonitor =>
      candidate.isTorrent ? RebufferMonitor.torrent() : RebufferMonitor();

  final SourceCandidate candidate;

  /// Pass to PlayerOne.handle: position for the resume cache and the
  /// in-place switch of the torrent upgrade.
  final PlayerHandle? handle;

  /// The URL to play for add-on streams: the stream's own http(s) link, or
  /// the torrent engine's localhost link. Null for built-in providers
  /// (their links are in the provider result).
  final String? url;

  /// Where to resume after a fallback (null: the saved resume point).
  final Duration? resumeAt;

  /// Pass to PlayerOne.onSourceFailure.
  final Future<bool> Function(String reason, Duration? position)
      onSourceFailure;
  final int attempt;
}

typedef SmartPlayerBuilder = Widget Function(
    BuildContext context, PlayerLaunch launch);

/// The torrent upgrade's inputs (4.5.0 item 2): the whole search's ranking
/// once it is in (the built-in stream was picked early).
class UpgradeOptions {
  const UpgradeOptions(
      {required this.ranked, required this.prefs, this.runtime});
  final Future<List<RankedCandidate>> ranked;
  final RankingPrefs prefs;
  final Duration? runtime;
}

/// The title for the resume cache (4.5.0 item 6).
class ResumeTitle {
  const ResumeTitle(this.key, {this.title = '', this.subtitle = ''});
  final String key;
  final String title;
  final String subtitle;
}

/// Prepares [url] at [at] in a hidden player; true once it could play.
typedef UpgradeProbe = Future<bool> Function(String url, Duration at);

/// [UpgradeTorrent] over an engine session.
class SessionUpgradeTorrent implements UpgradeTorrent {
  SessionUpgradeTorrent(this.runtime, this.session);
  final TorrentRuntime runtime;
  final TorrentSession session;

  /// 4.7.0 item T: the upgrade torrent must pass the health check too.
  TorrentHealthProbe? probe;

  @override
  Future<String> start() => session.start(probe: probe);

  @override
  Future<void> focus(int offset, int bytes) async {
    final id = session.id;
    if (id != null) await session.engine.focus(id, offset, bytes);
  }

  @override
  Future<UpgradeSample> sample(int offset) async {
    final st = await session.engine.status(session.id!, at: offset);
    if (st.downSpeed > 0) NetworkMeter.instance.recordTorrent(st.downSpeed);
    return UpgradeSample(
      at: DateTime.now(),
      aheadBytes: st.aheadBytes,
      bytesPerSecond: st.downSpeed,
      fileSize: st.fileSize,
      hasInfo: st.hasInfo,
    );
  }

  @override
  Future<void> close() => runtime.close(session);
}

/// 4.7.5 fast start: [UpgradeTorrent] over a session that is already
/// downloading (it was the best source but too slow to start at once).
class RunningSessionUpgradeTorrent extends SessionUpgradeTorrent {
  RunningSessionUpgradeTorrent(super.runtime, super.session);

  @override
  Future<String> start() async => session.streamUrlNow;

  /// 4.7.5 G: the host owns this download (it may outlive the upgrader,
  /// e.g. when the lighter source fails and another one takes over).
  @override
  Future<void> close() async {}
}

/// The route that plays the chosen source and, when it fails or stalls,
/// moves to the next one in the ranking without leaving the screen.
/// Torrents buffer here first (peers, speed, %); the engine's torrent is
/// stopped and its data removed when playback ends.
class SmartPlaybackHost extends StatefulWidget {
  const SmartPlaybackHost({
    required this.choice,
    required this.builder,
    required this.title,
    this.prefs,
    this.runtime,
    this.upgrade,
    this.upgradeProbe,
    this.resumeTitle,
    this.resumeCache,
    this.fallbackRanked,
    this.startAt,
    super.key,
  });

  /// 4.7.5 G: where the film resumes (Continue Watching). The torrent's
  /// prebuffer is measured from there, not from the start.
  final Duration? startAt;

  final SourceChoice choice;
  final SmartPlayerBuilder builder;
  final String title;
  final PlaybackPrefs? prefs;
  final TorrentRuntime? runtime;

  /// Set when the built-in stream may be upgraded to a torrent.
  final UpgradeOptions? upgrade;

  /// The hidden second player (tests pass a fake).
  final UpgradeProbe? upgradeProbe;
  final ResumeTitle? resumeTitle;
  final ResumeCache? resumeCache;

  /// More sources for fallbacks, when [choice] was made before the search
  /// finished (a resume from the cache).
  final Future<List<RankedCandidate>>? fallbackRanked;

  @override
  State<SmartPlaybackHost> createState() => SmartPlaybackHostState();
}

class SmartPlaybackHostState extends State<SmartPlaybackHost> {
  late final PlaybackPrefs _prefs = widget.prefs ?? PlaybackPrefs.instance;
  late final TorrentRuntime _runtime =
      widget.runtime ?? TorrentRuntime.instance;
  final Set<String> _failed = <String>{};
  final Set<String> _failedHashes = <String>{};
  late SourceCandidate _current = widget.choice.chosen!.candidate;
  int _attempt = 0;
  Duration? _resumeAt;
  TorrentSession? _session;
  TorrentProgress? _progress;
  StreamSubscription<TorrentProgress>? _progressSub;
  String? _url;
  String? _error;
  bool _chooserOpen = false;
  final PlayerHandle _handle = PlayerHandle();
  late final ResumeCache _resume = widget.resumeCache ?? ResumeCache.instance;
  late final List<RankedCandidate> _ranked =
      List<RankedCandidate>.of(widget.choice.ranked);

  /// Changes only when the player must be rebuilt (not on an in-place
  /// upgrade).
  late String _playerKey = '${_current.id}#0';

  // The torrent upgrade.
  TorrentUpgrader? _upgrader;
  SourceCandidate? _upgradedFrom;
  BetterPlayerController? _probeController;

  /// Bumped on every cancel so a run waiting on the search or the engine
  /// knows it is stale (4.5.1 item 6).
  int _upgradeGen = 0;

  /// Torrents an upgrade already gave up on this session.
  final Set<String> _upgradeTried = <String>{};

  // 4.7.0 item T: the pre-flight health check.
  /// Torrents that failed the check, with their result.
  final Map<String, TorrentHealth> _slow = <String, TorrentHealth>{};

  /// Torrents to play even though they are slow (nothing better).
  final Set<String> _acceptSlow = <String>{};

  /// Torrents checked for this title; after [maxHealthChecks] the best
  /// slow one plays instead of checking on and on.
  int _healthChecks = 0;
  static const maxHealthChecks = 4;

  /// "Source too slow – checking the next one" on the buffering view.
  String? _notice;

  /// One automatic source switch when the file turns out to have no audio in
  /// the first wanted language (the ranking cannot know before it plays).
  int _languageSwitches = 0;
  Timer? _languageTimer;

  // 4.7.5 fast start: the best torrent keeps downloading in the background
  // while a lighter source plays; it takes over at the same spot.
  TorrentSession? _pending;
  SourceCandidate? _pendingCandidate;
  bool _pendingPaused = false;

  /// A best source that would make the viewer wait longer than this
  /// starts a lighter one first.
  static const fastStartAfter = Duration(seconds: 20);

  SourceCandidate? get pendingUpgrade => _pendingCandidate;

  Map<String, TorrentHealth> get slow => _slow;

  SourceCandidate get current => _current;
  Set<String> get failed => _failed;
  PlayerHandle get handle => _handle;
  TorrentUpgrader? get upgrader => _upgrader;
  SourceCandidate? get upgradedFrom => _upgradedFrom;

  @override
  void initState() {
    super.initState();
    final at = widget.startAt;
    if (at != null && at > Duration.zero) _resumeAt = at;
    SpeedTestService.instance.busy();
    _handle
      ..languageAlternatives = (() => languageAlternatives(_ranked, _current,
          failed: _failed,
          order: widget.choice.prefs.preferredLanguages,
          originalLanguage: widget.choice.prefs.originalLanguage))
      ..playAlternative = _playAlternative
      ..chooseSource = (() => unawaited(_chooseAnother()));
    final key = widget.resumeTitle?.key;
    if (key != null) _resume.playing.add(key);
    _maybeStartUpgrade();
    final more = widget.fallbackRanked;
    if (more != null) {
      unawaited(more.then((list) {
        final have = <String>{for (final r in _ranked) r.candidate.id};
        _ranked.addAll(list.where((r) => have.add(r.candidate.id)));
      }, onError: (Object _) {}));
    }
    final c = _current;
    if (!c.isTorrent || c.origin == CandidateOrigin.builtIn) {
      // Plays at once: nothing to wait for.
      if (c.origin == CandidateOrigin.addon) _url = c.stream!.url;
      return;
    }
    // The torrent notice is a dialog: show it once the route is built.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_prepare());
    });
  }

  Future<void> _prepare() async {
    _error = null;
    _url = null;
    final c = _current;
    if (c.origin == CandidateOrigin.builtIn) {
      setState(() {});
      // 4.7.5 G: a fast start on a non-torrent source upgrades too.
      _maybeStartPendingUpgrade();
      return;
    }
    if (c.isNativeDebrid) {
      await _resolveNativeDebrid(c);
      return;
    }
    if (!c.isTorrent) {
      setState(() => _url = c.stream!.url);
      _scheduleLanguageCheck(c);
      _maybeStartPendingUpgrade();
      return;
    }
    // Torrent: one-time notice, then the engine.
    final ok = await ensureTorrentNotice(context, _prefs);
    if (!mounted) return;
    if (!ok) {
      await _advance(tx('Torrent declined'), null,
          quiet: true, skipTorrents: true);
      return;
    }
    TorrentSession? opened;
    // A resume from the cache plays its first torrent at once (it ran
    // before); a slow one picked on purpose too.
    final skipCheck = _acceptSlow.contains(c.id) ||
        (widget.fallbackRanked != null && _attempt == 0);
    final runtime = widget.upgrade?.runtime;
    final probe = skipCheck
        ? null
        : TorrentHealthProbe(
            fallbackKbps: estimateBitrate(c, runtime: runtime).kbps,
            runtime: runtime);
    if (probe != null) _healthChecks++;
    // 4.7.5: vet the file list, measure the swarm, prebuffer by formula;
    // a long wait starts a lighter source first (fast start).
    final fast = skipCheck || _pending != null ? null : fastStartFallback(c);
    final preflight = TorrentPreflight(
      runtime: runtime,
      height: c.quality.height,
      season: c.stream!.requestSeason,
      episode: c.stream!.requestEpisode,
      startAt: _resumeAt,
      fastStartAfter: fast == null ? null : fastStartAfter,
    );
    try {
      final s = opened = await _runtime.open(c.stream!, _prefs);
      if (!mounted || _current != c) {
        unawaited(_runtime.close(s));
        return;
      }
      _session = s;
      s.playPosition = () => _handle.position;
      _progressSub = s.progress.listen((p) => _onProgress(c, s, p));
      final url = await s.start(
          probe: probe, acceptSlow: skipCheck, preflight: preflight);
      if (!mounted || _session != s) return;
      if (_acceptSlow.contains(c.id) && _slow.containsKey(c.id)) {
        showPlayerToast(
            context, tx('Slow source: playback may pause to buffer'),
            icon: Icons.speed_rounded);
      }
      setState(() {
        _url = url;
        _notice = null;
      });
      _scheduleLanguageCheck(c);
      _maybeStartPendingUpgrade();
    } on TorrentRejectedException catch (e) {
      if (!mounted || _current != c || (opened != null && _session != opened)) {
        return;
      }
      upgradeLog('rejected ${c.originName}: ${e.verdict.reason}');
      _notice =
          tx('No playable video file in this torrent – trying the next one');
      await _advance(e.toString(), _resumeAt, quiet: true);
    } on TorrentSlowStartException catch (e) {
      if (!mounted || _current != c || (opened != null && _session != opened)) {
        return;
      }
      await _fastStart(c, opened!, e);
    } on TorrentUnhealthyException catch (e) {
      if (!mounted || _current != c || (opened != null && _session != opened)) {
        return;
      }
      TorrentHealthBook.instance.put(c.id, e.health);
      await _advanceSlow(c, e.health);
    } catch (e) {
      // A session closed on purpose (skip, Choose another, leaving) ends
      // its start() with an error too: only the live one counts.
      if (!mounted || _current != c || (opened != null && _session != opened)) {
        return;
      }
      await _advance(e.toString(), _resumeAt);
    }
  }

  /// Native Debrid (TorBox): resolves the cached torrent/NZB to a direct
  /// HTTPS link; no torrent notice and no torrent engine. On any failure the
  /// next candidate plays (often the same torrent over P2P).
  Future<void> _resolveNativeDebrid(SourceCandidate c) async {
    setState(() => _notice = tx('Resolving stream via TorBox…'));
    try {
      await DebridStore.instance.ensureLoaded();
      final provider = DebridStore.instance.activeProvider();
      if (provider == null) {
        throw StateError(tx('TorBox is not configured'));
      }
      final s = c.stream!;
      final runtime = widget.upgrade?.runtime;
      final resolved = (c.isUsenet && c.nzbUrl != null)
          ? await provider.resolveUsenet(
              nzbUrl: c.nzbUrl!,
              fileName: s.fileName,
              season: s.requestSeason,
              episode: s.requestEpisode,
              runtime: runtime,
              height: c.quality.height,
            )
          : await provider.resolveTorrent(
              infoHash: s.infoHash ?? '',
              magnet: s.url,
              fileIdx: s.fileIdx,
              fileName: s.fileName,
              season: s.requestSeason,
              episode: s.requestEpisode,
              runtime: runtime,
              height: c.quality.height,
              instantOnly: true,
            );
      if (!mounted || _current != c) return;
      setState(() {
        _url = resolved.url;
        _notice = null;
      });
      _scheduleLanguageCheck(c);
      _maybeStartPendingUpgrade();
    } catch (e) {
      if (!mounted || _current != c) return;
      upgradeLog('native debrid failed for ${c.originName}: $e');
      _notice = null;
      await _advance(e.toString(), _resumeAt, quiet: true);
    }
  }

  /// One switch to a stream that advertises the app language when the file
  /// playing has no audio track in it at all (proven tracks, not tags).
  void _scheduleLanguageCheck(SourceCandidate c) {
    if (_languageSwitches > 0) return;
    final wanted = _prefs.preferredLanguages.isNotEmpty
        ? _prefs.preferredLanguages.first
        : (widget.choice.prefs.preferredLanguages.isEmpty
            ? null
            : widget.choice.prefs.preferredLanguages.first);
    if (wanted == null) return;
    _languageTimer?.cancel();
    _languageTimer = Timer(const Duration(seconds: 10), () async {
      if (!mounted || _current.id != c.id) return;
      final proven = AudioEvidence.instance.ofCandidate(c);
      if (proven == null || proven.isEmpty || proven.contains(wanted)) return;
      RankedCandidate? target;
      for (final r in _ranked) {
        if (r.candidate.id == c.id) continue;
        if (_failed.contains(r.candidate.id)) continue;
        if (!r.candidate.playable) continue;
        if (!r.candidate.quality.languages.contains(wanted)) continue;
        if (!(r.autoPlayable || r.candidate.isDebrid || r.candidate.isUsenet)) {
          continue;
        }
        target = r;
        break;
      }
      if (target == null) return;
      _languageSwitches++;
      showPlayerToast(
          context, tx('Switching to {0} stream…', [languageLabel(wanted)]),
          icon: Icons.translate_rounded);
      if (_handle.position > Duration.zero) _resumeAt = _handle.position;
      setState(() {
        _current = target!.candidate;
        _attempt++;
        _playerKey = '${target.candidate.id}#$_attempt';
        _notice = null;
      });
      await _prepare();
    });
  }

  /// Progress of the torrent [s] that buffers or plays as [c].
  void _onProgress(SourceCandidate c, TorrentSession s, TorrentProgress p) {
    final speed = p.status?.downSpeed ?? 0;
    if (speed > 0) NetworkMeter.instance.recordTorrent(speed);
    if (p.health != null) TorrentHealthBook.instance.put(c.id, p.health!);
    if (!mounted || _session != s) return;
    if (_url == null) {
      if (p.warmup != null) _prewarmNext(c);
      setState(() => _progress = p);
      return;
    }
    // Playing: the background upgrade yields while this one is short.
    _pausePending(p.lowBuffer);
    if (p.phase == TorrentPhase.stalled) {
      _onPlayingStall(s, p.message ?? tx('Stalled.'));
    }
  }

  /// How many next candidates warm up while one is still being judged.
  static const prewarmNextCount = 2;
  final Set<String> _prewarmedNext = <String>{};

  /// 4.7.5 G: the torrents warmed for this player, dropped when it closes
  /// (cancelled during the warm-up: nothing lingers in the engine).
  final Set<SourceCandidate> _warmedHere = <SourceCandidate>{};

  String? _hashOf(SourceCandidate c) {
    final s = c.stream;
    if (s == null) return null;
    return normalizeInfoHash(s.infoHash) ?? extractInfoHashFromMagnet(s.url);
  }

  void _recordFailedCandidate(SourceCandidate c, {bool recordHash = false}) {
    _failed.add(c.id);
    if (recordHash && c.isTorrent && !c.isDebrid) {
      final h = _hashOf(c);
      if (h != null) _failedHashes.add(h);
    }
  }

  bool _isHashFailed(SourceCandidate c) {
    if (!c.isTorrent || c.isDebrid) return false;
    final h = _hashOf(c);
    return h != null && _failedHashes.contains(h);
  }

  /// 4.7.5 W: while [current] warms up, the next torrents find their
  /// peers and details in the background (no payload), so a switch is
  /// quick if [current] fails. [current] is never given up early for it.
  void _prewarmNext(SourceCandidate current) {
    if (!_prewarmedNext.add(current.id)) return;
    final hash = current.stream?.infoHash;
    var n = 0;
    for (final r in fallbackOrder(_ranked, failed: _failed)) {
      if (n >= prewarmNextCount) break;
      final c = r.candidate;
      if (!c.isTorrent ||
          c.isDebrid ||
          c.id == current.id ||
          _slow.containsKey(c.id) ||
          _isHashFailed(c)) {
        continue;
      }
      if (hash != null && c.stream?.infoHash == hash) continue;
      n++;
      if (_warmedHere.add(c)) {
        SourcePrebuffer.instance.warm(c, runtime: _runtime, prefs: _prefs);
      }
    }
  }

  void _pausePending(bool paused) {
    final a = _pending;
    final id = a?.id;
    if (a == null || id == null || paused == _pendingPaused) return;
    _pendingPaused = paused;
    upgradeLog(paused
        ? 'playing torrent short of data: background download paused'
        : 'playing torrent caught up: background download resumed');
    unawaited(a.engine.pause(id, paused).catchError((Object _) => false));
  }

  /// 4.7.5: the lighter source to play while [best] downloads: same audio
  /// language as [best] (or English when [best] is in the app language),
  /// a lower bitrate, not known to be slow. Null: just wait for [best].
  SourceCandidate? fastStartFallback(SourceCandidate best) {
    final prefs = widget.choice.prefs;
    final kbps = estimateBitrate(best, runtime: widget.upgrade?.runtime).kbps;
    final hash = best.stream?.infoHash;
    for (final r in fallbackOrder(_ranked, failed: _failed)) {
      final c = r.candidate;
      if (c.id == best.id || _slow.containsKey(c.id)) continue;
      if (hash != null && c.stream?.infoHash == hash) continue;
      if (!upgradeLanguageAllowed(c, best, prefs)) continue;
      final k = estimateBitrate(c, runtime: widget.upgrade?.runtime).kbps;
      if (k <= 0 || kbps <= 0 || k >= kbps * 0.8) continue;
      return c;
    }
    return null;
  }

  /// [best] is healthy but needs [e]'s wait: keep it downloading, play the
  /// lighter fallback now, switch to [best] once enough is ahead.
  Future<void> _fastStart(SourceCandidate best, TorrentSession s,
      TorrentSlowStartException e) async {
    final sub = _progressSub;
    _progressSub = null;
    _session = null;
    _progress = null;
    await sub?.cancel();
    if (!mounted) {
      unawaited(_runtime.close(s));
      return;
    }
    final b = fastStartFallback(best);
    if (b == null) {
      // Nothing lighter: wait for it after all.
      unawaited(_runtime.close(s, keep: true));
      _acceptSlow.add(best.id);
      await _prepare();
      return;
    }
    _pending = s;
    _pendingCandidate = best;
    _pendingPaused = false;
    // Not tried again as a fallback of its own fallback.
    _failed.add(best.id);
    upgradeLog('fast start: ${best.originName} ${best.quality.summary()} '
        'needs ${e.etaSeconds.toStringAsFixed(0)} s; playing '
        '${b.originName} ${b.quality.summary()} first');
    setState(() {
      _notice = tx('{0} needs about {1} s to buffer – starting {2} now', [
        best.quality.resolutionLabel,
        e.etaSeconds.round(),
        b.quality.resolutionLabel
      ]);
      _current = b;
      _attempt++;
      _playerKey = '${b.id}#$_attempt';
    });
    await _prepare();
  }

  /// Something plays: hand the pending best torrent to the upgrader.
  void _maybeStartPendingUpgrade() {
    final a = _pendingCandidate;
    final s = _pending;
    if (a == null || s == null || _current.id == a.id) return;
    // Nothing of ours competes for the swarm bandwidth any more.
    if (!_current.isTorrent || _current.isBuiltIn) _pausePending(false);
    if (!upgradeLanguageAllowed(_current, a, widget.choice.prefs)) {
      upgradeLog('fast start: ${_current.originName} has another audio '
          'language than ${a.originName}: no switch');
      _dropPending();
      return;
    }
    _cancelUpgrade();
    final gen = _upgradeGen;
    final now = _current;
    final ranked = RankedCandidate(a, Demotion.none, effectiveHeight(a));
    final u = _upgrader = TorrentUpgrader(
      candidate: ranked,
      torrent: RunningSessionUpgradeTorrent(_runtime, s),
      handle: _handle,
      probe: widget.upgradeProbe ?? _probe,
      gate: UpgradeGate(planned: true, minAhead: const Duration(seconds: 30)),
    );
    unawaited(() async {
      final ok = await u.run();
      if (_upgrader == u) _upgrader = null;
      // 4.7.5 G: cancelled by the host (a fallback took over, the user
      // chose, leaving): the host decides what happens to the download.
      if (u.cancelled) return;
      if (!ok) {
        if (_pending == s) _dropPending();
        return;
      }
      if (!mounted || gen != _upgradeGen || _current != now) {
        _dropPending();
        return;
      }
      final old = _session;
      final oldSub = _progressSub;
      _pending = null;
      _pendingCandidate = null;
      _pendingPaused = false;
      _failed.remove(a.id);
      setState(() {
        _current = a;
        _session = s;
        _url = u.url;
      });
      _progressSub = s.progress.listen((p) => _onProgress(a, s, p));
      unawaited(oldSub?.cancel());
      if (old != null) unawaited(_runtime.close(old));
      if (mounted) {
        showPlayerToast(context, tx('Upgraded to {0}', [u.qualityLabel]));
      }
    }());
  }

  void _dropPending() {
    final s = _pending;
    final a = _pendingCandidate;
    _pending = null;
    _pendingCandidate = null;
    _pendingPaused = false;
    if (a != null) _failed.remove(a.id);
    if (s != null) unawaited(_runtime.close(s));
  }

  /// Every fallback failed while the best one downloads: wait for it.
  Future<bool> _playPending() async {
    final a = _pendingCandidate;
    final s = _pending;
    if (a == null || s == null) return false;
    _pending = null;
    _pendingCandidate = null;
    _cancelUpgrade();
    await _runtime.close(s, keep: true);
    if (!mounted) return false;
    _failed.remove(a.id);
    _acceptSlow.add(a.id);
    setState(() {
      _notice = tx('No faster source found – playing the best one');
      _current = a;
      _attempt++;
      _playerKey = '${a.id}#$_attempt';
    });
    await _prepare();
    return true;
  }

  /// The swarm died while the player runs (no peers, no new bytes): when
  /// the player is stuck too, the next source takes over at the same spot.
  void _onPlayingStall(TorrentSession s, String reason) {
    if (_handle.playing) return;
    unawaited(_advance(reason,
        _handle.position > Duration.zero ? _handle.position : _resumeAt));
  }

  /// [c] failed the health check: check the next candidate (app language
  /// first, its lower qualities, then English: the ranking's order);
  /// when none is left or enough were checked, play the best slow one.
  Future<void> _advanceSlow(SourceCandidate c, TorrentHealth h) async {
    _slow[c.id] = h;
    _recordFailedCandidate(c, recordHash: true);
    await _closeSession();
    if (!mounted) return;
    final more = widget.fallbackRanked;
    if (more != null && fallbackOrder(_ranked, failed: _failed).isEmpty) {
      try {
        await more.timeout(const Duration(seconds: 10));
      } catch (_) {}
      if (!mounted) return;
    }
    final next = _healthChecks >= maxHealthChecks
        ? null
        : fallbackOrder(_ranked, failed: _failed)
            .where((r) => !_isHashFailed(r.candidate))
            .firstOrNull;
    SourceCandidate? pick = next?.candidate;
    if (pick == null || (pick.isTorrent && _healthChecks >= maxHealthChecks)) {
      if (_pending != null) {
        await _playPending();
        return;
      }
      pick = bestSlow();
      if (pick == null) {
        setState(() => _error =
            tx('No other source worked. Last error: {0}', [tx('Too slow.')]));
        return;
      }
      _acceptSlow.add(pick.id);
      _failed.remove(pick.id);
    }
    setState(() {
      _notice = _acceptSlow.contains(pick!.id)
          ? tx('No faster source found – playing the best one')
          : tx('Source too slow ({0}) – checking the next one', [h.speedLabel]);
      _current = pick;
      _attempt++;
      _playerKey = '${pick.id}#$_attempt';
    });
    await _prepare();
  }

  /// The slow torrent closest to its bitrate, still in the ranking.
  SourceCandidate? bestSlow() {
    SourceCandidate? best;
    double ratio = -1;
    for (final r in _ranked) {
      final h = _slow[r.candidate.id];
      if (h == null) continue;
      if (h.ratio > ratio) {
        ratio = h.ratio;
        best = r.candidate;
      }
    }
    return best;
  }

  Future<void> _closeSession() async {
    final s = _session;
    _session = null;
    // close() stops the session's polling before its first await, so a
    // disposed route leaves no timers behind.
    final closing = s == null ? null : _runtime.close(s);
    final sub = _progressSub;
    _progressSub = null;
    _progress = null;
    await sub?.cancel();
    await closing;
  }

  /// Moves to the next ranked source. Returns whether there was one.
  Future<bool> _advance(
    String reason,
    Duration? position, {
    bool quiet = false,
    bool skipTorrents = false,
  }) async {
    final failedOne = _current;
    final from = _upgradedFrom;
    if (from != null) {
      // The upgrade torrent stalled or broke: back to the built-in stream
      // at the same spot.
      _upgradedFrom = null;
      _failed.add(failedOne.id);
      await _closeSession();
      if (!mounted) return false;
      showPlayerToast(
          context, tx('Torrent too slow, back to {0}', [from.originName]),
          icon: Icons.sd_rounded);
      setState(() {
        _current = from;
        _attempt++;
        _playerKey = '${from.id}#$_attempt';
        _resumeAt = position ?? _handle.position;
      });
      await _prepare();
      return true;
    }
    _cancelUpgrade();
    _recordFailedCandidate(failedOne, recordHash: true);
    await _closeSession();
    if (!mounted) return false;
    // 4.7.5 G: the fast start's torrent waits no longer for this one.
    _pausePending(false);
    final more = widget.fallbackRanked;
    if (more != null && fallbackOrder(_ranked, failed: _failed).isEmpty) {
      // A resume from the cache failed: wait for the search it started.
      try {
        await more.timeout(const Duration(seconds: 10));
      } catch (_) {}
      if (!mounted) return false;
    }
    // Buffering: the stream is too heavy for the connection, so go to
    // the best lighter one (same position); a dead link: just the next.
    final lighter = isBufferingReason(reason)
        ? lowerBitrateFallback(_ranked, failedOne,
            failed: _failed, prefs: widget.choice.prefs)
        : null;
    final next =
        (lighter != null &&
                !(skipTorrents && lighter.candidate.isTorrent) &&
                !_isHashFailed(lighter.candidate))
            ? lighter
            : fallbackOrder(_ranked, failed: _failed)
                .where((r) =>
                    !(skipTorrents && r.candidate.isTorrent) &&
                    !_isHashFailed(r.candidate))
                .firstOrNull;
    if (next == null) {
      if (_pending != null) return _playPending();
      setState(() =>
          _error = tx('No other source worked. Last error: {0}', [reason]));
      return false;
    }
    if (!quiet) {
      showToast(
          context,
          duration: const Duration(seconds: 4),
          lighter != null && next == lighter
              ? tx(
                  '{0} kept buffering. Switching to a lighter {1} stream from {2} at the same spot…',
                  [
                      failedOne.originName,
                      next.candidate.quality.resolutionLabel,
                      next.candidate.originName
                    ])
              : tx('{0} did not play ({1}). Trying {2}…',
                  [failedOne.originName, reason, next.candidate.originName]));
    }
    setState(() {
      _current = next.candidate;
      _attempt++;
      _playerKey = '${_current.id}#$_attempt';
      _resumeAt = position ?? _resumeAt;
    });
    await _prepare();
    // 4.5.1 item 6: the first built-in failed and another built-in took
    // over; the upgrade was cancelled with it, so look again.
    if (mounted && _current.isBuiltIn) {
      upgradeLog('fell back to ${_current.originName}: upgrade restarts');
      _maybeStartUpgrade();
    }
    return true;
  }

  Future<bool> _onPlayerFailure(String reason, Duration? position) {
    // Let the failing player finish its frame before it is replaced.
    final c = Completer<bool>();
    scheduleMicrotask(() async => c.complete(await _advance(reason, position)));
    return c.future;
  }

  /// The Language sheet picked another source: play it from here.
  Future<void> _playAlternative(String id) async {
    final picked =
        _ranked.where((r) => r.candidate.id == id).firstOrNull?.candidate;
    if (picked == null || !mounted) return;
    debugPrint('[Language] switch source to ${picked.originName} '
        '${picked.quality.summary()} at ${_handle.position}');
    _cancelUpgrade();
    _dropPending();
    await _closeSession();
    if (!mounted) return;
    setState(() {
      _current = picked;
      _attempt++;
      _playerKey = '${_current.id}#$_attempt';
      _resumeAt = _handle.position;
      _upgradedFrom = null;
      _error = null;
    });
    await _prepare();
  }

  Future<void> _chooseAnother() async {
    if (_chooserOpen) return;
    _chooserOpen = true;
    final choice = await showAdaptiveSheet<SourceChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => SourceChooser(
        initial: GatherSnapshot(
          <SourceCandidate>[for (final r in _ranked) r.candidate],
          const <JobStatus>[],
          complete: true,
        ),
        prefs: widget.choice.prefs,
        title: widget.title,
        autoPlay: false,
        exclude: _failed,
      ),
    );
    _chooserOpen = false;
    final picked = choice?.chosen;
    if (!mounted || picked == null) return;
    // Cancel first: an upgrade finishing while the old session closes
    // would otherwise hand over its session and leave it downloading.
    _cancelUpgrade();
    _dropPending();
    await _closeSession();
    if (!mounted) return;
    setState(() {
      _current = picked.candidate;
      _attempt++;
      _playerKey = '${_current.id}#$_attempt';
      _upgradedFrom = null;
      _error = null;
    });
    await _prepare();
  }

  // --- 4.5.0 item 2: the torrent upgrade ---------------------------------

  void _maybeStartUpgrade() {
    final up = widget.upgrade;
    if (up == null || !_current.isBuiltIn) return;
    // 4.7.5 G: the fast start's best torrent is the upgrade.
    if (_pendingCandidate != null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_runUpgrade(up));
    });
  }

  void _cancelUpgrade() {
    _upgradeGen++;
    final u = _upgrader;
    _upgrader = null;
    u?.cancel();
  }

  /// At most this many torrents are tried per built-in stream.
  static const _maxUpgradeAttempts = 3;

  Future<void> _runUpgrade(UpgradeOptions up) async {
    final gen = ++_upgradeGen;
    bool stale() => !mounted || gen != _upgradeGen;
    await _prefs.ensureLoaded();
    // The one-time torrent notice is not shown mid-film: no upgrade until
    // it was accepted once.
    if (!_prefs.autoUpgrade || !_prefs.torrentNoticeAccepted) {
      upgradeLog('off: auto-upgrade ${_prefs.autoUpgrade}, torrent notice '
          'accepted ${_prefs.torrentNoticeAccepted}');
      return;
    }
    final blocked = await _runtime.blockedReason(_prefs);
    if (blocked != null) {
      upgradeLog('off: $blocked');
      return;
    }
    List<RankedCandidate> ranked;
    try {
      // The full search (add-ons included) can take a while on a slow
      // network; 4.5.0 gave up after 20 s and so never upgraded there.
      ranked = await up.ranked.timeout(const Duration(seconds: 90));
    } catch (e) {
      upgradeLog('off: the search did not finish ($e)');
      return;
    }
    for (var attempt = 1; attempt <= _maxUpgradeAttempts; attempt++) {
      if (stale()) return;
      if (!_current.isBuiltIn || _upgradedFrom != null) {
        upgradeLog('off: ${_current.originName} is not a built-in stream');
        return;
      }
      final done = await _upgradeOnce(up, ranked, gen, attempt);
      if (done) return;
    }
  }

  /// One upgrade attempt; true when there is nothing more to try (switched,
  /// cancelled, no candidate), false to try the next torrent.
  Future<bool> _upgradeOnce(UpgradeOptions up, List<RankedCandidate> ranked,
      int gen, int attempt) async {
    bool stale() => !mounted || gen != _upgradeGen;
    final now = _current;
    final currentRanked = ranked.firstWhere((r) => r.candidate.id == now.id,
        orElse: () =>
            RankedCandidate(now, Demotion.none, effectiveHeight(now)));
    final pick = pickUpgrade(ranked, currentRanked, up.prefs,
        runtime: up.runtime, exclude: _upgradeTried);
    if (pick == null) return true;
    upgradeLog('attempt $attempt/$_maxUpgradeAttempts');
    _upgradeTried.add(pick.candidate.id);
    TorrentSession session;
    try {
      session = await _runtime.open(pick.candidate.stream!, _prefs);
    } catch (e) {
      upgradeLog('could not add ${pick.candidate.originName}: $e');
      return false;
    }
    if (stale() || _current != now) {
      unawaited(_runtime.close(session));
      return true;
    }
    final torrent = SessionUpgradeTorrent(_runtime, session)
      ..probe = TorrentHealthProbe(
          fallbackKbps:
              estimateBitrate(pick.candidate, runtime: up.runtime).kbps,
          runtime: up.runtime);
    final u = _upgrader = TorrentUpgrader(
      candidate: pick,
      torrent: torrent,
      handle: _handle,
      probe: widget.upgradeProbe ?? _probe,
    );
    final ok = await u.run();
    if (_upgrader == u) _upgrader = null;
    if (!ok) {
      // Cancelled or too close to the end: stop; a dead or slow torrent:
      // the next one may do.
      final why = u.reason ?? '';
      // Not its fault: it may be tried again for the next built-in.
      if (u.cancelled) _upgradeTried.remove(pick.candidate.id);
      return u.cancelled || stale() || why == 'near the end';
    }
    if (!mounted || gen != _upgradeGen || _current != now || u.cancelled) {
      unawaited(_runtime.close(session));
      return true;
    }
    setState(() {
      _upgradedFrom = now;
      _current = pick.candidate;
      _session = session;
      _url = u.url;
    });
    _progressSub = session.progress.listen((p) {
      final speed = p.status?.downSpeed ?? 0;
      if (speed > 0) NetworkMeter.instance.recordTorrent(speed);
    });
    showPlayerToast(context, tx('Upgraded to {0}', [u.qualityLabel]));
    return true;
  }

  /// The hidden second player: prepares the torrent at [at], muted and
  /// paused, to prove it decodes there before the visible one switches.
  Future<bool> _probe(String url, Duration at) async {
    if (!mounted) return false;
    if (isDesktop) return desktopUpgradeProbe(url, at);
    final c = BetterPlayerController(
      const BetterPlayerConfiguration(
        autoPlay: false,
        handleLifecycle: false,
        autoDispose: false,
        controlsConfiguration:
            BetterPlayerControlsConfiguration(showControls: false),
      ),
    );
    setState(() => _probeController = c);
    try {
      await c
          .setupDataSource(
            BetterPlayerDataSource(BetterPlayerDataSourceType.network, url,
                videoFormat: BetterPlayerVideoFormat.other,
                cacheConfiguration:
                    const BetterPlayerCacheConfiguration(useCache: false)),
            initialPosition: at,
          )
          .timeout(const Duration(seconds: 25));
      await c.setVolume(0);
      return c.isVideoInitialized() == true;
    } catch (_) {
      return false;
    } finally {
      if (mounted) setState(() => _probeController = null);
      // After the frame drops its widget.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        try {
          c.dispose(forceDispose: true);
        } catch (_) {}
      });
    }
  }

  // --- 4.5.0 item 6: the resume cache ---------------------------------------

  Future<void> _stopAndRecord() async {
    final t = widget.resumeTitle;
    final s = _session;
    _session = null;
    final sub = _progressSub;
    _progressSub = null;
    unawaited(sub?.cancel());
    var keep = false;
    if (t != null && _error == null) {
      try {
        keep = await _resume.recordStop(
          titleKey: t.key,
          candidate: _current,
          position: _handle.position,
          duration: _handle.duration,
          watched: _handle.watched,
          title: t.title,
          subtitle: t.subtitle,
        );
      } catch (_) {}
    } else if (t != null) {
      _resume.playing.remove(t.key);
    }
    if (s != null) await _runtime.close(s, keep: keep ? true : null);
  }

  @override
  void dispose() {
    SpeedTestService.instance.idle();
    _languageTimer?.cancel();
    _cancelUpgrade();
    _dropPending();
    unawaited(_stopAndRecord());
    for (final c in _warmedHere) {
      unawaited(SourcePrebuffer.instance
          .release(c, runtime: _runtime, prefs: _prefs)
          .catchError((Object _) {}));
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    if (error != null) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const Icon(Icons.error_outline_rounded,
                      color: Colors.white, size: 40),
                  const SizedBox(height: 12),
                  Text(error,
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white)),
                  const SizedBox(height: 16),
                  Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                    TextButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      style:
                          TextButton.styleFrom(foregroundColor: Colors.white),
                      child: Text(tx('Close')),
                    ),
                    const SizedBox(width: 12),
                    FilledButton(
                      onPressed: _chooseAnother,
                      child: Text(tx('Choose another')),
                    ),
                  ]),
                ],
              ),
            ),
          ),
        ),
      );
    }
    final c = _current;
    if (c.origin == CandidateOrigin.addon && _url == null) {
      return _hostScaffold(TorrentBufferingView(
        progress:
            _progress ?? const TorrentProgress(TorrentPhase.connecting, null),
        title: widget.title,
        sourceLabel: '${c.originName} · ${c.quality.summary()}',
        notice: _notice,
        onCancel: () => Navigator.of(context).maybePop(),
        onSkip: () => unawaited(_advance('skipped', _resumeAt, quiet: true)),
      ));
    }
    final player = widget.builder(
      context,
      PlayerLaunch(
        candidate: c,
        url: _url,
        resumeAt: _resumeAt,
        attempt: _attempt,
        onSourceFailure: _onPlayerFailure,
        handle: _handle,
        startupTimeout:
            c.isTorrent && !c.isDebrid ? torrentStartupTimeout : null,
      ),
    );
    final keyed =
        KeyedSubtree(key: ValueKey<String>(_playerKey), child: player);
    final session = _session;
    final probe = _probeController;
    // One shape whatever is shown, so an upgrade does not rebuild the player.
    return _hostScaffold(Stack(
      children: <Widget>[
        Positioned.fill(child: keyed),
        if (session != null)
          Positioned(
            key: const ValueKey<String>('torrent-chip'),
            left: 12,
            bottom: 12 + MediaQuery.paddingOf(context).bottom,
            child: IgnorePointer(
                child: TorrentStatsChip(progress: session.progress)),
          ),
        if (probe != null)
          Positioned(
            key: const ValueKey<String>('upgrade-probe'),
            left: 0,
            top: 0,
            width: 2,
            height: 2,
            child: IgnorePointer(
              child: Opacity(
                opacity: 0,
                child: BetterPlayer(controller: probe),
              ),
            ),
          ),
      ],
    ));
  }

  /// Long: the host gives up on a torrent only on a real stall.
  static const torrentStartupTimeout = Duration(seconds: 180);

  /// "Trying the next source" snack bars need a Scaffold on every screen
  /// the host shows (the player brings its own).
  Widget _hostScaffold(Widget child) =>
      Scaffold(backgroundColor: Colors.black, body: child);
}
