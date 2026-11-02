import '../l10n/tx.dart';
import 'package:flutter/material.dart';

// Whole-app layout presets. A preset changes the frame (navigation), the
// home page's structure (hero, card shape and size, row titles, top-10
// style, brand tiles, where Continue watching sits), the details page, the
// type, the page wash and the motion. The look is in the spirit of the big
// streaming apps; no names or marks of theirs appear in the app.

/// Where and how the tabs are shown.
enum NavStyle {
  /// Icons with labels in a bar at the bottom.
  bottom,

  /// Icons only in a bar at the bottom, the current tab marked by a dot.
  iconsOnly,

  /// A translucent pill floating over the page.
  floating,

  /// Text tabs across the top.
  top,
}

/// The big feature at the top of Home.
enum HeroStyle {
  /// A poster-shaped card in the page's margins.
  card,

  /// A 16:9 slide with the next one peeking in.
  wide,

  /// Edge to edge under the status bar, artwork drifting slowly.
  fullBleed,
}

enum CardShape { portrait, landscape }

enum RowTitleStyle {
  /// The app's own: semi-bold with the "see all" caret.
  classic,

  /// Larger and heavier, tight.
  bold,

  /// Small and quiet.
  small,
}

enum TopTenStyle {
  /// Tall outlined numerals beside each poster.
  tall,

  /// Posters with a small "TOP 10" ribbon and a rank badge.
  badge,
}

enum DetailsStyle {
  /// The app's own.
  classic,

  /// Square-cornered full-width Play then Download, dot-separated facts.
  billboard,

  /// Wide art, accent Play and a row of round actions.
  banner,

  /// Tall art, everything centred, a white pill Play.
  cinematic,

  /// Centred title logo over a deep wash, white Play and round buttons.
  brand,
}

enum PageMotion { material, fade, slide, zoom }

enum IntroStyle { none, zoom, fade, slide, sweep }

/// Which streaming app a preset follows; add-on designs keep their base.
enum DesignKind { classic, netflix, prime, apple, disney }

/// Bundled type families: Figtree (the app's own), Roboto, Inter.
enum TypeFace { figtree, roboto, inter }

@immutable
class AppDesign {
  const AppDesign({
    required this.id,
    required this.label,
    this.description = '',
    this.nav = NavStyle.bottom,
    this.hero = HeroStyle.card,
    this.heroMotion = false,
    this.heroProgress = false,
    this.cards = CardShape.portrait,
    this.cardScale = 1,
    this.cardRadius,
    this.rowTitle = RowTitleStyle.classic,
    this.topTen = TopTenStyle.tall,
    this.brandTiles = false,
    this.details = DetailsStyle.classic,
    this.typeface = TypeFace.figtree,
    this.tracking = 0,
    this.rowGap = 1,
    this.wash,
    this.buttonRadius,
    this.motion = PageMotion.material,
    this.intro = IntroStyle.none,
    this.introColor,
  });

  final String id;
  final String label;
  final String description;

  /// [label] in the app language (built-in presets are translated).
  String get labelText => tx(label);

  /// [description] in the app language.
  String get descriptionText => tx(description);
  final NavStyle nav;
  final HeroStyle hero;

  /// The hero's artwork drifts and zooms slowly, like a trailer starting.
  final bool heroMotion;

  /// Thin bars under the hero, filling as it advances.
  final bool heroProgress;
  final CardShape cards;

  /// Card size against the app's own.
  final double cardScale;
  final double? cardRadius;
  final RowTitleStyle rowTitle;
  final TopTenStyle topTen;

  /// A row of brand/collection tiles after the hero.
  final bool brandTiles;
  final DetailsStyle details;
  final TypeFace typeface;

  /// Added to every style's letter spacing.
  final double tracking;

  /// Space between rows against the app's own.
  final double rowGap;

  /// A vertical wash behind every page: top colour to bottom colour.
  final (Color, Color)? wash;

  /// Corner radius of the big buttons; null is the app's pill.
  final double? buttonRadius;
  final PageMotion motion;
  final IntroStyle intro;
  final Color? introColor;

  bool get isClassic => id == classic.id;

  DesignKind get kind => switch (id) {
        'netflix' => DesignKind.netflix,
        'prime' => DesignKind.prime,
        'apple' => DesignKind.apple,
        'disney' => DesignKind.disney,
        _ => DesignKind.classic,
      };

  static const classic = AppDesign(
    id: 'classic',
    label: 'AZonne classic',
    description:
        'AZonne classic: compact desktop grids, large TV rows, portrait artwork and a clear sidebar.',
  );

