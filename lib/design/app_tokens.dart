import 'package:flutter/widgets.dart';

import '../desktop/platform.dart';
import 'app_design.dart';

/// Spacing, radii and type for the handheld UI. Colours are roles in
/// [AppPalette]; the accent is the theme's `primary`, kept to the places the
/// redesign guide allows (docs/mobile_redesign_guide.md, section 3.2).
abstract final class AppSpace {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 20.0;
  static const xxl = 24.0;
  static const xxxl = 32.0;

  /// The page's side margin: 16 on phones, 24 from tablet width.
  static double gutter(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= AppBreakpoints.tablet ? 24 : 16;

  /// Between one row of titles and the next.
  static const rowGap = 24.0;

  /// Between a section header and its row.
  static const headerGap = 8.0;
}

/// Corner radii, per design: square-ish in the Netflix style, soft in the
/// Apple style. Read at build time, so a design switch rebuilds with them.
abstract final class AppRadii {
  static DesignKind get _k => AppDesign.current.kind;
  static double get card => switch (_k) {
        DesignKind.classic => 6,
        DesignKind.netflix => 4,
        DesignKind.prime => 6,
        DesignKind.apple => 10,
        DesignKind.disney => 8,
      };
  static double get button =>
      AppDesign.current.buttonRadius ??
      switch (_k) {
        DesignKind.classic => 6,
        DesignKind.netflix => 4,
        DesignKind.prime => 8,
        DesignKind.apple => 12,
        DesignKind.disney => 6,
      };
  static double get hero => switch (_k) {
        DesignKind.classic => 10,
        DesignKind.netflix => 6,
        DesignKind.prime => 8,
        DesignKind.apple => 14,
        DesignKind.disney => 10,
      };
  static double get chip => switch (_k) {
        DesignKind.classic => 18,
        DesignKind.netflix => 20,
        DesignKind.prime => 6,
        DesignKind.apple => 18,
        DesignKind.disney => 20,
      };
  static double get sheet => switch (_k) {
        DesignKind.classic => 16,
        DesignKind.netflix => 8,
        DesignKind.prime => 12,
        DesignKind.apple => 14,
        DesignKind.disney => 12,
      };
  static double get dialog => switch (_k) {
        DesignKind.classic => 16,
        DesignKind.netflix => 4,
        DesignKind.prime => 8,
        DesignKind.apple => 14,
        DesignKind.disney => 8,
      };
  static double get field => switch (_k) {
        DesignKind.classic => 12,
        DesignKind.netflix => 4,
        DesignKind.prime => 4,
        DesignKind.apple => 10,
        DesignKind.disney => 6,
      };
}

abstract final class AppBreakpoints {
  static const tablet = 700.0;

  /// Phones and tablets: 1000. 4.7.7: on a PC the wide (PC) layouts start at
  /// [tablet] already: a 1024 px window, a window snapped to half or a
  /// quarter of the screen, and the 800 px minimum got the TABLET pages
  /// before (a hero filling the window, one-column lists, the details page
  /// as one long scroll), and dragging the window edge across 1000 px
  /// flipped the whole layout.
  static double get wide => isDesktop ? tablet : 1000.0;
}

/// The type scale for phones; tablets use [scaled].
abstract final class AppType {
  /// The family in use; set with the app's design (see AppDesign).
  static TypeFace face = TypeFace.figtree;

  /// Added to every style's letter spacing; set with the app's design.
  static double tracking = 0;

  static String get bold => switch (face) {
        TypeFace.figtree => 'FigtreeBold',
        TypeFace.roboto => 'RobotoBold',
        TypeFace.inter => 'InterBold',
      };
  static String get semiBold => switch (face) {
        TypeFace.figtree => 'FigtreeSB',
        TypeFace.roboto => 'RobotoSB',
        TypeFace.inter => 'InterSB',
      };
  static String get regular => switch (face) {
        TypeFace.figtree => 'Figtree',
        TypeFace.roboto => 'RobotoR',
        TypeFace.inter => 'InterR',
      };

  static TextStyle get heroTitle => TextStyle(
        fontFamily: bold,
        fontFamilyFallback: symbolFallback,
        fontSize: 30,
        height: 34 / 30,
        letterSpacing: -0.6 + tracking,
      );

