import '../../services/tmdb_response.dart';
import '../../constants/api_constants.dart' show TMDB_API_KEY;
import '../../desktop/experience/provider_hub.dart';
import '../../desktop/experience/desktop_experience.dart';
import '../../desktop/platform.dart';
import '../../local/ui/local_home_row.dart';
import '../../l10n/content_language.dart';
import '../../l10n/tx.dart';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import '../../addons/addon_store.dart';
import '../../gamepad/pad_nav.dart';
import '../../addons/flixquest_addon.dart';
import '../../addons/ui/addon_widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../catalog/catalog_controller.dart';
import '../../catalog/continue_watching.dart';
import '../../catalog/home_feed_controller.dart';
import '../../catalog/home_hero.dart';
import '../../catalog/media_item.dart';
import '../../catalog/title_logos.dart';
import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../models/genres.dart';
import '../../provider/app_dependency_provider.dart';
import '../../provider/recently_watched_provider.dart';
import '../../provider/settings_provider.dart';
import '../../screens/common/bookmark_screen.dart';
import '../../screens/common/downloads_screen.dart';
import '../../screens/common/live_tv_screen.dart';
import '../../services/ambient_theme_service.dart';
import '../../widgets/app_logo.dart';
import '../../widgets/common_widgets.dart'
    show AppStreamingService, appStreamingServices;
import '../app/mobile_tabs.dart';
import '../collections.dart';
import '../my_list.dart';
import '../widgets/category_section.dart';
import '../widgets/design_parts.dart';
import '../widgets/filter_chips.dart';
import '../widgets/genre_sheet.dart';
import '../widgets/hero_card.dart';
import '../widgets/media_art.dart';
import '../widgets/media_rows.dart';
import '../widgets/page_kit.dart' show EmptyState;
import '../widgets/skeletons.dart';
import 'collection_screen.dart';

/// Finds a colour to tint the top of Home with, from an image URL.
typedef TintFinder = Future<Color?> Function(String imageUrl);