  static const netflix = AppDesign(
    id: 'netflix',
    label: 'Netflix-style',
    description:
        'Big billboard, bold rows of sharp portrait posters, tall top-10 numerals, red on black, square Play.',
    hero: HeroStyle.card,
    heroMotion: true,
    cards: CardShape.portrait,
    cardScale: .92,
    cardRadius: 4,
    rowTitle: RowTitleStyle.bold,
    topTen: TopTenStyle.tall,
    details: DetailsStyle.billboard,
    typeface: TypeFace.roboto,
    tracking: -.3,
    rowGap: .85,
    wash: (Color(0xFF1F1414), Color(0xFF141414)),
    buttonRadius: 4,
    motion: PageMotion.fade,
    intro: IntroStyle.zoom,
    introColor: Color(0xFFE50914),
  );

  static const prime = AppDesign(
    id: 'prime',
    label: 'Prime Video-style',
    description:
        'Text filters across the top of Home, a wide carousel, landscape cards, blue accents and a top-10 ribbon.',
    hero: HeroStyle.wide,
    cards: CardShape.landscape,
    cardScale: 1,
    cardRadius: 6,
    rowTitle: RowTitleStyle.bold,
    topTen: TopTenStyle.badge,
    brandTiles: true,
    details: DetailsStyle.banner,
    typeface: TypeFace.roboto,
    tracking: 0,
    rowGap: .9,
    wash: (Color(0xFF15212C), Color(0xFF0F171E)),
    buttonRadius: 8,
    motion: PageMotion.slide,
    intro: IntroStyle.slide,
    introColor: Color(0xFF1A98FF),
  );

  static const apple = AppDesign(
    id: 'apple',
    label: 'Apple TV-style',
    description:
        'Cinematic artwork, Up Next first, theatrical posters and quiet glass surfaces, adapted for desktop and TV.',
    nav: NavStyle.floating,
    hero: HeroStyle.fullBleed,
    heroMotion: true,
    heroProgress: true,
    cards: CardShape.portrait,
    cardScale: 1.08,
    cardRadius: 10,
    rowTitle: RowTitleStyle.bold,
    topTen: TopTenStyle.badge,
    details: DetailsStyle.cinematic,
    typeface: TypeFace.inter,
    tracking: -.4,
    rowGap: 1.1,
    wash: (Color(0xFF0A0A0C), Color(0xFF000000)),
    buttonRadius: 12,
    motion: PageMotion.slide,
    intro: IntroStyle.fade,
    introColor: Colors.white,
  );

  static const disney = AppDesign(
    id: 'disney',
    label: 'Disney+-style',
    description:
        'Deep navy surfaces, collection hubs, glowing poster cards and a sidebar that expands on TV focus.',
    nav: NavStyle.iconsOnly,
    hero: HeroStyle.wide,
    cards: CardShape.portrait,
    cardScale: 1.0,
    cardRadius: 6,
    rowTitle: RowTitleStyle.small,
    topTen: TopTenStyle.badge,
    brandTiles: true,
    details: DetailsStyle.brand,
    typeface: TypeFace.figtree,
    tracking: .2,
    rowGap: .95,
    wash: (Color(0xFF1A1D29), Color(0xFF0E1017)),
    buttonRadius: 6,
    motion: PageMotion.zoom,
    intro: IntroStyle.sweep,
    introColor: Color(0xFF0072D2),
  );

  static const presets = <AppDesign>[classic, netflix, prime, apple, disney];

  static AppDesign byId(String? id) => presets.firstWhere(
        (p) => p.id == id?.toLowerCase().trim(),
        orElse: () => classic,
      );

