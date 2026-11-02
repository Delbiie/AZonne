// 4.7.0 A4: the PC window has no native frame. While windowed the app draws
// a slim title bar in the design's own colours (drag to move, double-click
// to maximise, full screen / minimise / maximise / close); in full screen
// there is nothing at all. The app below gets the space under the bar, so
// nothing is ever hidden under it.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:window_manager/window_manager.dart'
    show DragToResizeArea, ResizeEdge;

import '../design/app_palette.dart';
import '../design/app_tokens.dart';
import '../l10n/tx.dart';
import 'desktop_window.dart';
import 'platform.dart';

class DesktopFrame extends StatelessWidget {
  const DesktopFrame({required this.child, this.window, super.key});

  final Widget child;

  /// Tests pass their own; null is the app window.
  final DesktopWindow? window;

  static const barHeight = 34.0;

  @override
  Widget build(BuildContext context) {
    final w = window ?? DesktopWindow.instance;
    if (window == null && !isDesktop) return child;
    // 4.7.7: one widget tree in every state. Returning the bare child in
    // full screen / mini player / before the window was ready, and a
    // Column around it otherwise, rebuilt the whole app (and dropped every
    // page's state) on each F11, double-click or mini player switch.
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        w.fullScreen,
        w.compact,
        w.maximized,
        w.readyListenable,
      ]),
      builder: (context, body) {
        final bar = (window != null || w.ready) && w.customFrame;
        final mq = MediaQuery.of(context);
        final top = bar ? barHeight : 0.0;
        // The hidden native title bar leaves no top resize edge: drawn here.
        return DragToResizeArea(
          resizeEdgeSize: 5,
          enableResizeEdges: !bar || w.maximized.value
              ? const <ResizeEdge>[]
              : const <ResizeEdge>[
                  ResizeEdge.top,
                  ResizeEdge.topLeft,
                  ResizeEdge.topRight,
                ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (bar)
                DesktopTitleBar(
                    key: const ValueKey<String>('desktop-frame-bar'),
                    window: w),
              Expanded(
                key: const ValueKey<String>('desktop-frame-body'),
                child: MediaQuery(
                  data: bar
                      ? mq.copyWith(
                          size: Size(mq.size.width,
                              (mq.size.height - top).clamp(0, double.infinity)),
                          padding: mq.padding.copyWith(top: 0),
                          viewPadding: mq.viewPadding.copyWith(top: 0),
                        )
                      : mq,
                  child: body!,
                ),
              ),
            ],
          ),
        );
      },
      child: child,
    );
  }
}

class DesktopTitleBar extends StatelessWidget {
  const DesktopTitleBar({required this.window, super.key});

  final DesktopWindow window;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Material(
      key: const ValueKey<String>('desktop-title-bar'),
      color: palette.page,
      child: SizedBox(
        height: DesktopFrame.barHeight,
        child: Row(
          children: <Widget>[
            Expanded(
              child: GestureDetector(
                key: const ValueKey<String>('desktop-title-drag'),
                behavior: HitTestBehavior.translucent,
                onPanStart: (_) => unawaited(window.startDragging()),
                onDoubleTap: () => unawaited(window.toggleMaximize()),
                child: Padding(
                  padding: const EdgeInsetsDirectional.only(start: AppSpace.md),
                  child: Row(
                    children: <Widget>[
                      SvgPicture.asset('assets/images/azonne_mark.svg',
                          width: 18,
                          height: 18,
                          excludeFromSemantics: true,
                          colorFilter: ColorFilter.mode(
                              palette.mutedText, BlendMode.srcIn)),
                      const SizedBox(width: AppSpace.sm),
                      Expanded(
                        child: ValueListenableBuilder<String>(
                          valueListenable: window.title,
                          builder: (context, t, _) => Text(
                            t,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: palette.mutedText,
                                fontSize: 12.5,
                                decoration: TextDecoration.none),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            _CaptionButton(
              key: const ValueKey<String>('desktop-title-fullscreen'),
              icon: PhosphorIcons.cornersOut(),
              tooltip: '${tx('Full screen on / off')} (F11)',
              onPressed: () => unawaited(window.setFullScreen(true)),
            ),
            _CaptionButton(
              key: const ValueKey<String>('desktop-title-minimize'),
              icon: PhosphorIcons.minus(),
              tooltip: tx('Minimise'),
              onPressed: () => unawaited(window.minimize()),
            ),
            ValueListenableBuilder<bool>(
              valueListenable: window.maximized,
              builder: (context, max, _) => _CaptionButton(
                key: const ValueKey<String>('desktop-title-maximize'),
                icon: max ? PhosphorIcons.copy() : PhosphorIcons.square(),
                tooltip: max ? tx('Restore') : tx('Maximise'),
                onPressed: () => unawaited(window.toggleMaximize()),
              ),
            ),
            _CaptionButton(
              key: const ValueKey<String>('desktop-title-close'),
              icon: PhosphorIcons.x(),
              tooltip: tx('Close'),
              danger: true,
              onPressed: () => unawaited(window.requestClose()),
            ),
          ],
        ),
      ),
    );
  }
}

class _CaptionButton extends StatefulWidget {
  const _CaptionButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.danger = false,
    super.key,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool danger;

  @override
  State<_CaptionButton> createState() => _CaptionButtonState();
}

class _CaptionButtonState extends State<_CaptionButton> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final bg = !_hover
        ? Colors.transparent
        : widget.danger
            ? const Color(0xFFE81123)
            : palette.idleFill;
    final fg = _hover && widget.danger
        ? const Color(0xFFFFFFFF)
        : palette.secondaryText;
    // No Tooltip: the bar sits above the Navigator's Overlay.
    return Semantics(
      button: true,
      label: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPressed,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            width: 46,
            height: DesktopFrame.barHeight,
            color: bg,
            alignment: Alignment.center,
            child: Icon(widget.icon, size: 15, color: fg),
          ),
        ),
      ),
    );
  }
}
