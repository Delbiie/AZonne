import '../gamepad/pad_tap.dart';
import '../desktop/platform.dart';
import '../desktop/experience/desktop_experience.dart';
import 'package:flutter/material.dart';

import 'app_design.dart';
import 'app_tokens.dart';

/// The look of a picker sheet in each streaming app: Netflix's black
/// "Audio & Subtitles" panel with white ticks, Prime Video's navy sheet with
/// blue ticks, iOS's grouped sheet with a grabber and trailing checkmarks,
/// Disney+'s deep-navy panel with spaced capitals.
@immutable
class SheetLook {
  const SheetLook({
    required this.kind,
    required this.background,
    required this.group,
    required this.accent,
    required this.selectedFill,
    required this.topRadius,
    required this.grabber,
    required this.centeredTitle,
    required this.capsTitle,
    required this.insetGroups,
    required this.tickLeading,
  });

  final DesignKind kind;
  final Color background;

  /// The fill behind grouped rows (iOS); transparent elsewhere.
  final Color group;
  final Color accent;

  /// The chosen row's fill.
  final Color selectedFill;
  final double topRadius;
  final bool grabber;
  final bool centeredTitle;
  final bool capsTitle;
  final bool insetGroups;

  /// The tick before the chosen row (Netflix, Prime Video, Disney+), or a
  /// checkmark after it (iOS).
  final bool tickLeading;

  static SheetLook of(BuildContext context) {
    final kind = AppDesign.of(context).kind;
    final scheme = Theme.of(context).colorScheme;
    return switch (kind) {
      DesignKind.netflix => const SheetLook(
          kind: DesignKind.netflix,
          background: Color(0xFF141414),
          group: Color(0x00000000),
          accent: Colors.white,
          selectedFill: Color(0x00000000),
          topRadius: 8,
          grabber: false,
          centeredTitle: false,
          capsTitle: false,
          insetGroups: false,
          tickLeading: true,
        ),
      DesignKind.prime => const SheetLook(
          kind: DesignKind.prime,
          background: Color(0xFF1B2530),
          group: Color(0x00000000),
          accent: Color(0xFF1A98FF),
          selectedFill: Color(0x1F1A98FF),
          topRadius: 12,
          grabber: true,
          centeredTitle: false,
          capsTitle: false,
          insetGroups: false,
          tickLeading: true,
        ),
      DesignKind.apple => const SheetLook(
          kind: DesignKind.apple,
          background: Color(0xFF1C1C1E),
          group: Color(0xFF2C2C2E),
          accent: Color(0xFF0A84FF),
          selectedFill: Color(0x00000000),
          topRadius: 14,
          grabber: true,
          centeredTitle: true,
          capsTitle: false,
          insetGroups: true,
          tickLeading: false,
        ),
      DesignKind.disney => const SheetLook(
          kind: DesignKind.disney,
          background: Color(0xFF13151D),
          group: Color(0x00000000),
          accent: Colors.white,
          selectedFill: Color(0x14FFFFFF),
          topRadius: 10,
          grabber: false,
          centeredTitle: true,
          capsTitle: true,
          insetGroups: false,
          tickLeading: true,
        ),
      DesignKind.classic => SheetLook(
          kind: DesignKind.classic,
          background: Theme.of(context).bottomSheetTheme.backgroundColor ??
              scheme.surfaceContainerLow,
          group: const Color(0x00000000),
          accent: scheme.primary,
          selectedFill: scheme.primary.withValues(alpha: .10),
          topRadius: AppRadii.sheet,
          grabber: true,
          centeredTitle: false,
          capsTitle: false,
          insetGroups: false,
          tickLeading: true,
        ),
    };
  }

  TextStyle titleStyle(BuildContext context) {
    final base = Theme.of(context).textTheme.titleLarge ?? const TextStyle();
    if (isDesktop && DesktopExperience.of(context).isTv) {
      return base.copyWith(
          fontFamily: AppType.bold,
          fontSize: 26,
          color: kind == DesignKind.classic
              ? Theme.of(context).colorScheme.onSurface
              : Colors.white);
    }
    return switch (kind) {
      DesignKind.netflix => base.copyWith(
          fontFamily: AppType.bold, fontSize: 20, color: Colors.white),
      DesignKind.prime => base.copyWith(
          fontFamily: AppType.bold, fontSize: 19, color: Colors.white),
      DesignKind.apple => base.copyWith(
          fontFamily: AppType.bold, fontSize: 17, color: Colors.white),
      DesignKind.disney => base.copyWith(
          fontFamily: AppType.bold,
          fontSize: 14,
          letterSpacing: 1.6,
          color: Colors.white),
      DesignKind.classic => base,
    };
  }

