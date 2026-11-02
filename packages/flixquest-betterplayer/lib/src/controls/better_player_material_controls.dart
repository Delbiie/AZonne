import 'dart:async';
import 'dart:math';

import 'package:better_player_plus/src/configuration/better_player_controls_configuration.dart';
import 'package:better_player_plus/src/controls/better_player_controls_state.dart';
import 'package:better_player_plus/src/controls/better_player_cast_button.dart';
import 'package:better_player_plus/src/controls/better_player_gesture_controls.dart';
import 'package:better_player_plus/src/controls/better_player_material_progress_bar.dart';
import 'package:better_player_plus/src/controls/better_player_multiple_gesture_detector.dart';
import 'package:better_player_plus/src/controls/better_player_overflow_menu_item.dart';
import 'package:better_player_plus/src/controls/better_player_progress_colors.dart';
import 'package:better_player_plus/src/controls/better_player_ui.dart';
import 'package:better_player_plus/src/core/better_player_brightness_manager.dart';
import 'package:better_player_plus/src/core/better_player_controller.dart';
import 'package:better_player_plus/src/core/better_player_utils.dart';
import 'package:better_player_plus/src/core/better_player_volume_manager.dart';
import 'package:better_player_plus/src/video_player/video_player.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// The phone controls, laid out the way Netflix's are: the title at the top,
/// back, play and forward in the middle, and the timeline at the bottom with
/// the time left, over a row of labelled actions (speed, lock, episodes,
/// audio and subtitles, next episode). A live stream drops the timeline and
/// the seeking for a LIVE badge. Narrow players (portrait, inline) keep only
/// the essentials and move the rest into the More panel.
class BetterPlayerMaterialControls extends StatefulWidget {
  const BetterPlayerMaterialControls({
    required this.onControlsVisibilityChanged,
    required this.onFullScreenChanged,
    required this.controlsConfiguration,
    super.key,
  });

  final Function(bool visibility) onControlsVisibilityChanged;
  final Function(bool isFullscreen) onFullScreenChanged;
  final BetterPlayerControlsConfiguration controlsConfiguration;

  @override
  State<BetterPlayerMaterialControls> createState() => _BetterPlayerMaterialControlsState();
}

class _BetterPlayerMaterialControlsState extends BetterPlayerControlsState<BetterPlayerMaterialControls> {
  VideoPlayerValue? _latestValue;
  bool _wasRecovering = false;
  Timer? _hideTimer;
  Timer? _initTimer;
  Timer? _expandTimer;
  VideoPlayerController? _controller;
  BetterPlayerController? _betterPlayerController;
  StreamSubscription? _visibilitySubscription;
  double _latestPlayerVolume = .5;
  double _deviceVolume = .5;
  double _brightness = .5;
  bool _brightnessInitialized = false;
  bool _volumeInitialized = false;

  /// Asked once: a FutureBuilder given a new future on every rebuild (every
  /// position update while the controls show) made the button flicker.
  Future<bool>? _pipSupported;

  /// Measured label widths: the action row is laid out on every rebuild and
  /// its labels hardly ever change.
  final Map<String, double> _labelWidths = <String, double>{};

  /// What the last rebuild showed, so a position report that changes nothing
  /// on screen (the time is in whole seconds; the timeline glides itself)
  /// doesn't rebuild the whole overlay.
  Object? _shownSignature;

  /// A buffering spinner waits a moment: a quick seek or a short rebuffer
  /// then doesn't flash it.
  Timer? _loadingDelay;
  bool _loadingShown = false;
  static const Duration _loadingShowDelay = Duration(milliseconds: 350);

  BetterPlayerControlsConfiguration get _configuration => widget.controlsConfiguration;

  @override
  VideoPlayerValue? get latestValue => _latestValue;

  @override
  BetterPlayerController? get betterPlayerController => _betterPlayerController;

  @override
  BetterPlayerControlsConfiguration get betterPlayerControlsConfiguration => _configuration;

  bool get _locked => _betterPlayerController?.controlsEnabled != true;

  bool get _live => _betterPlayerController?.isLiveStream() == true;

  BetterPlayerControlsStyle get _style => _configuration.controlsStyle;

  bool get _paused => _controller?.value.isPlaying != true && !isVideoFinished(_latestValue);

  @override
  Widget build(BuildContext context) => buildLTRDirectionality(_buildMainWidget());

