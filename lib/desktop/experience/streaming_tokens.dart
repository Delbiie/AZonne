import 'package:flutter/material.dart';
import '../../design/app_design.dart';

/// Geometry comes from the selected design; colors remain theme-aware.
/// Values are AZonne choices derived from public references, not vendor CSS.
class StreamingTokens {
  const StreamingTokens({
    required this.cardRadius,
    required this.buttonRadius,
    required this.heroInset,
    required this.heroTextFraction,
    required this.focusScale,
    required this.focusWidth,
    required this.rowGap,
    required this.strongFocus,
  });
  final double cardRadius,
      buttonRadius,
      heroInset,
      heroTextFraction,
      focusScale,
      focusWidth,
      rowGap;
  final bool strongFocus;
  static StreamingTokens of(AppDesign design) {
    final t = switch (design.kind) {
      DesignKind.netflix => const StreamingTokens(
          cardRadius: 6,
          buttonRadius: 8,
          heroInset: 0,
          heroTextFraction: .40,
          focusScale: 1.04,
          focusWidth: 2.5,
          rowGap: 24,
          strongFocus: true,
        ),
      DesignKind.prime => const StreamingTokens(
          cardRadius: 8,
          buttonRadius: 8,
          heroInset: 0,
          heroTextFraction: .42,
          focusScale: 1.04,
          focusWidth: 3,
          rowGap: 28,
          strongFocus: true,
        ),
      DesignKind.disney => const StreamingTokens(
          cardRadius: 8,
          buttonRadius: 6,
          heroInset: 0,
          heroTextFraction: .40,
          focusScale: 1.035,
          focusWidth: 3,
          rowGap: 30,
          strongFocus: true,
        ),
      DesignKind.apple => const StreamingTokens(
          cardRadius: 12,
          buttonRadius: 14,
          heroInset: 0,
          heroTextFraction: .42,
          focusScale: 1.045,
          focusWidth: 2,
          rowGap: 32,
          strongFocus: false,
        ),
      DesignKind.classic => const StreamingTokens(
          cardRadius: 14,
          buttonRadius: 16,
          heroInset: 24,
          heroTextFraction: .44,
          focusScale: 1.025,
          focusWidth: 2.5,
          rowGap: 24,
          strongFocus: false,
        ),
    };
    return StreamingTokens(
      cardRadius: design.cardRadius ?? t.cardRadius,
      buttonRadius: design.buttonRadius ?? t.buttonRadius,
      heroInset: t.heroInset,
      heroTextFraction: t.heroTextFraction,
      focusScale: t.focusScale,
      focusWidth: t.focusWidth,
      rowGap: t.rowGap * design.rowGap,
      strongFocus: t.strongFocus,
    );
  }

  Color focusColor(ThemeData theme) =>
      strongFocus ? theme.colorScheme.onSurface : theme.colorScheme.primary;
}