  String title(String text) => capsTitle ? text.toUpperCase() : text;

  /// The sheet's own shape and colour, for showModalBottomSheet.
  ShapeBorder get shape => RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(topRadius)));

  Widget grabberBar() => Center(
        child: isDesktop
            ? const SizedBox.shrink()
            : Container(
                margin: const EdgeInsets.only(top: 8, bottom: 4),
                width: 36,
                height: 5,
                decoration: BoxDecoration(
                  color: const Color(0x66FFFFFF),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
      );
}

/// The sheet's main action, counting down by filling from the start edge
/// (Netflix's and Prime Video's "next episode" fill; iOS and Disney+ in
/// their own buttons).
class DesignPlayButton extends StatelessWidget {
  const DesignPlayButton({
    required this.label,
    required this.onPressed,
    this.progress,
    super.key,
  });

  final String label;
  final VoidCallback? onPressed;

  /// 0..1 of the countdown gone; null without one.
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final look = SheetLook.of(context);
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    final (Color fill, Color ink, Color done, double radius) =
        switch (look.kind) {
      DesignKind.netflix => (
          Colors.white,
          Colors.black,
          const Color(0xFFBDBDBD),
          4.0
        ),
      DesignKind.prime => (
          const Color(0xFF1A98FF),
          Colors.white,
          const Color(0xFF0F79D0),
          6.0
        ),
      DesignKind.apple => (
          Colors.white,
          Colors.black,
          const Color(0xFFD1D1D6),
          14.0
        ),
      DesignKind.disney => (
          Colors.white,
          Colors.black,
          const Color(0xFFCACBCF),
          5.0
        ),
      DesignKind.classic => (
          Theme.of(context).colorScheme.primary,
          Theme.of(context).colorScheme.onPrimary,
          Color.lerp(Theme.of(context).colorScheme.primary, Colors.black, .2)!,
          AppRadii.button
        ),
    };
    final text = look.kind == DesignKind.disney ? label.toUpperCase() : label;
    final enabled = onPressed != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: text,
      excludeSemantics: true,
      child: PadGestureDetector(
        onTap: onPressed,
        child: Opacity(
          opacity: enabled ? 1 : .5,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: SizedBox(
              height: tv ? 64 : 48,
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  ColoredBox(color: fill),
                  if (progress != null)
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: AnimatedFractionallySizedBox(
                        duration: const Duration(seconds: 1),
                        widthFactor: progress!.clamp(0, 1),
                        heightFactor: 1,
                        child: ColoredBox(color: done),
                      ),
                    ),
                  Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(Icons.play_arrow_rounded,
                                color: ink, size: tv ? 32 : 26),
                            const SizedBox(width: 6),
                            Text(
                              text,
                              maxLines: 1,
                              style: TextStyle(
                                color: ink,
                                fontFamily: AppType.bold,
                                fontSize: tv ? 22 : 16,
                                letterSpacing:
                                    look.kind == DesignKind.disney ? 1.2 : 0,
                              ),
                            ),
                          ],
                        ),
                      )),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The sheet's quiet action beside [DesignPlayButton].
class DesignSecondaryButton extends StatelessWidget {
  const DesignSecondaryButton(
      {required this.label, required this.onPressed, super.key});

  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final look = SheetLook.of(context);
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    final (Color fill, BorderSide side, double radius) = switch (look.kind) {
      DesignKind.netflix => (const Color(0x666D6D6E), BorderSide.none, 4.0),
      DesignKind.prime => (
          const Color(0x00000000),
          const BorderSide(color: Color(0x99FFFFFF)),
          6.0
        ),
      DesignKind.apple => (const Color(0xFF3A3A3C), BorderSide.none, 14.0),
      DesignKind.disney => (
          const Color(0x00000000),
          const BorderSide(color: Colors.white, width: 1.2),
          5.0
        ),
      DesignKind.classic => (
          const Color(0x00000000),
          BorderSide(color: Theme.of(context).colorScheme.outline),
          AppRadii.button
        ),
    };
    final text = look.kind == DesignKind.disney ? label.toUpperCase() : label;
    return SizedBox(
      height: tv ? 64 : 48,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          backgroundColor: fill,
          foregroundColor: look.kind == DesignKind.classic
              ? Theme.of(context).colorScheme.onSurface
              : Colors.white,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(radius), side: side),
          textStyle: TextStyle(
            fontFamily: AppType.bold,
            fontSize: tv ? 21 : 15,
            letterSpacing: look.kind == DesignKind.disney ? 1.2 : 0,
          ),
        ),
        child: FittedBox(fit: BoxFit.scaleDown, child: Text(text, maxLines: 1)),
      ),
    );
  }
}