  Widget _buildMainWidget() {
    if (showsPlaybackError(_latestValue)) {
      return ColoredBox(color: Colors.black, child: _buildErrorWidget());
    }
    _initializeSystemLevels();
    final gestures = _configuration.gestureConfiguration;
    final gesturesEnabled =
        (gestures.enableVolumeSwipe ||
            gestures.enableBrightnessSwipe ||
            gestures.enableSeekSwipe ||
            gestures.enableDoubleTapSeek) &&
        !_locked;

    Widget content = LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 560 || constraints.maxHeight < 300;
        return Stack(
          fit: StackFit.expand,
          children: [
            _buildTapArea(),
            if (_locked) _buildLockedControls(compact) else _buildVisibleControls(compact),
            // On a small player the hint would crowd the visible controls.
            if (showsNetworkWait(_latestValue) && (controlsNotVisible || !compact)) _buildNetworkWaitHint(compact),
            _buildNextVideoWidget(),
          ],
        );
      },
    );

    content = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () {
        BetterPlayerMultipleGestureDetector.of(context)?.onTap?.call();
        controlsNotVisible ? cancelAndRestartTimer() : changePlayerControlsNotVisible(true);
      },
      onDoubleTap: gestures.enableDoubleTapSeek
          ? null
          : () {
              BetterPlayerMultipleGestureDetector.of(context)?.onDoubleTap?.call();
              cancelAndRestartTimer();
            },
      onLongPress: () => BetterPlayerMultipleGestureDetector.of(context)?.onLongPress?.call(),
      child: content,
    );

    if (gesturesEnabled) {
      content = BetterPlayerGestureHandler(
        configuration: gestures,
        currentVolume: _deviceVolume,
        currentBrightness: _brightness,
        backwardDoubleTapSeek: Duration(milliseconds: _configuration.backwardSkipTimeInMilliseconds),
        forwardDoubleTapSeek: Duration(milliseconds: _configuration.forwardSkipTimeInMilliseconds),
        controlsVisible: !controlsNotVisible,
        isFullScreen: _betterPlayerController?.isFullScreen == true,
        onVolumeChanged: (value) {
          setState(() => _deviceVolume = value);
          BetterPlayerVolumeManager.setVolume(value);
        },
        onBrightnessChanged: (value) {
          setState(() => _brightness = value);
          BetterPlayerBrightnessManager.setBrightness(value);
        },
        onSeek: (offset) async {
          final position = await _controller?.position;
          final duration = _controller?.value.duration;
          if (position == null || duration == null) return;
          final target = position + offset;
          await _betterPlayerController?.seekTo(
            target < Duration.zero
                ? Duration.zero
                : target > duration
                ? duration
                : target,
          );
        },
        child: content,
      );
    }
    final swipeDown = _configuration.onSwipeDown;
    if (swipeDown != null && !_locked && _betterPlayerController?.isFullScreen == true) {
      content = BetterPlayerSwipeDownArea(onSwipeDown: swipeDown, child: content);
    }
    return content;
  }

  // ---------------------------------------------------------------------------
  // Type

  TextStyle _emphasis(double size, {Color color = Colors.white}) => TextStyle(
    color: color,
    fontSize: size,
    fontFamily: _configuration.emphasisFontFamily,
    fontWeight: _configuration.emphasisFontFamily == null ? FontWeight.w700 : null,
    height: 1.2,
  );

  static const _textShadow = [Shadow(color: Colors.black54, blurRadius: 8)];

  TextStyle get _timeStyle =>
      _emphasis(13).copyWith(fontFeatures: const [FontFeature.tabularFigures()], shadows: _textShadow);

  // ---------------------------------------------------------------------------
  // Layout

  Widget _buildVisibleControls(bool compact) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // Scrims top and bottom only, reaching into the unsafe area, so the
        // middle of the picture stays the picture.
        _hideWithControls(DecoratedBox(decoration: BoxDecoration(gradient: _scrim)), notifyOnEnd: true),
        if (_style == BetterPlayerControlsStyle.prime &&
            _configuration.pausedInfoBuilder != null &&
            _paused &&
            !compact)
          _hideWithControls(_xRayPanel()),
        _withFullscreenSafeArea(
          Stack(
            fit: StackFit.expand,
            children: [
              Align(alignment: Alignment.topCenter, child: _hideWithControls(_topBar(compact))),
              Center(child: _centerArea(compact)),
              // The bottom bar gates itself: the skip button inside it has to
              // outlive the overlay.
              Align(alignment: Alignment.bottomCenter, child: _bottomBar(compact)),
            ],
          ),
        ),
      ],
    );
  }

  /// Fades a piece of the control surface out with the overlay. Everything the
  /// overlay owns goes through here; the IntroDB skip button deliberately does
  /// not, because its window closes on its own and would otherwise become
  /// unreachable as soon as the controls auto-hide.
  ///
  /// [notifyOnEnd] marks the one instance that reports the finished transition,
  /// so the controller still sees a single visibility change.
  Widget _hideWithControls(Widget child, {bool notifyOnEnd = false}) => AnimatedOpacity(
    opacity: controlsNotVisible ? 0 : 1,
    duration: betterPlayerMotionDuration,
    curve: Curves.easeOut,
    onEnd: notifyOnEnd ? _onPlayerHide : null,
    child: IgnorePointer(ignoring: controlsNotVisible, child: child),
  );

  Widget _withFullscreenSafeArea(Widget child) =>
      _betterPlayerController?.isFullScreen == true ? SafeArea(child: child) : child;

  /// The shade behind the controls: each app darkens the picture its own way.
  Gradient get _scrim => switch (_style) {
    // Netflix dims the whole frame a little, more at the edges.
    BetterPlayerControlsStyle.netflix => const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xA6000000), Color(0x4D000000), Color(0x4D000000), Color(0xBF000000)],
      stops: [0, .3, .7, 1],
    ),
    // iOS keeps the picture clear; the glass carries the contrast.
    BetterPlayerControlsStyle.apple => const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0x66000000), Color(0x00000000), Color(0x00000000), Color(0x80000000)],
      stops: [0, .22, .6, 1],
    ),
    // Prime Video and Disney+ wash the foot in their navies.
    BetterPlayerControlsStyle.prime => const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xB30F171E), Color(0x000F171E), Color(0x000F171E), Color(0xE60F171E)],
      stops: [0, .28, .5, 1],
    ),
    BetterPlayerControlsStyle.disney => const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xB30E1017), Color(0x000E1017), Color(0x000E1017), Color(0xD90E1017)],
      stops: [0, .3, .55, 1],
    ),
    BetterPlayerControlsStyle.standard => const LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [Color(0xB3000000), Color(0x00000000), Color(0x00000000), Color(0xCC000000)],
      stops: [0, .32, .52, 1],
    ),
  };

  /// Prime Video's X-Ray: on pause, the title's facts down the left side.
  /// Its text ends before the skip-back button: Prime's full-size cluster
  /// is play (72) with a 52 gap and a 56 skip on each side, so half of it is
  /// 144 wide; the panel keeps 16 clear of that, past its own 32 padding.
  Widget _xRayPanel() => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final clusterHalf = _configuration.enableSkips && !_live ? 144.0 : 36.0;
      final panel = (width / 2 - clusterHalf - 16 + 32).clamp(0.0, width * .42);
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: SizedBox(width: panel, child: _xRayBody()),
      );
    },
  );

  Widget _xRayBody() => SizedBox.expand(
    child: DecoratedBox(
      key: const Key('better_player_xray'),
      decoration: const BoxDecoration(
        gradient: LinearGradient(colors: [Color(0xF20F171E), Color(0xB30F171E), Color(0x000F171E)], stops: [0, .7, 1]),
      ),
      child: SafeArea(
        right: false,
        child: Padding(
          padding: const EdgeInsetsDirectional.fromSTEB(24, 64, 32, 96),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('X-Ray', style: _emphasis(15, color: const Color(0xFF1A98FF))),
                const SizedBox(height: 10),
                _configuration.pausedInfoBuilder!(context),
              ],
            ),
          ),
        ),
      ),
    ),
  );

  /// iOS glass: a translucent grey plate with a hairline.
  BoxDecoration _glass(double radius) => BoxDecoration(
    color: const Color(0x8C2C2C2E),
    borderRadius: BorderRadius.circular(radius),
    border: Border.all(color: const Color(0x26FFFFFF), width: .6),
  );

  Widget _titleBlock({required bool compact, CrossAxisAlignment align = CrossAxisAlignment.start, double size = 17}) {
    final name = _configuration.name;
    final subtitle = _configuration.subtitle;
    final center = align == CrossAxisAlignment.center;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: align,
      children: [
        Row(
          mainAxisSize: center ? MainAxisSize.min : MainAxisSize.max,
          children: [
            Flexible(
              child: Text(
                name,
                key: const Key('better_player_title'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: center ? TextAlign.center : TextAlign.start,
                style: _emphasis(compact ? size - 3 : size).copyWith(shadows: _textShadow),
              ),
            ),
            if (_live) ...[const SizedBox(width: 10), BetterPlayerLiveBadge(label: strings.live)],
          ],
        ),
        if (subtitle?.isNotEmpty == true)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              subtitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: center ? TextAlign.center : TextAlign.start,
              style: TextStyle(color: BetterPlayerColors.secondary, fontSize: compact ? 12 : 13, shadows: _textShadow),
            ),
          ),
      ],
    );
  }

  Widget _subtitlesButton(double size) => _iconButton(
    key: const Key('better_player_subtitles_button'),
    icon: _configuration.subtitlesIcon,
    label: audioAndSubtitlesLabel,
    size: size,
    onPressed: () {
      cancelAndRestartTimer();
      openAudioAndSubtitles();
    },
  );

  Widget _moreButton(double size, {required bool compact, IconData? icon}) => _iconButton(
    key: const Key('better_player_more_button'),
    icon: icon ?? PhosphorIcons.dotsThreeVertical(PhosphorIconsStyle.bold),
    label: strings.more,
    size: size,
    onPressed: () {
      cancelAndRestartTimer();
      onShowMoreClicked(includeBarActions: compact);
    },
  );

  Widget _backButton(double size, {IconData? icon, Color? background}) => BetterPlayerControlButton(
    key: const Key('better_player_back_button'),
    icon: icon ?? PhosphorIcons.arrowLeft(),
    label: strings.back,
    size: size,
    backgroundColor: background,
    onPressed: _exitPlayer,
  );

  bool get _subtitlesAvailable => _configuration.enableSubtitles && _configuration.showSubtitlesButton;

  /// The top row in each app's arrangement.
  Widget _styledTopBar(bool compact) {
    final size = compact ? 40.0 : 44.0;
    final pad = EdgeInsetsDirectional.fromSTEB(compact ? 8 : 16, compact ? 6 : 10, compact ? 8 : 16, 0);
    final pip = _configuration.enablePip ? _pipButton(size) : null;
    switch (_style) {
      case BetterPlayerControlsStyle.netflix:
        return Padding(
          padding: pad,
          child: Row(
            children: [
              _backButton(size, background: Colors.transparent),
              const SizedBox(width: 8),
              Expanded(
                child: Center(
                  heightFactor: 1,
                  child: _titleBlock(compact: compact, align: CrossAxisAlignment.center, size: 15),
                ),
              ),
              if (compact && _subtitlesAvailable) _subtitlesButton(size),
              ?pip,
              if (_configuration.enableOverflowMenu) _moreButton(size, compact: compact),
            ],
          ),
        );
      case BetterPlayerControlsStyle.prime:
        return Padding(
          padding: pad,
          child: Row(
            children: [
              _backButton(size, icon: PhosphorIcons.x(PhosphorIconsStyle.bold), background: Colors.transparent),
              const Spacer(),
              if (_subtitlesAvailable) _subtitlesButton(size),
              ?pip,
              if (_configuration.enableOverflowMenu) _moreButton(size, compact: compact, icon: PhosphorIcons.gearSix()),
            ],
          ),
        );
      case BetterPlayerControlsStyle.apple:
        final muted = (_latestValue?.volume ?? 1) == 0;
        return Padding(
          padding: pad,
          child: Row(
            children: [
              DecoratedBox(
                decoration: _glass(12),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _backButton(size, icon: PhosphorIcons.x(PhosphorIconsStyle.bold), background: Colors.transparent),
                    if (pip != null) pip,
                  ],
                ),
              ),
              const Spacer(),
              if (_configuration.enableMute)
                DecoratedBox(
                  decoration: _glass(12),
                  child: BetterPlayerControlButton(
                    icon: muted ? _configuration.muteIcon : _configuration.unMuteIcon,
                    label: muted ? 'Unmute' : 'Mute',
                    size: size,
                    backgroundColor: Colors.transparent,
                    onPressed: () {
                      cancelAndRestartTimer();
                      if (muted) {
                        _controller?.setVolume(_latestPlayerVolume);
                      } else {
                        _latestPlayerVolume = _latestValue?.volume ?? .5;
                        _controller?.setVolume(0);
                      }
                    },
                  ),
                ),
            ],
          ),
        );
      case BetterPlayerControlsStyle.disney:
        return Padding(
          padding: pad,
          child: Row(
            children: [
              _backButton(size, background: Colors.transparent),
              const SizedBox(width: 8),
              Expanded(
                child: Center(
                  heightFactor: 1,
                  child: _titleBlock(compact: compact, align: CrossAxisAlignment.center, size: 16),
                ),
              ),
              if (_subtitlesAvailable) _subtitlesButton(size),
              if (_configuration.enableOverflowMenu) _moreButton(size, compact: compact, icon: PhosphorIcons.gearSix()),
            ],
          ),
        );
      case BetterPlayerControlsStyle.standard:
        return _standardTopBar(compact);
    }
  }

  /// The bottom of the overlay in each app's arrangement.
  Widget _styledBottomBody(bool compact) {
    final fullscreenButton = _configuration.enableFullscreen ? _fullscreenButton(compact) : null;
    final timeline = !_live && _configuration.enableProgressBar;
    switch (_style) {
      case BetterPlayerControlsStyle.netflix:
        final row = timeline
            ? _timelineRow(trailing: fullscreenButton, showPosition: false, remaining: true)
            : Row(children: [const Spacer(), ?fullscreenButton]);
        if (compact) return row;
        return Column(mainAxisSize: MainAxisSize.min, children: [row, const SizedBox(height: 4), _actionRow()]);
      case BetterPlayerControlsStyle.prime:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: _titleBlock(compact: compact, size: 18)),
                if (!compact) _actionRow(labelled: false, align: MainAxisAlignment.end),
              ],
            ),
            const SizedBox(height: 6),
            if (timeline)
              _timelineRow(trailing: fullscreenButton, remaining: true)
            else
              Row(children: [const Spacer(), ?fullscreenButton]),
          ],
        );
      case BetterPlayerControlsStyle.apple:
        return Container(
          key: const Key('better_player_glass_panel'),
          decoration: _glass(20),
          padding: EdgeInsets.fromLTRB(16, compact ? 8 : 12, 8, compact ? 6 : 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 8),
                child: _titleBlock(compact: compact, size: 16),
              ),
              if (timeline) ...[const SizedBox(height: 4), _timelineRow(timesBelow: true, remaining: true)],
              if (!compact)
                Row(
                  children: [
                    Expanded(child: _actionRow(labelled: false, align: MainAxisAlignment.start)),
                    ?fullscreenButton,
                  ],
                )
              else if (fullscreenButton != null)
                Align(alignment: AlignmentDirectional.centerEnd, child: fullscreenButton),
            ],
          ),
        );
      case BetterPlayerControlsStyle.disney:
        final row = timeline
            ? _timelineRow(trailing: fullscreenButton, showPosition: false, remaining: true)
            : Row(children: [const Spacer(), ?fullscreenButton]);
        if (compact) return row;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            row,
            _actionRow(labelled: false, align: MainAxisAlignment.end),
          ],
        );
      case BetterPlayerControlsStyle.standard:
        return _standardBottomBody(compact);
    }
  }

  Widget _topBar(bool compact) => _styledTopBar(compact);

  Widget _standardTopBar(bool compact) {
    final size = compact ? 40.0 : 44.0;
    final name = _configuration.name;
    final subtitle = _configuration.subtitle;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(compact ? 8 : 16, compact ? 6 : 10, compact ? 8 : 16, 0),
      child: Row(
        children: [
          BetterPlayerControlButton(
            key: const Key('better_player_back_button'),
            icon: PhosphorIcons.arrowLeft(),
            label: strings.back,
            size: size,
            onPressed: _exitPlayer,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        key: const Key('better_player_title'),
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: _emphasis(compact ? 14 : 17).copyWith(shadows: _textShadow),
                      ),
                    ),
                    if (_live) ...[const SizedBox(width: 10), BetterPlayerLiveBadge(label: strings.live)],
                  ],
                ),
                if (subtitle?.isNotEmpty == true)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      subtitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: BetterPlayerColors.secondary,
                        fontSize: compact ? 12 : 13,
                        shadows: _textShadow,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          if (compact && _configuration.enableSubtitles && _configuration.showSubtitlesButton)
            _iconButton(
              key: const Key('better_player_subtitles_button'),
              icon: _configuration.subtitlesIcon,
              label: audioAndSubtitlesLabel,
              size: size,
              onPressed: openAudioAndSubtitles,
            ),
          if (!compact && _configuration.enableMute) _muteButton(size),
          if (_configuration.enableCast && _betterPlayerController != null)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 6),
              child: BetterPlayerCastButton(controller: _betterPlayerController!, color: Colors.white, size: size),
            ),
          if (_configuration.enablePip) _pipButton(size),
          if (_configuration.enableOverflowMenu)
            _iconButton(
              key: const Key('better_player_more_button'),
              icon: PhosphorIcons.dotsThreeVertical(PhosphorIconsStyle.bold),
              label: strings.more,
              size: size,
              onPressed: () {
                cancelAndRestartTimer();
                onShowMoreClicked(includeBarActions: compact);
              },
            ),
        ],
      ),
    );
  }

  Widget _iconButton({
    Key? key,
    required IconData icon,
    required String label,
    required double size,
    required VoidCallback? onPressed,
    bool selected = false,
  }) => Padding(
    padding: const EdgeInsetsDirectional.only(start: 6),
    child: BetterPlayerControlButton(
      key: key,
      icon: icon,
      label: label,
      size: size,
      iconSize: size * .5,
      selected: selected,
      onPressed: onPressed,
    ),
  );

  Widget _centerArea(bool compact) {
    final loading = _loadingShown && isLoading(_latestValue);
    return Stack(
      alignment: Alignment.center,
      children: [
        _hideWithControls(_transportControls(compact, loading: loading && !controlsNotVisible)),
        // Buffering still shows once the rest has gone.
        if (loading && controlsNotVisible) IgnorePointer(child: _loadingIndicator(compact ? 56 : 72)),
      ],
    );
  }

  Widget _loadingIndicator(double size) {
    final custom = _configuration.loadingWidget;
    return Semantics(
      label: 'Buffering',
      liveRegion: true,
      child:
          custom ??
          SizedBox.square(
            key: const Key('better_player_loading_indicator'),
            dimension: size,
            child: CircularProgressIndicator(strokeWidth: 2.5, color: _configuration.loadingColor),
          ),
    );
  }

  Widget _transportControls(bool compact, {required bool loading}) {
    final finished = isVideoFinished(_latestValue);
    final playing = _controller?.value.isPlaying == true;
    final canSeek = _latestValue?.duration != null;
    final big = _style == BetterPlayerControlsStyle.netflix || _style == BetterPlayerControlsStyle.apple;
    final skipSize = compact ? 44.0 : (big ? 64.0 : 56.0);
    final playSize = compact ? 56.0 : (big ? 84.0 : 72.0);
    final gap = compact ? 28.0 : (_style == BetterPlayerControlsStyle.netflix ? 88.0 : 52.0);
    // Netflix, iOS and Disney+ draw bare glyphs; Prime Video thin plates.
    final Color? plate = switch (_style) {
      BetterPlayerControlsStyle.standard => null,
      BetterPlayerControlsStyle.prime => const Color(0x2EFFFFFF),
      _ => Colors.transparent,
    };
    final ringed = _style == BetterPlayerControlsStyle.disney;
    final skips = _configuration.enableSkips && !_live;
    final backSeconds = _configuration.backwardSkipTimeInMilliseconds ~/ 1000;
    final forwardSeconds = _configuration.forwardSkipTimeInMilliseconds ~/ 1000;
    // Transport reads left to right in every language.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (skips) ...[
            BetterPlayerControlButton(
              key: const Key('better_player_material_controls_skip_back_button'),
              icon: _configuration.skipBackIcon,
              label: strings.seekBackBy(backSeconds),
              size: skipSize,
              backgroundColor: plate,
              onPressed: canSeek ? skipBack : null,
              glyphBuilder: (color) =>
                  BetterPlayerSkipGlyph(forward: false, seconds: backSeconds, color: color, size: skipSize * .54),
            ),
            SizedBox(width: gap),
          ],
          if (_configuration.enablePlayPause)
            Stack(
              alignment: Alignment.center,
              children: [
                BetterPlayerControlButton(
                  key: const Key('better_player_material_controls_play_pause_button'),
                  icon: finished
                      ? PhosphorIcons.arrowCounterClockwise(PhosphorIconsStyle.bold)
                      : playing
                      ? _configuration.pauseIcon
                      : _configuration.playIcon,
                  label: finished
                      ? strings.replay
                      : playing
                      ? strings.pause
                      : strings.play,
                  size: playSize,
                  iconSize: playSize * (big ? .56 : .46),
                  backgroundColor: plate,
                  onPressed: _onPlayPause,
                ),
                // Disney+: a thin ring around play.
                if (ringed)
                  IgnorePointer(
                    child: Container(
                      width: playSize,
                      height: playSize,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0xCCFFFFFF), width: 1.5),
                      ),
                    ),
                  ),
                if (loading) IgnorePointer(child: _loadingIndicator(playSize + 8)),
              ],
            ),
          if (skips) ...[
            SizedBox(width: gap),
            BetterPlayerControlButton(
              key: const Key('better_player_material_controls_skip_forward_button'),
              icon: _configuration.skipForwardIcon,
              label: strings.seekForwardBy(forwardSeconds),
              size: skipSize,
              backgroundColor: plate,
              onPressed: canSeek ? skipForward : null,
              glyphBuilder: (color) =>
                  BetterPlayerSkipGlyph(forward: true, seconds: forwardSeconds, color: color, size: skipSize * .54),
            ),
          ],
        ],
      ),
    );
  }

  Widget _bottomBar(bool compact) {
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(compact ? 12 : 24, 4, compact ? 8 : 24, compact ? 4 : 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Left out of the fade, and kept above the rest of the bar so the
          // button holds the same spot whether or not the overlay is showing.
          if (!_live) _buildIntroDbSkipSlot(compact),
          _hideWithControls(_bottomBarBody(compact)),
        ],
      ),
    );
  }

  /// The app's IntroDB skip action. A skip window closes on its own, so the
  /// button stays outside the overlay fade and remains tappable once the
  /// controls auto-hide. The faded bar underneath still occupies its space,
  /// which is what keeps the button from moving between the two states.
  Widget _buildIntroDbSkipSlot(bool compact) {
    final builder = _configuration.introDbSkipButtonBuilder;
    if (builder == null || _configuration.introDbSkipAvailable?.call() == false) {
      return const SizedBox.shrink();
    }
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Padding(
        padding: EdgeInsets.only(bottom: compact ? 4 : 10),
        child: builder(context),
      ),
    );
  }

  Widget _bottomBarBody(bool compact) => _styledBottomBody(compact);

  Widget _standardBottomBody(bool compact) {
    final live = _live;
    final fullscreenButton = _configuration.enableFullscreen ? _fullscreenButton(compact) : null;
    final timeline = !live && _configuration.enableProgressBar;
    final Widget firstRow;
    if (timeline) {
      firstRow = _timelineRow(trailing: fullscreenButton);
    } else if (compact || fullscreenButton != null) {
      firstRow = Row(
        children: [
          if (live && compact) BetterPlayerLiveBadge(label: strings.live),
          const Spacer(),
          ?fullscreenButton,
        ],
      );
    } else {
      firstRow = const SizedBox.shrink();
    }
    if (compact) return firstRow;
    return Column(mainAxisSize: MainAxisSize.min, children: [firstRow, const SizedBox(height: 4), _actionRow()]);
  }

  /// [remaining]: the time left ("-1:02:03") instead of the configured
  /// label; [showPosition] false drops the elapsed time; [timesBelow] sets
  /// both times small under the bar (iOS).
  Widget _timelineRow({Widget? trailing, bool? showPosition, bool remaining = false, bool timesBelow = false}) {
    final position = _latestValue?.position ?? Duration.zero;
    final mode = _configuration.playerTimeMode;
    final withPosition = showPosition ?? (mode != 1 && mode != 2);
    final label = remaining ? _remainingLabel() : _durationLabel();
    if (timesBelow) {
      final small = _timeStyle.copyWith(fontSize: 11, color: BetterPlayerColors.secondary);
      return Directionality(
        textDirection: TextDirection.ltr,
        child: Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(height: 28, child: _progressBar()),
              if (_configuration.enableProgressText)
                Row(
                  children: [
                    Text(BetterPlayerUtils.formatDuration(position), style: small),
                    const Spacer(),
                    Text(label, key: const Key('better_player_time_label'), style: small),
                  ],
                ),
            ],
          ),
        ),
      );
    }
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Row(
        children: [
          if (_configuration.enableProgressText && withPosition) ...[
            Text(BetterPlayerUtils.formatDuration(position), style: _timeStyle),
            const SizedBox(width: 12),
          ],
          Expanded(child: SizedBox(height: 36, child: _progressBar())),
          if (_configuration.enableProgressText) ...[
            const SizedBox(width: 12),
            Text(label, key: const Key('better_player_time_label'), style: _timeStyle),
          ],
          if (trailing != null) ...[const SizedBox(width: 4), trailing],
        ],
      ),
    );
  }

  String _remainingLabel() {
    final duration = _latestValue?.duration ?? Duration.zero;
    final left = duration - (_latestValue?.position ?? Duration.zero);
    return '-${BetterPlayerUtils.formatDuration(left.isNegative ? Duration.zero : left)}';
  }

  Widget _fullscreenButton(bool compact) {
    final fullscreen = _betterPlayerController!.isFullScreen;
    return BetterPlayerControlButton(
      key: const Key('better_player_fullscreen_button'),
      icon: fullscreen ? _configuration.fullscreenDisableIcon : _configuration.fullscreenEnableIcon,
      label: fullscreen ? strings.exitFullscreen : strings.fullscreen,
      size: compact ? 36 : 40,
      iconSize: compact ? 20 : 22,
      backgroundColor: Colors.transparent,
      onPressed: _onExpandCollapse,
    );
  }

  /// Speed, lock, episodes, audio and subtitles, quality and next episode:
  /// named when they all fit, icons alone when they don't.
  Widget _actionRow({bool labelled = true, MainAxisAlignment align = MainAxisAlignment.spaceEvenly}) {
    final configuration = _configuration;
    final iconsOnly = !labelled;
    final live = _live;
    final speed = _controller?.value.speed ?? 1;
    final actions = <_BarAction>[
      if (configuration.enablePlaybackSpeed && !live)
        _BarAction(
          key: const Key('better_player_speed_button'),
          icon: configuration.playbackSpeedIcon,
          label: '${strings.speed} (${BetterPlayerSpeedSelector.format(speed)})',
          shortLabel: strings.speed,
          onPressed: showSpeedSelection,
          rank: 4,
        ),
      _BarAction(
        key: const Key('better_player_lock_button'),
        icon: PhosphorIcons.lockSimpleOpen(),
        label: strings.lock,
        onPressed: _lock,
        rank: 6,
      ),
      for (final (index, action) in configuration.quickActions.indexed)
        _BarAction(
          icon: action.icon,
          label: action.title,
          onPressed: () => action.onClicked(),
          // The app's first quick action is its own control (Language);
          // the others can wait in More.
          rank: index == 0 ? 2 : 6 + index,
        ),
      if (configuration.enableEpisodeSelection && configuration.onEpisodeListTap != null)
        _BarAction(
          key: const Key('better_player_episode_button'),
          icon: PhosphorIcons.cardsThree(),
          label: strings.episodes,
          onPressed: () => configuration.onEpisodeListTap!(),
          rank: 0,
        ),
      if (configuration.enableMovieRecommendations && configuration.onMovieRecommendationsTap != null)
        _BarAction(
          key: const Key('better_player_recommendations_button'),
          icon: PhosphorIcons.squaresFour(),
          label: strings.moreLikeThis,
          onPressed: () => configuration.onMovieRecommendationsTap!(),
          rank: 0,
        ),
      // Prime Video and Disney+ keep subtitles at the top.
      if (configuration.enableSubtitles &&
          configuration.showSubtitlesButton &&
          _style != BetterPlayerControlsStyle.prime &&
          _style != BetterPlayerControlsStyle.disney)
        _BarAction(
          key: const Key('better_player_subtitles_button'),
          icon: configuration.subtitlesIcon,
          label: audioAndSubtitlesLabel,
          shortLabel: strings.subtitles,
          onPressed: openAudioAndSubtitles,
          rank: 1,
        ),
      if (configuration.enableQualities && configuration.showQualitiesButton)
        _BarAction(
          key: const Key('better_player_quality_button'),
          icon: configuration.qualitiesIcon,
          label: strings.quality,
          onPressed: showQualitiesSelection,
          rank: 5,
        ),
      if (configuration.onNextEpisodeTap != null)
        _BarAction(
          key: const Key('better_player_next_episode_button'),
          icon: PhosphorIcons.skipForward(),
          label: strings.nextEpisode,
          onPressed: configuration.onNextEpisodeTap!,
          rank: 3,
        ),
    ];
    if (actions.isEmpty) {
      overflowedBarActions = const [];
      return const SizedBox.shrink();
    }
    final labelStyle = _emphasis(14);
    return LayoutBuilder(
      builder: (context, constraints) {
        final textScaler = MediaQuery.textScalerOf(context);
        final direction = Directionality.of(context);
        // Each named button is its label plus icon (22), gap (8), padding
        // on both sides and a little air between buttons (8).
        double needed(List<_BarAction> shown, {required bool short, required double padding}) {
          var total = 0.0;
          for (final action in shown) {
            final text = short ? action.shortLabel ?? action.label : action.label;
            total += _labelWidth(text, labelStyle, textScaler, direction) + 22 + 8 + 2 * padding + 8;
          }
          return total;
        }

        // Full names; then shorter names and tighter padding (a narrow phone,
        // longer German words). When even that won't fit, the least used
        // actions move into More, so the row keeps its names; icons alone
        // only when four named buttons still don't fit.
        var shown = actions;
        var full = false;
        var short = false;
        if (!iconsOnly) {
          final byRank = [...actions]..sort((a, b) => a.rank.compareTo(b.rank));
          for (var count = actions.length; count >= min(4, actions.length); count--) {
            final keep = byRank.take(count).toSet();
            final candidate = [for (final action in actions) if (keep.contains(action)) action];
            full = needed(candidate, short: false, padding: 14) <= constraints.maxWidth;
            short = !full && needed(candidate, short: true, padding: 8) <= constraints.maxWidth;
            if (full || short) {
              shown = candidate;
              break;
            }
          }
        }
        final labelled = full || short;
        if (!labelled) shown = actions;
        overflowedBarActions = [
          for (final action in actions)
            if (!shown.contains(action))
              BetterPlayerOverflowMenuItem(action.icon, action.label, action.onPressed),
        ];
        final round = _style == BetterPlayerControlsStyle.apple;
        return Row(
          mainAxisSize: align == MainAxisAlignment.spaceEvenly ? MainAxisSize.max : MainAxisSize.min,
          mainAxisAlignment: align,
          children: [
            for (final action in shown)
              BetterPlayerControlButton(
                key: action.key,
                icon: action.icon,
                label: short ? action.shortLabel ?? action.label : action.label,
                showLabel: labelled,
                labelPadding: short ? 8 : 14,
                labelStyle: labelStyle,
                size: 44,
                // iOS: round glass buttons; the others: bare icons.
                backgroundColor: round ? const Color(0x33FFFFFF) : Colors.transparent,
                onPressed: () {
                  cancelAndRestartTimer();
                  action.onPressed();
                },
              ),
          ],
        );
      },
    );
  }

  String _durationLabel() {
    final duration = _latestValue?.duration ?? Duration.zero;
    final position = _latestValue?.position ?? Duration.zero;
    switch (_configuration.playerTimeMode) {
      case 1:
        final remaining = duration - position;
        return '-${BetterPlayerUtils.formatDuration(remaining.isNegative ? Duration.zero : remaining)}';
      case 2:
        return '${BetterPlayerUtils.formatDuration(position)} / ${BetterPlayerUtils.formatDuration(duration)}';
      default:
        return BetterPlayerUtils.formatDuration(duration);
    }
  }

  Widget _muteButton(double size) {
    final muted = (_latestValue?.volume ?? 1) == 0;
    return _iconButton(
      icon: muted ? _configuration.muteIcon : _configuration.unMuteIcon,
      label: muted ? 'Unmute' : 'Mute',
      size: size,
      onPressed: () {
        cancelAndRestartTimer();
        if (muted) {
          _controller?.setVolume(_latestPlayerVolume);
        } else {
          _latestPlayerVolume = _latestValue?.volume ?? .5;
          _controller?.setVolume(0);
        }
      },
    );
  }

  double _labelWidth(String text, TextStyle style, TextScaler scaler, TextDirection direction) {
    final key = '$text|${scaler.scale(100)}|${style.fontSize}|${style.fontFamily}|${style.fontWeight}|$direction';
    return _labelWidths.putIfAbsent(key, () {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    });
  }

  Widget _pipButton(double size) => FutureBuilder<bool>(
    future: _pipSupported ??= _betterPlayerController!.isPictureInPictureSupported(),
    builder: (context, snapshot) {
      if (snapshot.data != true || _betterPlayerController!.betterPlayerGlobalKey == null) {
        return const SizedBox.shrink();
      }
      return _iconButton(
        icon: _configuration.pipMenuIcon,
        label: strings.pictureInPicture,
        size: size,
        onPressed: () =>
            _betterPlayerController!.enablePictureInPicture(_betterPlayerController!.betterPlayerGlobalKey!),
      );
    },
  );

  Widget _progressBar() => BetterPlayerMaterialVideoProgressBar(
    _controller,
    _betterPlayerController,
    animate: !controlsNotVisible,
    onDragStart: () => _hideTimer?.cancel(),
    onDragEnd: _startHideTimer,
    onTapDown: cancelAndRestartTimer,
    colors: BetterPlayerProgressColors(
      playedColor: _configuration.progressBarPlayedColor,
      handleColor: _configuration.progressBarHandleColor,
      bufferedColor: _configuration.progressBarBufferedColor,
      backgroundColor: _configuration.progressBarBackgroundColor,
    ),
    showThumbnailPreview: _configuration.enableThumbnailPreview,
    timeStyle: _emphasis(14),
  );

  // ---------------------------------------------------------------------------
  // Lock

  void _lock() {
    _hideTimer?.cancel();
    _betterPlayerController?.setControlsEnabled(false);
    setState(() {});
  }

  void _unlock() {
    _betterPlayerController?.setControlsEnabled(true);
    cancelAndRestartTimer();
  }

  /// Locked, a tap shows only this: the lock, and how to open it.
  Widget _buildLockedControls(bool compact) {
    return _hideWithControls(
      _withFullscreenSafeArea(
        Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: EdgeInsets.only(bottom: compact ? 12 : 28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                BetterPlayerControlButton(
                  key: const Key('better_player_unlock_button'),
                  icon: PhosphorIcons.lockSimple(PhosphorIconsStyle.fill),
                  label: strings.unlock,
                  size: compact ? 48 : 56,
                  iconSize: compact ? 22 : 26,
                  onPressed: _unlock,
                ),
                const SizedBox(height: 10),
                Text(strings.screenLocked, style: _emphasis(compact ? 14 : 16).copyWith(shadows: _textShadow)),
                const SizedBox(height: 2),
                Text(
                  strings.tapToUnlock,
                  style: const TextStyle(color: BetterPlayerColors.secondary, fontSize: 13, shadows: _textShadow),
                ),
              ],
            ),
          ),
        ),
      ),
      notifyOnEnd: true,
    );
  }

  // ---------------------------------------------------------------------------
  // Surfaces

  Widget _buildTapArea() => GestureDetector(
    behavior: HitTestBehavior.translucent,
    onTap: () {
      if (controlsNotVisible) {
        cancelAndRestartTimer();
      } else {
        _hideTimer?.cancel();
        changePlayerControlsNotVisible(true);
      }
    },
    child: const ColoredBox(color: Colors.transparent),
  );

  Widget _buildNetworkWaitHint(bool compact) {
    final spinnerSize = compact ? 56.0 : 72.0;
    return IgnorePointer(
      child: Center(
        child: Transform.translate(
          offset: Offset(0, spinnerSize / 2 + (compact ? 24 : 32)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Text(
              strings.waitingForNetwork,
              key: const Key('better_player_network_wait'),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: _emphasis(compact ? 13 : 15).copyWith(shadows: _textShadow),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorWidget() {
    final custom = _betterPlayerController?.betterPlayerConfiguration.errorBuilder;
    if (custom != null) {
      return custom(context, _betterPlayerController!.videoPlayerController!.value.errorDescription);
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BetterPlayerIconSurface(icon: PhosphorIcons.warningCircle()),
            const SizedBox(height: 14),
            Text(strings.playbackFailed, textAlign: TextAlign.center, style: _emphasis(18)),
            if (_configuration.enableRetry) ...[
              const SizedBox(height: 18),
              BetterPlayerControlButton(
                icon: PhosphorIcons.arrowClockwise(),
                label: _betterPlayerController!.translations.generalRetry,
                showLabel: true,
                labelStyle: _emphasis(15),
                selected: true,
                onPressed: _betterPlayerController!.retryDataSource,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildNextVideoWidget() => StreamBuilder<int?>(
    stream: _betterPlayerController?.nextVideoTimeStream,
    builder: (context, snapshot) {
      final time = snapshot.data;
      if (time == null || time <= 0) return const SizedBox.shrink();
      return Align(
        alignment: AlignmentDirectional.bottomEnd,
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 24, 96),
            child: BetterPlayerControlButton(
              icon: PhosphorIcons.skipForward(PhosphorIconsStyle.fill),
              label: '${_betterPlayerController!.translations.controlsNextVideoIn} $time',
              showLabel: true,
              labelStyle: _emphasis(15),
              selected: true,
              onPressed: _betterPlayerController!.playNextVideo,
            ),
          ),
        ),
      );
    },
  );

  // ---------------------------------------------------------------------------
  // Actions

  Future<void> _exitPlayer() async {
    if (_betterPlayerController!.isFullScreen) {
      _betterPlayerController!.exitFullScreen();
      widget.onFullScreenChanged(false);
      return;
    }
    final callback = _configuration.onFullScreenChange;
    Navigator.pop(context, callback ?? () {});
  }

  void _onExpandCollapse() {
    changePlayerControlsNotVisible(true);
    final entering = !_betterPlayerController!.isFullScreen;
    _betterPlayerController!.toggleFullScreen();
    widget.onFullScreenChanged(entering);
    _expandTimer?.cancel();
    _expandTimer = Timer(_configuration.controlsHideTime, cancelAndRestartTimer);
  }

  void _onPlayPause() {
    final finished = isVideoFinished(_latestValue);
    if (_controller?.value.isPlaying == true) {
      _hideTimer?.cancel();
      changePlayerControlsNotVisible(false);
      _betterPlayerController?.pause();
      return;
    }
    cancelAndRestartTimer();
    if (finished) _betterPlayerController?.seekTo(Duration.zero);
    _betterPlayerController?.play();
    _betterPlayerController?.cancelNextVideoTimer();
  }

  Future<void> _initializeSystemLevels() async {
    if (_brightnessInitialized && _volumeInitialized) return;
    var changed = false;
    if (!_brightnessInitialized) {
      _brightnessInitialized = true;
      try {
        _brightness = await BetterPlayerBrightnessManager.getBrightness();
        changed = true;
      } catch (error) {
        BetterPlayerUtils.log('Failed to read brightness: $error');
      }
    }
    if (!_volumeInitialized) {
      _volumeInitialized = true;
      try {
        _deviceVolume = await BetterPlayerVolumeManager.getVolume();
        changed = true;
      } catch (error) {
        BetterPlayerUtils.log('Failed to read device volume: $error');
      }
    }
    if (mounted && changed) setState(() {});
  }

  Future<void> _initialize() async {
    _controller?.addListener(_updateState);
    _updateState();
    if (_controller?.value.isPlaying == true || _betterPlayerController!.betterPlayerConfiguration.autoPlay) {
      _startHideTimer();
    }
    if (_configuration.showControlsOnInitialize) {
      _initTimer = Timer(const Duration(milliseconds: 200), () => changePlayerControlsNotVisible(false));
    }
    _visibilitySubscription = _betterPlayerController!.controlsVisibilityStream.listen((visible) {
      changePlayerControlsNotVisible(!visible);
      if (visible) cancelAndRestartTimer();
    });
  }

  void _updateState() {
    if (!mounted || _controller == null) return;
    final nextValue = _controller!.value;
    final loading = isLoading(nextValue);
    final loadingChanged = isLoading(_latestValue) != loading;
    final recovering = _betterPlayerController?.isRecoveringPlayback == true;
    _syncLoadingIndicator(loading);
    final signature = _signature(nextValue, recovering);
    final changed = signature != _shownSignature;
    final shouldRebuild =
        changed &&
        (!controlsNotVisible ||
            isVideoFinished(nextValue) ||
            loading ||
            loadingChanged ||
            _latestValue?.hasError != nextValue.hasError ||
            _latestValue?.isNetworkAvailable != nextValue.isNetworkAvailable ||
            recovering != _wasRecovering);
    _wasRecovering = recovering;
    _latestValue = nextValue;
    if (shouldRebuild) {
      _shownSignature = signature;
      setState(() {
        if (isVideoFinished(_latestValue)) {
          changePlayerControlsNotVisible(false);
        }
      });
    }
  }

  /// Everything the overlay draws from the player's value. The timeline
  /// listens on its own, so the position only counts in whole seconds.
  Object _signature(VideoPlayerValue value, bool recovering) => Object.hashAll(<Object?>[
    value.position.inSeconds,
    value.duration,
    value.isPlaying,
    value.isBuffering,
    value.hasError,
    value.errorDescription,
    value.isNetworkAvailable,
    value.speed,
    value.volume,
    value.size,
    value.initialized,
    value.isPip,
    value.buffered.isEmpty ? null : value.buffered.last.end.inSeconds,
    recovering,
    isVideoFinished(value),
    controlsNotVisible,
    _loadingShown,
  ]);

  void _syncLoadingIndicator(bool loading) {
    if (!loading) {
      _loadingDelay?.cancel();
      _loadingDelay = null;
      _loadingShown = false;
      return;
    }
    if (_loadingShown || _loadingDelay != null) return;
    // Opening a stream shows it at once; only a rebuffer mid-play waits.
    if (_controller?.value.duration == null) {
      _loadingShown = true;
      return;
    }
    _loadingDelay = Timer(_loadingShowDelay, () {
      _loadingDelay = null;
      if (!mounted || !isLoading(_controller?.value)) return;
      setState(() => _loadingShown = true);
    });
  }

  @override
  void cancelAndRestartTimer() {
    _hideTimer?.cancel();
    changePlayerControlsNotVisible(false);
    _startHideTimer();
  }

  void _startHideTimer() {
    if (_betterPlayerController?.controlsAlwaysVisible == true) return;
    _hideTimer = Timer(const Duration(seconds: 3), () => changePlayerControlsNotVisible(true));
  }

  void _onPlayerHide() {
    _betterPlayerController?.toggleControlsVisibility(!controlsNotVisible);
    widget.onControlsVisibilityChanged(!controlsNotVisible);
  }

  void _disposeController() {
    _controller?.removeListener(_updateState);
    _hideTimer?.cancel();
    _initTimer?.cancel();
    _expandTimer?.cancel();
    _visibilitySubscription?.cancel();
  }

  @override
  void didChangeDependencies() {
    final nextController = BetterPlayerController.of(context);
    if (_betterPlayerController != nextController) {
      _disposeController();
      _betterPlayerController = nextController;
      _controller = nextController.videoPlayerController;
      _latestValue = _controller?.value;
      _initialize();
    }
    super.didChangeDependencies();
  }

  @override
  void dispose() {
    _loadingDelay?.cancel();
    _disposeController();
    BetterPlayerBrightnessManager.restoreOriginalBrightness();
    super.dispose();
  }
}

class _BarAction {
  const _BarAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.key,
    this.shortLabel,
    this.rank = 5,
  });

  /// Lower stays in the row longer when the names don't all fit; the rest
  /// move into the More panel instead of the whole row losing its labels.
  final int rank;

  final Key? key;
  final IconData icon;
  final String label;

  /// A shorter name for a tight row ("Speed" for "Speed (1x)").
  final String? shortLabel;
  final VoidCallback onPressed;
}

/// The middle of the full-screen video, between the brightness and volume
/// strips and clear of the top and bottom bars: dragging down past 90 px
/// (or flinging down) calls [onSwipeDown].
class BetterPlayerSwipeDownArea extends StatefulWidget {
  const BetterPlayerSwipeDownArea({required this.onSwipeDown, required this.child, super.key});

  final VoidCallback onSwipeDown;
  final Widget child;

  static const distance = 90.0;
  static const velocity = 800.0;

  @override
  State<BetterPlayerSwipeDownArea> createState() => _BetterPlayerSwipeDownAreaState();
}

class _BetterPlayerSwipeDownAreaState extends State<BetterPlayerSwipeDownArea> {
  double _dy = 0;

  void _end(DragEndDetails d) {
    final v = d.primaryVelocity ?? 0;
    final fire = _dy > BetterPlayerSwipeDownArea.distance || v > BetterPlayerSwipeDownArea.velocity;
    setState(() => _dy = 0);
    if (fire) widget.onSwipeDown();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final side = c.maxWidth * .22;
        return Stack(
          fit: StackFit.expand,
          children: [
            widget.child,
            Positioned(
              key: const ValueKey<String>('better-player-swipe-down'),
              left: side,
              right: side,
              top: 72,
              bottom: 96,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onVerticalDragUpdate: (d) => setState(() => _dy = (_dy + d.delta.dy).clamp(0, 400)),
                onVerticalDragEnd: _end,
                onVerticalDragCancel: () => setState(() => _dy = 0),
              ),
            ),
          ],
        );
      },
    );
  }
}
