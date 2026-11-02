import 'package:flutter/material.dart';

import 'app_design.dart';
import 'app_tokens.dart';

/// Per-design component look, so dialogs, sheets, snack bars, chips,
/// switches, sliders, fields, buttons, menus, list tiles and progress
/// indicators follow the preset everywhere, not only on Home and details.
@immutable
class DesignComponents {
  const DesignComponents({
    required this.dialog,
    required this.sheet,
    required this.snack,
    required this.onSnack,
    required this.field,
    required this.chipFill,
    required this.chipOutline,
    required this.switchOn,
    required this.ripple,
    required this.sheetHandle,
    required this.dense,
    DesignKind kind = DesignKind.classic,
  }) : _design = kind;

  final DesignKind _design;

  /// Dialog background.
  final Color dialog;

  /// Bottom sheet background.
  final Color sheet;
  final Color snack;
  final Color onSnack;

  /// Text fields and the search box.
  final Color field;
  final Color chipFill;

  /// Outlined (Netflix/Disney) chips rather than filled ones.
  final bool chipOutline;

  /// The track colour of a switch that is on; null uses the accent.
  final Color? switchOn;

  /// Material ink ripples (Android-style apps) or none (Apple/Disney
  /// style, which use press scaling instead).
  final bool ripple;

  /// A drag handle on sheets.
  final bool sheetHandle;

  /// Tighter list rows.
  final bool dense;

  static final Expando<DesignComponents> _cache =
      Expando<DesignComponents>('DesignComponents');

  /// The components for the design and theme in effect at [context].
  static DesignComponents at(BuildContext context) {
    final theme = Theme.of(context);
    final design = AppDesign.of(context);
    final hit = _cache[theme];
    if (hit != null && hit._design == design.kind) return hit;
    return _cache[theme] = DesignComponents.of(design, theme);
  }

  static DesignComponents of(AppDesign design, ThemeData theme) {
    final dark = theme.brightness == Brightness.dark;
    final page = theme.scaffoldBackgroundColor;
    Color lift(double a) => Color.alphaBlend(
        (dark ? Colors.white : Colors.black).withValues(alpha: a), page);
    return switch (design.kind) {
      DesignKind.netflix => DesignComponents(
          kind: DesignKind.netflix,
          dialog: dark ? const Color(0xFF232323) : lift(.06),
          sheet: dark ? const Color(0xFF2B2B2B) : lift(.05),
          snack: dark ? const Color(0xFF333333) : const Color(0xFF222222),
          onSnack: Colors.white,
          field: dark ? const Color(0xFF333333) : lift(.08),
          chipFill: Colors.transparent,
          chipOutline: true,
          switchOn: null,
          ripple: true,
          sheetHandle: false,
          dense: true,
        ),
      DesignKind.prime => DesignComponents(
          kind: DesignKind.prime,
          dialog: dark ? const Color(0xFF1B2530) : lift(.06),
          sheet: dark ? const Color(0xFF1B2530) : lift(.05),
          snack: dark ? const Color(0xFF33373D) : const Color(0xFF232F3E),
          onSnack: Colors.white,
          field: dark ? const Color(0xFF252E39) : lift(.08),
          chipFill: dark ? const Color(0xFF252E39) : lift(.08),
          chipOutline: false,
          switchOn: null,
          ripple: true,
          sheetHandle: false,
          dense: false,
        ),
      DesignKind.apple => DesignComponents(
          kind: DesignKind.apple,
          dialog: dark ? const Color(0xFF2C2C2E) : const Color(0xFFF2F2F7),
          sheet: dark ? const Color(0xFF1C1C1E) : const Color(0xFFF2F2F7),
          snack: dark ? const Color(0xFF2C2C2E) : const Color(0xFF1C1C1E),
          onSnack: Colors.white,
          field: dark ? const Color(0xFF1C1C1E) : const Color(0xFFE5E5EA),
          chipFill: dark ? const Color(0xFF2C2C2E) : const Color(0xFFE5E5EA),
          chipOutline: false,
          switchOn: const Color(0xFF30D158),
          ripple: false,
          sheetHandle: true,
          dense: false,
        ),
      DesignKind.disney => DesignComponents(
          kind: DesignKind.disney,
          dialog: dark ? const Color(0xFF252833) : lift(.06),
          sheet: dark ? const Color(0xFF252833) : lift(.05),
          snack: dark ? const Color(0xFF31343E) : const Color(0xFF1A1D29),
          onSnack: Colors.white,
          field: dark ? const Color(0xFF31343E) : lift(.08),
          chipFill: Colors.transparent,
          chipOutline: true,
          switchOn: null,
          ripple: false,
          sheetHandle: true,
          dense: false,
        ),
      DesignKind.classic => DesignComponents(
          kind: DesignKind.classic,
          dialog: theme.dialogTheme.backgroundColor ?? lift(.06),
          sheet: theme.bottomSheetTheme.backgroundColor ?? lift(.05),
          snack: theme.snackBarTheme.backgroundColor ?? lift(.2),
          onSnack: theme.snackBarTheme.contentTextStyle?.color ??
              (dark ? Colors.black : Colors.white),
          field: lift(.08),
          chipFill: lift(.08),
          chipOutline: false,
          switchOn: null,
          ripple: true,
          sheetHandle: false,
          dense: false,
        ),
    };
  }
}

