import '../../local/video_types.dart';
import '../../desktop/player/desktop_adapters.dart';
import '../../desktop/platform.dart';
import 'dart:async';
import '../../screens/common/player/player_design.dart';
import '../../l10n/tx.dart';
import 'package:better_player_plus/better_player_plus.dart';
import 'package:flutter/material.dart';
import '../../design/design_theme.dart';

import '../../functions/player_fullscreen.dart';
import '../../sources/language_policy.dart';
import '../../sources/player_language.dart';
import '../../sources/stream_quality.dart';
import 'package:provider/provider.dart';

import '../../functions/language_names.dart';
import '../../functions/player_subtitle_configuration.dart';
import '../../provider/settings_provider.dart';
import '../../screens/common/player/player_strings.dart';
import '../addon_resume.dart';
import '../addon_runtime.dart';
import '../stremio_models.dart';
import 'addon_streams.dart';

BetterPlayerVideoFormat videoFormatFor(String url) {
  // 4.8.1: a file on this PC is never HLS/DASH by a word in its name.
  if (isLocalMediaUrl(url)) {
    final ext = videoExtensionOf(localMediaTarget(url));
    return ext == 'm3u8'
        ? BetterPlayerVideoFormat.hls
        : ext == 'mpd'
            ? BetterPlayerVideoFormat.dash
            : BetterPlayerVideoFormat.other;
  }
  final path = Uri.tryParse(url)?.path.toLowerCase() ?? url.toLowerCase();
  if (path.endsWith('.m3u8') || url.contains('.m3u8')) {
    return BetterPlayerVideoFormat.hls;
  }
  if (path.endsWith('.mpd')) return BetterPlayerVideoFormat.dash;
  return BetterPlayerVideoFormat.other;
}

/// Plays a direct http(s) add-on stream on AZonne's Better Player fork,
/// with the stream's request headers and add-on subtitles.
class AddonPlayerScreen extends StatefulWidget {
  const AddonPlayerScreen({
    required this.stream,
    required this.title,
    this.subtitle,
    this.subtitles = const <StremioSubtitle>[],
    this.resumeKey,
    this.urlOverride,
    this.startAt,
    super.key,
  });

  /// 4.7.5 G: start here (a fallback at the same spot, or the resume
  /// point the torrent was prebuffered for); else the saved position.
  final Duration? startAt;

  /// Plays this instead of the stream's url (the torrent engine's
  /// localhost link).
  final String? urlOverride;

  /// See [AddonResume.keyFor]; resume is off when null.
  final String? resumeKey;

  final StremioStream stream;
  final String title;
  final String? subtitle;
  final List<StremioSubtitle> subtitles;

  @override
  State<AddonPlayerScreen> createState() =>
      // The PC build swaps in the media_kit player state; fixed per build.
      // ignore: no_logic_in_create_state
      isDesktop ? desktopAddonPlayerState() : _AddonPlayerScreenState();
}

class _AddonPlayerScreenState extends State<AddonPlayerScreen> {
  BetterPlayerController? _controller;
  final GlobalKey _key = GlobalKey();
  bool _resumed = false;
  PlayerLanguagePolicy? _language;
  bool _fullscreen = false;
  DateTime _lastSave = DateTime.fromMillisecondsSinceEpoch(0);