  /// A AZonne add-on's `design` section: `{"preset": id, …overrides}`.
  static AppDesign fromJson(Object? json) {
    if (json is String) return byId(json);
    if (json is! Map) return classic;
    final base = byId(json['preset']?.toString());
    T pick<T extends Enum>(List<T> values, Object? v, T fallback) {
      final s = v?.toString().toLowerCase();
      for (final e in values) {
        if (e.name.toLowerCase() == s) return e;
      }
      return fallback;
    }

    double? number(Object? v) =>
        v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
    bool flag(Object? v, bool fallback) => v is bool ? v : fallback;
    Color? color(Object? v) {
      var s = v?.toString().replaceFirst('#', '');
      if (s == null) return null;
      if (s.length == 6) s = 'FF$s';
      final n = int.tryParse(s, radix: 16);
      return n == null || s.length != 8 ? null : Color(n);
    }

    final w = json['wash'];
    final wash =
        w is List && w.length == 2 && color(w[0]) != null && color(w[1]) != null
            ? (color(w[0])!, color(w[1])!)
            : base.wash;
    return AppDesign(
      id: base.id,
      label: base.label,
      description: base.description,
      nav: pick(NavStyle.values, json['nav'], base.nav),
      hero: pick(HeroStyle.values, json['hero'], base.hero),
      heroMotion: flag(json['heroMotion'], base.heroMotion),
      heroProgress: flag(json['heroProgress'], base.heroProgress),
      cards: pick(CardShape.values, json['cards'], base.cards),
      cardScale: (number(json['cardScale']) ?? base.cardScale).clamp(.7, 1.4),
      cardRadius: number(json['cardRadius'])?.clamp(0, 24) ?? base.cardRadius,
      rowTitle: pick(RowTitleStyle.values, json['rowTitle'], base.rowTitle),
      topTen: pick(TopTenStyle.values, json['topTen'], base.topTen),
      brandTiles: flag(json['brandTiles'], base.brandTiles),
      details: pick(DetailsStyle.values, json['details'], base.details),
      typeface: pick(TypeFace.values, json['typeface'], base.typeface),
      tracking: (number(json['tracking']) ?? base.tracking).clamp(-1, 1),
      rowGap: (number(json['rowGap']) ?? base.rowGap).clamp(.6, 1.6),
      wash: wash,
      buttonRadius:
          number(json['buttonRadius'])?.clamp(0, 99) ?? base.buttonRadius,
      motion: pick(PageMotion.values, json['motion'], base.motion),
      intro: pick(IntroStyle.values, json['intro'], base.intro),
      introColor: color(json['introColor']) ?? base.introColor,
    );
  }

  /// The design in effect. Set by the app root from the add-on store, and
  /// by tests directly.
  static AppDesign current = classic;

  static AppDesign of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DesignScope>()?.design ??
      current;

  /// The card width for a row at [baseWidth] in this design.
  double cardWidth(double baseWidth) =>
      (cards == CardShape.landscape ? baseWidth * 1.75 : baseWidth) * cardScale;

  double get cardAspect => cards == CardShape.landscape ? 16 / 9 : 2 / 3;

  @override
  bool operator ==(Object other) =>
      other is AppDesign &&
      other.id == id &&
      other.nav == nav &&
      other.hero == hero &&
      other.heroMotion == heroMotion &&
      other.heroProgress == heroProgress &&
      other.cards == cards &&
      other.cardScale == cardScale &&
      other.cardRadius == cardRadius &&
      other.rowTitle == rowTitle &&
      other.topTen == topTen &&
      other.brandTiles == brandTiles &&
      other.details == details &&
      other.typeface == typeface &&
      other.tracking == tracking &&
      other.rowGap == rowGap &&
      other.wash == wash &&
      other.buttonRadius == buttonRadius &&
      other.motion == motion &&
      other.intro == intro &&
      other.introColor == introColor;

  @override
  int get hashCode => Object.hash(
      id,
      nav,
      hero,
      heroMotion,
      heroProgress,
      cards,
      cardScale,
      cardRadius,
      rowTitle,
      topTen,
      brandTiles,
      details,
      typeface,
      tracking,
      rowGap,
      wash,
      buttonRadius,
      motion,
      intro);
}

/// Hands the design down the tree.
class DesignScope extends InheritedWidget {
  const DesignScope({required this.design, required super.child, super.key});
  final AppDesign design;

  @override
  bool updateShouldNotify(DesignScope oldWidget) => design != oldWidget.design;
}

/// Page transitions for [PageMotion]; null keeps the app's own.
PageTransitionsTheme? pageTransitionsFor(PageMotion motion) {
  final PageTransitionsBuilder? builder = switch (motion) {
    PageMotion.material => null,
    PageMotion.fade => const _FadeTransitions(),
    PageMotion.slide => const CupertinoPageTransitionsBuilder(),
    PageMotion.zoom => const ZoomPageTransitionsBuilder(),
  };
  if (builder == null) return null;
  return PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        for (final p in TargetPlatform.values) p: builder,
      });
}

class _FadeTransitions extends PageTransitionsBuilder {
  const _FadeTransitions();
  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: ScaleTransition(
          scale: Tween<double>(begin: 1.04, end: 1).animate(
              CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
          child: child,
        ),
      );
}
