import '../experience/desktop_experience.dart';
import '../../main.dart' show settingsProvider;
import '../../functions/subtitle_style.dart';
import '../../models/wellness.dart';
import '../../provider/wellness_provider.dart';
import '../../cloud/azonne_account.dart' show azonneUuid;
import '../../cloud/profile_storage.dart';
import '../playback_activity.dart';
import 'viewing_metadata.dart';
// The PC player: libmpv (media_kit) with AZonne's own controls, made for
// mouse and keyboard, and the Android player's policies (language rules,
// source fallback, the in-place torrent upgrade, resume, Up next).
import '../../local/files_in_use.dart';
import '../../local/video_types.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart'
    show DragToResizeArea, ResizeEdge;
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../key_mods.dart';
import '../../catalog/play_queue.dart';
import '../../functions/language_names.dart';
import '../../functions/player_fullscreen.dart';
import '../../l10n/tx.dart';
import '../../mobile/queue_playback.dart';
import '../../sources/language_alternatives.dart';
import '../../skip/skip_segments.dart';
import '../../sources/language_policy.dart';
import '../../sources/playback_prefs.dart';
import '../../sources/torrent_upgrade.dart';
import '../../sources/ui/mini_player.dart';
import '../desktop_files.dart';
import '../desktop_settings.dart';
import '../desktop_window.dart';
import '../../gamepad/pad_core.dart';
import '../external_player.dart';
import '../now_playing.dart';
import 'desktop_hdr.dart';
import 'desktop_language.dart';

/// One quality of the source.
class DesktopQuality {
  const DesktopQuality(
    this.label,
    this.url, {
    this.headers = const <String, String>{},
  });
  final String label;
  final String url;
  final Map<String, String> headers;
}

/// The item after this one (next episode, next in the queue).
class DesktopUpNext {
  const DesktopUpNext({required this.title, this.subtitle, required this.play});
  final String title;
  final String? subtitle;

  /// Opens it. [replace]: push it in place of the player route; false when
  /// the player was in the mini window (closed by then), so it is pushed.
  final Future<void> Function(NavigatorState navigator, bool replace) play;
}

/// Everything the player needs for one session.
class DesktopPlaybackSpec {
  const DesktopPlaybackSpec({
    required this.title,
    required this.qualities,
    required this.appLanguage,
    this.subtitle,
    this.sourceLabel,
    this.artworkUrl,
    this.subtitles = const <DesktopSubtitle>[],
    this.startAt,
    this.handle,
    this.onSourceFailure,
    this.startupTimeout = const Duration(seconds: 20),
    this.hints = const StreamLanguageHints(),
    this.titleKey,
    this.fetchOnline,
    this.onSave,
    this.onExit,
    this.upNext,
    this.live = false,
    this.audioFile,
    this.resumeAt,
    this.onPlaybackFailed,
    this.nextEpisode,
    this.claimQueue = false,
    this.tmdbId,
    this.skipKey,
    this.viewing,
  });

  final String title;
  final String? subtitle;
  final String? sourceLabel;
  final String? artworkUrl;
  final List<DesktopQuality> qualities;
  final List<DesktopSubtitle> subtitles;
  final Duration? startAt;
  final PlayerHandle? handle;
  final Future<bool> Function(String reason, Duration? position)?
      onSourceFailure;
  final Duration startupTimeout;
  final String appLanguage;
  final StreamLanguageHints hints;
  final String? titleKey;

  /// OpenSubtitles for the wanted languages when nothing else has them.
  final Future<List<DesktopSubtitle>> Function(List<String> languages)?
      fetchOnline;

  /// Progress, every 15 s, on pause and at the end (Continue watching).
  final Future<void> Function(Duration position, Duration duration)? onSave;

  /// The route is closing; the value the player route pops with.
  final Object? Function(Duration position, Duration duration)? onExit;
  final DesktopUpNext? upNext;
  final bool live;

  /// A separate audio file (offline HLS downloads with their own track).
  final String? audioFile;

  /// Asks where to resume once the duration is known (add-on resume).
  final Duration? Function(Duration duration)? resumeAt;

  /// Without [onSourceFailure]: called with the error to show it.
  final void Function(String error)? onPlaybackFailed;

  /// The next episode of a series (when no queue goes on).
  final DesktopUpNext? nextEpisode;

  /// Takes the play queue's entry for this title (Play all, 4.5.1).
  final bool claimQueue;
  final int? tmdbId;

  /// Intro / credits lookup (4.7.0 item I); null: chapters only.
  final SkipKey? skipKey;
  final ViewingMetadata? viewing;
}

/// Whether an mpv error means the source cannot play. A PC without a working
/// audio output (no speakers, HDMI audio off) still shows the video, so
/// audio-device errors do not count as a failed source.
bool isFatalPlayerError(String e) {
  final l = e.toLowerCase();
  if (l.contains('audio device') ||
      l.contains('audio output') ||
      l.contains('no sound')) {
    return false;
  }
  return true;
}

class DesktopPlayerView extends StatefulWidget {
  const DesktopPlayerView({super.key, required this.spec});
  final DesktopPlaybackSpec spec;

  @override
  State<DesktopPlayerView> createState() => DesktopPlayerViewState();
}

enum _Menu { none, language, subtitles, quality, speed, queue }

