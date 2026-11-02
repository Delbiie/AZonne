import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/widgets.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../desktop/platform.dart';
import '../l10n/tx.dart';
import '../mobile/app/mobile_tabs.dart';
import 'app_design.dart';

/// One destination in a design's tab bar: which page, its name and icons
/// there.
@immutable
class NavDestination {
  const NavDestination(this.tab, this.label, this.icon, this.selectedIcon);

  final MobileTab tab;
  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

/// Which pages a design puts in its tab bar, named the way the app it
/// follows names them. Pages left out stay reachable: Search from Home's
/// header, the rest from the "More" section of the account page
/// ([DesignNav.overflow]).
///
/// - Classic: all six.
/// - Netflix-style: Home · New & Hot · Add-ons · My AZonne (Search sits
///   in Home's header, as in the app).
/// - Prime Video-style: Home · Find · Add-ons · My Stuff.
/// - Apple TV-style: Home · Browse · Add-ons · Library, with Search as a
///   separate round button beside the floating bar.
/// - Disney+-style: Home · Search · Add-ons · Profile, icons only.
abstract final class DesignNav {
  static List<NavDestination> destinations(AppDesign design) {
    final kind = design.kind;
    NavDestination d(MobileTab tab, [String? label]) => NavDestination(
          tab,
          label ?? defaultLabel(tab),
          _icon(tab, kind),
          _icon(tab, kind, selected: true),
        );
    if (isDesktop) return [for (final tab in MobileTab.available) d(tab)];
    // 4.8.0: every design gets "Local files" on the PC, last in the bar.
    final local = <NavDestination>[if (isDesktop) d(MobileTab.local)];
    return switch (kind) {
      DesignKind.classic => <NavDestination>[
          for (final tab in MobileTab.available) d(tab),
        ],
      DesignKind.netflix => <NavDestination>[
          d(MobileTab.home),
          d(MobileTab.newAndHot),
          d(MobileTab.addons, tx('Add-ons')),
          d(MobileTab.mine),
          ...local,
        ],
      DesignKind.prime => <NavDestination>[
          d(MobileTab.home),
          d(MobileTab.search, tx('Find')),
          d(MobileTab.addons, tx('Add-ons')),
          d(MobileTab.mine, tx('My Stuff')),
          ...local,
        ],
      DesignKind.apple => <NavDestination>[
          d(MobileTab.home),
          d(MobileTab.discover, tx('Browse')),
          d(MobileTab.addons, tx('Add-ons')),
          d(MobileTab.mine, tx('Library')),
          ...local,
        ],
      DesignKind.disney => <NavDestination>[
          d(MobileTab.home),
          d(MobileTab.search),
          d(MobileTab.addons, tx('Add-ons')),
          d(MobileTab.mine, tx('Profile')),
          ...local,
        ],
    };
  }

  /// The Apple TV style keeps Search apart from the bar, in its own circle.
  static bool separateSearch(AppDesign design) =>
      design.kind == DesignKind.apple;

  /// Pages that have no button in [design]'s bar and are not Search (which
  /// Home's header or the separate button opens), for the account page's
  /// "More" section.
  static List<NavDestination> overflow(AppDesign design) {
    final shown = destinations(design).map((d) => d.tab).toSet();
    if (separateSearch(design)) shown.add(MobileTab.search);
    return <NavDestination>[
      for (final tab in MobileTab.available)
        if (!shown.contains(tab) &&
            tab != MobileTab.search &&
            tab != MobileTab.home)
          NavDestination(
            tab,
            defaultLabel(tab),
            _icon(tab, design.kind),
            _icon(tab, design.kind, selected: true),
          ),
    ];
  }

  /// The tab that lights up in the bar while [tab] shows: itself, or none
  /// when the bar has no button for it.
  static bool inBar(AppDesign design, MobileTab tab) =>
      destinations(design).any((d) => d.tab == tab);

  static String defaultLabel(MobileTab tab) => switch (tab) {
        MobileTab.mine => 'Mein AZonne',
        MobileTab.library => 'Bibliothek',
        MobileTab.settings => 'Einstellungen',
        MobileTab.statistics => 'Seh-Statistik',
        MobileTab.local => tx('Local files'),
        _ => tr(labelKey(tab)),
      };

  static String labelKey(MobileTab tab) => switch (tab) {
        MobileTab.home => 'home',
        MobileTab.newAndHot => 'new_and_hot',
        MobileTab.discover => 'discover',
        MobileTab.search => 'search',
        MobileTab.addons => 'addon_browser',
        MobileTab.mine => 'my_flixquest',
        MobileTab.local => 'local_files',
        MobileTab.library => 'library',
        MobileTab.settings => 'settings',
        MobileTab.statistics => 'watch_statistics',
      };

  static IconData _icon(
    MobileTab tab,
    DesignKind kind, {
    bool selected = false,
  }) {
    final fill =
        selected ? PhosphorIconsStyle.fill : PhosphorIconsStyle.regular;
    if (isDesktop && tab == MobileTab.mine) {
      return PhosphorIcons.userCircle(fill);
    }
    return switch (tab) {
      MobileTab.home => PhosphorIcons.house(fill),
      MobileTab.newAndHot => kind == DesignKind.netflix
          ? PhosphorIcons.playCircle(fill)
          : PhosphorIcons.fire(fill),
      MobileTab.discover => kind == DesignKind.apple
          ? PhosphorIcons.squaresFour(fill)
          : PhosphorIcons.compass(fill),
      MobileTab.search => PhosphorIcons.magnifyingGlass(
          selected ? PhosphorIconsStyle.bold : PhosphorIconsStyle.regular,
        ),
      MobileTab.addons => PhosphorIcons.puzzlePiece(fill),
      MobileTab.mine => switch (kind) {
          DesignKind.prime => PhosphorIcons.bookmarksSimple(fill),
          DesignKind.apple => PhosphorIcons.stack(fill),
          _ => PhosphorIcons.userCircle(fill),
        },
      MobileTab.local => PhosphorIcons.hardDrives(fill),
      MobileTab.library => PhosphorIcons.bookmarks(fill),
      MobileTab.settings => PhosphorIcons.slidersHorizontal(fill),
      MobileTab.statistics => PhosphorIcons.chartBar(fill),
    };
  }
}