  /// Screen titles: Apple-style large titles, a tighter Netflix-style one.
  static TextStyle get pageTitle {
    final size = switch (AppDesign.current.kind) {
      DesignKind.apple => 34.0,
      DesignKind.netflix => 26.0,
      DesignKind.prime => 26.0,
      DesignKind.disney => 24.0,
      DesignKind.classic => 28.0,
    };
    return TextStyle(
      fontFamily: bold,
      fontFamilyFallback: symbolFallback,
      fontSize: size,
      height: (size + 4) / size,
      letterSpacing: -0.5 + tracking,
    );
  }

  /// Section and row headers, per design.
  static TextStyle get sectionHeader {
    final (family, size) = switch (AppDesign.current.kind) {
      DesignKind.apple => (bold, 21.0),
      DesignKind.netflix => (bold, 18.0),
      DesignKind.prime => (bold, 18.0),
      DesignKind.disney => (semiBold, 16.0),
      DesignKind.classic => (semiBold, 18.0),
    };
    return TextStyle(
      fontFamily: family,
      fontFamilyFallback: symbolFallback,
      fontSize: size,
      height: 24 / 18,
      letterSpacing: -0.1 + tracking,
    );
  }

  static TextStyle get cardTitle => TextStyle(
        fontFamily: semiBold,
        fontFamilyFallback: symbolFallback,
        fontSize: 14,
        height: 18 / 14,
        letterSpacing: tracking == 0 ? null : tracking,
      );
  static TextStyle get metadata => TextStyle(
        fontFamily: regular,
        fontFamilyFallback: symbolFallback,
        fontSize: 12,
        height: 16 / 12,
        letterSpacing: tracking == 0 ? null : tracking / 2,
      );
  static TextStyle get kicker => TextStyle(
        fontFamily: semiBold,
        fontFamilyFallback: symbolFallback,
        fontSize: 11,
        letterSpacing: 1.4 + tracking,
      );
  static TextStyle get body => TextStyle(
        fontFamily: regular,
        fontFamilyFallback: symbolFallback,
        fontSize: 14,
        height: 20 / 14,
        letterSpacing: tracking == 0 ? null : tracking / 2,
      );
  static TextStyle get button => TextStyle(
        fontFamily: semiBold,
        fontFamilyFallback: symbolFallback,
        fontSize: 15,
        letterSpacing: tracking == 0 ? null : tracking,
      );

  /// [style] for [context]: 10% larger from tablet width.
  static TextStyle scaled(BuildContext context, TextStyle style) =>
      MediaQuery.sizeOf(context).width >= AppBreakpoints.tablet
          ? style.copyWith(fontSize: (style.fontSize ?? 14) * 1.1)
          : style;
}

/// The bundled type has no ★; every text style falls back to a tiny symbol
/// font for it (4.6.0: ratings read "▯ 7.9").
const symbolFallback = <String>['FQSymbols'];

/// How long things move. Short enough to never be in the way: a press
/// answers at once, a hover in a blink, a sheet or page settles in a
/// breath.
abstract final class AppMotion {
  static const press = Duration(milliseconds: 90);
  static const quick = Duration(milliseconds: 140);
  static const medium = Duration(milliseconds: 240);
  static const slow = Duration(milliseconds: 380);
  static const enter = Curves.easeOutCubic;
  static const exit = Curves.easeInCubic;
}

/// Shadows for things that float above the page, from a resting card to a
/// sheet or a toast. Dark pages need deeper, softer shadows to read at all.
abstract final class AppElevation {
  static const card = <BoxShadow>[
    BoxShadow(color: Color(0x33000000), blurRadius: 10, offset: Offset(0, 4)),
  ];
  static const raised = <BoxShadow>[
    BoxShadow(color: Color(0x4D000000), blurRadius: 20, offset: Offset(0, 8)),
  ];
  static const overlay = <BoxShadow>[
    BoxShadow(color: Color(0x66000000), blurRadius: 32, offset: Offset(0, 14)),
  ];
}

/// WCAG contrast between two colours, 1 to 21.
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

/// Whichever of white and near-black reads better on [background]: the
/// text colour for a badge or button filled with an accent the user chose.
Color readableOn(Color background) =>
    contrastRatio(background, const Color(0xFFFFFFFF)) >=
            contrastRatio(background, const Color(0xFF111111))
        ? const Color(0xFFFFFFFF)
        : const Color(0xFF111111);