class DesktopPlayerViewState extends State<DesktopPlayerView>
    implements NowPlayingControls, ProfilePlaybackControls {
  late final Player player;
  late final VideoController video;
  late final DesktopLanguagePolicy language;
  final FocusNode _focus = FocusNode(debugLabel: 'desktop-player');
  final List<StreamSubscription<Object?>> _subs = [];
  final List<DesktopSubtitle> _external = [];

  DesktopPlaybackSpec get spec => widget.spec;
  DesktopSettings get settings => DesktopSettings.instance;

  late final WellnessPlaybackTracker _viewingTracker;
  late final String _viewingOwner;
  Future<void>? _saving;
  bool _saveAgain = false;
  bool _finished = false;

  void _updateViewingClock() {
    final active = _hdr ?? player;
    if (!_closing &&
        _started &&
        active.state.playing &&
        !active.state.buffering) {
      _viewingTracker.play();
    } else {
      _viewingTracker.pause();
    }
  }

  int _quality = 0;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _buffer = Duration.zero;
  bool _playing = false;
  bool _buffering = true;
  bool _started = false;
  double _volume = 100;
  bool _muted = false;
  double _rate = 1;
  Tracks _tracks = const Tracks();
  Track _track = const Track();
  String? _gamma;
  String? _error;

  bool _controlsVisible = true;
  Timer? _hideTimer;
  _Menu _menu = _Menu.none;
  String? _toast;
  Timer? _toastTimer;
  Timer? _clickTimer;
  Timer? _watchdog;
  Timer? _stallTimer;
  Timer? _saveTimer;
  Timer? _reportTimer;
  int _waited = 0;
  bool _failureReported = false;
  bool _closing = false;
  bool _onlineAsked = false;
  bool _policyBusy = false;
  bool _policyAgain = false;
  int? _upNextCountdown;
  Timer? _upNextTimer;
  bool _upNextDismissed = false;
  bool _seekDrag = false;
  double _seekDragValue = 0;

  // The HDR window (libmpv gpu-next in its own window).
  Player? _hdr;
  bool _hdrOffered = false;

  PadRegistration? _padReg;

  @override
  void initState() {
    super.initState();
    PlaybackActivity.enter();
    _saveForViewer = ProfileStorage.bind(_drainSaves);
    _padReg = GamepadInput.instance.register(
      _onPad,
      context: context,
      hints: _padHints,
    );
    _viewingTracker = WellnessPlaybackTracker(id: azonneUuid());
    _viewingOwner = WellnessProvider.instance.activeOwnerId;
    _volume = settings.volume;
    language = DesktopLanguagePolicy(
      appLanguage: spec.appLanguage,
      hints: spec.hints,
      titleKey: spec.titleKey,
    );
    _external.addAll(spec.subtitles);
    player = Player(
      configuration: const PlayerConfiguration(
        title: 'AZonne',
        bufferSize: 128 * 1024 * 1024,
        logLevel: MPVLogLevel.warn,
        protocolWhitelist: [
          'udp',
          'rtp',
          'tcp',
          'tls',
          'data',
          'file',
          'http',
          'https',
          'crypto',
          'httpproxy',
        ],
      ),
    );
    video = VideoController(
      player,
      configuration: VideoControllerConfiguration(
        enableHardwareAcceleration: settings.hardwareDecoding,
        hwdec: settings.hardwareDecoding ? 'auto-safe' : 'no',
      ),
    );
    spec.handle?.switcher = _switchTo;
    spec.handle?.switchBusy = _switchBusy;
    if (spec.claimQueue) {
      _queueEntry = PlayQueue.instance.claim(tmdbId: spec.tmdbId);
      if (_queueEntry != null) {
        debugPrint('[PlayQueue] desktop player plays "${_queueEntry!.title}"');
      }
    }
    PlayQueue.instance.addListener(_onQueueChanged);
    if (!spec.live) {
      final skip = _skip = SkipSession(
        key: spec.skipKey,
        seek: (to) => player.seek(to),
        autoSkipIntro: PlaybackPrefs.instance.autoSkipIntro,
        autoSkipCredits: PlaybackPrefs.instance.autoSkipCredits,
      );
      skip.addListener(_onSkipChanged);
      skip.autoSkipped.addListener(() => _showToast(tx('Intro skipped')));
    }
    _listen();
    unawaited(PlayerFullscreen.enter());
    unawaited(
      DesktopWindow.instance.setTitle(
        spec.subtitle == null ? spec.title : '${spec.title} · ${spec.subtitle}',
      ),
    );
    NowPlaying.instance.claim(
      this,
      NowPlayingInfo(
        title: spec.title,
        subtitle: spec.subtitle,
        artworkUrl: spec.artworkUrl,
        hasNext: _upNext != null,
        live: spec.live,
      ),
      this,
    );
    unawaited(_open(start: spec.startAt));
    _startWatchdog();
    _saveTimer = Timer.periodic(const Duration(seconds: 15), (_) => _save());
    _reportTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final active = _hdr;
      if (active != null) {
        _position = active.state.position;
        _playing = active.state.playing;
      }
      _updateViewingClock();
      spec.handle?.report(_position, _duration, isPlaying: _playing);
      _miniPlaying.value = _playing;
      _miniProgress.value = _duration.inMilliseconds <= 0
          ? 0
          : (_position.inMilliseconds / _duration.inMilliseconds)
              .clamp(0, 1)
              .toDouble();
      NowPlaying.instance.update(
        this,
        (i) => i.copyWith(
          playing: _playing,
          position: _position,
          duration: _duration,
        ),
      );
    });
    _poke();
  }

  NativePlayer? get _native =>
      player.platform is NativePlayer ? player.platform as NativePlayer : null;

  Future<void> _configure(NativePlayer n) async {
    final props = <String, String>{
      ...inAppVideoOptions(settings),
      'alang': language.audioOrder.join(','),
      // Subtitles are chosen by the language rules, not by mpv.
      'sid': 'no',
      'slang': '',
      'sub-auto': 'no',
      'cache': 'yes',
      'demuxer-readahead-secs': '60',
      'network-timeout': '20',
      'volume': '$_volume',
    };
    if (spec.audioFile != null) props['audio-files'] = spec.audioFile!;
    for (final e in props.entries) {
      try {
        await n.setProperty(e.key, e.value);
      } catch (_) {}
    }
    if (_diag) {
      final back = <String>[];
      for (final k in const [
        'hwdec',
        'tone-mapping',
        'hdr-compute-peak',
        'target-trc',
        'target-prim',
        'alang',
        'sid',
      ]) {
        try {
          back.add('$k=${await n.getProperty(k)}');
        } catch (_) {}
      }
      debugPrint('[diag] mpv ${back.join(' ')}');
    }
  }

  /// Support/diagnostics: FQ_PLAYER_LOG=1 logs the mpv options, the audio
  /// tracks of the file and the selected one.
  static final bool _diag =
      (Platform.environment['FQ_PLAYER_LOG'] ?? '').isNotEmpty;

  void _logTracks() {
    if (!_diag) return;
    final list = realAudio(_tracks)
        .map(
          (a) =>
              '${a.id}:${a.language ?? '-'}:${a.title ?? '-'}:${a.codec ?? '-'}',
        )
        .join(' | ');
    debugPrint(
      '[diag] audio tracks [$list] selected=${_track.audio.id}'
      ':${_track.audio.language ?? '-'}',
    );
  }

  Future<void> _open({Duration? start, bool keepTracks = false}) async {
    final q = currentQuality;
    final n = _native;
    final keepAudio = keepTracks ? _track.audio : null;
    final keepSub = keepTracks ? _track.subtitle : null;
    if (n != null) await _configure(n);
    await player.open(
      Media(
        _inUse(q.url),
        httpHeaders: q.headers.isEmpty ? null : q.headers,
        start: start,
      ),
      play: true,
    );
    await player.setRate(_rate);
    if (keepAudio != null && keepAudio.id != 'auto') {
      // Same stream ids after a quality change or an upgrade of the same title.
      unawaited(
        _whenTracks().then((_) async {
          final same = realAudio(
            _tracks,
          ).where((a) => a.language == keepAudio.language).firstOrNull;
          if (same != null) await player.setAudioTrack(same);
          if (keepSub != null && keepSub.id != 'no') {
            await _restoreSubtitle(keepSub);
          }
        }),
      );
    }
  }

  Future<void> _whenTracks() async {
    for (var i = 0; i < 40; i++) {
      if (realAudio(_tracks).isNotEmpty) return;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  Future<void> _restoreSubtitle(SubtitleTrack t) async {
    final ext = _external.where((e) => e.name == t.title).firstOrNull;
    if (ext != null) {
      await player.setSubtitleTrack(ext.toTrack());
      return;
    }
    final same = realSubtitles(
      _tracks,
    ).where((s) => s.language == t.language && s.title == t.title).firstOrNull;
    if (same != null) await player.setSubtitleTrack(same);
  }

  void _listen() {
    final s = player.stream;
    _subs.add(
      s.position.listen((p) {
        if (_hdr != null) return;
        _position = p;
        if (!_started && p > const Duration(milliseconds: 300)) _markStarted();
        _skip?.onPosition(p, _duration);
        _checkUpNext();
        // The seek bar moves at 10 Hz while it is on screen; nothing to
        // rebuild while the controls are hidden.
        final now = DateTime.now();
        if (mounted &&
            !_seekDrag &&
            (_controlsVisible || DesktopWindow.instance.compact.value) &&
            now.difference(_lastPosPaint) >=
                const Duration(milliseconds: 100)) {
          _lastPosPaint = now;
          setState(() {});
        }
      }),
    );
    _subs.add(
      s.duration.listen((d) {
        _duration = d;
        if (d > Duration.zero && !_skipLoading) {
          _skipLoading = true;
          unawaited(_loadSkip(d));
        }
        final r = spec.resumeAt;
        if (r != null && d > Duration.zero && !_resumeAsked) {
          _resumeAsked = true;
          final at = r(d);
          if (at != null && at > Duration.zero) {
            unawaited(player.seek(at));
            _showToast(tx('Resumed at {0}', [_fmt(at)]));
          }
        }
        if (mounted) setState(() {});
      }),
    );
    _subs.add(s.buffer.listen((b) => _buffer = b));
    _subs.add(
      s.playing.listen((p) {
        _playing = p;
        _updateViewingClock();
        if (!p) _save();
        if (mounted) setState(() {});
        _poke();
      }),
    );
    _subs.add(
      s.buffering.listen((b) {
        _buffering = b;
        _updateViewingClock();
        if (b && _started) {
          _stallTimer?.cancel();
          _stallTimer = Timer(spec.startupTimeout * 2, () {
            if (_buffering && mounted) {
              unawaited(
                _fail(
                  tx('Stuck buffering for {0} s', [
                    (spec.startupTimeout * 2).inSeconds,
                  ]),
                  _position,
                ),
              );
            }
          });
        } else {
          _stallTimer?.cancel();
        }
        if (mounted) setState(() {});
      }),
    );
    _subs.add(
      s.tracks.listen((t) {
        _tracks = t;
        _logTracks();
        _applyPolicySoon();
        if (mounted) setState(() {});
      }),
    );
    _subs.add(
      s.track.listen((t) {
        final changed = _track.audio.id != t.audio.id;
        _track = t;
        if (changed) _logTracks();
        if (mounted) setState(() {});
      }),
    );
    _subs.add(
      s.volume.listen((v) {
        if (!_muted) _volume = v;
      }),
    );
    _subs.add(s.rate.listen((r) => _rate = r));
    _subs.add(
      s.completed.listen((done) {
        if (!done || _hdr != null) return;
        _finished = true;
        _viewingTracker.pause();
        _save();
        if (spec.live) return;
        if (_upNext != null && !_upNextDismissed && _autoAdvance) {
          unawaited(_playUpNext());
        } else if (!_closing) {
          unawaited(close());
        }
      }),
    );
    _subs.add(
      s.error.listen((e) {
        debugPrint('[player] $e');
        if (!_started && isFatalPlayerError(e)) {
          _error = e;
          unawaited(_fail(e, null));
          if (mounted) setState(() {});
        }
      }),
    );
    _subs.add(
      s.videoParams.listen((v) {
        _gamma = v.gamma;
        _maybeHdrWindow();
      }),
    );
  }

  bool _resumeAsked = false;

  // ---- skip intro / credits (4.7.0 item I) --------------------------------------

  SkipSession? _skip;
  bool _skipLoading = false;

  /// 'Auto-skip credits' off: the next episode starts only on a press.
  bool get _autoAdvance => _skip?.autoSkipCredits ?? true;

  void _onSkipChanged() {
    if (mounted) setState(() {});
    _checkUpNext();
  }

  Future<void> _loadSkip(Duration d) async {
    final chapters = <SkipChapter>[];
    final n = _native;
    if (n != null) {
      try {
        final count =
            int.tryParse(await n.getProperty('chapter-list/count')) ?? 0;
        for (var i = 0; i < count && i < 64; i++) {
          final title = await n.getProperty('chapter-list/$i/title');
          final time = double.tryParse(
            await n.getProperty('chapter-list/$i/time'),
          );
          if (time != null) {
            chapters.add(SkipChapter(title, (time * 1000).round()));
          }
        }
      } catch (e) {
        debugPrint('[skip] chapters: $e');
      }
    }
    await _skip?.load(d.inMilliseconds, chapters: chapters);
  }

  /// The Skip button / Enter: past the range, or on to the next episode at
  /// the credits (a movie's credits end it).
  void skipSegment() {
    final s = _skip;
    final seg = s?.active;
    if (s == null || seg == null) return;
    if (seg.type == IntroDbSegmentType.credits && _upNext != null) {
      unawaited(_playUpNext());
      return;
    }
    if (!s.skip() && seg.type == IntroDbSegmentType.credits) {
      unawaited(close());
    }
  }

  String _skipLabel(IntroDbSegment seg) => switch (seg.type) {
        IntroDbSegmentType.intro => tx('Skip intro'),
        IntroDbSegmentType.recap => tx('Skip recap'),
        IntroDbSegmentType.credits =>
          _upNext != null ? tx('Next episode') : tx('Skip credits'),
        IntroDbSegmentType.preview => tx('Skip preview'),
      };

  Widget _skipButton() {
    final seg = _skip!.active!;
    final mini = DesktopWindow.instance.compact.value;
    return Positioned(
      right: mini ? 12 : 32,
      bottom:
          mini ? (_controlsVisible ? 56 : 12) : (_controlsVisible ? 132 : 48),
      child: _SkipButton(
        key: const ValueKey('desktop-skip'),
        label: _skipLabel(seg),
        onPressed: skipSegment,
      ),
    );
  }

  DateTime _lastPosPaint = DateTime.fromMillisecondsSinceEpoch(0);

  // ---- queue (Play all) and next episode ----------------------------------------

  QueueEntry? _queueEntry;

  bool get _queueContinues =>
      _queueEntry != null &&
      PlayQueue.instance.current == _queueEntry &&
      PlayQueue.instance.hasNext;

  /// What N, the Next button and the end of the video play: the queue's next
  /// title while the queue goes on, else the next episode.
  DesktopUpNext? get _upNext {
    if (_queueContinues) {
      final n = PlayQueue.instance.next!;
      return DesktopUpNext(
        title: n.title,
        subtitle: tx('Up next in the queue'),
        play: (_, __) async => _advanceQueue(),
      );
    }
    return spec.nextEpisode;
  }

  Future<void> _advanceQueue() async {
    if (_queueEntry == null || PlayQueue.instance.current != _queueEntry) {
      return;
    }
    debugPrint(
      '[PlayQueue] desktop player advances from "${_queueEntry!.title}"',
    );
    _queueEntry = null;
    await _leave();
    QueuePlayback.continueAfterPlayer();
  }

  void _onQueueChanged() {
    if (mounted) setState(() {});
  }

  // ---- in-app mini player (browse while it plays, 4.5.1) ----------------------

  MiniPlayerSession? _miniSession;
  bool _inMini = false;
  final ValueNotifier<double> _miniProgress = ValueNotifier<double>(0);
  final ValueNotifier<bool> _miniPlaying = ValueNotifier<bool>(false);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scope = MiniPlayerScope.maybeOf(context);
    final session = scope?.session;
    if (session != _miniSession) {
      _miniSession = session;
      session?.hooks = MiniPlayerHooks(
        onCollapsed: _onCollapsed,
        onExpanded: _onExpanded,
        beforeClose: _beforeMiniClose,
        progress: _miniProgress,
        playing: _miniPlaying,
        onPlayPause: togglePlay,
      );
    }
    final inMini = scope?.inWindow ?? false;
    if (inMini != _inMini) {
      _inMini = inMini;
      if (!inMini) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _focus.requestFocus(),
        );
      }
    }
  }

  /// Shrinks the player into the app's mini window; the app stays usable
  /// (the details page, search, the library) while it plays.
  Future<void> collapseToMini() async {
    final s = _miniSession;
    if (s == null || _inMini || !mounted) return;
    setState(() => _menu = _Menu.none);
    if (DesktopWindow.instance.compact.value) {
      await DesktopWindow.instance.setCompact(false);
    }
    await MiniPlayerController.instance.collapse(s);
  }

  Future<void> expandFromMini() async {
    final s = _miniSession;
    if (s == null || !_inMini) return;
    await MiniPlayerController.instance.expand(s);
  }

  void _onCollapsed() {
    unawaited(PlayerFullscreen.exit());
    _focus.unfocus();
  }

  void _onExpanded() {
    unawaited(PlayerFullscreen.enter());
    _poke();
  }

  Future<void> _beforeMiniClose() async {
    _closing = true;
    await _save();
    try {
      await player.pause();
    } catch (_) {}
    final f = _started ? spec.onExit?.call(_position, _duration) : null;
    if (f is Function) {
      try {
        await (f as dynamic)();
      } catch (_) {}
    }
  }

  /// Closes the route, or the mini window when it plays there.
  Future<void> _leave() async {
    _closing = true;
    await closeHdrWindow();
    await _save();
    // Closing from the PC mini window brings the full app window back.
    if (DesktopWindow.instance.compact.value) {
      await DesktopWindow.instance.setCompact(false);
    }
    if (!mounted) return;
    if (_inMini) {
      await MiniPlayerController.instance.close(_miniSession);
      return;
    }
    final result = _started ? spec.onExit?.call(_position, _duration) : null;
    Navigator.of(context).maybePop(result);
  }

  void _markStarted() {
    _started = true;
    _buffering = false;
    _updateViewingClock();
    _watchdog?.cancel();
  }

  void _startWatchdog() {
    _watchdog = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted || _started || _failureReported) {
        t.cancel();
        return;
      }
      _waited++;
      if (_waited >= spec.startupTimeout.inSeconds) {
        t.cancel();
        unawaited(
          _fail(
            tx('Did not start in {0} s', [spec.startupTimeout.inSeconds]),
            null,
          ),
        );
      }
    });
  }

  Future<void> _fail(String reason, Duration? at) async {
    final h = spec.onSourceFailure;
    if (h == null) {
      if (!_started) {
        setState(() => _error = reason);
        spec.onPlaybackFailed?.call(reason);
      }
      return;
    }
    if (_failureReported) return;
    _failureReported = true;
    _watchdog?.cancel();
    _stallTimer?.cancel();
    final taken = await h(reason, at);
    if (!taken) {
      _failureReported = false;
      if (mounted) setState(() => _error = reason);
    }
  }

  // ---- language rules --------------------------------------------------------

  void _applyPolicySoon() {
    if (_policyBusy) {
      _policyAgain = true;
      return;
    }
    _policyBusy = true;
    unawaited(() async {
      try {
        do {
          _policyAgain = false;
          await _applyPolicy();
        } while (_policyAgain);
      } finally {
        _policyBusy = false;
      }
    }());
  }

  Future<void> _applyPolicy() async {
    await language.choices.ensureLoaded();
    if (realAudio(_tracks).isEmpty && !spec.live) return;
    var plan = language.plan(_tracks, _track, _external);
    if (plan.audio != null) {
      try {
        await player.setAudioTrack(plan.audio!);
      } catch (_) {}
    }
    if (language.userChoseSubtitle) return;
    if (plan.decision.needed &&
        plan.subtitle == null &&
        !_onlineAsked &&
        spec.fetchOnline != null) {
      _onlineAsked = true;
      try {
        final more = await spec.fetchOnline!(
          wantedSubtitleLanguages(
            audioLanguage: plan.audioLanguage,
            appLanguage: spec.appLanguage,
          ),
        )
            .timeout(const Duration(seconds: 12));
        _external.addAll(more);
        plan = language.plan(_tracks, _track, _external);
      } catch (e) {
        debugPrint('[player] online subtitles: $e');
      }
    }
    if (language.userChoseSubtitle) return;
    debugPrint(
      '[Language] app=${spec.appLanguage} audio=${plan.audioLanguage} -> ${plan.decision}',
    );
    final sub = plan.subtitle;
    try {
      if (sub == null) {
        if (_track.subtitle.id != 'no') {
          await player.setSubtitleTrack(SubtitleTrack.no());
        }
      } else if (sub is SubtitleTrack) {
        if (_track.subtitle.id != sub.id) await player.setSubtitleTrack(sub);
      } else if (sub is DesktopSubtitle) {
        if (_track.subtitle.title != sub.name) {
          await player.setSubtitleTrack(sub.toTrack());
        }
      }
    } catch (e) {
      debugPrint('[player] subtitle: $e');
    }
  }

  // ---- torrent upgrade / source switch ----------------------------------------

  bool _switching = false;

  /// The host waits with an upgrade while a switch, a quality change or the
  /// HDR window is in progress (4.5.1 upgrade-retry fix).
  bool _switchBusy() => _switching || _hdr != null || _seekDrag || !_started;

  Future<bool> _switchTo(UpgradeTarget target) async {
    if (!mounted || _switching) return false;
    _switching = true;
    try {
      return await _switchToInner(target);
    } finally {
      _switching = false;
    }
  }

  Future<bool> _switchToInner(UpgradeTarget target) async {
    if (!mounted) return false;
    final at = _position;
    final audio = _track.audio;
    final sub = _track.subtitle;
    final previous = currentQuality;
    final wasPlaying = _playing || !_started;
    try {
      final n = _native;
      if (n != null) await _configure(n);
      await player.open(
        Media(
          _inUse(target.url),
          httpHeaders: target.headers.isEmpty ? null : target.headers,
          start: at,
        ),
        play: wasPlaying,
      );
      _started = false;
      _waited = 0;
      final ok = await _waitStarted(const Duration(seconds: 25));
      if (!ok) {
        // 4.7.5 G: back to the source that played, at the same spot.
        await _restoreAfterFailedSwitch(previous, at, wasPlaying, audio);
        return false;
      }
      _started = true;
      // 4.7.5 G: the new source is the current one from now on (HDR
      // window, open externally, copy link, track reloads).
      _switchedTo = DesktopQuality(
        previous.label,
        target.url,
        headers: target.headers,
      );
      final same = realAudio(
        _tracks,
      ).where((a) => a.language == audio.language).firstOrNull;
      if (same != null) await player.setAudioTrack(same);
      if (sub.id != 'no') await _restoreSubtitle(sub);
      _showToast(tx('Upgraded to {0}', [target.qualityLabel]));
      return true;
    } catch (e) {
      debugPrint('[player] switch failed: $e');
      await _restoreAfterFailedSwitch(previous, at, wasPlaying, audio);
      return false;
    }
  }

  Future<void> _restoreAfterFailedSwitch(
    DesktopQuality q,
    Duration at,
    bool play,
    AudioTrack audio,
  ) async {
    if (!mounted) return;
    try {
      await player.open(
        Media(
          _inUse(q.url),
          httpHeaders: q.headers.isEmpty ? null : q.headers,
          start: at,
        ),
        play: play,
      );
      _started = false;
      _waited = 0;
      if (await _waitStarted(const Duration(seconds: 25))) _started = true;
      final same = realAudio(
        _tracks,
      ).where((a) => a.language == audio.language).firstOrNull;
      if (same != null && audio.id != 'auto') await player.setAudioTrack(same);
    } catch (e) {
      debugPrint('[player] restore after a failed switch: $e');
    }
  }

  /// The source on screen: an upgrade's target once switched (4.7.5 G),
  /// else the chosen quality.
  DesktopQuality get currentQuality => _switchedTo ?? spec.qualities[_quality];
  DesktopQuality? _switchedTo;

  Future<bool> _waitStarted(Duration timeout) async {
    final end = DateTime.now().add(timeout);
    final from = _position;
    while (DateTime.now().isBefore(end)) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (!mounted) return false;
      if (_duration > Duration.zero &&
          !_buffering &&
          (_position - from).abs() < const Duration(minutes: 5)) {
        return true;
      }
    }
    return false;
  }

  // ---- HDR window --------------------------------------------------------------

  void _maybeHdrWindow() {
    if (_hdr != null || _hdrOffered) return;
    if (!wantsHdrWindow(settings, gamma: _gamma)) return;
    _hdrOffered = true;
    if (settings.hdrWindowAuto) {
      unawaited(openHdrWindow());
    } else {
      _showToast(tx('HDR video: press H for the HDR window'));
    }
  }

  bool get isHdrContent => (_gamma ?? '') == 'pq' || (_gamma ?? '') == 'hlg';

  Future<void> openHdrWindow() async {
    if (_hdr != null) return;
    final q = currentQuality;
    final at = _position;
    final conf = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}fqpro-hdr-input.conf',
    );
    try {
      await conf.writeAsString(hdrInputConf);
    } catch (_) {}
    final hdr = Player(
      configuration: const PlayerConfiguration(
        vo: 'gpu-next',
        osc: true,
        title: 'AZonne · HDR',
      ),
    );
    final n = hdr.platform as NativePlayer;
    try {
      for (final e in hdrWindowOptions(
        settings,
        inputConf: conf.path,
      ).entries) {
        await n.setProperty(e.key, e.value);
      }
      await n.setProperty('volume', '$_volume');
      await n.setProperty('alang', language.audioOrder.join(','));
      String subColor(String value, Color fallback) =>
          '#${parseStoredSubtitleColor(value, fallback: fallback).toARGB32().toRadixString(16).padLeft(8, '0')}';
      // mpv scales subtitle pixels from a 720px viewport. Match the app's
      // 44px-at-1080p baseline and the viewer's synchronized text settings.
      await n.setProperty('sub-font-size',
          '${44 * 720 / 1080 * settingsProvider.subtitleFontSize / 17}');
      await n.setProperty('sub-color',
          subColor(settingsProvider.subtitleForegroundColor, Colors.white));
      await n.setProperty('sub-back-color',
          subColor(settingsProvider.subtitleBackgroundColor, Colors.black45));
      await n.setProperty('sub-bold',
          settingsProvider.subtitleTextStyle == 'bold' ? 'yes' : 'no');
      await player.pause();
      _hdr = hdr;
      await hdr.open(
        Media(
          _inUse(q.url),
          httpHeaders: q.headers.isEmpty ? null : q.headers,
          start: at,
        ),
      );
      final aid = _track.audio.id;
      if (aid != 'auto') await n.setProperty('aid', aid);
      final sub = _track.subtitle;
      if (sub.id != 'no') {
        final ext = _external.where((e) => e.name == sub.title).firstOrNull;
        await hdr.setSubtitleTrack(ext?.toTrack() ?? sub);
      }
      await n.observeProperty('user-data/fq/exit', (v) async {
        if (v == '1') await closeHdrWindow();
      });
      await n.observeProperty('user-data/fq/next', (v) async {
        if (v == '1') {
          await closeHdrWindow();
          next();
        }
      });
      hdr.stream.completed.listen((done) async {
        if (!done) return;
        await closeHdrWindow();
        if (_upNext != null) {
          unawaited(_playUpNext());
        } else {
          unawaited(close());
        }
      });
      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('[hdr] window failed: $e');
      _hdr = null;
      unawaited(hdr.dispose());
      await player.play();
      _showToast(
        tx('The HDR window could not start; HDR is tone-mapped in the app.'),
      );
    }
  }

  Future<void> closeHdrWindow() async {
    final hdr = _hdr;
    if (hdr == null) return;
    _hdr = null;
    final at = hdr.state.position;
    final playing = hdr.state.playing;
    unawaited(hdr.dispose());
    await player.seek(at);
    if (playing) await player.play();
    if (mounted) setState(() {});
    await DesktopWindow.instance.showAndFocus();
    _focus.requestFocus();
  }

  // ---- up next -----------------------------------------------------------------

  void _checkUpNext() {
    if (_upNext == null || _upNextDismissed || _duration <= Duration.zero) {
      return;
    }
    if (!_autoAdvance) return;
    final left = _duration - _position;
    final credits = _skip?.creditsActive ?? false;
    if (_upNextCountdown == null &&
        (left <= const Duration(seconds: 30) || credits) &&
        left > Duration.zero &&
        _duration > const Duration(minutes: 5)) {
      _upNextCountdown = 15;
      _upNextTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) return t.cancel();
        if (!_playing) return;
        setState(() => _upNextCountdown = (_upNextCountdown ?? 1) - 1);
        if ((_upNextCountdown ?? 0) <= 0) {
          t.cancel();
          unawaited(_playUpNext());
        }
      });
    }
  }

  void _dismissUpNext() {
    _upNextTimer?.cancel();
    setState(() {
      _upNextCountdown = null;
      _upNextDismissed = true;
    });
  }

  Future<void> _playUpNext() async {
    final up = _upNext;
    if (up == null || _closing) return;
    _upNextTimer?.cancel();
    final nav = Navigator.of(context);
    await _save();
    _closing = true;
    final queued = _queueContinues;
    if (_inMini && !queued) {
      await MiniPlayerController.instance.close(_miniSession);
      await up.play(nav, false);
      return;
    }
    _handoff = true;
    await up.play(nav, true);
  }

  /// True while the next episode replaces this player: the PC mini window
  /// then stays small for it.
  bool _handoff = false;

  // ---- saving / closing -----------------------------------------------------------

  late final Future<void> Function() _saveForViewer;
  Future<void> _save() {
    _saveAgain = true;
    return _saving ??= _saveForViewer().whenComplete(() => _saving = null);
  }

  Future<void> _drainSaves() async {
    while (_saveAgain) {
      _saveAgain = false;
      if (!_started) continue;
      _updateViewingClock();
      final metadata = spec.viewing;
      if (metadata != null) {
        try {
          await WellnessProvider.instance.recordPlayback(
            sessionId: _viewingTracker.id,
            tracker: _viewingTracker,
            ownerId: _viewingOwner,
            mediaType: metadata.type,
            source: metadata.source,
            contentId: metadata.contentId,
            seriesId: metadata.seriesId,
            title: spec.title,
            subtitle: spec.subtitle,
            seasonNumber: metadata.season,
            episodeNumber: metadata.episode,
            durationMs: _duration.inMilliseconds,
            progressEndMs: _position.inMilliseconds,
            completed: _finished,
            posterPath: metadata.poster,
            backdropPath: metadata.backdrop,
            episodeStillPath: metadata.episodeStill,
            releaseYear: metadata.year,
            provider: spec.sourceLabel,
            genres: metadata.genres,
            languages: metadata.languages,
            countries: metadata.countries,
            syncImmediately: _closing || !_playing,
            // The wellness screens reload when opened; a mid-film save must
            // not read the whole table and rebuild their listeners.
            notify: _closing || !_playing,
          );
        } catch (e) {
          debugPrint(
            '[AZonne] Could not save viewing session: ${e.runtimeType}',
          );
        }
      }
      final f = spec.onSave;
      // Never attribute a running player's resume state to a different viewer.
      if (f == null ||
          _duration <= Duration.zero ||
          WellnessProvider.instance.activeOwnerId != _viewingOwner) continue;
      try {
        await f(_position, _duration);
      } catch (e) {
        debugPrint('[player] progress save: ${e.runtimeType}');
      }
    }
  }

  /// Leaves the player (Esc, the back button).
  Future<void> close() async {
    if (_closing && mounted && !Navigator.of(context).canPop()) return;
    await _leave();
  }

  @override
  Future<void> finishForProfileChange() async {
    await (_hdr ?? player).pause();
    _viewingTracker.pause();
    await close();
  }

  /// 4.8.1: marks a local file as playing (the renamer waits for it).
  String _inUse(String url) {
    FilesInUse.instance.playing(this, url);
    return playerTarget(url);
  }

  @override
  void dispose() {
    _closing = true;
    PlaybackActivity.leave();
    _viewingTracker.pause();
    unawaited(_save());
    FilesInUse.instance.release(this);
    GamepadInput.instance.unregister(_padReg);
    if (!_handoff && DesktopWindow.instance.compact.value) {
      unawaited(DesktopWindow.instance.setCompact(false));
    }
    PlayQueue.instance.removeListener(_onQueueChanged);
    _skip?.removeListener(_onSkipChanged);
    _skip?.dispose();
    _miniProgress.dispose();
    _miniPlaying.dispose();
    final h0 = spec.handle;
    if (h0 != null && h0.switchBusy == _switchBusy) h0.switchBusy = null;
    _hideTimer?.cancel();
    _toastTimer?.cancel();
    _clickTimer?.cancel();
    _watchdog?.cancel();
    _stallTimer?.cancel();
    _saveTimer?.cancel();
    _reportTimer?.cancel();
    _upNextTimer?.cancel();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    final h = spec.handle;
    if (h != null && h.switcher == _switchTo) h.switcher = null;
    unawaited(settings.saveVolume(_volume));
    NowPlaying.instance.release(this);
    unawaited(DesktopWindow.instance.setTitle(null));
    unawaited(PlayerFullscreen.exit());
    final hdr = _hdr;
    _hdr = null;
    if (hdr != null) unawaited(hdr.dispose());
    unawaited(player.dispose());
    _focus.dispose();
    super.dispose();
  }

  // ---- NowPlayingControls (tray, media keys, taskbar) -------------------------------

  @override
  void togglePlay() => _hdr != null
      ? unawaited(_hdr!.playOrPause())
      : unawaited(player.playOrPause());
  @override
  void play() => unawaited((_hdr ?? player).play());
  @override
  void pause() => unawaited((_hdr ?? player).pause());
  @override
  void next() {
    if (_upNext != null) unawaited(_playUpNext());
  }

  @override
  void seekBy(Duration d) {
    final p = _hdr ?? player;
    var to = p.state.position + d;
    if (to < Duration.zero) to = Duration.zero;
    if (_duration > Duration.zero && to > _duration) to = _duration;
    unawaited(p.seek(to));
    _poke();
  }

  @override
  void stop() => unawaited(close());

  // ---- actions -------------------------------------------------------------------

  void setVolume(double v) {
    _volume = v.clamp(0, 100).toDouble();
    _muted = false;
    unawaited(player.setVolume(_volume));
    _showToast(tx('Volume {0} %', [_volume.round()]));
    setState(() {});
  }

  void toggleMute() {
    _muted = !_muted;
    unawaited(player.setVolume(_muted ? 0 : _volume));
    _showToast(_muted ? tx('Muted') : tx('Volume {0} %', [_volume.round()]));
    setState(() {});
  }

  void toggleSubtitles() {
    language.userChoseSubtitle = true;
    if (_track.subtitle.id != 'no' && _track.subtitle.id != 'auto') {
      unawaited(player.setSubtitleTrack(SubtitleTrack.no()));
      _showToast(tx('Subtitles off'));
      return;
    }
    // On: the language rules' pick, else the app language, else any.
    final plan = language.plan(_tracks, _track, _external);
    Object? pick = plan.subtitle;
    if (pick == null) {
      final app = spec.appLanguage;
      pick = _external.where((e) => e.code == app).firstOrNull ??
          realSubtitles(
            _tracks,
          ).where((s) => normalizeLanguage(s.language) == app).firstOrNull ??
          _external.where((e) => e.code == 'en').firstOrNull ??
          realSubtitles(_tracks).firstOrNull ??
          _external.firstOrNull;
    }
    if (pick == null) {
      _showToast(tx('No subtitles for this video'));
      return;
    }
    _selectSubtitle(pick);
  }

  void _selectSubtitle(Object pick) {
    language.userChoseSubtitle = true;
    if (pick is DesktopSubtitle) {
      unawaited(player.setSubtitleTrack(pick.toTrack()));
      _showToast(tx('Subtitles: {0}', [pick.name]));
    } else if (pick is SubtitleTrack) {
      unawaited(player.setSubtitleTrack(pick));
      _showToast(
        tx('Subtitles: {0}', [_trackName(pick.language, pick.title, pick.id)]),
      );
    }
  }

  void cycleAudio() {
    final list = realAudio(_tracks);
    if (list.length < 2) {
      _showToast(tx('Only one audio track'));
      return;
    }
    final i = list.indexWhere((a) => a.id == _track.audio.id);
    _selectAudio(list[(i + 1) % list.length]);
  }

  void _selectAudio(AudioTrack t) {
    // mpv switches aid in place (no reopen); the sheet shows it at once.
    if (mounted) setState(() => _track = _track.copyWith(audio: t));
    unawaited(
      player.setAudioTrack(t).then((_) async {
        final n = _native;
        if (_diag && n != null) {
          debugPrint(
            '[diag] user picked audio ${t.id}:${t.language ?? '-'}'
            ' -> mpv aid=${await n.getProperty('aid')}'
            ' pos=${player.state.position.inMilliseconds}ms',
          );
        }
      }),
    );
    unawaited(
      language.userPickedAudio(t).then((_) {
        // Subtitles follow the new language unless chosen by hand.
        if (!language.userChoseSubtitle) _applyPolicySoon();
      }),
    );
    _showToast(tx('Audio: {0}', [_trackName(t.language, t.title, t.id)]));
  }

  Future<void> selectQuality(int i) async {
    if (i == _quality && _switchedTo == null) return;
    _quality = i;
    _switchedTo = null;
    final at = _position;
    await _open(start: at, keepTracks: true);
    _showToast(tx('Quality: {0}', [spec.qualities[i].label]));
  }

  void setRate(double r) {
    _rate = r;
    unawaited(player.setRate(r));
    _showToast(
      tx('Speed {0}×', [r.toString().replaceAll(RegExp(r'\.0$'), '')]),
    );
  }

  Future<void> toggleFullScreen() async {
    if (DesktopWindow.instance.compact.value) {
      await DesktopWindow.instance.setCompact(false);
    }
    await DesktopWindow.instance.toggleFullScreen();
  }

  /// PC picture-in-picture (P / Ctrl+P / the pin button): the app window
  /// becomes the small always-on-top video window and back.
  Future<void> toggleMini() async {
    final w = DesktopWindow.instance;
    if (mounted) setState(() => _menu = _Menu.none);
    await w.setCompact(!w.compact.value);
    if (!mounted) return;
    setState(() {});
    _poke();
    _focus.requestFocus();
  }

  Future<void> openExternally() async {
    final q = currentQuality;
    final sub = _external
        .where((e) => e.uri != null && e.name == _track.subtitle.title)
        .firstOrNull;
    final ok = await ExternalPlayerLauncher.launch(
      ExternalLaunch(
        url: q.url,
        headers: q.headers,
        title: spec.title,
        start: _position,
        subtitleUrl: sub?.uri,
      ),
    );
    if (ok) {
      await player.pause();
      _showToast(tx('Opened in the external player'));
    } else {
      _showToast(
        tx('No external player found. Set mpv or VLC in Settings › PC.'),
      );
    }
  }

  Future<void> screenshot() async {
    final n = _native;
    if (n == null) return;
    try {
      final dir = await DesktopFiles.downloadFolder(sub: 'Screenshots');
      final name = DesktopFiles.safeName(
        '${spec.title} ${_fmt(_position).replaceAll(':', '-')}.png',
      );
      final path = '${dir.path}${Platform.pathSeparator}$name';
      await n.command(['screenshot-to-file', path, 'video']);
      _showToast(tx('Screenshot saved: {0}', [name]));
    } catch (e) {
      _showToast(tx('Screenshot failed: {0}', [e]));
    }
  }

  Future<void> copyLink() async {
    await Clipboard.setData(ClipboardData(text: currentQuality.url));
    _showToast(tx('Stream link copied'));
  }

  // ---- UI helpers ---------------------------------------------------------------

  void _showToast(String text) {
    _toastTimer?.cancel();
    setState(() => _toast = text);
    _toastTimer = Timer(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  /// Shows the controls; they hide after 3 s while playing.
  void _poke() {
    _hideTimer?.cancel();
    if (!_controlsVisible && mounted) setState(() => _controlsVisible = true);
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || !_playing || _menu != _Menu.none || _seekDrag) return;
      setState(() => _controlsVisible = false);
    });
  }

  static String _fmt(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }

  String _trackName(String? lang, String? title, String id) {
    final l = normalizeLanguage(lang);
    final name = l == null ? null : languageDisplayName(l);
    final parts = <String>[
      if (name != null) name,
      if (title != null && title.isNotEmpty && title != name) title,
    ];
    return parts.isEmpty ? tx('Track {0}', [id]) : parts.join(' · ');
  }

  // ---- keyboard ------------------------------------------------------------------

  static final Set<LogicalKeyboardKey> _repeatKeys = <LogicalKeyboardKey>{
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.keyJ,
    LogicalKeyboardKey.keyL,
  };

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (_inMini) return KeyEventResult.ignored;
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    final mods = KeyMods.current();
    // AltGr characters (@ { } [ ] \ | ~ € on a German keyboard arrive as
    // Ctrl+Alt) and typing in a text field never trigger player shortcuts.
    if (mods.isAltGr || isTypingInTextField()) return KeyEventResult.ignored;
    final ctrl = mods.ctrl;
    final shift = mods.shift;
    final seek = Duration(seconds: settings.seekSeconds);
    _poke();
    if (e is KeyRepeatEvent && !_repeatKeys.contains(k)) {
      return KeyEventResult.handled;
    }
    if ((k == LogicalKeyboardKey.enter ||
            k == LogicalKeyboardKey.numpadEnter ||
            k == LogicalKeyboardKey.select ||
            k == LogicalKeyboardKey.gameButtonA) &&
        _skip?.active != null &&
        _menu == _Menu.none) {
      skipSegment();
    } else if (k == LogicalKeyboardKey.space ||
        k == LogicalKeyboardKey.keyK ||
        k == LogicalKeyboardKey.mediaPlayPause) {
      togglePlay();
    } else if (k == LogicalKeyboardKey.keyJ) {
      seekBy(-seek);
    } else if (k == LogicalKeyboardKey.keyL) {
      seekBy(seek);
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      seekBy(ctrl ? const Duration(seconds: -60) : const Duration(seconds: -5));
    } else if (k == LogicalKeyboardKey.arrowRight) {
      seekBy(ctrl ? const Duration(seconds: 60) : const Duration(seconds: 5));
    } else if (k == LogicalKeyboardKey.arrowUp) {
      setVolume(_volume + 5);
    } else if (k == LogicalKeyboardKey.arrowDown) {
      setVolume(_volume - 5);
    } else if (k == LogicalKeyboardKey.keyF || k == LogicalKeyboardKey.f11) {
      unawaited(toggleFullScreen());
    } else if (k == LogicalKeyboardKey.keyM) {
      toggleMute();
    } else if (k == LogicalKeyboardKey.keyC) {
      toggleSubtitles();
    } else if (k == LogicalKeyboardKey.keyA) {
      // A: the Language panel; Shift+A: next audio track.
      if (shift) {
        cycleAudio();
      } else {
        setState(
          () => _menu = _menu == _Menu.language ? _Menu.none : _Menu.language,
        );
      }
    } else if (k == LogicalKeyboardKey.keyQ && !ctrl) {
      if (_queueEntry != null) {
        setState(() => _menu = _menu == _Menu.queue ? _Menu.none : _Menu.queue);
      }
    } else if (k == LogicalKeyboardKey.keyP) {
      unawaited(toggleMini());
    } else if (k == LogicalKeyboardKey.keyN ||
        k == LogicalKeyboardKey.mediaTrackNext) {
      next();
    } else if (k == LogicalKeyboardKey.keyI) {
      unawaited(_miniSession != null ? collapseToMini() : toggleMini());
    } else if (k == LogicalKeyboardKey.keyH) {
      if (isHdrContent || settings.hdrOutputActive) unawaited(openHdrWindow());
    } else if (k == LogicalKeyboardKey.keyS && !ctrl) {
      unawaited(screenshot());
    } else if (k == LogicalKeyboardKey.keyE) {
      unawaited(openExternally());
    } else if (e.character == '>' ||
        (e.character == null || e.character!.isEmpty) &&
            (k == LogicalKeyboardKey.period && shift ||
                k == LogicalKeyboardKey.greater)) {
      // 4.7.7: by the typed character: on a German keyboard "<" and ">"
      // share one key (">" = Shift+"<"), and Shift+. is ":".
      setRate((_rate + 0.25).clamp(0.25, 3));
    } else if (e.character == '<' ||
        (e.character == null || e.character!.isEmpty) &&
            (k == LogicalKeyboardKey.comma && shift ||
                k == LogicalKeyboardKey.less)) {
      setRate((_rate - 0.25).clamp(0.25, 3));
    } else if (k == LogicalKeyboardKey.escape ||
        k == LogicalKeyboardKey.backspace ||
        k == LogicalKeyboardKey.mediaStop) {
      if (_menu != _Menu.none) {
        setState(() => _menu = _Menu.none);
      } else if (DesktopWindow.instance.compact.value) {
        unawaited(toggleMini());
      } else {
        unawaited(close());
      }
    } else if (k.keyLabel.length == 1 &&
        RegExp('[0-9]').hasMatch(k.keyLabel) &&
        _duration > Duration.zero &&
        !spec.live) {
      // 0-9: jump to 0 %, 10 %, … 90 %.
      final pct = int.parse(k.keyLabel);
      unawaited(player.seek(_duration * (pct / 10)));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  // ---- controller ----------------------------------------------------------------

  List<PadHint> _padHints() => <PadHint>[
        PadHint(PadButton.cross, _playing ? tx('Pause') : tx('Play')),
        PadHint(PadButton.l2, tx('Back {0} s', [settings.seekSeconds])),
        PadHint(PadButton.r2, tx('Forward {0} s', [settings.seekSeconds])),
        PadHint(PadButton.triangle, tx('Language')),
        if (_queueEntry != null || _upNext != null)
          PadHint(PadButton.r1, tx('Next episode')),
        PadHint(PadButton.r3, tx('Mini player')),
        PadHint(PadButton.circle, tx('Close')),
      ];

  /// A PS5 / Xbox controller in the player: Cross or Square or the touchpad
  /// plays and pauses, the D-pad seeks 5 s (left / right) and sets the volume
  /// (up / down), L2 / R2 seek further, Triangle or L1 opens Language, R1 is
  /// the next episode, L3 subtitles, R3 the small window, Options the menu
  /// and Circle closes. With a panel open, the D-pad and Cross pick in it.
  bool _onPad(PadEvent e) {
    // 4.7.8: in the in-app mini player the app keeps the D-pad, Cross and
    // Circle; Square / the touchpad still play and pause and R3 brings the
    // player back, so its controls stay reachable from the controller.
    if (_inMini) return _onPadInMini(e);
    _poke();
    if (_menu != _Menu.none) {
      if (e.button == PadButton.circle) {
        setState(() => _menu = _Menu.none);
        _focus.requestFocus();
        return true;
      }
      return false;
    }
    if (!_focus.hasFocus) _focus.requestFocus();
    final seek = Duration(seconds: settings.seekSeconds);
    if (e.repeat && !padRepeating.contains(e.button)) return true;
    switch (e.button) {
      case PadButton.cross:
        if (_skip?.active != null) {
          skipSegment();
        } else {
          togglePlay();
        }
      case PadButton.square:
      case PadButton.touchpad:
        togglePlay();
      case PadButton.left:
        seekBy(const Duration(seconds: -5));
      case PadButton.right:
        seekBy(const Duration(seconds: 5));
      case PadButton.up:
        setVolume(_volume + 5);
      case PadButton.down:
        setVolume(_volume - 5);
      case PadButton.l2:
        seekBy(-seek);
      case PadButton.r2:
        seekBy(seek);
      case PadButton.triangle:
      case PadButton.l1:
        _openPanelByPad(_Menu.language);
      case PadButton.r1:
        next();
      case PadButton.l3:
        toggleSubtitles();
      case PadButton.r3:
        unawaited(toggleMini());
      case PadButton.options:
        final box = context.findRenderObject();
        if (box is RenderBox && box.hasSize) {
          unawaited(
            _contextMenu(box.localToGlobal(box.size.center(Offset.zero))),
          );
        }
      case PadButton.circle:
        if (DesktopWindow.instance.compact.value) {
          unawaited(toggleMini());
        } else {
          unawaited(close());
        }
      case PadButton.create:
        break;
      case PadButton.ps:
        // Home: the defaults close the player and show Home.
        return false;
    }
    return true;
  }

  bool _onPadInMini(PadEvent e) {
    if (e.repeat) return false;
    switch (e.button) {
      case PadButton.square:
      case PadButton.touchpad:
        togglePlay();
        return true;
      case PadButton.r3:
        unawaited(expandFromMini());
        return true;
      default:
        return false;
    }
  }

  /// Opens a side panel with the chosen item focused, so the D-pad can pick.
  void _openPanelByPad(_Menu menu) {
    setState(() => _menu = menu);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _menu != menu) return;
      final selected = _MenuItemState._selected;
      if (selected != null && selected.mounted) {
        selected._node.requestFocus();
      } else {
        _focus.nextFocus();
      }
    });
  }

  // ---- mouse ---------------------------------------------------------------------

  void _onTapVideo() {
    if (_menu != _Menu.none) {
      setState(() => _menu = _Menu.none);
      return;
    }
    // Single click pauses, a double click toggles full screen (in the mini
    // window: back to the full app, as it was).
    if (_clickTimer?.isActive ?? false) {
      _clickTimer!.cancel();
      unawaited(
        DesktopWindow.instance.compact.value
            ? toggleMini()
            : toggleFullScreen(),
      );
      return;
    }
    // 4.7.7: 300 ms (was 260) so a normal double click is not two pauses.
    _clickTimer = Timer(kDoubleTapTimeout, togglePlay);
  }

  void _onWheel(PointerSignalEvent e) {
    final step = wheelVolumeStep(e, menuOpen: _menu != _Menu.none);
    if (step != 0) setVolume(_volume + step);
  }

  Future<void> _contextMenu(Offset global) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final pos = RelativeRect.fromRect(
      global & const Size(1, 1),
      Offset.zero & overlay.size,
    );
    final mini = DesktopWindow.instance.compact.value;
    final v = await showMenu<String>(
      context: context,
      position: pos,
      items: <PopupMenuEntry<String>>[
        PopupMenuItem(
          value: 'play',
          child: _menuRow(
            _playing ? PhosphorIcons.pause() : PhosphorIcons.play(),
            _playing ? tx('Pause') : tx('Play'),
            'Space',
          ),
        ),
        if (_upNext != null)
          PopupMenuItem(
            value: 'next',
            child: _menuRow(PhosphorIcons.skipForward(), tx('Next'), 'N'),
          ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'audio',
          child: _menuRow(PhosphorIcons.translate(), tx('Language'), 'A'),
        ),
        if (_queueEntry != null)
          PopupMenuItem(
            value: 'queue',
            child: _menuRow(PhosphorIcons.queue(), tx('Up next queue'), 'Q'),
          ),
        PopupMenuItem(
          value: 'subs',
          child: _menuRow(PhosphorIcons.subtitles(), tx('Subtitles'), 'C'),
        ),
        if (spec.qualities.length > 1)
          PopupMenuItem(
            value: 'quality',
            child: _menuRow(PhosphorIcons.sliders(), tx('Quality'), ''),
          ),
        PopupMenuItem(
          value: 'speed',
          child: _menuRow(PhosphorIcons.gauge(), tx('Speed'), '< >'),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'full',
          child: _menuRow(PhosphorIcons.cornersOut(), tx('Full screen'), 'F'),
        ),
        if (_miniSession != null)
          PopupMenuItem(
            value: 'inapp',
            child: _menuRow(
              Icons.picture_in_picture_alt_rounded,
              tx('Mini player, keep browsing'),
              'I',
            ),
          ),
        PopupMenuItem(
          value: 'mini',
          child: _menuRow(
            PhosphorIcons.pushPin(),
            mini
                ? tx('Leave the small window')
                : tx('Small window, always on top'),
            'P',
          ),
        ),
        if (isHdrContent || settings.hdrOutputActive)
          PopupMenuItem(
            value: 'hdr',
            child: _menuRow(PhosphorIcons.sun(), tx('HDR window'), 'H'),
          ),
        PopupMenuItem(
          value: 'shot',
          child: _menuRow(PhosphorIcons.camera(), tx('Screenshot'), 'S'),
        ),
        PopupMenuItem(
          value: 'ext',
          child: _menuRow(
            PhosphorIcons.arrowSquareOut(),
            tx('Open in external player'),
            'E',
          ),
        ),
        PopupMenuItem(
          value: 'copy',
          child: _menuRow(PhosphorIcons.link(), tx('Copy stream link'), ''),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: 'close',
          child: _menuRow(PhosphorIcons.x(), tx('Close player'), 'Esc'),
        ),
      ],
    );
    switch (v) {
      case 'play':
        togglePlay();
      case 'next':
        next();
      case 'audio':
        setState(() => _menu = _Menu.language);
      case 'subs':
        setState(() => _menu = _Menu.subtitles);
      case 'quality':
        setState(() => _menu = _Menu.quality);
      case 'speed':
        setState(() => _menu = _Menu.speed);
      case 'full':
        unawaited(toggleFullScreen());
      case 'mini':
        unawaited(toggleMini());
      case 'inapp':
        unawaited(collapseToMini());
      case 'queue':
        setState(() => _menu = _Menu.queue);
      case 'hdr':
        unawaited(openHdrWindow());
      case 'shot':
        unawaited(screenshot());
      case 'ext':
        unawaited(openExternally());
      case 'copy':
        unawaited(copyLink());
      case 'close':
        unawaited(close());
    }
    _focus.requestFocus();
  }

  Widget _menuRow(IconData icon, String label, String key) => Row(
        children: [
          Icon(icon, size: 18),
          const SizedBox(width: 12),
          Expanded(child: Text(label)),
          if (key.isNotEmpty)
            Text(key, style: const TextStyle(color: Colors.grey, fontSize: 12)),
        ],
      );

  // ---- build ---------------------------------------------------------------------

  SubtitleViewConfiguration _subtitleStyle(BuildContext context) {
    final h = MediaQuery.sizeOf(context).height;
    // Scales with the window: 1080p → 44 px.
    final size = (h / 1080 * 44 * settingsProvider.subtitleFontSize / 17)
        .clamp(12, 120)
        .toDouble();
    return SubtitleViewConfiguration(
      style: TextStyle(
        height: 1.35,
        fontSize: size,
        color: parseStoredSubtitleColor(
          settingsProvider.subtitleForegroundColor,
          fallback: Colors.white,
        ),
        fontFamily: subtitleFontFamily(settingsProvider.subtitleTextStyle),
        shadows: const [
          Shadow(blurRadius: 4, color: Colors.black),
          Shadow(blurRadius: 1, color: Colors.black),
        ],
        backgroundColor: parseStoredSubtitleColor(
          settingsProvider.subtitleBackgroundColor,
          fallback: const Color(0x66000000),
        ),
      ),
      padding: EdgeInsets.fromLTRB(32, 0, 32, _controlsVisible ? 120 : 48),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mini = DesktopWindow.instance.compact.value;
    if (_inMini) {
      // The mini window draws its own controls (play/pause, progress, close).
      return ColoredBox(
        color: Colors.black,
        child: Video(
          controller: video,
          controls: NoVideoControls,
          fill: Colors.black,
          subtitleViewConfiguration: _subtitleStyle(context),
        ),
      );
    }
    return Scaffold(
      backgroundColor: Colors.black,
      body: _resizeTopEdge(
        mini,
        Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: MouseRegion(
            cursor: _controlsVisible
                ? SystemMouseCursors.basic
                : SystemMouseCursors.none,
            onHover: (_) => _poke(),
            // The mini window shows only the video until the mouse is on it.
            onExit: (_) {
              if (mini && _playing && _menu == _Menu.none && !_seekDrag) {
                _hideTimer?.cancel();
                setState(() => _controlsVisible = false);
              }
            },
            child: Listener(
              onPointerSignal: _onWheel,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _onTapVideo,
                    onSecondaryTapUp: (d) =>
                        unawaited(_contextMenu(d.globalPosition)),
                    // PC mini window: drag anywhere on the video to move it.
                    onPanStart: mini
                        ? (_) =>
                            unawaited(DesktopWindow.instance.startDragging())
                        : null,
                    // A downward flick with the mouse: into the mini player (the
                    // swipe-down of the phone player).
                    onVerticalDragEnd: mini
                        ? null
                        : (d) {
                            if ((d.primaryVelocity ?? 0) > 900 &&
                                _miniSession != null) {
                              unawaited(collapseToMini());
                            }
                          },
                    child: Video(
                      controller: video,
                      controls: NoVideoControls,
                      fill: Colors.black,
                      subtitleViewConfiguration: _subtitleStyle(context),
                    ),
                  ),
                  if (_hdr != null) _hdrPanel(),
                  if (_buffering && _error == null && _hdr == null)
                    const Center(
                      child: SizedBox(
                        width: 56,
                        height: 56,
                        child: CircularProgressIndicator(
                          strokeWidth: 3,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  if (_error != null && spec.onSourceFailure == null)
                    _errorPanel(),
                  IgnorePointer(
                    ignoring: !_controlsVisible,
                    child: AnimatedOpacity(
                      opacity: _controlsVisible ? 1 : 0,
                      duration: const Duration(milliseconds: 180),
                      child: mini ? _miniControls() : _controls(context),
                    ),
                  ),
                  if (_menu != _Menu.none) _menuPanel(context),
                  if (_upNextCountdown != null && _upNext != null)
                    _upNextCard()
                  else if (_skip?.active != null &&
                      _menu == _Menu.none &&
                      _hdr == null)
                    _skipButton(),
                  if (_toast != null)
                    Positioned(
                      top: 72,
                      left: 0,
                      right: 0,
                      child: IgnorePointer(
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: .75),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              _toast!,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// The borderless mini window resizes natively on the left, right and
  /// bottom edges; the top edge and its corners are drawn here.
  // 4.7.7: always the same widget (only the edges change), so entering or
  // leaving the small window does not rebuild the video and its focus.
  Widget _resizeTopEdge(bool mini, Widget child) => DragToResizeArea(
        resizeEdgeSize: 6,
        enableResizeEdges: mini
            ? const <ResizeEdge>[
                ResizeEdge.top,
                ResizeEdge.topLeft,
                ResizeEdge.topRight,
              ]
            : const <ResizeEdge>[],
        child: child,
      );

  Widget _errorPanel() => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded,
                color: Colors.white, size: 44),
            const SizedBox(height: 12),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Text(
                tx('This stream could not be played here.\n{0}',
                    [_error ?? '']),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton(
                  onPressed: openExternally,
                  child: Text(tx('Open in another app')),
                ),
                const SizedBox(width: 12),
                FilledButton(onPressed: close, child: Text(tx('Close'))),
              ],
            ),
          ],
        ),
      );

  Widget _hdrPanel() => Container(
        color: Colors.black,
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(PhosphorIcons.sun(), color: Colors.amber, size: 48),
            const SizedBox(height: 12),
            Text(
              tx('Playing in the HDR window'),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              tx(
                'Esc in the HDR window comes back here. The same keys work there.',
              ),
              style: const TextStyle(color: Colors.white70),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: closeHdrWindow,
              child: Text(tx('Back to the app player')),
            ),
          ],
        ),
      );

  Widget _iconButton(
    IconData icon,
    String tip,
    VoidCallback? onTap, {
    double size = 26,
  }) =>
      _HoverIcon(icon: icon, tooltip: tip, onTap: onTap, size: size);

  Widget _controls(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final wide = w >= 1100;
    final total = _duration.inMilliseconds.toDouble();
    final value = _seekDrag
        ? _seekDragValue
        : _position.inMilliseconds.clamp(0, total <= 0 ? 0 : total).toDouble();
    final seek = settings.seekSeconds;
    return Stack(
      children: [
        // Top: back, title, source.
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          child: Container(
            padding: const EdgeInsets.fromLTRB(16, 16, 24, 48),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xCC000000), Color(0x00000000)],
              ),
            ),
            child: Row(
              children: [
                _iconButton(PhosphorIcons.arrowLeft(), tx('Back (Esc)'), close),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        spec.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: wide ? 22 : 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (spec.subtitle != null)
                        Text(
                          spec.subtitle!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white70,
                            fontSize: 14,
                          ),
                        ),
                    ],
                  ),
                ),
                if (spec.sourceLabel != null)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(color: Colors.white38),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      spec.sourceLabel!,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                      ),
                    ),
                  ),
                if (isHdrContent) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.amber.withValues(alpha: .2),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      _gamma == 'hlg' ? 'HLG' : 'HDR10',
                      style: const TextStyle(
                        color: Colors.amber,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        // Bottom: seek bar and buttons.
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            padding: EdgeInsets.fromLTRB(
              wide ? 32 : 16,
              48,
              wide ? 32 : 16,
              16,
            ),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [Color(0xDD000000), Color(0x00000000)],
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!spec.live)
                  Row(
                    children: [
                      Text(
                        _fmt(Duration(milliseconds: value.round())),
                        style: const TextStyle(
                          color: Colors.white,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      Expanded(
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 4,
                            thumbShape: const RoundSliderThumbShape(
                              enabledThumbRadius: 7,
                            ),
                            overlayShape: const RoundSliderOverlayShape(
                              overlayRadius: 14,
                            ),
                            activeTrackColor: Theme.of(
                              context,
                            ).colorScheme.primary,
                            thumbColor: Theme.of(context).colorScheme.primary,
                            inactiveTrackColor: Colors.white24,
                            secondaryActiveTrackColor: Colors.white54,
                          ),
                          child: Slider(
                            max: total <= 0 ? 1 : total,
                            value: total <= 0 ? 0 : value,
                            secondaryTrackValue: total <= 0
                                ? null
                                : _buffer.inMilliseconds
                                    .clamp(0, total)
                                    .toDouble(),
                            onChangeStart: (v) => setState(() {
                              _seekDrag = true;
                              _seekDragValue = v;
                            }),
                            onChanged: (v) =>
                                setState(() => _seekDragValue = v),
                            onChangeEnd: (v) {
                              _seekDrag = false;
                              final to = Duration(milliseconds: v.round());
                              unawaited(_skip?.onUserSeek(_position, to));
                              unawaited(player.seek(to));
                              _poke();
                            },
                          ),
                        ),
                      ),
                      Text(
                        _fmt(_duration),
                        style: const TextStyle(
                          color: Colors.white70,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                Row(
                  children: [
                    _iconButton(
                      _playing
                          ? PhosphorIcons.pause(PhosphorIconsStyle.fill)
                          : PhosphorIcons.play(PhosphorIconsStyle.fill),
                      _playing ? tx('Pause (Space)') : tx('Play (Space)'),
                      togglePlay,
                      size: 32,
                    ),
                    if (!spec.live) ...[
                      _iconButton(
                        PhosphorIcons.arrowCounterClockwise(),
                        tx('Back {0} s (J)', [seek]),
                        () => seekBy(Duration(seconds: -seek)),
                      ),
                      _iconButton(
                        PhosphorIcons.arrowClockwise(),
                        tx('Forward {0} s (L)', [seek]),
                        () => seekBy(Duration(seconds: seek)),
                      ),
                    ],
                    if (_upNext != null)
                      _iconButton(
                        PhosphorIcons.skipForward(PhosphorIconsStyle.fill),
                        tx('Next: {0} (N)', [_upNext!.title]),
                        next,
                      ),
                    _iconButton(
                      _muted || _volume == 0
                          ? PhosphorIcons.speakerX()
                          : PhosphorIcons.speakerHigh(),
                      tx('Mute (M)'),
                      toggleMute,
                    ),
                    SizedBox(
                      width: wide ? 140 : 96,
                      child: SliderTheme(
                        data: SliderTheme.of(context).copyWith(
                          trackHeight: 3,
                          thumbShape: const RoundSliderThumbShape(
                            enabledThumbRadius: 6,
                          ),
                          activeTrackColor: Colors.white,
                          thumbColor: Colors.white,
                          inactiveTrackColor: Colors.white24,
                        ),
                        child: Slider(
                          max: 100,
                          value: _muted ? 0 : _volume,
                          onChanged: setVolume,
                        ),
                      ),
                    ),
                    if (spec.live)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.red,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          tx('LIVE'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    const Spacer(),
                    _iconButton(
                      PhosphorIcons.translate(),
                      tx('Language (A)'),
                      () => setState(() => _menu = _Menu.language),
                    ),
                    _iconButton(
                      PhosphorIcons.subtitles(),
                      tx('Subtitles (C)'),
                      () => setState(() => _menu = _Menu.subtitles),
                    ),
                    if (spec.qualities.length > 1)
                      _iconButton(
                        PhosphorIcons.sliders(),
                        tx('Quality'),
                        () => setState(() => _menu = _Menu.quality),
                      ),
                    if (!spec.live)
                      _iconButton(
                        PhosphorIcons.gauge(),
                        tx('Speed'),
                        () => setState(() => _menu = _Menu.speed),
                      ),
                    if (_queueEntry != null)
                      _iconButton(
                        PhosphorIcons.queue(),
                        tx('Up next queue (Q)'),
                        () => setState(() => _menu = _Menu.queue),
                      ),
                    if (_miniSession != null)
                      _iconButton(
                        Icons.picture_in_picture_alt_rounded,
                        tx('Mini player, keep browsing (I)'),
                        collapseToMini,
                      ),
                    _iconButton(
                      PhosphorIcons.pushPin(),
                      tx('Small window, always on top (P)'),
                      toggleMini,
                    ),
                    _iconButton(
                      DesktopWindow.instance.fullScreen.value
                          ? PhosphorIcons.cornersIn()
                          : PhosphorIcons.cornersOut(),
                      tx('Full screen (F)'),
                      toggleFullScreen,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  /// The PC picture-in-picture window's hover overlay: back to the full
  /// app and close top right, play/pause and ±seek in the middle, the seek
  /// bar and volume at the bottom. Everything else is the video, which
  /// drags the window.
  Widget _miniControls() => LayoutBuilder(
        builder: (context, box) {
          final total = _duration.inMilliseconds.toDouble();
          final value = _seekDrag
              ? _seekDragValue
              : _position.inMilliseconds
                  .clamp(0, total <= 0 ? 0 : total)
                  .toDouble();
          final roomy = box.maxWidth >= 400;
          final seek = settings.seekSeconds;
          Widget pill(Widget child) => DecoratedBox(
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: .55),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: child,
              );
          return Stack(
            children: [
              Positioned(
                top: 6,
                right: 6,
                child: pill(
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _iconButton(
                        PhosphorIcons.arrowsOut(),
                        tx('Back to the full window (P)'),
                        toggleMini,
                        size: 20,
                      ),
                      _iconButton(
                        PhosphorIcons.x(),
                        tx('Close player'),
                        close,
                        size: 20,
                      ),
                    ],
                  ),
                ),
              ),
              Center(
                child: pill(
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!spec.live)
                        _iconButton(
                          PhosphorIcons.arrowCounterClockwise(),
                          tx('Back {0} s (J)', [seek]),
                          () => seekBy(Duration(seconds: -seek)),
                          size: 22,
                        ),
                      _iconButton(
                        _playing
                            ? PhosphorIcons.pause(PhosphorIconsStyle.fill)
                            : PhosphorIcons.play(PhosphorIconsStyle.fill),
                        _playing ? tx('Pause (Space)') : tx('Play (Space)'),
                        togglePlay,
                        size: 34,
                      ),
                      if (!spec.live)
                        _iconButton(
                          PhosphorIcons.arrowClockwise(),
                          tx('Forward {0} s (L)', [seek]),
                          () => seekBy(Duration(seconds: seek)),
                          size: 22,
                        ),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: 8,
                right: 8,
                bottom: 4,
                child: pill(
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      children: [
                        if (!spec.live && total > 0)
                          Expanded(
                            child: SliderTheme(
                              data: SliderTheme.of(context).copyWith(
                                trackHeight: 3,
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 6,
                                ),
                                overlayShape: const RoundSliderOverlayShape(
                                  overlayRadius: 12,
                                ),
                                activeTrackColor: Theme.of(
                                  context,
                                ).colorScheme.primary,
                                thumbColor:
                                    Theme.of(context).colorScheme.primary,
                                inactiveTrackColor: Colors.white24,
                              ),
                              child: Slider(
                                key: const ValueKey<String>('mini-seek'),
                                max: total,
                                value: value,
                                onChangeStart: (v) => setState(() {
                                  _seekDrag = true;
                                  _seekDragValue = v;
                                }),
                                onChanged: (v) =>
                                    setState(() => _seekDragValue = v),
                                onChangeEnd: (v) {
                                  _seekDrag = false;
                                  final to = Duration(milliseconds: v.round());
                                  unawaited(_skip?.onUserSeek(_position, to));
                                  unawaited(player.seek(to));
                                  _poke();
                                },
                              ),
                            ),
                          )
                        else
                          const Spacer(),
                        _iconButton(
                          _muted || _volume == 0
                              ? PhosphorIcons.speakerX()
                              : PhosphorIcons.speakerHigh(),
                          tx('Mute (M)'),
                          toggleMute,
                          size: 20,
                        ),
                        SizedBox(
                          width: roomy ? 90 : 64,
                          child: SliderTheme(
                            data: SliderTheme.of(context).copyWith(
                              trackHeight: 3,
                              thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 5,
                              ),
                              overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 10,
                              ),
                              activeTrackColor: Colors.white,
                              thumbColor: Colors.white,
                              inactiveTrackColor: Colors.white24,
                            ),
                            child: Slider(
                              key: const ValueKey<String>('mini-volume'),
                              max: 100,
                              value: _muted ? 0 : _volume,
                              onChanged: setVolume,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      );

  Widget _menuPanel(BuildContext context) {
    late final String title;
    final items = <Widget>[];
    Widget item(String label, bool selected, VoidCallback onTap) => _MenuItem(
          label: label,
          selected: selected,
          onTap: () {
            onTap();
            setState(() => _menu = _Menu.none);
            _focus.requestFocus();
          },
        );
    switch (_menu) {
      case _Menu.language:
        title = tx('Language');
        final h = spec.handle;
        final alternatives =
            h?.languageAlternatives?.call() ?? const <LanguageAlternative>[];
        items.add(_heading(tx('Audio tracks in this stream')));
        final audio = realAudio(_tracks);
        for (final a in audio) {
          items.add(
            item(
              _trackName(a.language, a.title, a.id) +
                  audioTrackDetail(
                    codec: a.codec,
                    channelCount: a.channelscount ?? a.audiochannels,
                    channels: a.channels,
                  ),
              a.id == _track.audio.id,
              () => _selectAudio(a),
            ),
          );
        }
        if (audio.isEmpty) {
          items.add(
            _note(
              _tracks.audio.isEmpty
                  ? tx('Reading the audio tracks…')
                  : tx(
                      'This stream does not list its audio tracks; it plays its own default.',
                    ),
            ),
          );
        } else if (audio.length == 1) {
          items.add(_note(tx('This stream has only one audio track.')));
        }
        if (alternatives.isNotEmpty && h?.playAlternative != null) {
          items.add(_heading(tx('Other languages')));
          for (final a in alternatives) {
            items.add(
              _MenuItem(
                key: ValueKey<String>('language-alt-${a.language}'),
                label: languageDisplayName(a.language),
                detail:
                    '${a.candidate.quality.summary()} · ${a.candidate.originName}',
                selected: false,
                onTap: () {
                  setState(() => _menu = _Menu.none);
                  _playAlternative(a);
                },
              ),
            );
          }
        }
        final all = h?.chooseSource;
        if (all != null) {
          items.add(
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: OutlinedButton.icon(
                key: const ValueKey<String>('language-all-sources'),
                style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                onPressed: () {
                  setState(() => _menu = _Menu.none);
                  all();
                },
                icon: Icon(PhosphorIcons.listBullets(), size: 18),
                label: Text(tx('All sources')),
              ),
            ),
          );
        }
      case _Menu.queue:
        title = PlayQueue.instance.name ?? tx('Up next');
        final upNext = PlayQueue.instance.upNext;
        if (upNext.isEmpty) items.add(_note(tx('Nothing else in the queue.')));
        for (var i = 0; i < upNext.length; i++) {
          items.add(
            _QueueRow(
              key: ValueKey<String>(upNext[i].key),
              index: i,
              title: upNext[i].title,
              first: i == 0,
              last: i == upNext.length - 1,
              onPlayNext: () => PlayQueue.instance.playNextFirst(i),
              onUp: () => PlayQueue.instance.move(i, i - 1),
              onDown: () => PlayQueue.instance.move(i, i + 2),
              onRemove: () => PlayQueue.instance.remove(i),
            ),
          );
        }
        if (upNext.isNotEmpty) {
          items.add(
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
              child: FilledButton.icon(
                onPressed: () {
                  setState(() => _menu = _Menu.none);
                  unawaited(_playUpNext());
                },
                icon: Icon(
                  PhosphorIcons.skipForward(PhosphorIconsStyle.fill),
                  size: 18,
                ),
                label: Text(tx('Play next now')),
              ),
            ),
          );
        }
      case _Menu.subtitles:
        title = tx('Subtitles');
        items.add(
          item(tx('Off'), _track.subtitle.id == 'no', () {
            language.userChoseSubtitle = true;
            unawaited(player.setSubtitleTrack(SubtitleTrack.no()));
          }),
        );
        for (final s in realSubtitles(
          _tracks,
        ).where((s) => !_external.any((e) => e.name == s.title))) {
          items.add(
            item(
              _trackName(s.language, s.title, s.id),
              s.id == _track.subtitle.id,
              () => _selectSubtitle(s),
            ),
          );
        }
        for (final e in _external) {
          items.add(
            item(
              e.name,
              _track.subtitle.title == e.name,
              () => _selectSubtitle(e),
            ),
          );
        }
      case _Menu.quality:
        title = tx('Quality');
        for (var i = 0; i < spec.qualities.length; i++) {
          items.add(
            item(
              spec.qualities[i].label,
              i == _quality,
              () => unawaited(selectQuality(i)),
            ),
          );
        }
      case _Menu.speed:
        title = tx('Speed');
        for (final r in const [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0]) {
          items.add(
            item(
              '${r.toString().replaceAll(RegExp(r'\.0$'), '')}×',
              r == _rate,
              () => setRate(r),
            ),
          );
        }
      case _Menu.none:
        return const SizedBox.shrink();
    }
    return Positioned(
      right: 24,
      bottom: 96,
      child: Material(
        color: const Color(0xEE16161A),
        borderRadius: BorderRadius.circular(12),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: DesktopExperience.of(context).isTv ? 560 : 380,
            minWidth: DesktopExperience.of(context).isTv ? 440 : 260,
            maxHeight: MediaQuery.sizeOf(context).height * .6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(() => _menu = _Menu.none),
                      icon: const Icon(
                        Icons.close,
                        color: Colors.white70,
                        size: 18,
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: items,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _heading(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
        child: Text(
          text.toUpperCase(),
          style: const TextStyle(
            color: Colors.white54,
            fontSize: 11,
            letterSpacing: 1.1,
            fontWeight: FontWeight.w700,
          ),
        ),
      );

  Widget _note(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        child: Text(text, style: const TextStyle(color: Colors.white70)),
      );

  void _playAlternative(LanguageAlternative a) {
    final play = spec.handle?.playAlternative;
    if (play == null) return;
    debugPrint(
      '[Language] user picked ${a.language} source ${a.candidate.originName}',
    );
    language.userChoseAudio = true;
    unawaited(language.choices.remember(language.titleKey, a.language));
    _showToast(tx('Switching to {0}…', [languageDisplayName(a.language)]));
    unawaited(play(a.candidate.id));
  }

  Widget _upNextCard() {
    final up = _upNext!;
    if (DesktopWindow.instance.compact.value) {
      // The mini window has no room for the card: one focusable button.
      return Positioned(
        right: 12,
        bottom: _controlsVisible ? 56 : 12,
        child: _SkipButton(
          key: const ValueKey('desktop-mini-next'),
          label: tx('Next episode in {0} s', [_upNextCountdown ?? 0]),
          onPressed: () => unawaited(_playUpNext()),
        ),
      );
    }
    return Positioned(
      right: 32,
      bottom: 120,
      child: Material(
        color: const Color(0xEE16161A),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  tx('Up next in {0} s', [_upNextCountdown]),
                  style: const TextStyle(color: Colors.white70),
                ),
                const SizedBox(height: 4),
                Text(
                  up.title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (up.subtitle != null)
                  Text(
                    up.subtitle!,
                    style: const TextStyle(color: Colors.white70),
                  ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    FilledButton.icon(
                      onPressed: _playUpNext,
                      icon: Icon(PhosphorIcons.play(PhosphorIconsStyle.fill)),
                      label: Text(tx('Play now')),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: _dismissUpNext,
                      child: Text(
                        tx('Cancel'),
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HoverIcon extends StatefulWidget {
  const _HoverIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.size = 26,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final double size;
  @override
  State<_HoverIcon> createState() => _HoverIconState();
}

class _HoverIconState extends State<_HoverIcon> {
  @override
  Widget build(BuildContext context) {
    final tv = DesktopExperience.of(context).isTv;
    return IconButton(
      tooltip: widget.tooltip,
      onPressed: widget.onTap,
      style: IconButton.styleFrom(
        minimumSize: Size.square(tv ? 64 : 42),
        foregroundColor: Colors.white,
        focusColor: Colors.white24,
        hoverColor: Colors.white12,
      ),
      icon: Icon(widget.icon, size: tv ? widget.size * 1.25 : widget.size),
    );
  }
}

class _MenuItem extends StatefulWidget {
  const _MenuItem({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.detail,
  });
  final String label;
  final String? detail;
  final bool selected;
  final VoidCallback onTap;
  @override
  State<_MenuItem> createState() => _MenuItemState();
}

class _MenuItemState extends State<_MenuItem> {
  bool _hover = false;
  bool _focus = false;
  final FocusNode _node = FocusNode(debugLabel: 'player-menu-item');

  /// The chosen item of the open panel (the controller starts there).
  static _MenuItemState? _selected;

  @override
  void initState() {
    super.initState();
    if (widget.selected) _selected = this;
  }

  @override
  void didUpdateWidget(_MenuItem old) {
    super.didUpdateWidget(old);
    if (widget.selected) _selected = this;
  }

  @override
  void dispose() {
    if (_selected == this) _selected = null;
    _node.dispose();
    super.dispose();
  }

  // Keyboard and controller: the panel's items take focus (the chosen one
  // first), Enter / Cross picks.
  late final Map<Type, Action<Intent>> _actions = <Type, Action<Intent>>{
    ActivateIntent: CallbackAction<ActivateIntent>(
      onInvoke: (_) {
        widget.onTap();
        return null;
      },
    ),
  };

  @override
  Widget build(BuildContext context) => FocusableActionDetector(
        focusNode: _node,
        actions: _actions,
        onFocusChange: (v) {
          if (v != _focus) setState(() => _focus = v);
          if (v) Scrollable.ensureVisible(context, alignment: .5);
        },
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            onTap: widget.onTap,
            child: Container(
              color: _hover || _focus ? Colors.white10 : Colors.transparent,
              padding: EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: DesktopExperience.of(context).isTv ? 20 : 10),
              child: Row(
                children: [
                  SizedBox(
                    width: 24,
                    child: widget.selected
                        ? const Icon(Icons.check, color: Colors.white, size: 18)
                        : null,
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.label,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize:
                                DesktopExperience.of(context).isTv ? 22 : 14,
                            fontWeight: widget.selected
                                ? FontWeight.w700
                                : FontWeight.w400,
                          ),
                        ),
                        if (widget.detail != null)
                          Text(
                            widget.detail!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white60,
                              fontSize:
                                  DesktopExperience.of(context).isTv ? 18 : 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({
    super.key,
    required this.index,
    required this.title,
    required this.first,
    required this.last,
    required this.onPlayNext,
    required this.onUp,
    required this.onDown,
    required this.onRemove,
  });
  final int index;
  final String title;
  final bool first;
  final bool last;
  final VoidCallback onPlayNext;
  final VoidCallback onUp;
  final VoidCallback onDown;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final tv = DesktopExperience.of(context).isTv;
    Widget b(IconData i, String tip, VoidCallback? f) => IconButton(
          tooltip: tip,
          onPressed: f,
          visualDensity: VisualDensity.compact,
          icon: Icon(
            i,
            size: tv ? 26 : 18,
            color: f == null ? Colors.white24 : Colors.white70,
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 4, 2),
      child: Row(
        children: [
          SizedBox(
            width: 24,
            child: Text(
              '${index + 1}',
              style: TextStyle(color: Colors.white54, fontSize: tv ? 20 : null),
            ),
          ),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Colors.white, fontSize: tv ? 22 : null),
            ),
          ),
          b(
            PhosphorIcons.arrowLineUp(),
            tx('Play next'),
            first ? null : onPlayNext,
          ),
          b(PhosphorIcons.caretUp(), tx('Move up'), first ? null : onUp),
          b(PhosphorIcons.caretDown(), tx('Move down'), last ? null : onDown),
          b(PhosphorIcons.x(), tx('Remove'), onRemove),
        ],
      ),
    );
  }
}

/// Volume change for a mouse wheel turn over the player: up louder, down
/// quieter, 5 a notch. None while a panel is open (scrolling the language
/// or queue list must not change the volume) or for sideways scrolling.
@visibleForTesting
int wheelVolumeStep(PointerSignalEvent e, {required bool menuOpen}) {
  if (menuOpen || e is! PointerScrollEvent) return 0;
  final dy = e.scrollDelta.dy;
  if (dy == 0 || dy.abs() < e.scrollDelta.dx.abs()) return 0;
  return dy < 0 ? 5 : -5;
}

/// The Skip intro / credits button: focusable (Tab, controller) with a
/// visible ring; Enter in the player presses it too.
class _SkipButton extends StatefulWidget {
  const _SkipButton({super.key, required this.label, required this.onPressed});
  final String label;
  final VoidCallback onPressed;
  @override
  State<_SkipButton> createState() => _SkipButtonState();
}

class _SkipButtonState extends State<_SkipButton> {
  bool _focused = false;
  bool _hover = false;
  @override
  Widget build(BuildContext context) => FocusableActionDetector(
        onShowFocusHighlight: (f) => setState(() => _focused = f),
        onShowHoverHighlight: (h) => setState(() => _hover = h),
        mouseCursor: SystemMouseCursors.click,
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) => widget.onPressed(),
          ),
        },
        child: GestureDetector(
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            decoration: BoxDecoration(
              color: _hover || _focused
                  ? Colors.white
                  : Colors.black.withValues(alpha: .62),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _focused ? Colors.white : Colors.white54,
                width: _focused ? 3 : 1.2,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  PhosphorIcons.skipForward(PhosphorIconsStyle.fill),
                  size: 18,
                  color: _hover || _focused ? Colors.black : Colors.white,
                ),
                const SizedBox(width: 8),
                Text(
                  widget.label,
                  style: TextStyle(
                    color: _hover || _focused ? Colors.black : Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
