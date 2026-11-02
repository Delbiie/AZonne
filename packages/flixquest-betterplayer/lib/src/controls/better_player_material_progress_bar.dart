import 'dart:async';

import 'package:better_player_plus/better_player.dart';
import 'package:better_player_plus/src/core/better_player_utils.dart';
import 'package:better_player_plus/src/video_player/video_player.dart';
import 'package:better_player_plus/src/video_player/video_player_platform_interface.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// The phone timeline: a thin track whose played part is the one touch of
/// the accent. Dragging thickens it and shows the time the handle is on in a
/// bubble above it; the seek happens once, when the finger lifts, so a slow
/// stream isn't asked for every frame on the way. A tap jumps straight
/// there.
///
/// It always runs left to right, as a timeline does in every language.
class BetterPlayerMaterialVideoProgressBar extends StatefulWidget {
  BetterPlayerMaterialVideoProgressBar(
    this.controller,
    this.betterPlayerController, {
    BetterPlayerProgressColors? colors,
    this.onDragEnd,
    this.onDragStart,
    this.onDragUpdate,
    this.onTapDown,
    this.showThumbnailPreview = true,
    this.timeStyle,
    this.animate = true,
    super.key,
  }) : colors = colors ?? BetterPlayerProgressColors();

  final VideoPlayerController? controller;
  final BetterPlayerController? betterPlayerController;
  final BetterPlayerProgressColors colors;
  final Function()? onDragStart;
  final Function()? onDragEnd;
  final Function()? onDragUpdate;
  final Function()? onTapDown;

  /// Whether dragging shows the time bubble.
  final bool showThumbnailPreview;
  final TextStyle? timeStyle;

  /// Whether the handle glides between the player's position reports (every
  /// 300 ms) while playing. Off while the controls are hidden, so a hidden
  /// bar doesn't ask for frames.
  final bool animate;

  @override
  State<BetterPlayerMaterialVideoProgressBar> createState() => _VideoProgressBarState();
}

