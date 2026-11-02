import 'package:flutter/material.dart';
import '../desktop/platform.dart';

import 'pad_core.dart';

/// A [GestureDetector] reachable by desktop keyboard, HID remote or controller.
/// Cross / Enter activates it; Options / Triangle invokes its context action.
/// On touch platforms it remains a gesture detector unless a pad is present.
class PadGestureDetector extends StatefulWidget {
  const PadGestureDetector({
    this.child,
    this.behavior,
    this.onTap,
    this.onTapDown,
    this.onTapUp,
    this.onTapCancel,
    this.onLongPress,
    this.onDoubleTap,
    this.onSecondaryTap,
    this.onPanStart,
    this.onPanUpdate,
    this.onPanEnd,
    this.onHorizontalDragEnd,
    this.excludeFromSemantics = false,
    super.key,
  });

  final Widget? child;
  final HitTestBehavior? behavior;
  final GestureTapCallback? onTap;
  final GestureTapDownCallback? onTapDown;
  final GestureTapUpCallback? onTapUp;
  final GestureTapCancelCallback? onTapCancel;
  final GestureLongPressCallback? onLongPress;
  final GestureTapCallback? onDoubleTap;
  final GestureTapCallback? onSecondaryTap;
  final GestureDragStartCallback? onPanStart;
  final GestureDragUpdateCallback? onPanUpdate;
  final GestureDragEndCallback? onPanEnd;
  final GestureDragEndCallback? onHorizontalDragEnd;
  final bool excludeFromSemantics;

  @override
  State<PadGestureDetector> createState() => _PadGestureDetectorState();
}

class _PadGestureDetectorState extends State<PadGestureDetector> {
  final GamepadInput _pad = GamepadInput.instance;
  bool _focused = false;

  @override
  void initState() {
    super.initState();
    _pad.controllers.addListener(_changed);
  }

  @override
  void dispose() {
    _pad.controllers.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final tap = widget.onTap ?? widget.onDoubleTap;
    final long = widget.onLongPress ?? widget.onSecondaryTap;
    final detector = GestureDetector(
      behavior: widget.behavior,
      onTap: widget.onTap,
      onTapDown: widget.onTapDown,
      onTapUp: widget.onTapUp,
      onTapCancel: widget.onTapCancel,
      onLongPress: widget.onLongPress,
      onDoubleTap: widget.onDoubleTap,
      onSecondaryTap: widget.onSecondaryTap,
      onPanStart: widget.onPanStart,
      onPanUpdate: widget.onPanUpdate,
      onPanEnd: widget.onPanEnd,
      onHorizontalDragEnd: widget.onHorizontalDragEnd,
      excludeFromSemantics: widget.excludeFromSemantics,
      child: widget.child,
    );
    if (tap == null || (!isDesktop && !_pad.present)) return detector;
    return FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      onShowFocusHighlight: (value) {
        if (_focused != value) setState(() => _focused = value);
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
          tap();
          return null;
        }),
        if (long != null) ...<Type, Action<Intent>>{
          PadMenuIntent: CallbackAction<PadMenuIntent>(onInvoke: (_) {
            long();
            return null;
          }),
          PadInfoIntent: CallbackAction<PadInfoIntent>(onInvoke: (_) {
            long();
            return null;
          }),
        },
      },
      child: DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: _focused && !_pad.active.value
                  ? Border.all(
                      color: Theme.of(context).colorScheme.onSurface,
                      width: 2,
                      strokeAlign: BorderSide.strokeAlignInside)
                  : null),
          child: detector),
    );
  }
}
