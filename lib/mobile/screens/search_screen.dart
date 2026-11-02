import '../../l10n/content_language.dart';
import '../../desktop/platform.dart';
import '../../desktop/experience/desktop_experience.dart';
import '../../ratings/rating_strip.dart';
import '../../l10n/tx.dart';
import 'package:flixquest/design/design_cards.dart';
import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import '../../addons/addon_runtime.dart';
import '../../addons/ui/addon_widgets.dart';
import '../../widgets/playback_action.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../catalog/catalog_controller.dart';
import '../../catalog/media_item.dart';
import '../../catalog/media_search.dart';
import '../../constants/app_constants.dart';
import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../design/skeleton.dart';
import '../../models/genres.dart';
import '../../models/person.dart';
import '../../preferences/setting_preferences.dart';
import '../../provider/app_dependency_provider.dart';
import '../../provider/settings_provider.dart';
import '../../screens/person/searchedperson.dart';
import '../app/mobile_tabs.dart';
import '../collections.dart';
import '../playback.dart';
import 'discover_screen.dart';
import '../widgets/category_section.dart';
import '../widgets/filter_chips.dart';
import '../widgets/media_art.dart';
import '../widgets/page_kit.dart';
import '../widgets/pill_button.dart';
import '../widgets/poster_card.dart';
import '../widgets/section_header.dart';
import '../widgets/title_sheet.dart';
import 'package:flixquest/perf/settled_future.dart';

/// Which kinds of result Search shows.
enum SearchFilter { all, movies, series, people }

/// The Search tab: a field at the top; recent and top searches, genres and
/// the filtered browser before anything is typed; every kind of result, each
/// in its own section, once something is.
///
/// A query goes out once typing pauses, and only an answer to the latest
/// query is shown; the previous results stay up while it's on its way. A
/// query is remembered only when it's submitted or one of its results
/// opened, not for every word on the way.
class SearchScreen extends StatefulWidget {
  const SearchScreen({
    this.source,
    this.loadSuggestions,
    this.preferences,
    this.openTitle,
    super.key,
  });

  /// Where results come from; TMDB by default.
  final SearchSource? source;

  /// Top searches and genres, before anything is typed.
  final Future<SearchSuggestions> Function()? loadSuggestions;

  /// Where recent searches are kept.
  final SettingsPreferences? preferences;