/// [theme] with [design]'s components. Called after [AppDesign.current] is
/// set, since the radii come from [AppRadii].
ThemeData applyDesignComponents(ThemeData theme, AppDesign design) {
  if (design.isClassic) return theme;
  final c = DesignComponents.of(design, theme);
  final scheme = theme.colorScheme;
  final accent = scheme.primary;
  final onAccent = scheme.onPrimary;
  final dark = theme.brightness == Brightness.dark;
  final ink = dark ? Colors.white : Colors.black;
  final muted = ink.withValues(alpha: .62);
  RoundedRectangleBorder rounded(double r) =>
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(r));
  final buttonShape =
      WidgetStatePropertyAll<OutlinedBorder>(rounded(AppRadii.button));
  final text = TextStyle(fontFamily: AppType.semiBold);
  final pressed = WidgetStateProperty.resolveWith<Color?>((s) =>
      s.contains(WidgetState.pressed) ? ink.withValues(alpha: .10) : null);
  return theme.copyWith(
    splashFactory: c.ripple ? InkRipple.splashFactory : NoSplash.splashFactory,
    highlightColor: c.ripple ? null : ink.withValues(alpha: .06),
    dialogTheme: DialogThemeData(
      backgroundColor: c.dialog,
      surfaceTintColor: Colors.transparent,
      shape: rounded(AppRadii.dialog),
      titleTextStyle: AppType.sectionHeader.copyWith(color: ink),
      contentTextStyle: AppType.body.copyWith(color: muted),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.sheet,
      modalBackgroundColor: c.sheet,
      surfaceTintColor: Colors.transparent,
      showDragHandle: c.sheetHandle,
      dragHandleColor: ink.withValues(alpha: .3),
      dragHandleSize: const Size(36, 5),
      // On PC windows a sheet stays a centred panel instead of a 3440 px bar.
      constraints: const BoxConstraints(maxWidth: 960),
      shape: RoundedRectangleBorder(
          borderRadius:
              BorderRadius.vertical(top: Radius.circular(AppRadii.sheet))),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.snack,
      behavior: SnackBarBehavior.floating,
      elevation: design.kind == DesignKind.apple ? 0 : 4,
      shape: rounded(design.kind == DesignKind.apple ? 14 : AppRadii.button),
      contentTextStyle: AppType.body.copyWith(color: c.onSnack),
      actionTextColor:
          design.kind == DesignKind.apple ? const Color(0xFF0A84FF) : accent,
      insetPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: c.chipFill,
      selectedColor: ink,
      secondarySelectedColor: ink,
      labelStyle: AppType.metadata.copyWith(color: ink, fontSize: 13),
      secondaryLabelStyle: AppType.metadata
          .copyWith(color: dark ? Colors.black : Colors.white, fontSize: 13),
      checkmarkColor: dark ? Colors.black : Colors.white,
      side: c.chipOutline
          ? BorderSide(color: ink.withValues(alpha: .45))
          : BorderSide.none,
      shape: rounded(AppRadii.chip),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll<Color>(Colors.white),
      trackColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected)
              ? (c.switchOn ?? accent)
              : ink.withValues(alpha: .22)),
      trackOutlineColor:
          const WidgetStatePropertyAll<Color>(Colors.transparent),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? accent : muted),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? accent : Colors.transparent),
      checkColor: WidgetStatePropertyAll<Color>(onAccent),
      shape: rounded(design.kind == DesignKind.apple ? 6 : 2),
    ),
    sliderTheme: theme.sliderTheme.copyWith(
      activeTrackColor: design.kind == DesignKind.apple ? ink : accent,
      thumbColor: design.kind == DesignKind.apple ? Colors.white : accent,
      inactiveTrackColor: ink.withValues(alpha: .2),
      overlayColor: accent.withValues(alpha: .12),
      trackHeight: design.kind == DesignKind.netflix ? 3 : 4,
    ),
    progressIndicatorTheme: theme.progressIndicatorTheme.copyWith(
      color: design.kind == DesignKind.apple ? ink : accent,
      linearTrackColor: ink.withValues(alpha: .18),
    ),
    inputDecorationTheme: theme.inputDecorationTheme.copyWith(
      filled: true,
      fillColor: c.field,
      hintStyle: AppType.body.copyWith(color: ink.withValues(alpha: .45)),
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.field),
          borderSide: BorderSide.none),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.field),
          borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.field),
          borderSide: design.kind == DesignKind.netflix
              ? BorderSide(color: ink.withValues(alpha: .6))
              : BorderSide.none),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: ButtonStyle(
        shape: buttonShape,
        textStyle: WidgetStatePropertyAll<TextStyle>(text),
        backgroundColor: WidgetStatePropertyAll<Color>(
            design.kind == DesignKind.prime ? accent : ink),
        foregroundColor: WidgetStatePropertyAll<Color>(
            design.kind == DesignKind.prime
                ? onAccent
                : (dark ? Colors.black : Colors.white)),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ButtonStyle(
        shape: buttonShape,
        elevation: const WidgetStatePropertyAll<double>(0),
        textStyle: WidgetStatePropertyAll<TextStyle>(text),
        backgroundColor: WidgetStatePropertyAll<Color>(accent),
        foregroundColor: WidgetStatePropertyAll<Color>(onAccent),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        shape: buttonShape,
        textStyle: WidgetStatePropertyAll<TextStyle>(text),
        foregroundColor: WidgetStatePropertyAll<Color>(ink),
        side: WidgetStatePropertyAll<BorderSide>(
            BorderSide(color: ink.withValues(alpha: .4))),
        overlayColor: pressed,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(
        shape: buttonShape,
        textStyle: WidgetStatePropertyAll<TextStyle>(text),
        foregroundColor: WidgetStatePropertyAll<Color>(
            design.kind == DesignKind.apple ? const Color(0xFF0A84FF) : ink),
        backgroundColor:
            const WidgetStatePropertyAll<Color>(Colors.transparent),
        overlayColor: pressed,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(overlayColor: pressed),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: c.dialog,
      surfaceTintColor: Colors.transparent,
      shape: rounded(design.kind == DesignKind.apple ? 12 : AppRadii.button),
      textStyle: AppType.body.copyWith(color: ink),
    ),
    listTileTheme: ListTileThemeData(
      dense: c.dense,
      iconColor: muted,
      textColor: ink,
      titleTextStyle: AppType.body.copyWith(color: ink, fontSize: 15),
      subtitleTextStyle: AppType.metadata.copyWith(color: muted, fontSize: 13),
      selectedColor: design.kind == DesignKind.apple ? ink : accent,
    ),
    dividerTheme: DividerThemeData(
      color: ink.withValues(alpha: design.kind == DesignKind.apple ? .14 : .1),
      thickness: design.kind == DesignKind.apple ? .5 : 1,
      space: 1,
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: ink,
      unselectedLabelColor: muted,
      labelStyle: TextStyle(fontFamily: AppType.bold, fontSize: 15),
      unselectedLabelStyle:
          TextStyle(fontFamily: AppType.semiBold, fontSize: 15),
      indicatorColor: switch (design.kind) {
        DesignKind.netflix => const Color(0xFFE50914),
        DesignKind.apple => ink,
        _ => ink,
      },
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: Colors.transparent,
    ),
    appBarTheme: theme.appBarTheme.copyWith(
      backgroundColor: theme.scaffoldBackgroundColor,
      foregroundColor: ink,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle:
          design.kind == DesignKind.apple || design.kind == DesignKind.disney,
      iconTheme: IconThemeData(color: ink),
      actionsIconTheme: IconThemeData(color: ink),
      titleTextStyle: AppType.sectionHeader.copyWith(color: ink),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: c.snack,
        borderRadius: BorderRadius.circular(AppRadii.button),
      ),
      textStyle: AppType.metadata.copyWith(color: c.onSnack),
    ),
    textSelectionTheme: theme.textSelectionTheme.copyWith(
      cursorColor:
          design.kind == DesignKind.apple ? const Color(0xFF0A84FF) : accent,
    ),
  );
}