/// The phone's Home: a featured title, then rows of what to watch next, all
/// narrowed by the filter chips at the top.
///
/// Each filter's rows are fetched once and kept for the session; pulling down
/// refreshes the rows on show but not the featured title, which stays put so
/// the page doesn't shift under the viewer.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    this.source,
    this.findTint = DominantImageColor.extract,
    this.showTitleLogos = true,
    this.now,
    super.key,
  });

  /// Where the rows come from; TMDB by default.
  final HomeFeedSource? source;
  final TintFinder? findTint;

  /// Whether to look up logo artwork for the featured title.
  final bool showTitleLogos;

  /// The time the featured-title rules are judged at, for tests.
  final DateTime Function()? now;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin, FollowsContentLanguage {
  late HomeFilter _filter;
  bool _started = false;

  /// Fades the rows in on a new filter; the outgoing rows just go, as the
  /// tabs do, so there is never two pages' worth of rows to draw.
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
    value: 1,
  );
  final Map<HomeFilter, HomeFeed> _feeds = <HomeFilter, HomeFeed>{};
  final Map<HomeFilter, Future<void>> _loading = <HomeFilter, Future<void>>{};
  final Map<HomeFilter, Object?> _failures = {};
  final Set<HomeFilter> _failed = <HomeFilter>{};
  final Map<HomeFilter, List<HomeHero>> _heroes =
      <HomeFilter, List<HomeHero>>{};
  final Map<String, Color?> _tints = <String, Color?>{};

  /// The colour of the hero on show, washing down the top of the page. A
  /// notifier, so the hero turning doesn't rebuild the rows.
  final ValueNotifier<Color?> _tint = ValueNotifier<Color?>(null);
  MediaItem? _shownHero;

  /// Each category row's titles, fetched once for the session.
  final Map<String, Future<List<MediaItem>>> _categoryItems =
      <String, Future<List<MediaItem>>>{};
  MobileTabController? _tabs;
  TitleLogos? _logos;
  ScrollController? _ownScroll;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tabs = MobileTabScope.maybeOf(context);
    if (!identical(tabs, _tabs)) {
      _tabs?.removeResetListener(MobileTab.home, _reset);
      _tabs = tabs?..addResetListener(MobileTab.home, _reset);
    }
    if (!_started) {
      _started = true;
      _filter = tabs?.initialHomeFilter ?? HomeFilter.all;
      _load(_filter);
    }
    if (widget.showTitleLogos) _logos = _logosFor(context);
  }

  @override
  void dispose() {
    _tabs?.removeResetListener(MobileTab.home, _reset);
    _logos?.dispose();
    _ownScroll?.dispose();
    _fade.dispose();
    _tint.dispose();
    super.dispose();
  }

  /// Logos found this session; a new language or proxy starts over, since
  /// both change what TMDB returns.
  TitleLogos _logosFor(BuildContext context) {
    final settings = context.read<SettingsProvider>();
    final dependencies = context.read<AppDependencyProvider>();
    final current = _logos;
    if (current != null &&
        current.language == TitleLogos.languageCode(settings.appLanguage) &&
        current.proxyEnabled == settings.enableProxy &&
        current.proxyUrl == dependencies.tmdbProxy) {
      return current;
    }
    current?.dispose();
    return TitleLogos(
      language: settings.appLanguage,
      proxyEnabled: settings.enableProxy,
      proxyUrl: dependencies.tmdbProxy,
    );
  }

  HomeFeedSource _source() =>
      widget.source ??
      CatalogHomeFeedSource(
        settings: context.read<SettingsProvider>(),
        dependencies: context.read<AppDependencyProvider>(),
      );

  HomeFeedController _controller() => HomeFeedController(_source());

  Future<List<MediaItem>> _category(HomeCategory category) =>
      _categoryItems.putIfAbsent(
        // Keyed by app language (4.6.1): titles/overviews are localized.
        '${context.read<SettingsProvider>().appLanguage}-'
        '${category.kind.name}-${category.genre.genreID}',
        () => _source()
            .genre(category.kind, category.genre.genreID!)
            .catchError((Object _) => const <MediaItem>[]),
      );

  /// 4.7.0: a new app language drops everything fetched in the old one
  /// (feeds, heroes, category rows, logos) and loads the filter on show
  /// again; the old rows stay up until the new ones are in.
  @override
  void onContentLanguageChanged() {
    _categoryItems.clear();
    _loading.clear();
    _failed.clear();
    final keep = _feeds[_filter];
    _feeds
      ..clear()
      ..addAll(<HomeFilter, HomeFeed>{if (keep != null) _filter: keep});
    if (widget.showTitleLogos) _logos = _logosFor(context);
    _load(_filter).then((_) {
      if (!mounted) return;
      setState(() {
        _heroes.clear();
        _feeds.removeWhere((f, _) => f != _filter);
      });
    });
  }

  void _openCategory(HomeCategory category) =>
      openGenreCollection(context, category.kind, category.genre);

  Future<void> _load(HomeFilter filter) {
    _failed.remove(filter);
    _failures.remove(filter);
    return _loading[filter] = _controller().load(filter).then(
      (feed) {
        if (!mounted) return;
        final first = _feeds[filter] == null;
        setState(() {
          if (feed.isEmpty && first) {
            _failed.add(filter);
            _failures[filter] = feed.failure;
          } else if (!feed.isEmpty) {
            _feeds[filter] = feed;
          }
        });
        if (first && filter == _filter) _fade.forward(from: 0);
      },
      onError: (Object error) {
        if (mounted && _feeds[filter] == null) {
          setState(() {
            _failed.add(filter);
            _failures[filter] = error;
          });
        }
      },
    );
  }

  void _select(HomeFilter filter) {
    if (filter == _filter) return;
    setState(() => _filter = filter);
    _fade.forward(from: 0);
    if (!_feeds.containsKey(filter) && !_failed.contains(filter)) {
      _load(filter);
    }
  }

  /// A second press on Home: back to All.
  void _reset() => _select(HomeFilter.all);

  Future<void> _refresh() => _load(_filter);

  /// Back to the skeleton while the failed filter loads again.
  void _retry() {
    setState(() => _failed.remove(_filter));
    _load(_filter);
  }

  List<MediaItem> _continueWatching(BuildContext context) {
    final recent = context.watch<RecentProvider?>();
    if (recent == null) return const <MediaItem>[];
    return continueWatchingItems(
      movies: recent.movies,
      episodes: recent.episodes,
      upNext: recent.upNext,
      filter: _filter,
    );
  }

  /// The hero's titles for the current filter, chosen once.
  List<HomeHero> _heroesFor(HomeFeed feed, List<MediaItem> continueWatching) =>
      _heroes.putIfAbsent(
        _filter,
        () => chooseHomeHeroes(
          filter: _filter,
          feed: feed,
          continueWatching: continueWatching,
          now: widget.now?.call(),
        ),
      );

  void _onHeroShown(HomeHero hero) {
    _shownHero = hero.item;
    _tint.value = _tints[hero.item.stableId];
    _findTint(hero.item);
  }

  void _findTint(MediaItem item) {
    final findTint = widget.findTint;
    final key = item.stableId;
    if (findTint == null || _tints.containsKey(key)) return;
    _tints[key] = null;
    // Called as the hero turns, outside build.
    final url = tmdbImageUrl(
      context,
      item.posterPath ?? item.backdropPath,
      size: 'w185/',
      listen: false,
    );
    if (url == null) return;
    findTint(url).then((color) {
      if (!mounted || color == null) return;
      _tints[key] = color;
      if (_shownHero?.stableId == key) _tint.value = color;
    }, onError: (Object _) {});
  }

  MediaCollection _translated(
    MediaCollection collection,
    String kicker, {
    String? adPlacement,
  }) =>
      MediaCollection(
        id: collection.id,
        title: collection.title,
        kicker: kicker.toUpperCase(),
        logoAsset: collection.logoAsset,
        adPlacement: adPlacement ?? collection.adPlacement,
        loadPage: collection.loadPage,
      );

  Future<void> _openCollection(MediaCollection collection) =>
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => CollectionScreen(collection: collection),
        ),
      );

  /// A row's whole list, from its "See all".
  void _openList(MediaKind kind, HomeList list, String title) {
    final settings = context.read<SettingsProvider>();
    final dependencies = context.read<AppDependencyProvider>();
    final url = CatalogHomeFeedSource(
      settings: settings,
      dependencies: dependencies,
    ).urlFor(kind, list);
    if (url == null) return;
    _openCollection(
      const CatalogController().listCollection(
        id: 'home-${kind.name}-${list.name}',
        kind: kind,
        url: url,
        title: title,
        kicker: tr(kind == MediaKind.movie ? 'movies' : 'series').toUpperCase(),
        settings: settings,
        dependencies: dependencies,
        // The placements of the old Movies and Series list pages.
        adPlacement: kind == MediaKind.movie ? 'movie_list' : 'tv_list',
      ),
    );
  }

  /// A service's catalog: under All, its movies and its series under a
  /// switch, never mixed in one grid.
  void _openService(AppStreamingService service) {
    const catalog = CatalogController();
    final settings = context.read<SettingsProvider>();
    final dependencies = context.read<AppDependencyProvider>();
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => CollectionScreen.tabbed(
          tabs: <(String, MediaCollection)>[
            for (final kind in _filter.kinds)
              (
                tr(kind == MediaKind.movie ? 'movies' : 'series'),
                _translated(
                  catalog.serviceCollection(
                    kind: kind,
                    service: service,
                    settings: settings,
                    dependencies: dependencies,
                  ),
                  tr('streaming_services'),
                  // The placements of the old streaming service pages.
                  adPlacement: kind == MediaKind.movie
                      ? 'streaming_movies'
                      : 'streaming_tv',
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openCategories(HomeFeed? feed) async {
    final picked = await showGenreSheet(
      context,
      movieGenres: feed?.movieGenres ?? const <Genres>[],
      seriesGenres: feed?.seriesGenres ?? const <Genres>[],
    );
    if (picked == null || !mounted) return;
    final (kind, genre) = picked;
    await openGenreCollection(context, kind, genre);
  }

  List<String> _genreNames(HomeFeed feed, MediaItem item) {
    final genres =
        item.kind == MediaKind.movie ? feed.movieGenres : feed.seriesGenres;
    final names = <int, String>{
      for (final genre in genres)
        if (genre.genreID != null && genre.genreName != null)
          genre.genreID!: genre.genreName!,
    };
    return item.genreIds
        .map((id) => names[id])
        .whereType<String>()
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final feed = _feeds[_filter];
    final continueWatching = _continueWatching(context);
    final heroes =
        feed == null ? const <HomeHero>[] : _heroesFor(feed, continueWatching);
    final media = MediaQuery.of(context);
    final gutter = AppSpace.gutter(context);
    final design = AppDesign.of(context);
    // A full-bleed hero runs under the header, which floats over it.
    final overlayHeader = design.hero == HeroStyle.fullBleed;
    final sidebar = DesktopSidebarScope.shown(context);
    final headerHeight = media.padding.top +
        _HomeHeader.barHeightFor(design.kind, sidebar: sidebar);
    final scroll = _tabs?.scrollController(MobileTab.home) ??
        (_ownScroll ??= ScrollController());

    final List<Widget> content;
    // Only a full-bleed hero may run under the floating header; any other
    // first row (Continue Watching when there is no hero, a notice, a
    // reordered layout) starts below it.
    var heroFirst = false;
    if (feed != null) {
      final rows = homeRows(
        context,
        filter: _filter,
        feed: feed,
        continueWatching: continueWatching,
        myList: MyList.items(context, filter: _filter),
        heroes: heroes,
        genresFor: (item) => _genreNames(feed, item),
        onHeroShown: _onHeroShown,
        loadCategory: _category,
        onOpenCategory: _openCategory,
        onOpenService: _openService,
        onOpenList: _openList,
      );
      heroFirst = rows.isNotEmpty && rows.first is HeroCarousel;
      content = <Widget>[
        SliverFadeTransition(
          opacity: _fade,
          sliver: SliverList.builder(
            itemCount: rows.length,
            itemBuilder: (context, index) => rows[index] is HomeOptionalRow
                ? rows[index]
                : Padding(
                    padding: EdgeInsets.only(
                      bottom: AppSpace.rowGap * design.rowGap,
                    ),
                    child: rows[index],
                  ),
          ),
        ),
      ];
    } else if (_failed.contains(_filter)) {
      content = <Widget>[
        SliverFillRemaining(
          hasScrollBody: false,
          child: EmptyState.error(
            message: TMDB_API_KEY.isEmpty
                ? 'Der Zugang zu den Filmdaten fehlt. Öffne Einstellungen → Filmdaten & Kataloge und richte TMDB ein.'
                : metadataFailureMessage(_failures[_filter],
                    fallback: tr('home_load_failed')),
            onRetry: _retry,
          ),
        ),
      ];
    } else {
      content = const <Widget>[SliverToBoxAdapter(child: HomeSkeleton())];
    }

    final header = _HomeHeaderDelegate(
      topInset: media.padding.top,
      palette: palette,
      design: design,
      sidebar: sidebar,
      reduceMotion: media.disableAnimations,
      chips: _chips(feed, design.kind),
      onLiveTv: _liveTvShown(context)
          ? () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(builder: (_) => const ChannelList()),
              )
          : null,
      onSearch: () => _tabs?.select(MobileTab.search),
      onDownloads: () => Navigator.of(context).push<void>(
        MaterialPageRoute<void>(builder: (_) => const DownloadsScreen()),
      ),
    );
    final page = Stack(
      children: <Widget>[
        // The design's own wash, behind everything.
        const Positioned.fill(child: DesignWash()),
        // The featured title's colour washes down from the top of the
        // page, behind everything.
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: headerHeight +
              HeroCard.heightFor(
                media.size.width,
                gutter,
                design,
                media.size.height,
              ),
          child: IgnorePointer(
            child: ValueListenableBuilder<Color?>(
              valueListenable: _tint,
              builder: (context, tint, _) => TweenAnimationBuilder<Color?>(
                tween: ColorTween(
                  end: tint == null || feed == null
                      ? (design.wash == null
                          ? palette.page
                          : palette.page.withValues(alpha: 0))
                      : Color.lerp(
                          palette.page,
                          tint,
                          palette.dark ? .42 : .24,
                        ),
                ),
                duration: const Duration(milliseconds: 700),
                builder: (context, color, _) => DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[
                        color ?? palette.page,
                        design.wash == null
                            ? palette.page
                            : palette.page.withValues(alpha: 0),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        RefreshIndicator(
          edgeOffset: headerHeight,
          color: palette.foreground,
          backgroundColor: palette.raisedSurface,
          onRefresh: _refresh,
          child: CustomScrollView(
            controller: scroll,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: <Widget>[
              if (overlayHeader && feed != null)
                SliverToBoxAdapter(
                  key: const ValueKey<String>('home-header-spacer'),
                  child: SizedBox(
                    height: heroFirst ? 0 : header.maxExtent + AppSpace.md,
                  ),
                )
              else ...<Widget>[
                SliverPersistentHeader(pinned: true, delegate: header),
                const SliverToBoxAdapter(child: SizedBox(height: AppSpace.md)),
              ],
              ...content,
              SliverToBoxAdapter(
                child: SizedBox(height: media.padding.bottom + AppSpace.sm),
              ),
            ],
          ),
        ),
        if (overlayHeader && feed != null)
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: header.maxExtent,
            // The pad keeps focused rows clear of this floating header.
            child: PadObscure(
              child: AnimatedBuilder(
                animation: scroll,
                builder: (context, _) => header.build(
                  context,
                  scroll.hasClients
                      ? scroll.offset.clamp(0, 400).toDouble()
                      : 0,
                  false,
                ),
              ),
            ),
          ),
      ],
    );

    final logos = _logos;
    return ColoredBox(
      color: palette.page,
      child: logos == null ? page : TitleLogoScope(logos: logos, child: page),
    );
  }

  bool _liveTvShown(BuildContext context) {
    final layout = Provider.of<AddonStore?>(context)?.layout;
    return (context.watch<AppDependencyProvider?>()?.displayLiveTV ?? false) &&
        !(layout?.hides(HiddenFeatures.liveTvChip) ?? false);
  }

  /// Home's filters in [kind]'s words: the app's All · Movies · Series ·
  /// Live TV · Categories; the Netflix style's Shows · Movies · Categories,
  /// which turn into ⓧ · Movies · Categories once one is chosen; the Prime
  /// Video style's All · Movies · TV shows text tabs. The Apple TV and
  /// Disney+ styles have none on Home, as in their apps.
  List<FilterChipSpec> _chips(HomeFeed? feed, DesignKind kind) {
    final layout = Provider.of<AddonStore?>(context)?.layout;
    final showLiveTv = _liveTvShown(context);
    final categories = !(layout?.hides(HiddenFeatures.categoriesChip) ?? false);
    if (kind == DesignKind.apple || kind == DesignKind.disney) {
      return const <FilterChipSpec>[];
    }
    final liveTv = FilterChipSpec(
      label: tr('live_tv'),
      icon: PhosphorIcons.broadcast(),
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute<void>(builder: (_) => const ChannelList()),
      ),
    );
    final categoriesChip = FilterChipSpec(
      label: kind == DesignKind.netflix && _filter != HomeFilter.all
          ? tx('All categories')
          : tr('categories'),
      dropdown: true,
      onTap: () => _openCategories(feed),
    );
    if (kind == DesignKind.netflix) {
      final series = FilterChipSpec(
        label: tx('Shows'),
        selected: _filter == HomeFilter.series,
        onTap: () => _select(HomeFilter.series),
      );
      final movies = FilterChipSpec(
        label: tr('movies'),
        selected: _filter == HomeFilter.movies,
        onTap: () => _select(HomeFilter.movies),
      );
      return <FilterChipSpec>[
        if (_filter == HomeFilter.all) ...<FilterChipSpec>[
          series,
          movies,
        ] else ...<FilterChipSpec>[
          FilterChipSpec(
            label: tr('clear'),
            icon: PhosphorIcons.x(),
            iconOnly: true,
            onTap: () => _select(HomeFilter.all),
          ),
          _filter == HomeFilter.movies ? movies : series,
        ],
        if (categories) categoriesChip,
        if (showLiveTv && _filter == HomeFilter.all) liveTv,
      ];
    }
    return <FilterChipSpec>[
      FilterChipSpec(
        label: tr('filter_all'),
        selected: _filter == HomeFilter.all,
        onTap: () => _select(HomeFilter.all),
      ),
      FilterChipSpec(
        label: tr('movies'),
        selected: _filter == HomeFilter.movies,
        onTap: () => _select(HomeFilter.movies),
      ),
      FilterChipSpec(
        label: kind == DesignKind.prime ? tx('TV shows') : tr('series'),
        selected: _filter == HomeFilter.series,
        onTap: () => _select(HomeFilter.series),
      ),
      if (showLiveTv) liveTv,
      if (categories) categoriesChip,
    ];
  }
}

/// Home's top, in the design's shape. It sits clear over the featured
/// title's wash and takes on the page colour once the page scrolls under
/// it (solid, not frosted: a blur re-filters every scrolled frame).
///
/// - Classic: logo, Downloads, Search, then the filter pills.
/// - Netflix style: the mark alone, Downloads and Search; outlined pills
///   under it that fold away as the page scrolls down.
/// - Prime Video style: the wordmark and Search, then text tabs with an
///   underline.
/// - Apple TV style: floats over the full-bleed hero with only Downloads;
///   a small centred "Home" fades in once the hero is passed.
/// - Disney+ style: the wordmark centred, Downloads at the end.
class _HomeHeaderDelegate extends SliverPersistentHeaderDelegate {
  _HomeHeaderDelegate({
    required this.topInset,
    required this.palette,
    required this.design,
    required this.reduceMotion,
    required this.chips,
    required this.onSearch,
    required this.onDownloads,
    this.sidebar = false,
    this.onLiveTv,
  });

  final double topInset;
  final AppPalette palette;
  final AppDesign design;

  /// Beside the PC sidebar: one toolbar row, no wordmark.
  final bool sidebar;
  final bool reduceMotion;
  final List<FilterChipSpec> chips;
  final VoidCallback onSearch;
  final VoidCallback onDownloads;
  final VoidCallback? onLiveTv;

  /// Scrolled this far, the bar is fully solid.
  static const _solidAfter = 80.0;

  DesignKind get _kind => design.kind;

  @override
  double get maxExtent =>
      topInset + _HomeHeader.barHeightFor(_kind, sidebar: sidebar);

  /// The Netflix style folds its pills away; the others keep their height.
  @override
  double get minExtent => _kind == DesignKind.netflix && !sidebar
      ? topInset + _HomeHeader.appBarHeight
      : maxExtent;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    // Over the Apple TV style's full-bleed hero the bar stays clear until
    // the hero is mostly passed.
    final solid = _kind == DesignKind.apple
        ? ((shrinkOffset - 220) / 100).clamp(0.0, 1.0)
        : (shrinkOffset / _solidAfter).clamp(0.0, 1.0);
    final fold = maxExtent == minExtent
        ? 0.0
        : (shrinkOffset / (maxExtent - minExtent)).clamp(0.0, 1.0);
    final header = _HomeHeader(
      topInset: topInset,
      kind: _kind,
      sidebar: sidebar,
      chips: chips,
      fold: fold,
      solid: solid,
      onSearch: onSearch,
      onDownloads: onDownloads,
      onLiveTv: onLiveTv,
    );
    final Color base = switch (_kind) {
      DesignKind.netflix =>
        palette.dark ? const Color(0xFF141414) : palette.page,
      DesignKind.prime => palette.dark ? const Color(0xFF0F171E) : palette.page,
      DesignKind.disney =>
        palette.dark ? const Color(0xFF13151E) : palette.page,
      _ => palette.page,
    };
    return Stack(
      key: const ValueKey<String>('home-header'),
      fit: StackFit.expand,
      children: <Widget>[
        ColoredBox(
          color: base.withValues(alpha: solid * (reduceMotion ? 1 : .96)),
        ),
        if (_kind == DesignKind.apple && solid > 0)
          Align(
            alignment: Alignment.bottomCenter,
            child: Divider(
              height: .5,
              thickness: .5,
              color: palette.hairline.withValues(alpha: .12 * solid),
            ),
          ),
        header,
      ],
    );
  }

  @override
  bool shouldRebuild(_HomeHeaderDelegate oldDelegate) =>
      topInset != oldDelegate.topInset ||
      !identical(palette, oldDelegate.palette) ||
      design != oldDelegate.design ||
      sidebar != oldDelegate.sidebar ||
      reduceMotion != oldDelegate.reduceMotion ||
      (onLiveTv == null) != (oldDelegate.onLiveTv == null) ||
      chips != oldDelegate.chips;
}

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({
    required this.topInset,
    required this.kind,
    required this.chips,
    required this.onSearch,
    required this.onDownloads,
    this.onLiveTv,
    this.sidebar = false,
    this.fold = 0,
    this.solid = 0,
  });

  final double topInset;
  final DesignKind kind;

  /// Beside the PC sidebar, which already shows the brand: the filters sit
  /// in the bar itself, where the wordmark would be.
  final bool sidebar;
  final List<FilterChipSpec> chips;
  final VoidCallback onSearch;
  final VoidCallback onDownloads;
  final VoidCallback? onLiveTv;

  /// How far the Netflix-style pills have folded away, 0 to 1.
  final double fold;

  /// How solid the bar is, 0 to 1 (the Apple TV style's title fades in).
  final double solid;

  static const appBarHeight = 52.0;
  static const _textTabs = 44.0;

  /// The header's height under the status bar in [kind].
  static double barHeightFor(DesignKind kind, {bool sidebar = false}) => sidebar
      ? appBarHeight + 8
      : switch (kind) {
          DesignKind.classic => appBarHeight + FilterChips.height + 12,
          DesignKind.netflix => appBarHeight + FilterChips.height + 8,
          DesignKind.prime => appBarHeight + _textTabs,
          DesignKind.apple || DesignKind.disney => appBarHeight,
        };

  Widget _wordmark(BuildContext context, {bool mark = true, double size = 20}) {
    final palette = AppPalette.of(context);
    return Semantics(
      header: true,
      label: tx('AZonne'),
      excludeSemantics: true,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (mark) ...<Widget>[
            AppLogo(
              fallbackAsset: 'assets/images/fq_mark.svg',
              height: size + 6,
              pro: false,
              fallbackColor: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(width: 8),
          ],
          // A logo, so it keeps its size at any text size, and gives way
          // only if the bar runs out of room.
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    tx('AZONNE'),
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      color: palette.foreground,
                      fontFamily: 'FigtreeBlack',
                      fontSize: size,
                      height: 1,
                      letterSpacing: 1.2,
                    ),
                  ),
                  const SizedBox(width: 6),
                  ProBadge(height: size - 3),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    final hidesDownloads = Provider.of<AddonStore?>(
          context,
        )?.layout.hides(HiddenFeatures.downloadsButton) ??
        false;
    Widget action(IconData icon, String tip, VoidCallback onTap) => IconButton(
          tooltip: tip,
          color: palette.foreground,
          onPressed: onTap,
          icon: Icon(icon, size: 24),
        );
    final downloads = hidesDownloads
        ? null
        : action(PhosphorIcons.downloadSimple(), tr('downloads'), onDownloads);
    final search = action(
      PhosphorIcons.magnifyingGlass(),
      tr('search'),
      onSearch,
    );
    final liveTv = onLiveTv == null
        ? null
        : action(PhosphorIcons.broadcast(), tr('live_tv'), onLiveTv!);

    final Widget bar = sidebar
        ? Row(
            children: <Widget>[
              Expanded(
                child: switch (kind) {
                  DesignKind.apple ||
                  DesignKind.disney =>
                    const SizedBox.shrink(),
                  DesignKind.prime => _TextTabs(chips: chips, inline: true),
                  _ => Align(
                      alignment: AlignmentDirectional.centerStart,
                      child:
                          FilterChips(chips: chips, padding: EdgeInsets.zero),
                    ),
                },
              ),
              if (liveTv != null &&
                  (kind == DesignKind.apple || kind == DesignKind.disney))
                liveTv,
              if (isDesktop) const DesktopModeButton(),
              if (downloads != null) downloads,
              search,
            ],
          )
        : switch (kind) {
            DesignKind.apple => Stack(
                alignment: Alignment.center,
                children: <Widget>[
                  Opacity(
                    opacity: solid,
                    child: Text(
                      tr('home'),
                      style: AppType.body.copyWith(
                        fontFamily: AppType.semiBold,
                        fontSize: 17,
                        color: palette.foreground,
                      ),
                    ),
                  ),
                  Row(
                    children: <Widget>[
                      const Spacer(),
                      if (liveTv != null) liveTv,
                      if (downloads != null) downloads,
                    ],
                  ),
                ],
              ),
            DesignKind.disney => Stack(
                alignment: Alignment.center,
                children: <Widget>[
                  _wordmark(context, mark: false, size: 18),
                  Row(
                    children: <Widget>[
                      if (liveTv != null) liveTv,
                      const Spacer(),
                      if (downloads != null) downloads,
                    ],
                  ),
                ],
              ),
            DesignKind.netflix => Row(
                children: <Widget>[
                  const AppLogo(
                    fallbackAsset: 'assets/images/fq_mark.svg',
                    height: 30,
                    pro: false,
                    fallbackColor: Color(0xFFE50914),
                  ),
                  const Spacer(),
                  if (downloads != null) downloads,
                  search,
                ],
              ),
            _ => Row(
                children: <Widget>[
                  Flexible(fit: FlexFit.tight, child: _wordmark(context)),
                  const Spacer(),
                  if (downloads != null) downloads,
                  // Search last, at the bar's far end.
                  search,
                ],
              ),
          };

    final Widget? filters = sidebar
        ? null
        : switch (kind) {
            DesignKind.apple || DesignKind.disney => null,
            DesignKind.prime => _TextTabs(chips: chips),
            _ => FilterChips(chips: chips),
          };
    return Padding(
      padding: EdgeInsets.only(top: topInset),
      child: ClipRect(
        child: Column(
          children: <Widget>[
            SizedBox(
              height: sidebar ? appBarHeight + 8 : appBarHeight,
              child: Padding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  gutter,
                  0,
                  gutter - 8,
                  0,
                ),
                child: bar,
              ),
            ),
            if (filters != null)
              Expanded(
                child: Opacity(
                  opacity: (1 - fold * 1.6).clamp(0.0, 1.0),
                  child: OverflowBox(
                    alignment: Alignment.topCenter,
                    minHeight: 0,
                    maxHeight: barHeightFor(kind) - appBarHeight,
                    child: filters,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The Prime Video style's filters: words across the top, the chosen one
/// in white with a bar under it.
class _TextTabs extends StatelessWidget {
  const _TextTabs({required this.chips, this.inline = false});

  final List<FilterChipSpec> chips;

  /// Inside the bar's own padding (beside the PC sidebar).
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return SizedBox(
      height: _HomeHeader._textTabs,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: inline ? 0 : gutter - 8),
        children: <Widget>[
          for (final chip in chips)
            Semantics(
              button: true,
              selected: chip.selected,
              child: InkWell(
                onTap: chip.onTap,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: <Widget>[
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            chip.label,
                            style: TextStyle(
                              fontFamily: chip.selected
                                  ? AppType.bold
                                  : AppType.semiBold,
                              fontSize: 15,
                              color: chip.selected
                                  ? palette.foreground
                                  : palette.mutedText,
                            ),
                          ),
                          if (chip.dropdown) ...<Widget>[
                            const SizedBox(width: 3),
                            Icon(
                              PhosphorIcons.caretDown(),
                              size: 13,
                              color: palette.mutedText,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 8),
                      AnimatedContainer(
                        duration: const Duration(milliseconds: 180),
                        height: 3,
                        width: chip.selected ? 28 : 0,
                        decoration: BoxDecoration(
                          color: palette.foreground,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(height: 4),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The upcoming row's badge: its release date, "MAY 3", in the app's
/// language where the date formats for it are loaded.
String? _releaseBadge(BuildContext context, MediaItem item) {
  final date = DateTime.tryParse(item.releaseDate ?? '');
  if (date == null) return null;
  final locale = Localizations.maybeLocaleOf(context)?.toLanguageTag();
  try {
    return DateFormat.MMMd(locale).format(date).toUpperCase();
  } catch (_) {
    return DateFormat.MMMd().format(date).toUpperCase();
  }
}

/// Home's rows for a loaded feed, top to bottom: the hero, then what to
/// watch next. Under All each chart comes as a pair, movies then series, so
/// no catalogue row mixes the two; only the viewer's own rows (Continue
/// Watching, My List) hold both. Three ads are spread down the page: a
/// banner directly under the hero, a medium rectangle after Trending (the
/// size advertisers bid on most) and a banner before the genre rows. Each
/// Home tab reports its own placement ids (`home_all_*`, `home_movies_*`,
/// `home_series_*`), shared by the remote banner placement catalog.
@visibleForTesting
List<Widget> homeRows(
  BuildContext context, {
  required HomeFilter filter,
  required HomeFeed feed,
  required List<MediaItem> continueWatching,
  required List<MediaItem> myList,
  required List<HomeHero> heroes,
  required List<String> Function(MediaItem item) genresFor,
  required ValueChanged<HomeHero> onHeroShown,
  required Future<List<MediaItem>> Function(HomeCategory category) loadCategory,
  required ValueChanged<HomeCategory> onOpenCategory,
  required ValueChanged<AppStreamingService> onOpenService,
  required void Function(MediaKind kind, HomeList list, String title)
      onOpenList,
}) {
  final kinds = filter.kinds;
  final both = kinds.length > 1;
  String titled(MediaKind kind, String movies, String series) =>
      tr(kind == MediaKind.movie ? movies : series);

  // The rows that share the first screens; keep them from repeating the
  // same few titles.
  final lead = limitRepeats(<List<MediaItem>>[
    continueWatching,
    for (final kind in kinds) feed.of(kind).topTen,
    for (final kind in kinds) feed.of(kind).trending,
    myList,
    for (final kind in kinds) feed.of(kind).newReleases,
  ]);
  var next = 0;
  List<MediaItem> take() => lead[next++];
  final shownContinue = take();
  final topTen = <MediaKind, List<MediaItem>>{for (final k in kinds) k: take()};
  final trending = <MediaKind, List<MediaItem>>{
    for (final k in kinds) k: take(),
  };
  final shownMyList = take();
  final newReleases = <MediaKind, List<MediaItem>>{
    for (final k in kinds) k: take(),
  };

  PosterRow listRow(
    MediaKind kind,
    HomeList list,
    String title,
    List<MediaItem> items, {
    String? Function(MediaItem item) badgeFor = recencyBadge,
  }) =>
      PosterRow(
        title: title,
        items: items,
        badgeFor: badgeFor,
        onSeeAll: () => onOpenList(kind, list, title),
      );

  final entries = <(String, Widget)>[
    // The update notice is a fixed Home slot above these feed rows.
    if (heroes.isNotEmpty)
      (
        HomeRowIds.hero,
        HeroCarousel(
          key: ValueKey<HomeFilter>(filter),
          heroes: heroes,
          genresFor: genresFor,
          onShown: onHeroShown,
        ),
      ),
    if (isDesktop &&
        {
          DesignKind.disney,
          DesignKind.prime,
        }.contains(AppDesign.of(context).kind))
      (
        HomeRowIds.streamingServices,
        StreamingProviderHub(
          key: const ValueKey('provider-hub'),
          onOpen: onOpenService,
        ),
      ),
    // Directly below the hero.
    if (shownContinue.isNotEmpty)
      (
        HomeRowIds.continueWatching,
        ContinueRow(title: tr('continue_watching'), items: shownContinue),
      ),
    // 4.8.0: "On this PC" (PC only; empty and gapless otherwise). It rides
    // with the continue-watching slot of the layout.
    if (isDesktop)
      (
        HomeRowIds.continueWatching,
        HomeOptionalRow(child: LocalHomeRow(filter: filter)),
      ),
    for (final kind in kinds)
      if (topTen[kind]!.isNotEmpty)
        (
          HomeRowIds.topTen,
          TopTenRow(
            title: titled(kind, 'top_10_movies_today', 'top_10_series_today'),
            items: topTen[kind]!,
          ),
        ),
    for (final kind in kinds)
      if (trending[kind]!.isNotEmpty)
        (
          HomeRowIds.trending,
          listRow(
            kind,
            HomeList.trendingWeek,
            titled(kind, 'trending_movies_week', 'trending_series_week'),
            trending[kind]!,
          ),
        ),
    (HomeRowIds.addonRows, const SizedBox.shrink()),
    if (shownMyList.isNotEmpty)
      (
        HomeRowIds.myList,
        PosterRow(
          title: tr('my_list'),
          items: shownMyList,
          onSeeAll: () => Navigator.of(context).push<void>(
            MaterialPageRoute<void>(builder: (_) => const BookmarkScreen()),
          ),
        ),
      ),
    for (final kind in kinds)
      if (newReleases[kind]!.isNotEmpty)
        (
          HomeRowIds.newReleases,
          listRow(
            kind,
            HomeList.newReleases,
            titled(kind, 'new_movies', 'new_episodes'),
            newReleases[kind]!,
            // The row's title already says the episodes are new.
            badgeFor: (item) =>
                kind == MediaKind.series ? null : recencyBadge(item),
          ),
        ),
    for (final kind in kinds)
      if (feed.of(kind).popular.isNotEmpty)
        (
          HomeRowIds.popular,
          listRow(
            kind,
            HomeList.popular,
            titled(kind, 'popular_movies', 'popular_series'),
            feed.of(kind).popular,
          ),
        ),
    for (final kind in kinds)
      for (final shelf in feed.of(kind).serviceShelves)
        (
          HomeRowIds.serviceShelves,
          PosterRow(
            title: tr(
              kind == MediaKind.movie
                  ? 'popular_movies_on'
                  : 'popular_series_on',
              namedArgs: <String, String>{'service': shelf.service.name},
            ),
            items: shelf.items,
            onSeeAll: () => onOpenService(shelf.service),
          ),
        ),
    if (!(isDesktop &&
        {
          DesignKind.disney,
          DesignKind.prime,
        }.contains(AppDesign.of(context).kind)))
      (
        HomeRowIds.streamingServices,
        ServiceRow(
          title: tr('streaming_services'),
          services: appStreamingServices,
          onOpen: onOpenService,
        ),
      ),
    for (final kind in kinds)
      if (feed.of(kind).topRated.isNotEmpty)
        (
          HomeRowIds.topRated,
          listRow(
            kind,
            HomeList.topRated,
            titled(kind, 'top_rated_movies', 'top_rated_series'),
            feed.of(kind).topRated,
          ),
        ),
    if (feed.of(MediaKind.movie).upcoming.isNotEmpty)
      (
        HomeRowIds.upcoming,
        listRow(
          MediaKind.movie,
          HomeList.upcoming,
          tr('upcoming_movies'),
          feed.of(MediaKind.movie).upcoming,
          badgeFor: (item) => _releaseBadge(context, item),
        ),
      ),
    // AZonne's categorized feed: a few genres at random, each laid out its
    // own way, labelled with its kind where both are on show.
    for (final category in feed.categories)
      (
        HomeRowIds.categories,
        CategorySection(
          key: ValueKey<String>(
            'category-${category.kind.name}-${category.genre.genreID}',
          ),
          category: category,
          kicker: both ? titled(category.kind, 'movies', 'series') : null,
          load: () => loadCategory(category),
          onSeeAll: () => onOpenCategory(category),
        ),
      ),
  ];
  return arrangeHomeRows(context, entries, filter);
}

/// Puts Home's rows in the order the layout add-ons ask for, drops hidden
/// rows and ads, and adds the add-on catalog rows (at `addon_rows` unless
/// the layout places them).
List<Widget> arrangeHomeRows(
  BuildContext context,
  List<(String, Widget)> entries,
  HomeFilter filter,
) {
  final store = Provider.of<AddonStore?>(context);
  if (store == null) {
    return <Widget>[
      for (final (group, w) in entries)
        if (group != HomeRowIds.addonRows) w,
    ];
  }
  final layout = store.layout;
  final types = switch (filter) {
    HomeFilter.all => null,
    HomeFilter.movies => const <String>{'movie'},
    HomeFilter.series => const <String>{'series'},
  };
  final refs = <String, AddonCatalogRef>{
    for (final ref in store.catalogs(types: types)) ref.rowId: ref,
  };
  final available = <String>[];
  for (final (group, _) in entries) {
    if (group == HomeRowIds.addonRows) {
      available.addAll(refs.keys);
    } else if (!available.contains(group)) {
      available.add(group);
    }
  }
  final out = <Widget>[];
  for (final id in layout.apply(available)) {
    final ref = refs[id];
    if (ref != null) {
      out.add(
        HomeOptionalRow(
          key: ValueKey<String>('${ref.addon.key}|$id'),
          child: AddonCatalogRow(ref: ref),
        ),
      );
      continue;
    }
    for (final (group, widget) in entries) {
      if (group != id) continue;
      out.add(widget);
    }
  }
  return out;
}

/// A row that may have nothing to show (an ad, the update notice): the gap
/// under it appears only when it does.
class HomeOptionalRow extends StatelessWidget {
  const HomeOptionalRow({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      _GapBelowIfShown(gap: AppSpace.rowGap, child: child);
}

/// Puts [gap] under [child] only when the child takes up room, so an ad slot
/// with no ad leaves no hole between rows.
class _GapBelowIfShown extends SingleChildRenderObjectWidget {
  const _GapBelowIfShown({required this.gap, super.child});

  final double gap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderGapBelowIfShown(gap);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderGapBelowIfShown renderObject,
  ) =>
      renderObject.gap = gap;
}

class _RenderGapBelowIfShown extends RenderShiftedBox {
  _RenderGapBelowIfShown(this._gap) : super(null);

  double _gap;
  set gap(double value) {
    if (value == _gap) return;
    _gap = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    final child = this.child;
    if (child == null) {
      size = constraints.constrain(Size.zero);
      return;
    }
    child.layout(constraints.loosen(), parentUsesSize: true);
    (child.parentData! as BoxParentData).offset = Offset.zero;
    final height = child.size.height;
    size = constraints.constrain(
      Size(child.size.width, height > 0 ? height + _gap : 0),
    );
  }
}