  /// Opens a result; its details page by default.
  final void Function(BuildContext context, MediaItem item)? openTitle;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen>
    with FollowsContentLanguage {
  final TextEditingController _query = TextEditingController();
  final FocusNode _field = FocusNode(debugLabel: 'Search field');
  late final SettingsPreferences _preferences =
      widget.preferences ?? SettingsPreferences();

  Timer? _debounce;

  /// Bumped for every query sent or abandoned; an answer carrying an older
  /// number is for a query the viewer has moved on from.
  int _generation = 0;
  SearchResults? _results;
  bool _searching = false;
  SearchFilter _filter = SearchFilter.all;
  List<String> _recents = const <String>[];
  Future<SearchSuggestions>? _suggestions;

  MobileTabController? _tabs;
  MobileTab? _lastTab;

  String get _text => _query.text.trim();

  @override
  void initState() {
    super.initState();
    _loadRecents();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final tabs = MobileTabScope.maybeOf(context);
    if (!identical(tabs, _tabs)) {
      _tabs?.removeListener(_onTab);
      _tabs?.removeResetListener(MobileTab.search, _clear);
      _tabs = tabs
        ?..addListener(_onTab)
        ..addResetListener(MobileTab.search, _clear);
      _lastTab = tabs?.current;
      // Built by the switch to this tab (it's built on first visit), so
      // that switch is one to answer.
      if (tabs != null &&
          tabs.current == MobileTab.search &&
          tabs.switches > 0) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _field.requestFocus();
        });
      }
    }
    _suggestions ??= widget.loadSuggestions?.call() ??
        const CatalogController().loadSearchSuggestions(
          settings: context.read<SettingsProvider>(),
          dependencies: context.read<AppDependencyProvider>(),
        );
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _tabs?.removeListener(_onTab);
    _tabs?.removeResetListener(MobileTab.search, _clear);
    _query.dispose();
    _field.dispose();
    super.dispose();
  }

  /// Arriving on the tab puts the cursor in the field; opening the app on it
  /// doesn't, so the keyboard doesn't cover the page at launch.
  void _onTab() {
    final current = _tabs?.current;
    if (current == MobileTab.search && _lastTab != MobileTab.search) {
      _field.requestFocus();
    } else if (current != MobileTab.search) {
      _field.unfocus();
    }
    _lastTab = current;
  }

  Future<void> _loadRecents() async {
    final recents = await _preferences.getRecentSearches();
    if (mounted) setState(() => _recents = recents);
  }

  Future<void> _remember(String query) async {
    if (!MediaSearch.searchable(query)) return;
    await _preferences.addRecentSearch(query.trim());
    await _loadRecents();
  }

  Future<void> _forget(String query) async {
    await _preferences.removeRecentSearch(query);
    await _loadRecents();
  }

  Future<void> _forgetAll() async {
    await _preferences.clearRecentSearches();
    await _loadRecents();
  }

  void _onChanged(String _) {
    _debounce?.cancel();
    final query = _text;
    if (!MediaSearch.searchable(query)) {
      _generation++;
      setState(() {
        _searching = false;
        if (query.isEmpty) _results = null;
      });
      return;
    }
    setState(() => _searching = true);
    _debounce = Timer(MediaSearch.debounce, () => _search(query));
  }

  void _onSubmitted(String _) {
    final query = _text;
    if (!MediaSearch.searchable(query)) return;
    _remember(query);
    // Searching now rather than waiting out the pause.
    if (_debounce?.isActive ?? false) {
      _debounce!.cancel();
      _search(query);
    }
  }

  Future<void> _search(String query) async {
    final generation = ++_generation;
    final source = widget.source ??
        TmdbSearchSource(
          settings: context.read<SettingsProvider>(),
          dependencies: context.read<AppDependencyProvider>(),
        );
    final results = await MediaSearch.run(source, query);
    if (!mounted || generation != _generation) return;
    setState(() {
      _results = results;
      _searching = false;
    });
  }

  /// 4.7.0 item L: suggestions and the results on show are asked for again
  /// in the new app language.
  @override
  void onContentLanguageChanged() {
    setState(() {
      _suggestions = widget.loadSuggestions?.call() ??
          const CatalogController().loadSearchSuggestions(
            settings: context.read<SettingsProvider>(),
            dependencies: context.read<AppDependencyProvider>(),
          );
    });
    final query = _text;
    if (_results != null && MediaSearch.searchable(query)) _search(query);
  }

  /// Puts [query] in the field and searches for it, as tapping a recent
  /// search does.
  void _fill(String query) {
    _query.text = query;
    _query.selection = TextSelection.collapsed(offset: query.length);
    _onChanged(query);
  }

  /// Back to how the tab started: nothing typed, the field closed.
  void _clear() {
    _debounce?.cancel();
    _generation++;
    _query.clear();
    _field.unfocus();
    setState(() {
      _results = null;
      _searching = false;
      _filter = SearchFilter.all;
    });
  }

  /// Opening a result remembers what found it.
  void _open(MediaItem item) {
    _remember(_text);
    (widget.openTitle ?? MobilePlayback.openDetails)(context, item);
  }

  void _openPerson(Person person) {
    _remember(_text);
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SearchedPersonDetailPage(
          person: person,
          heroId: 'search-person-${person.id}',
        ),
      ),
    );
  }

  /// Discover's tab where there is one; its page pushed over Search
  /// otherwise.
  void _openFilters() {
    final tabs = _tabs;
    if (tabs != null) return tabs.select(MobileTab.discover);
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const DiscoverScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final media = MediaQuery.of(context);
    final results = _results;
    final typed = MediaSearch.searchable(_text);
    final showResults = typed && results != null;

    final List<Widget> content;
    if (!typed) {
      content = _startSlivers(context);
    } else if (results == null) {
      // The first answer is on its way: its shape, pulsing.
      content = const <Widget>[
        SliverToBoxAdapter(child: _ResultsSkeleton()),
      ];
    } else if (results.isEmpty) {
      content = _noMatchSlivers(context, results.query);
    } else {
      content = _resultSlivers(context, results);
    }
    final addonSlivers = <Widget>[
      if (typed && addonStore.searchCatalogs().isNotEmpty)
        SliverToBoxAdapter(child: AddonSearchSection(query: _text)),
    ];

    return ColoredBox(
      color: palette.page,
      child: CustomScrollView(
        controller: _tabs?.scrollController(MobileTab.search),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: <Widget>[
          SliverPersistentHeader(
            pinned: true,
            delegate: _SearchHeaderDelegate(
              topInset: media.padding.top,
              palette: palette,
              largeTitle: switch (AppDesign.of(context).kind) {
                DesignKind.apple => tr('search'),
                DesignKind.prime => tx('Find'),
                _ => null,
              },
              chips: showResults && !results.isEmpty ? _chips() : null,
              field: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: AppSpace.gutter(context),
                ),
                child: SearchPill(
                  controller: _query,
                  focusNode: _field,
                  hint: _hint(context),
                  searching: _searching,
                  onChanged: _onChanged,
                  onSubmitted: _onSubmitted,
                  onClear: _field.requestFocus,
                ),
              ),
            ),
          ),
          ...content,
          ...addonSlivers,
          SliverToBoxAdapter(
            child: SizedBox(height: media.padding.bottom + AppSpace.xxl),
          ),
        ],
      ),
    );
  }

  /// The field's prompt in the design's words.
  String _hint(BuildContext context) => switch (AppDesign.of(context).kind) {
        DesignKind.netflix => tx('Search shows, movies, add-ons…'),
        DesignKind.prime => tx('Actors, titles, genres…'),
        DesignKind.apple => tx('Shows, Movies, People and More'),
        DesignKind.disney => tx('Search by title, character, or genre'),
        DesignKind.classic => tr('search_hint'),
      };

  List<FilterChipSpec> _chips() => <FilterChipSpec>[
        for (final (filter, label) in <(SearchFilter, String)>[
          (SearchFilter.all, tr('filter_all')),
          (SearchFilter.movies, tr('movies')),
          (SearchFilter.series, tr('series')),
          (SearchFilter.people, tr('people')),
        ])
          FilterChipSpec(
            label: label,
            selected: _filter == filter,
            onTap: () => setState(() => _filter = filter),
          ),
      ];

  // Before anything is typed.

  /// What Search shows before anything is typed, in the design's order:
  /// the app's recents, the filtered browser, top searches and genres; the
  /// Netflix style's one list of recommendations; the Prime Video, Apple TV
  /// and Disney+ styles' category tiles first.
  List<Widget> _startSlivers(BuildContext context) {
    final kind = AppDesign.of(context).kind;
    final recents = <Widget>[
      if (_recents.isNotEmpty)
        SliverToBoxAdapter(
          child: _RecentSearches(
            searches: _recents,
            onSearch: (query) {
              _fill(query);
              _remember(query);
            },
            onRemove: _forget,
            onClear: _forgetAll,
          ),
        ),
    ];
    if (kind == DesignKind.classic) {
      return <Widget>[
        ...recents,
        SliverToBoxAdapter(child: _BrowseWithFilters(onTap: _openFilters)),
        ..._suggestionSlivers(context, withGenres: true),
      ];
    }
    return <Widget>[
      ...recents,
      ..._suggestionSlivers(
        context,
        withGenres: kind != DesignKind.netflix,
        genresFirst: true,
      ),
      SliverToBoxAdapter(child: _BrowseWithFilters(onTap: _openFilters)),
    ];
  }

  List<Widget> _suggestionSlivers(
    BuildContext context, {
    required bool withGenres,
    bool genresFirst = false,
  }) {
    final kind = AppDesign.of(context).kind;
    final topTitle = switch (kind) {
      DesignKind.netflix => tx('Recommended TV shows & movies'),
      DesignKind.apple => tx('Top searches'),
      _ => tr('top_searches'),
    };
    return <Widget>[
      SliverToBoxAdapter(
        child: SettledFutureBuilder<SearchSuggestions>(
          future: _suggestions,
          builder: (context, snapshot) {
            final suggestions = snapshot.data ?? SearchSuggestions.empty;
            final top = <Widget>[
              if (suggestions.topSearches.isNotEmpty)
                _TopSearches(items: suggestions.topSearches, title: topTitle),
            ];
            final genres = <Widget>[
              if (withGenres) ...<Widget>[
                if (suggestions.movieGenres.isNotEmpty)
                  _GenreTiles(
                    title: kind == DesignKind.apple
                        ? tx('Browse movies')
                        : tr('movie_genres'),
                    kind: MediaKind.movie,
                    genres: suggestions.movieGenres,
                  ),
                if (suggestions.seriesGenres.isNotEmpty)
                  _GenreTiles(
                    title: kind == DesignKind.apple
                        ? tx('Browse TV shows')
                        : tr('series_genres'),
                    kind: MediaKind.series,
                    genres: suggestions.seriesGenres,
                  ),
              ],
            ];
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: genresFirst
                  ? <Widget>[...genres, ...top]
                  : <Widget>[...top, ...genres],
            );
          },
        ),
      ),
    ];
  }

  // Nothing found.

  List<Widget> _noMatchSlivers(BuildContext context, String query) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return <Widget>[
      SliverToBoxAdapter(
        child: SettledFutureBuilder<SearchSuggestions>(
          future: _suggestions,
          builder: (context, snapshot) {
            final suggestions = snapshot.data ?? SearchSuggestions.empty;
            final wanted = MediaSearch.normalize(query);
            // Genres whose names hold what was typed: "com" finds Comedy.
            final tries = <(MediaKind, Genres)>[
              for (final genre in suggestions.movieGenres)
                if (MediaSearch.normalize(genre.genreName!).contains(wanted))
                  (MediaKind.movie, genre),
              for (final genre in suggestions.seriesGenres)
                if (MediaSearch.normalize(genre.genreName!).contains(wanted))
                  (MediaKind.series, genre),
            ];
            return Padding(
              padding: EdgeInsets.fromLTRB(gutter, AppSpace.xl, gutter, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    tr(
                      'no_matches_for',
                      namedArgs: <String, String>{'query': query},
                    ),
                    style: AppType.sectionHeader.copyWith(
                      color: palette.foreground,
                    ),
                  ),
                  if (tries.isNotEmpty) ...<Widget>[
                    const SizedBox(height: AppSpace.md),
                    Text(
                      tr('try_searching'),
                      style: AppType.metadata.copyWith(
                        color: palette.mutedText,
                      ),
                    ),
                    const SizedBox(height: AppSpace.sm),
                    Wrap(
                      spacing: AppSpace.sm,
                      runSpacing: AppSpace.sm,
                      children: <Widget>[
                        for (final (kind, genre) in tries)
                          _Pill(
                            icon: PhosphorIcons.squaresFour(),
                            label: '${genre.genreName} · '
                                '${tr(kind == MediaKind.movie ? 'movies' : 'series')}',
                            onTap: () =>
                                openGenreCollection(context, kind, genre),
                          ),
                      ],
                    ),
                  ],
                  const SizedBox(height: AppSpace.xl),
                ],
              ),
            );
          },
        ),
      ),
      ..._suggestionSlivers(context, withGenres: false),
    ];
  }

  // Results.

  List<Widget> _resultSlivers(BuildContext context, SearchResults results) {
    final gutter = AppSpace.gutter(context);
    bool shows(SearchFilter filter) =>
        _filter == SearchFilter.all || _filter == filter;
    final top = results.topResult;

    Widget grid(List<MediaItem> items) => SliverPadding(
          padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.rowGap),
          sliver: SliverGrid.builder(
            gridDelegate: DesignCards.gridDelegate(context),
            itemCount: items.length,
            itemBuilder: (context, index) => LayoutBuilder(
              builder: (context, constraints) => DesignCards.card(
                context,
                items[index],
                width: constraints.maxWidth,
                onTap: () => _open(items[index]),
              ),
            ),
          ),
        );
    Widget header(String title) => SliverToBoxAdapter(
          child: SectionHeader(title: title),
        );

    final movies = results.movies;
    final series = results.series;
    final nothingHere = (_filter == SearchFilter.movies && movies.isEmpty) ||
        (_filter == SearchFilter.series && series.isEmpty) ||
        (_filter == SearchFilter.people && results.people.isEmpty);
    return <Widget>[
      const SliverToBoxAdapter(child: SizedBox(height: AppSpace.sm)),
      if (top != null && _filter == SearchFilter.all) ...<Widget>[
        header(tr('top_result')),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.rowGap),
            child: FeatureCard(item: top, onTap: () => _open(top)),
          ),
        ),
      ],
      if (shows(SearchFilter.movies) && movies.isNotEmpty) ...<Widget>[
        header(tr('movies')),
        grid(movies),
      ],
      if (shows(SearchFilter.series) && series.isNotEmpty) ...<Widget>[
        header(tr('series')),
        grid(series),
      ],
      if (shows(SearchFilter.people) && results.people.isNotEmpty) ...<Widget>[
        header(tr('people')),
        SliverToBoxAdapter(
          child: _People(people: results.people, onOpen: _openPerson),
        ),
      ],
      if (nothingHere)
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(gutter),
            child: Text(
              tr('no_matches_for', namedArgs: <String, String>{
                'query': results.query,
              }),
              style: AppType.body.copyWith(
                color: AppPalette.of(context).mutedText,
              ),
            ),
          ),
        ),
    ];
  }
}

