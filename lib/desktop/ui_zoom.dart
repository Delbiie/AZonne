import 'experience/desktop_experience.dart';
// 4.6.0: the PC interface scales with the window, so a 1920 or 2560 wide
// window is not a phone layout in 11 px type.
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'desktop_settings.dart';
import 'platform.dart';

/// Lays [child] out at 1/[UiZoom.factorFor] of the window and draws it
/// scaled up, so everything (type, cards, hit targets) grows together.
/// Images decode at the larger pixel ratio and stay sharp.
class UiZoom extends StatelessWidget {
  const UiZoom({required this.child, this.scale, this.enabled, super.key});

  final Widget child;

  /// A fixed factor (tests); null follows [DesktopSettings.uiScale].
  final double? scale;

  /// Null: on the PC only.
  final bool? enabled;

  /// The fixed presets offered in Settings › PC.
  static const presets = <double>[0, 1.0, 1.15, 1.3, 1.5];

  /// "Auto" sizing for a monitor of [display] logical pixels: 100 % up to
  /// 1600 px wide, then growing with the monitor (1920 -> 120 %, 2560 ->
  /// 135 %; a 4K monitor at 100 % Windows scaling up to 200 %, so it is not
  /// a sea of tiny type).
  ///
  /// 4.7.7: this follows the MONITOR, not the window. Before, it followed
  /// the window's width, so dragging a window edge between 1600 and 2160 px
  /// zoomed the whole interface instead of reflowing it (the page stayed
  /// 1600 px wide and just grew), and every pixel of the drag re-decoded the
  /// images at a new pixel ratio.
  static double autoFactor(Size display) {
    final cap = display.width >= 3200 ? 2.0 : 1.35;
    final f = math.min(display.width / 1600, display.height / 900);
    return f.clamp(1.0, cap).toDouble();
  }

  /// The smallest layout width the zoom leaves the app (the PC layout's
  /// floor); a smaller window gets a smaller factor, down to 100 %.
  static const minLayoutWidth = 960.0;

  /// The factor for a [window] on a [display] (both logical pixels; a
  /// display of [Size.zero] / unknown falls back to the window).
  static double factorFor(Size window, double setting, [Size? display]) {
    final d = display == null || display.isEmpty
        ? window
        : Size(
            math.max(display.width, window.width),
            math.max(display.height, window.height),
          );
    final f = setting <= 0 ? autoFactor(d) : setting;
    final maxForWidth = window.width / minLayoutWidth;
    // Rounded to 1/100: no sub-pixel jitter while a small window is dragged.
    final c = f.clamp(1.0, maxForWidth < 1 ? 1.0 : maxForWidth).toDouble();
    return (c * 100).floorToDouble() / 100;
  }

  /// The monitor the window is on, in logical pixels (zero when unknown).
  static Size displayOf(BuildContext context) {
    try {
      final d = View.of(context).display;
      if (d.devicePixelRatio <= 0) return Size.zero;
      return d.size / d.devicePixelRatio;
    } catch (_) {
      return Size.zero;
    }
  }

  /// The setting after a Ctrl +/-/0 press [key] on a [display] sized
  /// monitor.
  static double step(Size display, double setting, LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.digit0 || key == LogicalKeyboardKey.numpad0) {
      return 0;
    }
    final now = setting <= 0 ? autoFactor(display) : setting;
    final up = !(key == LogicalKeyboardKey.minus ||
        key == LogicalKeyboardKey.numpadSubtract);
    final next = ((now + (up ? .1 : -.1)) * 20).round() / 20;
    return next.clamp(1.0, 2.0).toDouble();
  }

  @override
  Widget build(BuildContext context) {
    if (!(enabled ?? isDesktop)) return child;
    final settings = DesktopSettings.instance;
    return ListenableBuilder(
      listenable: settings,
      builder: (context, _) {
        final mq = MediaQuery.of(context);
        final mode = DesktopExperience.of(context);
        final setting =
            settings.uiScale <= 0 && !mode.isTv ? 1.0 : settings.uiScale;
        final f = scale ?? factorFor(mq.size, setting, displayOf(context));
        final size = mq.size / f;
        // 4.7.7: always the same widget tree, at 100 % too. Returning the
        // bare child at 100 % swapped the tree whenever the factor crossed
        // 1.0 while resizing, which rebuilt the whole app below (the design
        // host, the controller overlay, every page's state) mid-drag.
        return SizedBox.expand(
          child: FittedBox(
            fit: BoxFit.fill,
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: size.width,
              height: size.height,
              child: MediaQuery(
                data: mq.copyWith(
                  size: size,
                  devicePixelRatio: mq.devicePixelRatio * f,
                  padding: mq.padding / f,
                  viewPadding: mq.viewPadding / f,
                  viewInsets: mq.viewInsets / f,
                ),
                child: child,
              ),
            ),
          ),
        );
      },
    );
  }
}