class _VideoProgressBarState extends State<BetterPlayerMaterialVideoProgressBar>
    with SingleTickerProviderStateMixin {
  VideoPlayerController? _listened;

  /// Where the handle is while a finger holds it, as a fraction.
  double? _dragFraction;

  /// A seek just sent, shown until the player reports a position near it,
  /// so the handle doesn't jump back while a slow stream is still seeking.
  /// Given up after [_pendingSeekTimeout] in case the player lands elsewhere.
  Duration? _pendingSeek;
  Timer? _pendingSeekTimer;
  static const Duration _pendingSeekTimeout = Duration(seconds: 8);
  static const int _seekLandedToleranceMs = 1500;

  /// The played fraction the painter draws; changes repaint the bar only.
  final ValueNotifier<double> _played = ValueNotifier<double>(0);

  /// The last reported position and when it arrived, to glide from.
  Duration _anchor = Duration.zero;
  // Frame time of the latest position report. Null until the first frame
  // after a report, so the glide follows frame time (and fake test time).
  Duration? _anchorAt;
  late final Ticker _ticker;

  /// How far ahead of the last report the handle may run before the next
  /// one: a stalled stream then stops the handle instead of overshooting.
  static const int _maxGlideMs = 450;

  VideoPlayerController? get controller => widget.controller;

  bool get _dragEnabled =>
      widget.betterPlayerController?.betterPlayerConfiguration.controlsConfiguration.enableProgressBarDrag ?? true;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    _listen();
  }

  @override
  void didUpdateWidget(BetterPlayerMaterialVideoProgressBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) _listen();
    if (oldWidget.animate != widget.animate) {
      _anchor = _shownPosition();
      _anchorAt = null;
      _syncTicker();
    }
  }

  void _listen() {
    _listened?.removeListener(_onValue);
    _listened = controller;
    _listened?.addListener(_onValue);
    _anchor = controller?.value.position ?? Duration.zero;
    _anchorAt = null;
    _syncTicker();
  }

  void _onValue() {
    if (!mounted) return;
    final value = controller?.value;
    final pending = _pendingSeek;
    if (pending != null && value != null) {
      final diff = (value.position - pending).inMilliseconds.abs();
      if (diff <= _seekLandedToleranceMs) _clearPendingSeek();
    }
    final reported = value?.position ?? Duration.zero;
    final shown = _shownPosition();
    // A report a little behind the glided handle is the poll catching up,
    // not the video going back: don't step back, close half the gap so the
    // handle settles onto the reported time over a few reports.
    final behind = (shown - reported).inMilliseconds;
    _anchor = _gliding && behind > 0 && behind <= _maxGlideMs
        ? reported + Duration(milliseconds: behind ~/ 2)
        : reported;
    _anchorAt = null;
    _syncTicker();
    setState(() {});
  }

  void _clearPendingSeek() {
    _pendingSeekTimer?.cancel();
    _pendingSeekTimer = null;
    _pendingSeek = null;
  }

  bool get _gliding {
    final value = controller?.value;
    return widget.animate &&
        _dragFraction == null &&
        _pendingSeek == null &&
        value != null &&
        value.initialized &&
        value.isPlaying &&
        !value.isBuffering &&
        _duration != null;
  }

  Duration _shownPosition() {
    final value = controller?.value;
    if (value == null) return Duration.zero;
    if (!_gliding) return _pendingSeek ?? value.position;
    final anchorAt = _anchorAt;
    final since = anchorAt == null
        ? 0
        : (SchedulerBinding.instance.currentSystemFrameTimeStamp - anchorAt).inMilliseconds.clamp(0, _maxGlideMs);
    final ahead = Duration(milliseconds: (since * value.speed).round());
    final position = _anchor + ahead;
    final duration = _duration!;
    return position > duration ? duration : position;
  }

  void _syncTicker() {
    if (_gliding) {
      if (!_ticker.isActive) _ticker.start();
    } else if (_ticker.isActive) {
      _ticker.stop();
    }
  }

  void _onTick(Duration _) {
    _anchorAt ??= SchedulerBinding.instance.currentSystemFrameTimeStamp;
    final duration = _duration;
    if (duration == null || _dragFraction != null) return;
    _played.value = (_shownPosition().inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
  }

  @override
  void dispose() {
    _listened?.removeListener(_onValue);
    _pendingSeekTimer?.cancel();
    _ticker.dispose();
    _played.dispose();
    super.dispose();
  }

  Duration? get _duration {
    final value = controller?.value;
    if (value == null || !value.initialized) return null;
    final duration = value.duration;
    return duration == null || duration <= Duration.zero ? null : duration;
  }

  double _fractionAt(Offset localPosition, double width) => width <= 0 ? 0 : (localPosition.dx / width).clamp(0.0, 1.0);

  Future<void> _seekToFraction(double fraction) async {
    final duration = _duration;
    if (duration == null) return;
    final target = duration * fraction;
    _pendingSeekTimer?.cancel();
    setState(() => _pendingSeek = target);
    _syncTicker();
    _pendingSeekTimer = Timer(_pendingSeekTimeout, () {
      if (!mounted) return;
      setState(() => _pendingSeek = null);
      _anchor = controller?.value.position ?? Duration.zero;
      _anchorAt = null;
      _syncTicker();
    });
    await widget.betterPlayerController?.seekTo(target);
  }

  @override
  Widget build(BuildContext context) {
    final value = controller?.value;
    final duration = _duration;
    final fullscreen = widget.betterPlayerController?.isFullScreen ?? false;
    final dragging = _dragFraction != null;
    final position = _shownPosition();
    final played = duration == null
        ? 0.0
        : dragging
        ? _dragFraction!
        : (position.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0);
    _played.value = played;
    final buffered = <(double, double)>[
      if (duration != null)
        for (final range in value?.buffered ?? const <DurationRange>[])
          (
            (range.start.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0),
            (range.end.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0),
          ),
    ];
    return Directionality(
      textDirection: TextDirection.ltr,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          return Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onHorizontalDragStart: (details) {
                    if (duration == null || !_dragEnabled) return;
                    setState(() => _dragFraction = _fractionAt(details.localPosition, width));
                    _syncTicker();
                    widget.onDragStart?.call();
                  },
                  onHorizontalDragUpdate: (details) {
                    if (_dragFraction == null) return;
                    setState(() => _dragFraction = _fractionAt(details.localPosition, width));
                    widget.onDragUpdate?.call();
                  },
                  onHorizontalDragEnd: (_) {
                    final fraction = _dragFraction;
                    if (fraction == null) return;
                    setState(() => _dragFraction = null);
                    unawaited(_seekToFraction(fraction));
                    widget.onDragEnd?.call();
                  },
                  onHorizontalDragCancel: () {
                    if (_dragFraction == null) return;
                    setState(() => _dragFraction = null);
                    _syncTicker();
                    widget.onDragEnd?.call();
                  },
                  onTapDown: (details) {
                    if (duration == null || !_dragEnabled) return;
                    unawaited(_seekToFraction(_fractionAt(details.localPosition, width)));
                    widget.onTapDown?.call();
                  },
                  child: CustomPaint(
                    painter: _ProgressBarPainter(
                      played: _played,
                      buffered: buffered,
                      colors: widget.colors,
                      trackHeight: dragging ? 6 : (fullscreen ? 4 : 3),
                      handleRadius: duration == null ? 0 : (dragging ? 10 : 7),
                    ),
                  ),
                ),
              ),
              if (dragging && widget.showThumbnailPreview && duration != null)
                _TimeBubble(
                  label: BetterPlayerUtils.formatDuration(duration * _dragFraction!),
                  centerX: width * _dragFraction!,
                  width: width,
                  style: widget.timeStyle,
                ),
            ],
          );
        },
      ),
    );
  }
}