/// The design's progress and highlight colour: Netflix red, Prime Video
/// blue, white in the Apple TV and Disney+ styles, the theme's accent in
/// the classic look. Used for resume bars, scrubbers and the player.
Color designAccent(BuildContext context) =>
    switch (AppDesign.of(context).kind) {
      DesignKind.netflix => const Color(0xFFE50914),
      DesignKind.prime => const Color(0xFF1A98FF),
      DesignKind.apple || DesignKind.disney => Colors.white,
      DesignKind.classic => Theme.of(context).colorScheme.primary,
    };

/// [designAccent] without a context, for players configured in initState;
/// [fallback] (the player's own colour) in the classic look.
Color designPlayerAccent(Color fallback) => switch (AppDesign.current.kind) {
      DesignKind.netflix => const Color(0xFFE50914),
      DesignKind.prime => const Color(0xFF1A98FF),
      DesignKind.apple || DesignKind.disney => Colors.white,
      DesignKind.classic => fallback,
    };

/// The player's control bar in the design: a light shade under Netflix's
/// bare controls, Apple's dark glass grey, Prime Video's and Disney+'s
/// tinted navies, the app's black otherwise.
Color designControlBar() => switch (AppDesign.current.kind) {
      DesignKind.netflix => Colors.black.withValues(alpha: .30),
      DesignKind.prime => const Color(0x990F171E),
      DesignKind.apple => const Color(0x99242428),
      DesignKind.disney => const Color(0x990E1017),
      DesignKind.classic => Colors.black.withValues(alpha: .48),
    };
