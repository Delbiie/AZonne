import '../../gamepad/pad_tap.dart';
import 'dart:async';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../catalog/catalog_controller.dart';
import '../../catalog/discover_query.dart';
import '../../catalog/media_item.dart';
import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../provider/app_dependency_provider.dart';
import '../../provider/settings_provider.dart';
import '../app/mobile_tabs.dart';
import '../../widgets/common_widgets.dart' show AppStreamingService;
import '../widgets/page_kit.dart';
import '../widgets/pill_button.dart';
import '../widgets/settings_kit.dart';
import 'collection_screen.dart';

part 'discover_design.dart';

/// Counts what a discover request would find; null when it can't tell.
typedef DiscoverCounter = Future<int?> Function(String url);

/// Browse with filters: AZonne's Discover for movies or series, laid out
/// as choices to tap rather than form controls, with a button that says how
/// many titles the choices find.
///
/// Each kind keeps its own choices, so switching between them and back
/// loses nothing; so does coming back from the results.
class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({this.openResults, this.countResults, super.key});

  /// Shows the results; the paged grid by default.
  final void Function(BuildContext context, MediaCollection results)?
      openResults;

  /// How many titles a request finds; TMDB's count by default.
  final DiscoverCounter? countResults;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  final Map<MediaKind, DiscoverQuery> _queries = <MediaKind, DiscoverQuery>{
    MediaKind.movie: DiscoverQuery(MediaKind.movie),
    MediaKind.series: DiscoverQuery(MediaKind.series),
  };
  MediaKind _kind = MediaKind.movie;

  /// What each set of choices finds, by request; kept so going back to a
  /// set of choices shows its count at once.
  final Map<String, int?> _counts = <String, int?>{};
  Timer? _countTimer;
  bool _started = false;

  DiscoverQuery get _query => _queries[_kind]!;

  String get _url {
    final settings = context.read<SettingsProvider>();
    return _query.url(settings.appLanguage, includeAdult: settings.isAdult);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _count();
    }
  }

  @override
  void dispose() {
    _countTimer?.cancel();
    super.dispose();
  }

  void _change(void Function(DiscoverQuery query) edit) {
    HapticFeedback.selectionClick();
    setState(() => edit(_query));
    _count();
  }

  void _toggle(Set<String> values, String value) => _change(
        (_) =>
            values.contains(value) ? values.remove(value) : values.add(value),
      );

  void _switchKind(MediaKind kind) {
    if (kind == _kind) return;
    HapticFeedback.selectionClick();
    setState(() => _kind = kind);
    _count();
  }

  /// Asks, once the choices settle, how many titles they find. Each answer
  /// is filed under its own request, so a late one can't label the wrong
  /// choices.
  void _count() {
    _countTimer?.cancel();
    final url = _url;
    if (_counts.containsKey(url)) return;
    final counter = widget.countResults ??
        (url) {
          final settings = context.read<SettingsProvider>();
          final dependencies = context.read<AppDependencyProvider>();
          return fetchDiscoverTotal(
            url,
            proxyEnabled: settings.enableProxy,
            proxyUrl: dependencies.tmdbProxy,
          );
        };
    _countTimer = Timer(const Duration(milliseconds: 450), () async {
      final count = await counter(url);
      if (mounted) setState(() => _counts[url] = count);
    });
  }

  void _showResults() {
    final query = _query;
    final movie = query.kind == MediaKind.movie;
    final results = const CatalogController().listCollection(
      id: 'discover-${query.kind.name}-${query.url('')}',
      kind: query.kind,
      url: _url,
      title: tr(movie ? 'discover_movies' : 'discover_tv_series'),
      kicker: tr('browse_with_filters').toUpperCase(),
      settings: context.read<SettingsProvider>(),
      dependencies: context.read<AppDependencyProvider>(),
      // The placements the old Discover results pages reported.
      adPlacement: movie ? 'discover_movies' : 'discover_tv',
    );
    final open = widget.openResults;
    if (open != null) return open(context, results);
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => CollectionScreen(collection: results),
      ),
    );
  }

  String _ratingsLabel(int threshold) => tr(
        'ratings_at_least',
        namedArgs: <String, String>{
          'n': NumberFormat.compact(
            locale: Localizations.maybeLocaleOf(context)?.toLanguageTag(),
          ).format(threshold),
        },
      );

  /// The choices made, each with a way to take it back.
  List<(String, VoidCallback)> _active(DiscoverQuery query) {
    String genreName(String id) => tr(
          query.genreOptions.firstWhere((genre) => genre.value == id).label,
        );
    String serviceName(String id) => DiscoverQuery.services
        .firstWhere((service) => service.value == id)
        .label;
    return <(String, VoidCallback)>[
      for (final id in query.genres)
        (genreName(id), () => _toggle(query.genres, id)),
      for (final id in query.providers)
        (serviceName(id), () => _toggle(query.providers, id)),
      if (query.year.isNotEmpty)
        (query.year, () => _change((query) => query.year = '')),
      if (query.minimumRatings > 0)
        (
          _ratingsLabel(query.minimumRatings),
          () => _change((query) => query.minimumRatings = 0),
        ),
      if (query.kind == MediaKind.series && query.status != 0)
        (
          tr(DiscoverQuery.seriesStatuses[query.status].label),
          () => _change((query) => query.status = 0),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    final query = _query;
    final movie = query.kind == MediaKind.movie;
    final active = _active(query);
    final url = _url;
    final changed = active.isNotEmpty || query.sort != 0;
    final kind = AppDesign.of(context).kind;
    // iOS lists one-of-many choices with a checkmark; Prime Video, the
    // Apple TV app and Disney+ show genres as tiles.
    final grouped = kind == DesignKind.apple;
    final tiles = kind == DesignKind.prime ||
        kind == DesignKind.apple ||
        kind == DesignKind.disney;

    return Scaffold(
      backgroundColor: palette.page,
      appBar: PageAppBar(
        title: tr('browse_with_filters'),
        actions: <Widget>[
          AnimatedOpacity(
            duration: const Duration(milliseconds: 160),
            opacity: changed ? 1 : 0,
            child: TextButton(
              onPressed:
                  changed ? () => _change((query) => query.clear()) : null,
              style: TextButton.styleFrom(foregroundColor: palette.foreground),
              child: Text(tr('clear_all')),
            ),
          ),
          const SizedBox(width: 4),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 12),
            child: SegmentSwitch<MediaKind>(
              segments: <Segment<MediaKind>>[
                Segment(
                  MediaKind.movie,
                  tr('movies'),
                  icon: PhosphorIcons.filmSlate(),
                ),
                Segment(
                  MediaKind.series,
                  tr('series'),
                  icon: PhosphorIcons.television(),
                ),
              ],
              selected: _kind,
              onChanged: _switchKind,
            ),
          ),
        ),
      ),
      body: CustomScrollView(
        // As a tab, pressing Discover again takes the choices to the top.
        controller: MobileTabScope.maybeOf(context)
            ?.scrollController(MobileTab.discover),
        slivers: <Widget>[
          if (active.isNotEmpty)
            SliverPadding(
              padding: const EdgeInsets.only(top: AppSpace.sm),
              sliver: SliverToBoxAdapter(
                child: _ActiveFilters(filters: active),
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.only(top: AppSpace.xl),
            sliver: SliverList.list(
              children: <Widget>[
                if (grouped)
                  _Grouped(
                    _CheckList(
                      title: tr('sort_by'),
                      labels: <String>[
                        for (final k in _sortKeys) tr(k),
                      ],
                      selected: query.sort,
                      onSelect: (i) => _change((query) => query.sort = i),
                    ),
                  )
                else
                  _Section(
                    title: tr('sort_by'),
                    child: kind == DesignKind.classic
                        ? _SortGrid(
                            selected: query.sort,
                            onSelect: (index) =>
                                _change((query) => query.sort = index),
                          )
                        : Wrap(
                            spacing: AppSpace.sm,
                            children: <Widget>[
                              for (var i = 0; i < _sortKeys.length; i++)
                                _Choice(
                                  label: tr(_sortKeys[i]),
                                  selected: query.sort == i,
                                  check: false,
                                  onTap: () =>
                                      _change((query) => query.sort = i),
                                ),
                            ],
                          ),
                  ),
                _Section(
                  title: tr('genres'),
                  child: tiles
                      ? _GenreTiles(
                          options: query.genreOptions,
                          selected: query.genres,
                          onToggle: (id) => _toggle(query.genres, id),
                        )
                      : Wrap(
                          spacing: AppSpace.sm,
                          runSpacing: 0,
                          children: <Widget>[
                            for (final genre in query.genreOptions)
                              _Choice(
                                label: tr(genre.label),
                                selected: query.genres.contains(genre.value),
                                onTap: () => _toggle(query.genres, genre.value),
                              ),
                          ],
                        ),
                ),
                _Section(
                  title: tr('streaming_on'),
                  child: _ServiceGrid(
                    selected: query.providers,
                    onToggle: (id) => _toggle(query.providers, id),
                  ),
                ),
                _Section(
                  title: tr('year'),
                  padded: false,
                  child: _YearRail(
                    selected: query.year,
                    onSelect: (year) => _change((query) => query.year = year),
                  ),
                ),
                if (grouped)
                  _Grouped(
                    _CheckList(
                      title: tr('minimum_ratings'),
                      labels: <String>[
                        for (final t in DiscoverQuery.ratingThresholds)
                          t == 0 ? tr('any') : _ratingsLabel(t),
                      ],
                      selected: DiscoverQuery.ratingThresholds
                          .indexOf(query.minimumRatings),
                      onSelect: (i) => _change((query) => query.minimumRatings =
                          DiscoverQuery.ratingThresholds[i]),
                    ),
                  )
                else
                  _Section(
                    title: tr('minimum_ratings'),
                    child: Wrap(
                      spacing: AppSpace.sm,
                      runSpacing: 0,
                      children: <Widget>[
                        for (final threshold in DiscoverQuery.ratingThresholds)
                          _Choice(
                            label: threshold == 0
                                ? tr('any')
                                : _ratingsLabel(threshold),
                            selected: query.minimumRatings == threshold,
                            onTap: () => _change(
                              (query) => query.minimumRatings = threshold,
                            ),
                          ),
                      ],
                    ),
                  ),
                if (!movie && grouped)
                  _Grouped(
                    _CheckList(
                      title: tr('tv_series_status'),
                      labels: <String>[
                        for (final s in DiscoverQuery.seriesStatuses)
                          tr(s.label),
                      ],
                      selected: query.status,
                      onSelect: (i) => _change((query) => query.status = i),
                    ),
                  )
                else if (!movie)
                  _Section(
                    title: tr('tv_series_status'),
                    child: Wrap(
                      spacing: AppSpace.sm,
                      runSpacing: 0,
                      children: <Widget>[
                        for (var i = 0;
                            i < DiscoverQuery.seriesStatuses.length;
                            i++)
                          _Choice(
                            label: tr(DiscoverQuery.seriesStatuses[i].label),
                            selected: query.status == i,
                            onTap: () => _change((query) => query.status = i),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: _ShowResultsBar(
        counting: !_counts.containsKey(url),
        count: _counts[url],
        onShow: _showResults,
      ),
    );
  }
}

/// The choices made so far, each with an × to take it back.
const _sortKeys = <String>[
  'most_popular',
  'least_popular',
  'highest_rated',
  'lowest_rated',
];

/// A grouped list within the page's margins and the sections' rhythm.
class _Grouped extends StatelessWidget {
  const _Grouped(this.child);
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 30),
      child: child,
    );
  }
}

class _ActiveFilters extends StatelessWidget {
  const _ActiveFilters({required this.filters});

  final List<(String, VoidCallback)> filters;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return SizedBox(
      height: 48,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter),
        itemCount: filters.length,
        separatorBuilder: (_, __) => const SizedBox(width: AppSpace.sm),
        itemBuilder: (context, index) {
          final (label, remove) = filters[index];
          return Semantics(
            button: true,
            label: label,
            onTap: remove,
            excludeSemantics: true,
            child: PadGestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: remove,
              child: Center(
                child: Material(
                  color: palette.raisedSurface,
                  borderRadius: BorderRadius.circular(AppRadii.chip),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: remove,
                    child: Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        14,
                        9,
                        10,
                        9,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            label,
                            style: AppType.cardTitle.copyWith(
                              fontSize: 13,
                              color: palette.foreground,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            PhosphorIcons.x(),
                            size: 13,
                            color: palette.mutedText,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.child,
    this.padded = true,
  });

  final String title;
  final Widget child;

  /// Whether [child] sits within the page's margins; a rail that scrolls
  /// to the edges doesn't.
  final bool padded;

  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 30),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            child: _Heading(title),
          ),
          const SizedBox(height: AppSpace.md),
          if (padded)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: child,
            )
          else
            child,
        ],
      ),
    );
  }
}

/// The four orders as tiles, each with a mark for what it does.
class _SortGrid extends StatelessWidget {
  const _SortGrid({required this.selected, required this.onSelect});

  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final options = <(String, IconData)>[
      ('most_popular', PhosphorIcons.fire()),
      ('least_popular', PhosphorIcons.trendDown()),
      ('highest_rated', PhosphorIcons.star()),
      ('lowest_rated', PhosphorIcons.starHalf()),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = (constraints.maxWidth - AppSpace.sm) / 2;
        return Wrap(
          spacing: AppSpace.sm,
          runSpacing: AppSpace.sm,
          children: <Widget>[
            for (var i = 0; i < options.length; i++)
              SizedBox(
                width: width,
                height: 56,
                child: Semantics(
                  button: true,
                  selected: i == selected,
                  child: Material(
                    color: i == selected ? palette.focusFill : palette.surface,
                    borderRadius: BorderRadius.circular(AppRadii.hero),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => onSelect(i),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: Row(
                          children: <Widget>[
                            Icon(
                              options[i].$2,
                              size: 20,
                              color: i == selected
                                  ? palette.onFocus
                                  : palette.secondaryText,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                tr(options[i].$1),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: AppType.cardTitle.copyWith(
                                  color: i == selected
                                      ? palette.onFocus
                                      : palette.foreground,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The services as monogram tiles; a chosen one gets an ink ring and a
/// check.
class _ServiceGrid extends StatelessWidget {
  const _ServiceGrid({required this.selected, required this.onToggle});

  final Set<String> selected;
  final ValueChanged<String> onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final wide = MediaQuery.sizeOf(context).width >= AppBreakpoints.tablet;
    final columns = wide ? 5 : 3;
    return LayoutBuilder(
      builder: (context, constraints) {
        const spacing = 10.0;
        final width =
            (constraints.maxWidth - spacing * (columns - 1)) / columns;
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: <Widget>[
            for (final service in DiscoverQuery.services)
              _ServiceTile(
                width: width,
                name: service.label,
                id: service.value,
                selected: selected.contains(service.value),
                ring: palette.foreground,
                onTap: () => onToggle(service.value),
              ),
          ],
        );
      },
    );
  }
}

class _ServiceTile extends StatelessWidget {
  const _ServiceTile({
    required this.width,
    required this.name,
    required this.id,
    required this.selected,
    required this.ring,
    required this.onTap,
  });

  final double width;
  final String name;
  final String id;
  final bool selected;
  final Color ring;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final service = AppStreamingService(name, int.tryParse(id) ?? 0);
    return Semantics(
      button: true,
      selected: selected,
      label: name,
      excludeSemantics: true,
      child: PadGestureDetector(
        onTap: onTap,
        // The ring sits outside the plate with a gap, so it reads against
        // the page in every theme, light plate or not.
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          width: width,
          height: width * .58,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppRadii.card + 3),
            border: Border.all(
              color: selected ? ring : const Color(0x00000000),
              width: 2,
            ),
          ),
          child: DecoratedBox(
            // The service as text in the design's colours: a monogram over
            // its name. No logos (they are other companies' brands).
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppRadii.card),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[
                  Color.lerp(palette.raisedSurface, accent, .16)!,
                  palette.raisedSurface,
                ],
              ),
            ),
            child: Stack(
              children: <Widget>[
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 6,
                    ),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            service.monogram,
                            maxLines: 1,
                            style: TextStyle(
                              fontFamily: AppType.bold,
                              fontSize: width * .2,
                              height: 1.05,
                              color: palette.foreground,
                            ),
                          ),
                          Text(
                            name,
                            maxLines: 1,
                            style: AppType.metadata
                                .copyWith(color: palette.mutedText),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (selected)
                  PositionedDirectional(
                    top: 4,
                    end: 4,
                    child: Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: palette.foreground,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        PhosphorIcons.check(PhosphorIconsStyle.bold),
                        size: 11,
                        color: palette.page,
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

/// Any, then this year back to 1950, as a rail to swipe along.
class _YearRail extends StatelessWidget {
  const _YearRail({required this.selected, required this.onSelect});

  final String selected;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    final years = <String>['', ...DiscoverQuery.years()];
    return SizedBox(
      height: 48,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter),
        itemCount: years.length,
        separatorBuilder: (_, __) => const SizedBox(width: AppSpace.sm),
        itemBuilder: (context, index) {
          final year = years[index];
          return _Choice(
            label: year.isEmpty ? tr('any') : year,
            selected: year == selected,
            onTap: () => onSelect(year),
          );
        },
      ),
    );
  }
}

/// The one action: show what the choices find, saying how much that is.
class _ShowResultsBar extends StatelessWidget {
  const _ShowResultsBar({
    required this.counting,
    required this.count,
    required this.onShow,
  });

  final bool counting;
  final int? count;
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    final count = this.count;
    final none = !counting && count == 0;
    final label = none
        ? tr('no_titles_match')
        : count == null
            ? tr('show_results')
            : tr(
                'show_titles',
                namedArgs: <String, String>{
                  'n': NumberFormat.decimalPattern(
                    Localizations.maybeLocaleOf(context)?.toLanguageTag(),
                  ).format(count),
                },
              );
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.page,
        border: Border(top: BorderSide(color: palette.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(gutter, 12, gutter, 12),
          child: PillButton(
            primary: true,
            height: 50,
            busy: counting,
            icon: PhosphorIcons.arrowRight(),
            label: label,
            onPressed: none ? null : onShow,
          ),
        ),
      ),
    );
  }
}