/// The field, pinned, and the result filters under it once there are
/// results; it takes on the page colour so results pass cleanly beneath.
class _SearchHeaderDelegate extends SliverPersistentHeaderDelegate {
  _SearchHeaderDelegate({
    required this.topInset,
    required this.palette,
    required this.field,
    this.chips,
    this.largeTitle,
  });

  /// A large page title over the field (the Apple TV and Prime Video
  /// styles' "Search" and "Find").
  final String? largeTitle;
  static const _titleRow = 48.0;
  final double topInset;
  final AppPalette palette;
  final Widget field;
  final List<FilterChipSpec>? chips;

  static const _fieldRow = 64.0;
  static const _chipRow = FilterChips.height + 12;

  @override
  double get maxExtent =>
      topInset +
      (largeTitle == null ? 0 : _titleRow) +
      _fieldRow +
      (chips == null ? 0 : _chipRow);

  @override
  double get minExtent => maxExtent;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final chips = this.chips;
    return ColoredBox(
      color: palette.page,
      child: Padding(
        padding: EdgeInsets.only(top: topInset),
        child: Column(
          children: <Widget>[
            if (largeTitle != null)
              SizedBox(
                height: _titleRow,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                      horizontal: AppSpace.gutter(context)),
                  child: Align(
                    alignment: AlignmentDirectional.bottomStart,
                    child: Text(
                      largeTitle!,
                      maxLines: 1,
                      style:
                          AppType.pageTitle.copyWith(color: palette.foreground),
                    ),
                  ),
                ),
              ),
            SizedBox(height: _fieldRow, child: Center(child: field)),
            if (chips != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: FilterChips(chips: chips),
              ),
          ],
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(_SearchHeaderDelegate oldDelegate) => true;
}

/// Recent searches as chips: tap to search again, long press to forget one,
/// Clear to forget them all.
class _RecentSearches extends StatelessWidget {
  const _RecentSearches({
    required this.searches,
    required this.onSearch,
    required this.onRemove,
    required this.onClear,
  });