/// The time under the handle, floating above it while it is dragged.
class _TimeBubble extends StatelessWidget {
  const _TimeBubble({required this.label, required this.centerX, required this.width, this.style});

  static const double _bubbleWidth = 76;

  final String label;
  final double centerX;
  final double width;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final left = (centerX - _bubbleWidth / 2).clamp(0.0, (width - _bubbleWidth).clamp(0.0, double.infinity));
    return Positioned(
      left: left,
      bottom: 30,
      width: _bubbleWidth,
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xE6000000),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: Colors.white24),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: (style ?? const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)).copyWith(
                color: Colors.white,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProgressBarPainter extends CustomPainter {
  _ProgressBarPainter({
    required this.played,
    required this.buffered,
    required this.colors,
    required this.trackHeight,
    required this.handleRadius,
  }) : super(repaint: played);

  /// Read at paint time: the glide repaints the bar without a rebuild.
  final ValueListenable<double> played;
  final List<(double, double)> buffered;
  final BetterPlayerProgressColors colors;
  final double trackHeight;
  final double handleRadius;

  @override
  void paint(Canvas canvas, Size size) {
    final played = this.played.value;
    final top = (size.height - trackHeight) / 2;
    final radius = Radius.circular(trackHeight / 2);
    RRect bar(double from, double to) =>
        RRect.fromRectAndRadius(Rect.fromLTRB(size.width * from, top, size.width * to, top + trackHeight), radius);

    canvas.drawRRect(bar(0, 1), colors.backgroundPaint);
    for (final (start, end) in buffered) {
      if (end > start) canvas.drawRRect(bar(start, end), colors.bufferedPaint);
    }
    if (played > 0) canvas.drawRRect(bar(0, played), colors.playedPaint);
    if (handleRadius > 0) {
      canvas.drawCircle(Offset(size.width * played, size.height / 2), handleRadius, colors.handlePaint);
    }
  }

  @override
  bool shouldRepaint(_ProgressBarPainter old) =>
      !identical(old.played, played) ||
      old.trackHeight != trackHeight ||
      old.handleRadius != handleRadius ||
      !old.colors.sameAs(colors) ||
      old.buffered.length != buffered.length ||
      !_sameRanges(old.buffered, buffered);

  static bool _sameRanges(List<(double, double)> a, List<(double, double)> b) {
    for (var index = 0; index < a.length; index++) {
      if (a[index] != b[index]) return false;
    }
    return true;
  }
}