  void _onEvent(BetterPlayerEvent e) {
    if (e.betterPlayerEventType == BetterPlayerEventType.initialized) {
      final c = _controller, l = _language;
      if (c != null && l != null) {
        unawaited(l.applySoon(c));
        Timer(const Duration(milliseconds: 2500), () {
          if (mounted) unawaited(l.recheck(c));
        });
      }
    }
    final key = widget.resumeKey;
    final c = _controller;
    if (key == null || c == null) return;
    final value = c.videoPlayerController?.value;
    if (e.betterPlayerEventType == BetterPlayerEventType.initialized &&
        !_resumed) {
      _resumed = true;
      final at = widget.startAt ?? addonResume.startAt(key);
      final total = value?.duration;
      if (at != null &&
          (total == null ||
              total - at > const Duration(seconds: AddonResume.endSeconds))) {
        c.seekTo(at);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(tx('Resumed at {0}', [_fmt(at)])),
            action: SnackBarAction(
                label: tx('Start over'),
                onPressed: () => c.seekTo(Duration.zero)),
          ));
        }
      }
    } else if (e.betterPlayerEventType == BetterPlayerEventType.progress &&
        DateTime.now().difference(_lastSave).inSeconds >= 5) {
      _lastSave = DateTime.now();
      _save();
    } else if (e.betterPlayerEventType == BetterPlayerEventType.pause ||
        e.betterPlayerEventType == BetterPlayerEventType.finished) {
      _save();
    }
  }

  void _save() {
    final key = widget.resumeKey;
    final value = _controller?.videoPlayerController?.value;
    if (key == null || value == null || !value.initialized) return;
    addonResume.save(key, value.position, value.duration);
  }

  static String _fmt(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    String two(int n) => n.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_controller != null) return;
    final accent = designPlayerAccent(Theme.of(context).colorScheme.primary);
    final settings = context.read<SettingsProvider>();
    final url = widget.urlOverride ?? widget.stream.url!;
    if (!_fullscreen) {
      _fullscreen = true;
      unawaited(PlayerFullscreen.enter());
    }
    final st = widget.stream;
    final q = parseStreamQuality(
      name: st.name,
      title: st.title,
      description: st.description,
      fileName: st.fileName,
      language: st.language,
      addonName: st.addonName,
    );
    _language = PlayerLanguagePolicy(
      appLanguage: settings.appLanguage,
      hints: StreamLanguageHints(
        titleLanguages: q.languages,
        multiAudio: q.multiAudio,
        hintLanguage: st.language,
        isAnime: isAnimeTitle(
            ids: <String>[(widget.resumeKey ?? '').split('|').last]),
      ),
      titleKey: widget.resumeKey == null
          ? null
          : 'addon:${widget.resumeKey!.replaceFirst(RegExp(r':\d+:\d+$'), '')}',
    );
    final subs = <BetterPlayerSubtitlesSource>[
      for (final s in widget.subtitles)
        BetterPlayerSubtitlesSource(
          type: BetterPlayerSubtitlesSourceType.network,
          urls: <String>[s.url],
          name: '${languageDisplayName(s.lang)} · ${s.addonName}',
          selectedByDefault: false,
        ),
    ];
    _controller = BetterPlayerController(
      BetterPlayerConfiguration(
        autoPlay: true,
        fullScreenByDefault: true,
        autoDetectFullscreenDeviceOrientation: true,
        autoDetectFullscreenAspectRatio: true,
        fit: BoxFit.contain,
        allowedScreenSleep: false,
        subtitlesConfiguration: buildPlayerSubtitleConfiguration(
          backgroundColor: settings.subtitleBackgroundColor,
          foregroundColor: settings.subtitleForegroundColor,
          fontSize: settings.subtitleFontSize,
          textStyle: settings.subtitleTextStyle,
        ),
        controlsConfiguration: BetterPlayerControlsConfiguration(
          name: widget.title,
          subtitle: widget.subtitle,
          strings: playerControlsStrings(),
          languageLabelBuilder: languageDisplayName,
          enableSubtitles: true,
          showSubtitlesButton: true,
          enableAudioTracks: true,
          enablePip: true,
          enableQualities: true,
          backgroundColor: Colors.black,
          progressBarPlayedColor: accent,
          progressBarHandleColor: accent,
          progressBarBufferedColor: Colors.white38,
          progressBarBackgroundColor: Colors.white24,
          loadingColor: Colors.white,
          iconsColor: Colors.white,
          controlBarColor: designControlBar(),
          controlsStyle: designControlsStyle(),
          pausedInfoBuilder:
              designXRay(title: widget.title, episode: widget.subtitle),
        ),
        errorBuilder: (context, message) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                const Icon(Icons.error_outline_rounded,
                    color: Colors.white, size: 40),
                const SizedBox(height: 12),
                Text(
                  tx('This stream could not be played here.\n{0}',
                      [message ?? '']),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => openStreamExternally(context, widget.stream),
                  child: Text(tx('Open in another app')),
                ),
              ],
            ),
          ),
        ),
      ),
      betterPlayerDataSource: BetterPlayerDataSource(
        BetterPlayerDataSourceType.network,
        url,
        videoFormat: videoFormatFor(url),
        headers: widget.urlOverride != null || widget.stream.headers.isEmpty
            ? null
            : widget.stream.headers,
        subtitles: subs,
      ),
    );
    _controller!
      ..setBetterPlayerGlobalKey(_key)
      ..addEventsListener(_onEvent);
    unawaited(_language!.attach(_controller!));
  }

  @override
  void dispose() {
    _save();
    _controller?.removeEventsListener(_onEvent);
    _language?.detach();
    _controller?.dispose();
    if (_fullscreen) unawaited(PlayerFullscreen.exit());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Center(
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: BetterPlayer(key: _key, controller: _controller!),
            ),
          ),
        ),
      );
}