  final List<String> searches;
  final ValueChanged<String> onSearch;
  final ValueChanged<String> onRemove;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.sm, bottom: AppSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: EdgeInsetsDirectional.fromSTEB(gutter, 0, gutter - 8, 0),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    tr('recent_searches'),
                    style: AppType.sectionHeader.copyWith(
                      color: palette.foreground,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: onClear,
                  style: TextButton.styleFrom(
                    foregroundColor: palette.mutedText,
                  ),
                  child: Text(tr('clear')),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpace.xs),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            child: Wrap(
              spacing: AppSpace.sm,
              runSpacing: AppSpace.sm,
              children: <Widget>[
                for (final search in searches)
                  _Pill(
                    icon: PhosphorIcons.clockCounterClockwise(),
                    label: search,
                    onTap: () => onSearch(search),
                    onLongPress: () => onRemove(search),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A soft pill with an icon: a recent search, a genre to try.
class _Pill extends StatelessWidget {
  const _Pill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.onLongPress,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    return Material(
      color: palette.idleFill,
      borderRadius: BorderRadius.circular(AppRadii.chip),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        child: Padding(
          padding: EdgeInsets.symmetric(
              horizontal: tv ? 20 : 14, vertical: tv ? 16 : 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: tv ? 24 : 15, color: palette.mutedText),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.body.copyWith(
                      color: palette.foreground, fontSize: tv ? 22 : null),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BrowseWithFilters extends StatelessWidget {
  const _BrowseWithFilters({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.rowGap),
      child: Material(
        color: palette.surface,
        borderRadius: BorderRadius.circular(AppRadii.hero),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: <Widget>[
                Icon(
                  PhosphorIcons.slidersHorizontal(),
                  size: 24,
                  color: palette.foreground,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        tr('browse_with_filters'),
                        style: AppType.cardTitle.copyWith(
                          fontSize: 15,
                          color: palette.foreground,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        tr('browse_with_filters_hint'),
                        style: AppType.metadata.copyWith(
                          color: palette.mutedText,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Directionality.of(context) == TextDirection.rtl
                      ? PhosphorIcons.caretLeft()
                      : PhosphorIcons.caretRight(),
                  size: 18,
                  color: palette.mutedText,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Today's most watched as a list, each saying whether it's a movie or a
/// series; tap for details, the play mark to start it.
class _TopSearches extends StatelessWidget {
  const _TopSearches({required this.items, required this.title});

  final List<MediaItem> items;
  final String title;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    final canPlay = MobilePlayback.canPlay(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.rowGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SectionHeader(title: title),
          for (final row in _rows(context, items))
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (final (i, item) in row.indexed) ...<Widget>[
                  if (i > 0) const SizedBox(width: AppSpace.lg),
                  Expanded(
                      child: item == null
                          ? const SizedBox.shrink()
                          : _entry(context, item, gutter, palette, canPlay)),
                ],
              ],
            ),
        ],
      ),
    );
  }

  /// On wide windows the list flows into columns (one per ~560 px) instead
  /// of stretching each row across a 1440p or ultrawide screen.
  static List<List<MediaItem?>> _rows(
      BuildContext context, List<MediaItem> items) {
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    final width = MediaQuery.sizeOf(context).width;
    final columns =
        tv ? (width / 800).floor().clamp(1, 2) : searchColumnsFor(width);
    return <List<MediaItem?>>[
      for (var start = 0; start < items.length; start += columns)
        <MediaItem?>[
          for (var i = start; i < start + columns; i++)
            i < items.length ? items[i] : null,
        ],
    ];
  }

  Widget _entry(BuildContext context, MediaItem item, double gutter,
      AppPalette palette, bool canPlay) {
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    return InkWell(
      onTap: () => MobilePlayback.openDetails(context, item),
      onLongPress: () => showTitleSheet(context, item),
      onSecondaryTap: () => showTitleSheet(context, item),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: gutter, vertical: 5),
        child: Row(
          children: <Widget>[
            ClipRRect(
              borderRadius: BorderRadius.circular(AppRadii.card),
              child: SizedBox(
                width: tv ? 200 : 128,
                height: tv ? 112.5 : 72,
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    MediaArt(
                      item: item,
                      path: item.backdropPath ?? item.posterPath,
                      width: tv ? 200 : 128,
                      size: item.backdropPath == null ? null : ArtSize.still,
                      placeholder: MediaArt.darkPlaceholder,
                    ),
                    if (item.backdropPath != null)
                      PositionedDirectional(
                        bottom: 4,
                        end: 4,
                        child: RatingStrip(item: item, dense: true, max: 1),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: AppSpace.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.cardTitle.copyWith(
                      fontSize: tv ? 23 : null,
                      color: palette.foreground,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    mediaFacts(item),
                    style: AppType.metadata.copyWith(
                      fontSize: tv ? 18 : null,
                      color: palette.mutedText,
                    ),
                  ),
                ],
              ),
            ),
            if (canPlay)
              PlaybackAction(
                onStart: () => MobilePlayback.play(context, item),
                builder: (context, busy, start) => IconButton(
                  tooltip: tr('play'),
                  color: palette.foreground,
                  onPressed: busy ? null : start,
                  icon: busy
                      ? SizedBox.square(
                          dimension: 30,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: palette.foreground,
                          ),
                        )
                      : PlaybackIcon(PhosphorIcons.playCircle(), size: 30),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A kind's genres as tiles, two to a row on phones.
class _GenreTiles extends StatelessWidget {
  const _GenreTiles({
    required this.title,
    required this.kind,
    required this.genres,
  });

  final String title;
  final MediaKind kind;
  final List<Genres> genres;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    final gutter = AppSpace.gutter(context);
    final width = MediaQuery.sizeOf(context).width;
    final columns = width >= AppBreakpoints.tablet ? 4 : 2;
    final design = AppDesign.of(context).kind;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.rowGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SectionHeader(title: title),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            child: LayoutBuilder(
              builder: (context, constraints) {
                const spacing = 10.0;
                final tile =
                    (constraints.maxWidth - spacing * (columns - 1)) / columns;
                return Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: <Widget>[
                    for (final genre in genres)
                      if (design != DesignKind.classic)
                        _CategoryTile(
                          key: ValueKey<String>(
                              'genre-tile-${kind.name}-${genre.genreID}'),
                          width: tile,
                          label: genre.genreName ?? '',
                          seed: genre.genreID ?? 0,
                          onTap: () =>
                              openGenreCollection(context, kind, genre),
                        )
                      else
                        SizedBox(
                          width: tile,
                          height: tv ? 80 : 52,
                          child: Material(
                            color: palette.surface,
                            borderRadius: BorderRadius.circular(AppRadii.card),
                            clipBehavior: Clip.antiAlias,
                            child: InkWell(
                              onTap: () =>
                                  openGenreCollection(context, kind, genre),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                                child: Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: Text(
                                    genre.genreName ?? '',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppType.cardTitle.copyWith(
                                      fontSize: tv ? 22 : 15,
                                      color: palette.foreground,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// People who match, as round portraits with their names.
class _People extends StatelessWidget {
  const _People({required this.people, required this.onOpen});

  final List<Person> people;
  final ValueChanged<Person> onOpen;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    const size = 84.0;
    return SizedBox(
      height: size + 58,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter),
        itemCount: people.length,
        separatorBuilder: (_, __) => const SizedBox(width: 14),
        itemBuilder: (context, index) {
          final person = people[index];
          final url = tmdbImageUrl(context, person.profilePath, size: 'w185/');
          return Pressable(
            semanticLabel: person.name,
            onTap: () => onOpen(person),
            child: SizedBox(
              width: size,
              child: Column(
                children: <Widget>[
                  ClipOval(
                    child: Container(
                      width: size,
                      height: size,
                      color: palette.raisedSurface,
                      child: url == null
                          ? Icon(
                              PhosphorIcons.user(),
                              size: 34,
                              color: palette.mutedText,
                            )
                          : CachedNetworkImage(
                              cacheManager: cacheProp(),
                              imageUrl: url,
                              fit: BoxFit.cover,
                              memCacheWidth: (size *
                                      MediaQuery.devicePixelRatioOf(context))
                                  .round(),
                              errorWidget: (_, __, ___) => Icon(
                                PhosphorIcons.user(),
                                size: 34,
                                color: palette.mutedText,
                              ),
                            ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    person.name ?? '',
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.metadata.copyWith(
                      fontFamily: AppType.semiBold,
                      color: palette.foreground,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Results while the first answer comes: the top result's wide card, then
/// a grid of posters.
class _ResultsSkeleton extends StatelessWidget {
  const _ResultsSkeleton();

  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    final width = MediaQuery.sizeOf(context).width;
    final columns = width >= AppBreakpoints.tablet ? 5 : 3;
    final poster = (width - gutter * 2 - 10 * (columns - 1)) / columns;
    return SkeletonPulse(
      child: Padding(
        padding: EdgeInsets.fromLTRB(gutter, AppSpace.sm, gutter, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const SkeletonBlock.line(width: 110, height: 16),
            const SizedBox(height: AppSpace.md),
            AspectRatio(
              aspectRatio: 16 / 9,
              child: SkeletonBlock(width: width, radius: AppRadii.hero),
            ),
            const SizedBox(height: AppSpace.rowGap),
            const SkeletonBlock.line(width: 80, height: 16),
            const SizedBox(height: AppSpace.md),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: <Widget>[
                for (var i = 0; i < columns * 2; i++)
                  SkeletonBlock(
                    width: poster,
                    height: poster / PosterCard.aspectRatio,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A category as a coloured tile: the Apple TV style's rounded tiles with
/// the name at the bottom, the Disney+ style's glowing collection tiles
/// with the name centred, the Prime Video style's flat blocks.
class _CategoryTile extends StatelessWidget {
  const _CategoryTile({
    required this.width,
    required this.label,
    required this.seed,
    required this.onTap,
    super.key,
  });

  final double width;
  final String label;
  final int seed;
  final VoidCallback onTap;

  static const _apple = <(Color, Color)>[
    (Color(0xFF5E5CE6), Color(0xFF2C2A8C)),
    (Color(0xFFFF6B4A), Color(0xFF8C2A1A)),
    (Color(0xFF30B0C7), Color(0xFF125766)),
    (Color(0xFFBF5AF2), Color(0xFF5B1F7A)),
    (Color(0xFF34C759), Color(0xFF145E28)),
    (Color(0xFFFF9F0A), Color(0xFF8A4E00)),
  ];
  static const _disney = <(Color, Color)>[
    (Color(0xFF1F80E0), Color(0xFF0A2A5C)),
    (Color(0xFF3A3F9E), Color(0xFF151845)),
    (Color(0xFF0E7C86), Color(0xFF05343A)),
    (Color(0xFF7B2FBE), Color(0xFF2E0E4D)),
  ];
  static const _prime = <(Color, Color)>[
    (Color(0xFF232F3E), Color(0xFF1B2530)),
    (Color(0xFF00405D), Color(0xFF002A3D)),
    (Color(0xFF25313F), Color(0xFF1A232D)),
  ];

  @override
  Widget build(BuildContext context) {
    final kind = AppDesign.of(context).kind;
    final colors = switch (kind) {
      DesignKind.apple => _apple,
      DesignKind.disney => _disney,
      _ => _prime,
    };
    final (a, b) = colors[seed.abs() % colors.length];
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    final height = switch (kind) {
      DesignKind.apple => 92.0,
      DesignKind.disney => width * 9 / 16,
      _ => tv ? 80.0 : 60.0,
    };
    final radius = switch (kind) {
      DesignKind.apple => 12.0,
      DesignKind.disney => 8.0,
      _ => 6.0,
    };
    return SizedBox(
      width: width,
      height: height,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[a, b],
          ),
          border: kind == DesignKind.disney
              ? Border.all(color: const Color(0x33FFFFFF))
              : null,
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(radius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Align(
                alignment: switch (kind) {
                  DesignKind.apple => AlignmentDirectional.bottomStart,
                  DesignKind.disney => AlignmentDirectional.center,
                  _ => AlignmentDirectional.centerStart,
                },
                child: Text(
                  kind == DesignKind.disney ? label.toUpperCase() : label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: kind == DesignKind.disney
                      ? TextAlign.center
                      : TextAlign.start,
                  style: AppType.cardTitle.copyWith(
                    fontFamily: AppType.bold,
                    fontSize: tv ? 22 : (kind == DesignKind.apple ? 17 : 15),
                    letterSpacing: kind == DesignKind.disney ? 1.1 : null,
                    color: Colors.white,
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

/// Columns of the search list: one below [AppBreakpoints.wide], then one per
/// ~560 px, up to four on an ultrawide window.
@visibleForTesting
int searchColumnsFor(double width) =>
    width < AppBreakpoints.wide ? 1 : (width / 560).floor().clamp(1, 4);
