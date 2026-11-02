import '../../gamepad/pad_tap.dart';
import 'dart:ui' show ImageFilter;

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../design/design_nav.dart';
import '../../widgets/app_logo.dart';
import 'mobile_tabs.dart';

/// The phone's bottom bar, in the active design's shape: flush and labelled
/// (classic, Netflix and Prime Video styles), icons only with a dot
/// (Disney+ style) or a floating glass pill with Search apart (Apple TV
/// style). Which pages it holds comes from [DesignNav].
class MobileNavBar extends StatelessWidget {
  const MobileNavBar({
    required this.current,
    required this.onSelect,
    super.key,
  });

  final MobileTab current;
  final ValueChanged<MobileTab> onSelect;

  static const height = 60.0;

  /// The bar's height above the system inset in [design].
  static double heightFor(AppDesign design) => switch (design.nav) {
        NavStyle.iconsOnly => 56,
        NavStyle.floating => 60 + 10,
        _ => height,
      };

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final style = design.nav;
    if (style == NavStyle.floating) return _floating(context, design);
    final palette = AppPalette.of(context);
    final media = MediaQuery.of(context);
    final iconsOnly = style == NavStyle.iconsOnly;
    final kind = design.kind;
    // A solid bar: a blur under a bar the page scrolls beneath re-filters
    // every frame (item 3). The page shows faintly through instead.
    final color = switch (kind) {
      DesignKind.netflix => const Color(0xF2121212),
      DesignKind.prime => const Color(0xFA0F171E),
      DesignKind.disney => const Color(0xF50E1017),
      _ => palette.scrim(media.disableAnimations ? 1 : 0.96),
    };
    return DecoratedBox(
      key: const ValueKey<String>('nav-bar'),
      decoration: BoxDecoration(
        color: palette.dark ? color : palette.scrim(.97),
        border: kind == DesignKind.prime || kind == DesignKind.netflix
            ? Border(top: BorderSide(color: palette.hairline, width: .5))
            : null,
      ),
      child: Padding(
        padding: EdgeInsets.only(bottom: media.padding.bottom),
        child: SizedBox(
          height: heightFor(design),
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: Row(
              children: <Widget>[
                for (final d in DesignNav.destinations(design))
                  Expanded(
                    child: _NavItem(
                      destination: d,
                      selected: d.tab == current,
                      iconOnly: iconsOnly,
                      accentDot: iconsOnly,
                      onTap: () => onSelect(d.tab),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

extension on MobileNavBar {
  /// A translucent glass pill floating over the page, and Search in a
  /// circle of the same glass beside it.
  Widget _floating(BuildContext context, AppDesign design) {
    final palette = AppPalette.of(context);
    final media = MediaQuery.of(context);
    final solid = media.disableAnimations;
    BoxDecoration glass(double radius) => BoxDecoration(
          color: solid
              ? palette.raisedSurface
              : palette.raisedSurface.withValues(alpha: .78),
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: const Color(0x26FFFFFF), width: .8),
        );
    Widget frosted(double radius, Widget child) => ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: solid
              ? child
              // Pill and search bubble share one backdrop read.
              : BackdropFilter.grouped(
                  filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                  child: child,
                ),
        );
    final pill = DecoratedBox(
      decoration: glass(30),
      child: SizedBox(
        height: 60,
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.2,
          child: Row(
            children: <Widget>[
              for (final d in DesignNav.destinations(design))
                Expanded(
                  child: _NavItem(
                    destination: d,
                    selected: d.tab == current,
                    pill: true,
                    onTap: () => onSelect(d.tab),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    final searching = current == MobileTab.search;
    return Padding(
      padding: EdgeInsets.fromLTRB(14, 0, 14, media.padding.bottom + 10),
      // Repaints of the pages under it stay out of the bar's layer.
      child: RepaintBoundary(
        child: BackdropGroup(
          child: Row(
            children: <Widget>[
              Expanded(child: frosted(30, pill)),
              if (DesignNav.separateSearch(design)) ...<Widget>[
                const SizedBox(width: 10),
                Semantics(
                  button: true,
                  selected: searching,
                  label: tr('search'),
                  excludeSemantics: true,
                  child: PadGestureDetector(
                    key: const ValueKey<String>('nav-search-bubble'),
                    onTap: () {
                      HapticFeedback.selectionClick();
                      onSelect(MobileTab.search);
                    },
                    child: frosted(
                      30,
                      Container(
                        width: 60,
                        height: 60,
                        decoration: glass(30),
                        child: Icon(
                          PhosphorIcons.magnifyingGlass(searching
                              ? PhosphorIconsStyle.bold
                              : PhosphorIconsStyle.regular),
                          size: 24,
                          color: searching
                              ? palette.foreground
                              : palette.mutedText,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Text tabs across the top of the page, the current one underlined in the
/// accent.
class MobileTopTabs extends StatelessWidget {
  const MobileTopTabs({
    required this.current,
    required this.onSelect,
    super.key,
  });

  final MobileTab current;
  final ValueChanged<MobileTab> onSelect;

  static const height = 46.0;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final gutter = AppSpace.gutter(context);
    return ColoredBox(
      color: palette.page,
      child: SafeArea(
        bottom: false,
        child: SizedBox(
          height: height,
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.2,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: gutter - 6),
              children: <Widget>[
                for (final tab in DesignNav.destinations(AppDesign.of(context))
                    .map((d) => d.tab))
                  Semantics(
                    button: true,
                    selected: tab == current,
                    child: InkWell(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        onSelect(tab);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 9),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: <Widget>[
                            Text(
                              DesignNav.defaultLabel(tab),
                              style: TextStyle(
                                fontFamily: tab == current
                                    ? AppType.bold
                                    : AppType.semiBold,
                                fontSize: 15,
                                color: tab == current
                                    ? palette.foreground
                                    : palette.mutedText,
                              ),
                            ),
                            const SizedBox(height: 6),
                            AnimatedContainer(
                              duration: const Duration(milliseconds: 200),
                              height: 3,
                              width: tab == current ? 22 : 0,
                              decoration: BoxDecoration(
                                color: accent,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The tablet's side bar: the same destinations as [MobileNavBar], stacked
/// at the start edge, the current one in ink with a filled icon and no
/// indicator.
class MobileNavRail extends StatelessWidget {
  const MobileNavRail({
    required this.current,
    required this.onSelect,
    super.key,
  });

  final MobileTab current;
  final ValueChanged<MobileTab> onSelect;

  static const width = 88.0;
  static const _itemHeight = 68.0;

  /// The space the rail takes at [context]'s start edge, the display cutout
  /// on that side included.
  static double extentOf(BuildContext context) {
    final padding = MediaQuery.paddingOf(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return width + (rtl ? padding.right : padding.left);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final padding = MediaQuery.paddingOf(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    return SizedBox(
      width: extentOf(context),
      child: ColoredBox(
        color: palette.page,
        child: Padding(
          padding: EdgeInsetsDirectional.only(
            start: rtl ? padding.right : padding.left,
            top: padding.top,
            bottom: padding.bottom,
          ),
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3,
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      for (final d
                          in DesignNav.destinations(AppDesign.of(context)))
                        SizedBox(
                          width: width,
                          height: _itemHeight,
                          child: _NavItem(
                            destination: d,
                            selected: d.tab == current,
                            onTap: () => onSelect(d.tab),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.destination,
    required this.selected,
    required this.onTap,
    this.iconOnly = false,
    this.pill = false,
    this.accentDot = false,
  });

  final NavDestination destination;
  final bool selected;
  final VoidCallback onTap;
  final bool iconOnly;
  final bool pill;
  final bool accentDot;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final design = AppDesign.of(context);
    final color = selected ? palette.foreground : palette.mutedText;
    final label = destination.label;
    final apple = design.kind == DesignKind.apple;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: PadGestureDetector(
        key: ValueKey<String>('nav-${destination.tab.id}'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
            // The Apple TV style lights the chosen tab with a glass lozenge.
            padding: apple && pill
                ? const EdgeInsets.symmetric(horizontal: 10, vertical: 4)
                : EdgeInsets.zero,
            decoration: BoxDecoration(
              color: apple && pill && selected
                  ? const Color(0x24FFFFFF)
                  : const Color(0x00000000),
              borderRadius: BorderRadius.circular(22),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(selected ? destination.selectedIcon : destination.icon,
                    size: iconOnly ? 26 : (pill ? 22 : 24), color: color),
                if (iconOnly) ...<Widget>[
                  const SizedBox(height: 5),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: selected ? (accentDot ? 18 : 5) : 0,
                    height: accentDot ? 2 : 5,
                    decoration: BoxDecoration(
                      color: accentDot
                          ? palette.foreground
                          : Theme.of(context).colorScheme.primary,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ] else ...<Widget>[
                  const SizedBox(height: 3),
                  // Long names ("My AZonne") shrink to fit a narrow tab
                  // instead of being cut off.
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        label,
                        maxLines: 1,
                        style: TextStyle(
                          fontFamily:
                              selected && design.kind != DesignKind.classic
                                  ? AppType.bold
                                  : AppType.semiBold,
                          fontSize: pill ? 10 : 11,
                          height: 14 / 11,
                          color: color,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The PC's sidebar on a wide window (from [minWindowWidth]): the design's
/// pages as labelled rows with a hover state, plus Search when the design
/// keeps it out of its bar. Phones and tablets keep the rail.
class DesktopNavSidebar extends StatelessWidget {
  const DesktopNavSidebar({
    required this.current,
    required this.onSelect,
    super.key,
  });

  final MobileTab current;
  final ValueChanged<MobileTab> onSelect;

  static const width = 232.0;
  static const minWindowWidth = 1280.0;

  static List<NavDestination> entries(AppDesign design) {
    final list = DesignNav.destinations(design);
    if (list.any((d) => d.tab == MobileTab.search)) return list;
    return <NavDestination>[
      list.first,
      NavDestination(
          MobileTab.search,
          DesignNav.defaultLabel(MobileTab.search),
          PhosphorIcons.magnifyingGlass(),
          PhosphorIcons.magnifyingGlass(PhosphorIconsStyle.bold)),
      ...list.skip(1),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final palette = AppPalette.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    return SizedBox(
      width: width,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: palette.page,
          border: BorderDirectional(
              end: BorderSide(color: palette.hairline, width: .5)),
        ),
        child: MediaQuery.withClampedTextScaling(
          maxScaleFactor: 1.3,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(12, 28, 12, 16),
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                // The page's only brand mark: tabs beside the sidebar drop
                // their own wordmark (DesktopSidebarScope).
                child: Row(
                  children: <Widget>[
                    AppLogo(
                      fallbackAsset: 'assets/images/fq_mark.svg',
                      height: 26,
                      pro: false,
                      fallbackColor: accent,
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        'AZonne',
                        maxLines: 1,
                        overflow: TextOverflow.fade,
                        softWrap: false,
                        style: TextStyle(
                          fontFamily: AppType.bold,
                          fontSize: 22,
                          color: design.kind == DesignKind.netflix
                              ? accent
                              : palette.foreground,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              for (final d in entries(design))
                _SidebarItem(
                  destination: d,
                  selected: d.tab == current,
                  onTap: () => onSelect(d.tab),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SidebarItem extends StatefulWidget {
  const _SidebarItem({
    required this.destination,
    required this.selected,
    required this.onTap,
  });

  final NavDestination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_SidebarItem> createState() => _SidebarItemState();
}

class _SidebarItemState extends State<_SidebarItem> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final d = widget.destination;
    final selected = widget.selected;
    final color = selected || _hover ? palette.foreground : palette.mutedText;
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Semantics(
        button: true,
        selected: selected,
        label: d.label,
        excludeSemantics: true,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: PadGestureDetector(
            key: ValueKey<String>('nav-${d.tab.id}'),
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              height: 46,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: selected
                    ? accent.withValues(alpha: .16)
                    : _hover
                        ? palette.foreground.withValues(alpha: .06)
                        : const Color(0x00000000),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(
                children: <Widget>[
                  Icon(selected ? d.selectedIcon : d.icon,
                      size: 22, color: selected ? accent : color),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      d.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: selected ? AppType.bold : AppType.semiBold,
                        fontSize: 15,
                        color: color,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
