import '../../local/ui/local_badge.dart';
import '../../desktop/platform.dart';
import '../../desktop/experience/desktop_experience.dart';
import '../../desktop/experience/details_layout.dart';
import '../../gamepad/pad_tap.dart';
import '../../local/local_resolver.dart';
import '../../l10n/content_language.dart';
import 'dart:async';
import 'dart:ui' show ImageFilter;
import '../../l10n/tx.dart';
import 'package:flixquest/design/design_cards.dart';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import '../../addons/addon_aggregate.dart';
import '../../addons/addon_runtime.dart';
import '../../addons/ui/addon_streams.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../catalog/details_controller.dart';
import '../../functions/tmdb_localize.dart';
import '../../catalog/details_play.dart';
import '../../catalog/episode_choice.dart';
import '../../catalog/media_item.dart';
import '../../catalog/title_details_source.dart';
import '../../catalog/title_logos.dart';
import '../../controllers/bookmark_database_controller.dart';
import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../design/media_badge.dart';
import '../../design/skeleton.dart';
import '../../design/title_logo.dart';
import '../../functions/function.dart';
import '../../models/credits.dart';
import '../../models/genres.dart';
import '../../models/images.dart';
import '../../models/movie.dart';
import '../../models/movie_stream_metadata.dart';
import '../../models/tv.dart';
import '../../models/videos.dart';
import '../../provider/app_dependency_provider.dart';
import '../../provider/recently_watched_provider.dart';
import '../../provider/settings_provider.dart';
import '../../screens/common/photoview.dart';
import '../../screens/movie/collection_detail.dart';
import '../../screens/movie/movie_castandcrew.dart';
import '../../screens/movie/movie_video_loader.dart';
import 'credits_screen.dart';
import '../../services/ambient_theme_service.dart';
import '../../services/media_link.dart';
import '../collections.dart';
import '../episode_playback.dart';
import '../my_list.dart';
import '../widgets/details_header.dart';
import '../widgets/details_parts.dart';
import '../widgets/episodes_section.dart';
import '../widgets/filter_chips.dart';
import '../widgets/media_art.dart';
import '../widgets/pill_button.dart';
import '../widgets/poster_card.dart';
import '../widgets/section_header.dart';
import '../../sources/imdb_ids.dart';
import '../../sources/source_prefetch.dart';
import 'episode_screen.dart';
import 'season_screen.dart';

import '../../l10n/number_format.dart';
import 'package:flixquest/perf/settled_future.dart';
import '../../design/toast.dart';

enum DetailsTab { episodes, moreLikeThis, trailers, about }

/// Every Windows design exposes the complete information set immediately.
List<DetailsTab> desktopDetailsTabs({required bool isMovie}) => [
      if (!isMovie) DetailsTab.episodes,
      DetailsTab.about,
      DetailsTab.trailers,
      DetailsTab.moreLikeThis,
    ];

/// The details page's tabs in each design, as in the apps they follow:
/// Netflix-style Episodes · More Like This · Trailers & More, Prime
/// Video-style Episodes · Related · More details, Disney+-style Episodes ·
/// Suggested · Extras · Details. The Apple TV style has no tabs; its
/// sections are stacked shelves (see [detailsShelves]).
List<DetailsTab> detailsTabsFor(DesignKind kind, {required bool isMovie}) =>
    switch (kind) {
      DesignKind.classic => const <DetailsTab>[
          DetailsTab.moreLikeThis,
          DetailsTab.trailers,
          DetailsTab.about,
        ],
      DesignKind.netflix => <DetailsTab>[
          if (!isMovie) DetailsTab.episodes,
          DetailsTab.moreLikeThis,
          DetailsTab.trailers,
        ],
      DesignKind.prime => <DetailsTab>[
          if (!isMovie) DetailsTab.episodes,
          DetailsTab.moreLikeThis,
          DetailsTab.about,
        ],
      DesignKind.disney => <DetailsTab>[
          if (!isMovie) DetailsTab.episodes,
          DetailsTab.moreLikeThis,
          DetailsTab.trailers,
          DetailsTab.about,
        ],
      DesignKind.apple => const <DetailsTab>[],
    };

/// The Apple TV-style page's shelves, top to bottom.
List<DetailsTab> detailsShelves({required bool isMovie}) => <DetailsTab>[
      if (!isMovie) DetailsTab.episodes,
      DetailsTab.trailers,
      DetailsTab.moreLikeThis,
      DetailsTab.about,
    ];

/// A tab's name in [kind].
String detailsTabLabel(DetailsTab tab, DesignKind kind) => switch (tab) {
      DetailsTab.episodes => tr('episodes'),
      DetailsTab.moreLikeThis => switch (kind) {
          DesignKind.prime || DesignKind.apple => tx('Related'),
          DesignKind.disney => tx('Suggested'),
          _ => tr('more_like_this'),
        },
      DetailsTab.trailers => switch (kind) {
          DesignKind.disney => tx('Extras'),
          DesignKind.apple => tx('Trailers'),
          _ => tr('trailers_and_more'),
        },
      DetailsTab.about => switch (kind) {
          DesignKind.prime => tx('More details'),
          DesignKind.apple => tx('About'),
          _ => tr('details'),
        },
    };

/// A movie's or series' page on the phone: its artwork, then what to do
/// (Play, Download, My List), what it is, a series' episodes, and tabs for
/// titles like it, its videos and images, and everything else.
class TitleDetailsScreen extends StatefulWidget {
  const TitleDetailsScreen({
    required this.item,
    this.source,
    this.history,
    this.showTitleLogos = true,
    this.now,
    this.onAddonStreams,
    super.key,
  });

  final MediaItem item;

  /// Where the page's parts come from; TMDB by default.
  final TitleDetailsSource? source;

  /// What the viewer has watched; the recently watched store by default.
  final WatchHistory? history;
  final bool showTitleLogos;
  final DateTime Function()? now;

  /// Keeps the originating add-on's exact IDs and episode numbering available
  /// after its title has been enriched with TMDB information.
  final Future<void> Function(BuildContext context)? onAddonStreams;

  @override
  State<TitleDetailsScreen> createState() => _TitleDetailsScreenState();
}

class _TitleDetailsScreenState extends State<TitleDetailsScreen>
    with FollowsContentLanguage {
  late TitleDetailsSource _source;
  Future<MovieDetails>? _movie;
  Future<TVDetails>? _series;
  late Future<List<Genres>> _genres;
  late Future<Credits> _credits;
  late Future<Videos> _videos;
  late Future<Images> _images;
  late Future<ExternalLinks> _links;
  Future<BelongsToCollection?>? _collection;

  /// The title in the app language once the details request is back.
  String? _localTitle;
  String get _displayTitle => pickText(_localTitle, _item.title);
  final Map<int, Future<List<EpisodeList>>> _seasons =
      <int, Future<List<EpisodeList>>>{};

  final List<MediaItem> _like = <MediaItem>[];
  int _likePage = 0;
  bool _likeLoading = false;
  bool _likeDone = false;
  bool _likeFailed = false;
  bool _addonOpening = false;
  int _likeRound = 0;

  /// How many similar titles fill the visible grid with a row to spare
  /// (set while building it). On a big monitor more TMDB pages of
  /// recommendations + similar are fetched until it is full.
  int _likeWant = 0;
  static const int _likeMaxPages = 6;

  DetailsTab? _pickedTab;

  /// The open tab: the one picked, else the design's first.
  DetailsTab _tabIn(DesignKind kind) {
    final tabs = isDesktop
        ? desktopDetailsTabs(isMovie: _isMovie)
        : detailsTabsFor(kind, isMovie: _isMovie);
    final picked = _pickedTab;
    if (picked != null && tabs.contains(picked)) return picked;
    return tabs.isEmpty ? DetailsTab.moreLikeThis : tabs.first;
  }

  final ScrollController _scroll = ScrollController();
  final AmbientThemeScopeController _ambient = AmbientThemeScopeController();
  TitleLogos? _logos;
  bool _started = false;
  bool _collapsed = false;
  bool _synopsisOpen = false;
  bool _starting = false;

  MediaItem get _item => widget.item;
  bool get _isMovie => _item.kind == MediaKind.movie;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    _source = widget.source ??
        TmdbTitleDetailsSource(
          settings: context.read<SettingsProvider>(),
          dependencies: context.read<AppDependencyProvider>(),
        );
    _load();
    _loadMoreLikeThis();
    _prefetchMovie();
    _ambient.attach(context, _item.posterPath ?? _item.backdropPath);
    unawaited(_refreshSavedMovie());
  }

  @override
  void dispose() {
    _ambient.dispose();
    _logos?.dispose();
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    super.dispose();
  }

  /// 4.5.0 item 7: the source search starts while the page is read, and
  /// the IMDb id from the page's links saves add-ons a lookup.
  bool _prefetched = false;
  bool get _prefetchAllowed => widget.source == null;

  void _prefetchMovie() {
    if (!_prefetchAllowed) return;
    final item = _item;
    unawaited(_links
        .then((l) =>
            seedImdbId(movie: _isMovie, tmdbId: item.id, imdbId: l.imdbId))
        .catchError((Object _) {}));
    if (!_isMovie) return;
    _prefetched = true;
    unawaited(Future<void>.delayed(const Duration(milliseconds: 400), () {
      if (mounted) return prefetchSources(context, tmdbId: item.id);
    }).catchError((Object _) {}));
  }

  void _prefetchEpisode(String? label) {
    if (!_prefetchAllowed || _prefetched || label == null) return;
    final m = RegExp(r'^S(\d+):E(\d+)$').firstMatch(label);
    if (m == null) return;
    _prefetched = true;
    final id = _item.id;
    unawaited(Future<void>.delayed(const Duration(milliseconds: 400), () {
      if (!mounted) return null;
      return prefetchSources(context,
          tmdbId: id,
          season: int.parse(m.group(1)!),
          episode: int.parse(m.group(2)!));
    }).catchError((Object _) {}));
  }

  void _load() {
    final item = _item;
    if (_isMovie) {
      _movie = _source.movie(item.id);
      _collection = _source.collection(item.id);
      _movie!.then((d) => _setLocalTitle(d.title), onError: (Object _) {});
    } else {
      _series = _source.series(item.id);
      _series!.then((d) => _setLocalTitle(d.name), onError: (Object _) {});
    }
    _genres = _source.genres(item);
    _credits = _source.credits(item);
    _videos = _source.videos(item);
    _images = _source.images(item);
    _links = _source.links(item);
    // Each part shows its own failure; none of them is left unhandled.
    for (final Future<Object?>? future in <Future<Object?>?>[
      _movie,
      _series,
      _collection,
      _genres,
      _credits,
      _videos,
      _images,
      _links,
    ]) {
      future?.ignore();
    }
  }

  void _setLocalTitle(String? title) {
    if (!mounted || title == null || title.trim().isEmpty) return;
    if (title == _localTitle) return;
    setState(() => _localTitle = title);
  }

  void _retry() => setState(_load);

  /// 4.7.0 item L: everything on the page is asked for again in the new
  /// app language; nothing fetched in the old one is kept.
  @override
  void onContentLanguageChanged() {
    if (!_started) return;
    setState(() {
      _localTitle = null;
      _seasons.clear();
      _like.clear();
      _likeRound++;
      _likePage = 0;
      _likeLoading = false;
      _likeDone = false;
      _likeFailed = false;
      _load();
    });
    _loadMoreLikeThis();
  }

  void _onScroll() {
    final collapsed = _scroll.hasClients &&
        _scroll.offset > _backdropHeight(context) - kToolbarHeight - 24;
    if (collapsed != _collapsed) setState(() => _collapsed = collapsed);
    // Endless similar titles: the next page loads before the end shows.
    if (_scroll.hasClients &&
        _scroll.position.extentAfter < 900 &&
        !_likeLoading &&
        !_likeDone &&
        !_likeFailed &&
        _like.isNotEmpty) {
      final kind = AppDesign.of(context).kind;
      if (kind == DesignKind.apple || _tabIn(kind) == DetailsTab.moreLikeThis) {
        _loadMoreLikeThis();
      }
    }
  }

  double _backdropHeight(BuildContext context) =>
      DetailsSliverHeader.heightFor(context);

  /// A saved movie's stored copy is brought up to date, as the old page did.
  Future<void> _refreshSavedMovie() async {
    final movie = _item.movie;
    if (movie == null || widget.source != null) return;
    try {
      final database = MovieDatabaseController();
      if (await database.contain(_item.id)) {
        await database.updateMovie(movie, _item.id);
      }
    } catch (_) {}
  }

  WatchHistory _history(BuildContext context) {
    final given = widget.history;
    if (given != null) return given;
    final recent = context.watch<RecentProvider?>();
    if (recent == null) return const WatchHistory();
    return WatchHistory(
      movies: recent.movies,
      episodes: recent.episodes,
      upNext: recent.upNext,
    );
  }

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
    return _logos = TitleLogos(
      language: settings.appLanguage,
      proxyEnabled: settings.enableProxy,
      proxyUrl: dependencies.tmdbProxy,
    );
  }

  // --- Episodes ------------------------------------------------------------

  /// A season's episodes, fetched once; a failure is forgotten so Retry asks
  /// again.
  Future<List<EpisodeList>> _seasonEpisodes(int season) {
    final cached = _seasons[season];
    if (cached != null) return cached;
    final load = _source.season(_item.id, season);
    _seasons[season] = load;
    load.then<void>((_) {}, onError: (Object _) => _seasons.remove(season));
    return load;
  }

  // --- Actions -------------------------------------------------------------

  Future<bool> _online() async {
    if (await checkConnection()) return true;
    if (mounted) {
      showToast(context, tr('check_connection'));
    }
    return false;
  }

  /// Genres, languages and countries for Viewing Insights.
  Future<
      ({
        List<String> genres,
        List<String> languages,
        List<String> countries
      })> _insights() async {
    Future<T?> quietly<T>(Future<T>? future) async {
      try {
        return await future;
      } catch (_) {
        return null;
      }
    }

    final genres = await quietly(_genres) ?? const <Genres>[];
    return insightsMetadata(
      genres: genres.map((genre) => genre.genreName ?? '').toList(),
      movie: await quietly(_movie),
      series: await quietly(_series),
      originalLanguage:
          _item.movie?.originalLanguage ?? _item.series?.originalLanguage,
    );
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_starting) return;
    setState(() => _starting = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  /// 4.7.5: the TMDB runtime (minutes) for the torrent prebuffer plan.
  Future<int?> _movieRuntime() async {
    try {
      return (await _movie?.timeout(const Duration(seconds: 2)))?.runtime;
    } catch (_) {
      return null;
    }
  }

  Future<void> _playMovie({int? elapsed, bool download = false}) async {
    debugPrint(
      '[MovieRecommendationsDebug][PHONE_DETAILS_PLAY] '
      'movieId=${_item.id} title=${_item.title} download=$download '
      'recommendationsProvided=false (fetched by MovieVideoLoader)',
    );
    if (!download && playableOffline(type: 'movie', tmdbId: _item.id)) {
      // On this PC: plays without a connection (4.8.0).
    } else if (!await _online() || !mounted) {
      return;
    }
    final insights = await _insights();
    if (!mounted) return;
    final item = _item;
    final metadata = MovieStreamMetadata(
      backdropPath: item.backdropPath,
      elapsed: elapsed,
      movieId: item.id,
      movieName: item.title,
      posterPath: item.posterPath,
      releaseYear: int.tryParse(item.year ?? '') ?? 0,
      isAdult: item.movie?.adult,
      releaseDate: item.releaseDate,
      genres: insights.genres,
      languages: insights.languages,
      countries: insights.countries,
      originalLanguage: item.movie?.originalLanguage,
      runtime: await _movieRuntime(),
    );
    if (!mounted) {
      return;
    }
    final queued = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => MovieVideoLoader(
          download: download,
          metadata: metadata,
        ),
      ),
    );
    if (download && queued == true && mounted) _addedToDownloads();
  }

  void _addedToDownloads() => showToast(context, tr('added_to_downloads'));

  /// Plays the series from where the viewer stands, by the same rules as
  /// the button's label.
  Future<void> _playSeries(WatchHistory history) async {
    TVDetails? details;
    try {
      details = await _series;
    } catch (_) {}
    if (!mounted) return;
    if (details == null || _orderedSeasons(details).isEmpty) {
      showToast(context, tr('episodes_load_failed'));
      return;
    }
    try {
      final next = upNextFor(
        _item,
        episodes: history.episodes,
        upNext: history.upNext,
      );
      final choice = await chooseEpisode(
        seasons: _orderedSeasons(details),
        resume: next != null
            ? null
            : ResumePoint.forItem(
                _item,
                movies: history.movies,
                episodes: history.episodes,
              ),
        upNext: next,
        loadSeason: _seasonEpisodes,
        now: widget.now?.call(),
      );
      if (choice == null) return;
      await _playEpisode(
        choice.episode,
        choice.seasonEpisodes,
        elapsed: choice.elapsed,
      );
    } catch (_) {
      if (mounted) {
        showToast(context, tr('episodes_load_failed'));
      }
    }
  }

  Future<void> _playEpisode(
    EpisodeList episode,
    List<EpisodeList> seasonEpisodes, {
    int? elapsed,
    bool download = false,
  }) async {
    final insights = await _insights();
    TVDetails? details;
    try {
      details = await _series;
    } catch (_) {}
    if (!mounted) return;
    await playEpisode(
      context,
      series: _item,
      episode: episode,
      seasonEpisodes: seasonEpisodes,
      allSeasons: details?.seasons,
      insights: insights,
      elapsed: elapsed,
      download: download,
    );
  }

  void _openEpisode(EpisodeList episode, List<EpisodeList> seasonEpisodes) {
    unawaited(() async {
      TVDetails? details;
      try {
        details = await _series;
      } catch (_) {}
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => EpisodeScreen(
            series: _item,
            episode: episode,
            seasonEpisodes: seasonEpisodes,
            seasons: details == null ? null : _orderedSeasons(details),
          ),
        ),
      );
    }());
  }

  Future<void> _openSeason(Seasons season) async {
    TVDetails? details;
    try {
      details = await _series;
    } catch (_) {}
    final number = season.seasonNumber;
    if (details == null || number == null || !mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => SeasonScreen(
          series: _item,
          seasons: _orderedSeasons(details!),
          seasonNumber: number,
        ),
      ),
    );
  }

  Future<void> _toggleMyList() async {
    HapticFeedback.lightImpact();
    await MyList.toggle(context, _item);
    if (!mounted) return;
  }

  Future<void> _share() async {
    final url =
        _isMovie ? MediaLink.movieUrl(_item.id) : MediaLink.tvUrl(_item.id);
    await Share.share(
      tr(
        _isMovie ? 'share_movie' : 'share_tv',
        namedArgs: <String, String>{
          'title': _item.title,
          'rating': (_item.rating ?? 0).toLocalFixed(1),
          'url': '$url',
        },
      ),
    );
  }

  Future<void> _loadMoreLikeThis() async {
    if (_likeLoading || _likeDone) return;
    setState(() {
      _likeLoading = true;
      _likeFailed = false;
    });
    final page = _likePage + 1;
    final round = _likeRound;
    var failures = 0;
    Future<List<MediaItem>> settle(Future<List<MediaItem>> load) async {
      try {
        return await load;
      } catch (_) {
        failures++;
        return const <MediaItem>[];
      }
    }

    final results = await Future.wait(<Future<List<MediaItem>>>[
      settle(_source.recommendations(_item, page)),
      settle(_source.similar(_item, page)),
    ]);
    if (!mounted || round != _likeRound) return;
    setState(() {
      _likeLoading = false;
      if (failures == 2) {
        _likeFailed = true;
        return;
      }
      _likePage = page;
      final known = _like.map((item) => item.stableId).toSet();
      final fresh = moreLikeThis(_item, results[0], results[1])
          .where((item) => known.add(item.stableId))
          .toList();
      _like.addAll(fresh);
      _likeDone = fresh.isEmpty || page >= _likeMaxPages;
    });
    _fillLikeGrid();
  }

  /// Fetches the next page while the similar-titles grid is shorter than
  /// the screen (wide pane, many columns).
  void _fillLikeGrid() {
    if (!mounted || _likeLoading || _likeDone || _likeFailed) return;
    if (_like.length >= _likeWant) return;
    scheduleMicrotask(() {
      if (mounted) _loadMoreLikeThis();
    });
  }

  static List<Seasons> _orderedSeasons(TVDetails details) => MediaDetailsData(
        item: const MediaItem(
          kind: MediaKind.series,
          id: 0,
          title: '',
          overview: '',
          posterPath: null,
          backdropPath: null,
          rating: null,
          releaseDate: null,
        ),
        seriesDetails: details,
        recommendations: const <MediaItem>[],
      ).seasons;

  // --- Build ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final history = _history(context);
    final wide = MediaQuery.sizeOf(context).width >= AppBreakpoints.wide;
    if (!wide) _paneWidth = null;
    final page = Scaffold(
      backgroundColor: palette.page,
      body: isDesktop
          ? _desktopPage(context, history)
          : wide
              ? _twoColumns(context, history)
              : CustomScrollView(
                  controller: _scroll,
                  slivers: <Widget>[
                    _header(context),
                    SliverToBoxAdapter(
                      child: _summary(context, history,
                          logoInHeader: _centered(context)),
                    ),
                    ..._sections(context, history, palette),
                    _bottomSpace(context),
                  ],
                ),
    );
    return widget.showTitleLogos
        ? TitleLogoScope(logos: _logosFor(context), child: page)
        : page;
  }

  Widget _desktopPage(BuildContext context, WatchHistory history) {
    _paneWidth = null;
    final palette = AppPalette.of(context);
    return DesktopDetailsLayout(
      title: _displayTitle,
      controller: _scroll,
      slivers: [
        SliverToBoxAdapter(
            child: DesktopDetailsHero(
          artwork: MediaArt(
              item: _item,
              path: _item.backdropPath ?? _item.posterPath,
              width: MediaQuery.sizeOf(context).width,
              size: ArtSize.backdrop,
              alignment: Alignment.centerRight),
          poster: MediaArt(
              item: _item, path: _item.posterPath, width: 152, size: 'w342/'),
          summary: _desktopSummary(context, history),
        )),
        ..._sections(context, history, palette),
      ],
    );
  }

  Widget _desktopSummary(BuildContext context, WatchHistory history) {
    final tv = DesktopExperience.of(context).isTv;
    final palette = AppPalette.of(context);
    final title = Text(_displayTitle,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: AppType.heroTitle.copyWith(
            color: palette.foreground, fontSize: tv ? 42 : 30, height: 1.1));
    final downloads =
        context.watch<AppDependencyProvider?>()?.displayDownloadButton ?? false;
    return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.showTitleLogos)
            TitleLogo(
                item: _item,
                maxHeight: tv ? 76 : 60,
                alignment: AlignmentDirectional.centerStart,
                fallback: title)
          else
            title,
          const SizedBox(height: 10),
          Wrap(
              spacing: 12,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _facts(context),
                if (LocalAvailabilityBadge.shows(
                    type: _isMovie ? 'movie' : 'tv', tmdbId: _item.id))
                  LocalAvailabilityBadge(
                      type: _isMovie ? 'movie' : 'tv', tmdbId: _item.id),
              ]),
          _genrePills(context),
          SizedBox(height: tv ? 16 : 12),
          _synopsis(context),
          SizedBox(height: tv ? 20 : 16),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(flex: 3, child: _playButton(context, history)),
            if (_isMovie && downloads) ...[
              const SizedBox(width: 12),
              Expanded(flex: 2, child: _downloadButton(context, compact: true)),
            ],
          ]),
          SizedBox(height: tv ? 16 : 12),
          _actions(context),
        ]);
  }

  /// Everything under the summary: the classic page's episodes then chip
  /// tabs, the streaming styles' text tabs (episodes among them), or the
  /// Apple TV style's shelves.
  List<Widget> _sections(
      BuildContext context, WatchHistory history, AppPalette palette) {
    final kind = AppDesign.of(context).kind;
    if (isDesktop) {
      final tab = _tabIn(kind);
      return [
        SliverPersistentHeader(
            pinned: true,
            delegate: DesktopDetailsTabs(
              tabs: [
                for (final option in desktopDetailsTabs(isMovie: _isMovie))
                  (option.name, detailsTabLabel(option, kind))
              ],
              selected: tab.name,
              tv: DesktopExperience.of(context).isTv,
              onSelected: (id) =>
                  setState(() => _pickedTab = DetailsTab.values.byName(id)),
            )),
        ..._tabContent(context, history, tab),
      ];
    }
    if (kind == DesignKind.apple) {
      return <Widget>[
        for (final shelf in detailsShelves(isMovie: _isMovie))
          ...switch (shelf) {
            DetailsTab.episodes => <Widget>[
                SliverToBoxAdapter(child: _episodes(context, history)),
              ],
            _ => <Widget>[
                SliverToBoxAdapter(
                  child: _shelfHeading(context, detailsTabLabel(shelf, kind)),
                ),
                ..._tabContent(context, history, shelf),
              ],
          },
      ];
    }
    final tab = _tabIn(kind);
    return <Widget>[
      if (kind == DesignKind.classic && !_isMovie)
        SliverToBoxAdapter(child: _episodes(context, history)),
      _tabsHeader(palette, kind, tab),
      ..._tabContent(context, history, tab),
    ];
  }

  Widget _shelfHeading(BuildContext context, String title) => Padding(
        padding: EdgeInsetsDirectional.fromSTEB(AppSpace.gutter(context),
            AppSpace.xl, AppSpace.gutter(context), AppSpace.md),
        child: Text(
          title,
          style: AppType.scaled(context, AppType.sectionHeader)
              .copyWith(color: AppPalette.of(context).foreground),
        ),
      );

  Widget _tabsHeader(AppPalette palette, DesignKind kind, DetailsTab tab) =>
      SliverPersistentHeader(
        pinned: true,
        delegate: _TabsHeader(
          tab: tab,
          tabs: detailsTabsFor(kind, isMovie: _isMovie),
          kind: kind,
          accent: Theme.of(context).colorScheme.primary,
          foreground: palette.foreground,
          muted: palette.mutedText,
          background: palette.page,
          hairline: palette.hairline,
          wide: _paneWidth != null,
          onSelect: (tab) => setState(() => _pickedTab = tab),
        ),
      );

  /// Width of the scrolling pane on the PC two-column page (null in the
  /// single-column layout). The slivers are built with the page's context,
  /// so the pane's own MediaQuery does not reach their size maths.
  double? _paneWidth;

  double _contentWidth(BuildContext context) =>
      _paneWidth ?? MediaQuery.sizeOf(context).width;

  Widget _bottomSpace(BuildContext context) => SliverToBoxAdapter(
        child: SizedBox(
          height: AppSpace.xxxl + MediaQuery.paddingOf(context).bottom,
        ),
      );

  /// Above 1,000 px: the artwork and what to do with the title stay at the
  /// start, and the episodes and tabs scroll beside them.
  Widget _twoColumns(BuildContext context, WatchHistory history) {
    final palette = AppPalette.of(context);
    final media = MediaQuery.of(context);
    final startWidth = (media.size.width * .4).clamp(400.0, 520.0);
    MediaQueryData pane(double width) =>
        media.copyWith(size: Size(width, media.size.height));
    final art = _item.backdropPath ?? _item.posterPath;
    final endWidth = media.size.width - startWidth;
    _paneWidth = endWidth;
    // Stretched: in the wash Stack below the Row gets loose constraints, and
    // a short start column used to be centred vertically, leaving a dark
    // strip above the artwork and the Back button ~80 px down (4.7.0 A3).
    final columns = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SizedBox(
          width: startWidth,
          child: MediaQuery(
            data: pane(startWidth),
            child: SingleChildScrollView(
              primary: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  SizedBox(
                    height: startWidth * 9 / 16,
                    child: Stack(
                      fit: StackFit.expand,
                      children: <Widget>[
                        DetailsBackdrop(
                          artwork: MediaArt(
                            item: _item,
                            path: _item.backdropPath ?? _item.posterPath,
                            width: startWidth,
                            size: ArtSize.backdrop,
                            alignment: Alignment.topCenter,
                          ),
                        ),
                        // Same spot as every app bar's Back on the PC
                        // (centre 28,28 from the top-left corner).
                        PositionedDirectional(
                          top: media.padding.top + AppSpace.xs,
                          start: AppSpace.xs,
                          child: DetailsRoundButton(
                            icon: PhosphorIcons.caretLeft(),
                            tooltip: MaterialLocalizations.of(context)
                                .backButtonTooltip,
                            onArtwork: true,
                            onPressed: () => Navigator.of(context).maybePop(),
                          ),
                        ),
                      ],
                    ),
                  ),
                  _summary(context, history),
                  SizedBox(height: AppSpace.xxxl + media.padding.bottom),
                ],
              ),
            ),
          ),
        ),
        // 4.7.0: the second pane runs to the right edge of the monitor; the
        // similar-titles grid fills it and only text-like tabs (episodes,
        // trailers, about) keep a readable width inside it.
        Expanded(
          child: MediaQuery(
            data: pane(endWidth),
            child: SafeArea(
              bottom: false,
              child: CustomScrollView(
                key: const ValueKey<String>('details-wide-pane'),
                controller: _scroll,
                slivers: <Widget>[
                  ..._sections(context, history, palette),
                  _bottomSpace(context),
                ],
              ),
            ),
          ),
        ),
      ],
    );
    if (art == null || media.disableAnimations) return columns;
    // The title's artwork, blurred and dim, washes the whole wide page so
    // the two panes read as one screen instead of a picture beside a void.
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Positioned.fill(
          key: const ValueKey<String>('details-wide-wash'),
          child: IgnorePointer(
            child: ExcludeSemantics(
              child: Opacity(
                opacity: palette.dark ? .28 : .18,
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 48, sigmaY: 48),
                  child: MediaArt(
                    item: _item,
                    path: art,
                    width: 480,
                    size: ArtSize.backdrop,
                  ),
                ),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    palette.page.withValues(alpha: .2),
                    palette.page.withValues(alpha: .85),
                  ],
                ),
              ),
            ),
          ),
        ),
        columns,
      ],
    );
  }

  bool _centered(BuildContext context) =>
      !isDesktop &&
      switch (AppDesign.of(context).details) {
        DetailsStyle.cinematic || DetailsStyle.brand => true,
        _ => false,
      };

  Widget _header(BuildContext context) => DetailsSliverHeader(
        title: _displayTitle,
        collapsed: _collapsed,
        overlay: _centered(context)
            ? (widget.showTitleLogos
                ? TitleLogo(
                    item: _item,
                    maxHeight: 84,
                    alignment: Alignment.bottomCenter,
                    fallback: _overlayTitle(),
                  )
                : _overlayTitle())
            : null,
        artwork: MediaArt(
          item: _item,
          path: _item.backdropPath ?? _item.posterPath,
          width: MediaQuery.sizeOf(context).width,
          size: ArtSize.backdrop,
          alignment: Alignment.topCenter,
        ),
      );

  Widget _overlayTitle() => Text(
        _displayTitle,
        maxLines: 2,
        textAlign: TextAlign.center,
        overflow: TextOverflow.ellipsis,
        style: AppType.heroTitle.copyWith(
          color: Colors.white,
          shadows: const <Shadow>[
            Shadow(color: Color(0x99000000), blurRadius: 12),
          ],
        ),
      );

  Widget _summary(BuildContext context, WatchHistory history,
      {bool logoInHeader = false}) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    final item = _item;
    final badge = MediaBadge.recencyOf(item);
    final centered = _centered(context);
    final fallbackTitle = Text(
      _displayTitle,
      textAlign: centered ? TextAlign.center : TextAlign.start,
      style: AppType.scaled(context, AppType.heroTitle)
          .copyWith(color: palette.foreground),
    );
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
          gutter, logoInHeader ? AppSpace.sm : 0, gutter, AppSpace.lg),
      child: Column(
        crossAxisAlignment:
            centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: <Widget>[
          if (logoInHeader)
            const SizedBox.shrink()
          else if (widget.showTitleLogos)
            TitleLogo(
              item: item,
              maxHeight: 72,
              alignment: centered
                  ? AlignmentDirectional.center
                  : AlignmentDirectional.centerStart,
              fallback: fallbackTitle,
            )
          else
            fallbackTitle,
          if (!logoInHeader) const SizedBox(height: AppSpace.md),
          Wrap(
            spacing: AppSpace.sm,
            runSpacing: AppSpace.xs,
            alignment: centered ? WrapAlignment.center : WrapAlignment.start,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              _facts(context),
              if (LocalAvailabilityBadge.shows(
                  type: _isMovie ? 'movie' : 'tv', tmdbId: _item.id))
                LocalAvailabilityBadge(
                    type: _isMovie ? 'movie' : 'tv', tmdbId: _item.id),
              if (badge != null) MediaBadge(label: badge),
            ],
          ),
          _genrePills(context),
          const SizedBox(height: AppSpace.lg),
          _playButton(context, history),
          if (_isMovie) _downloadButton(context),
          const SizedBox(height: AppSpace.lg),
          _synopsis(context),
          _creditLines(context),
          const SizedBox(height: AppSpace.md),
          _actions(context),
        ],
      ),
    );
  }

  Widget _facts(BuildContext context) {
    final palette = AppPalette.of(context);
    final style = AppType.metadata.copyWith(
      color: palette.mutedText,
      fontSize: isDesktop && DesktopExperience.of(context).isTv ? 20 : 13,
    );
    // Year · ★ 8.3 · 2h 50m, the star drawn as an icon: Figtree has none.
    Widget line(List<String> after) {
      final rating = _item.rating ?? 0;
      final parts = <InlineSpan>[
        if (_item.year != null) TextSpan(text: _item.year),
        if (rating > 0) ...<InlineSpan>[
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsetsDirectional.only(end: 3),
              child: Icon(
                PhosphorIcons.star(PhosphorIconsStyle.fill),
                size: 12,
                color: palette.mutedText,
              ),
            ),
          ),
          TextSpan(text: rating.toLocalFixed(1)),
        ],
        for (final fact in after) TextSpan(text: fact),
      ];
      final spans = <InlineSpan>[];
      for (final part in parts) {
        // The star and its number are one fact.
        final joinsStar =
            part is TextSpan && spans.isNotEmpty && spans.last is WidgetSpan;
        if (spans.isNotEmpty && !joinsStar) {
          spans.add(const TextSpan(text: ' · '));
        }
        spans.add(part);
      }
      return Text.rich(TextSpan(style: style, children: spans));
    }

    if (_isMovie) {
      return SettledFutureBuilder<MovieDetails>(
        future: _movie,
        builder: (context, snapshot) {
          final runtime = snapshot.data?.runtime ?? 0;
          return line(<String>[
            if (runtime > 0) formatRuntime(Duration(minutes: runtime)),
          ]);
        },
      );
    }
    return SettledFutureBuilder<TVDetails>(
      future: _series,
      builder: (context, snapshot) {
        final seasons = snapshot.data?.numberOfSeasons ?? 0;
        return line(<String>[
          if (seasons == 1) tr('season_one'),
          if (seasons > 1)
            tr('seasons_count',
                namedArgs: <String, String>{'count': '$seasons'}),
        ]);
      },
    );
  }

  Widget _genrePills(BuildContext context) {
    return SettledFutureBuilder<List<Genres>>(
      future: _genres,
      builder: (context, snapshot) {
        final genres = (snapshot.data ?? const <Genres>[])
            .where((genre) => genre.genreID != null && genre.genreName != null)
            .toList(growable: false);
        if (genres.isEmpty) return const SizedBox.shrink();
        final details = AppDesign.of(context).details;
        if (isDesktop) {
          final tv = DesktopExperience.of(context).isTv;
          return Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Wrap(spacing: 4, runSpacing: 2, children: [
              for (final genre in genres)
                TextButton(
                  key: ValueKey('details-genre-${genre.genreID}'),
                  onPressed: () =>
                      openGenreCollection(context, _item.kind, genre),
                  style: TextButton.styleFrom(
                    foregroundColor: AppPalette.of(context).secondaryText,
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    minimumSize: Size(0, tv ? 44 : 30),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(genre.genreName!,
                      style: TextStyle(fontSize: tv ? 19 : 13)),
                ),
            ]),
          );
        }
        if (details != DetailsStyle.classic && details != DetailsStyle.banner) {
          // Genres as one quiet dotted line.
          return Padding(
            padding: const EdgeInsets.only(top: AppSpace.sm),
            child: Text(
              genres.take(4).map((g) => g.genreName!).join('  •  '),
              textAlign: _centered(context) ? TextAlign.center : null,
              style: AppType.metadata.copyWith(
                color: AppPalette.of(context).secondaryText,
                fontSize:
                    isDesktop && DesktopExperience.of(context).isTv ? 19 : 13,
              ),
            ),
          );
        }
        return Padding(
          padding: const EdgeInsets.only(top: AppSpace.md),
          child: Wrap(
            spacing: AppSpace.sm,
            runSpacing: AppSpace.sm,
            children: <Widget>[
              for (final genre in genres)
                ChoicePill(
                  spec: FilterChipSpec(
                    label: genre.genreName!,
                    onTap: () =>
                        openGenreCollection(context, _item.kind, genre),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  /// 4.6.1: the Play button is on every movie and series page. It used to
  /// hide when the item carried only a year ("2001" from Continue watching,
  /// add-on catalogs or an IMDb lookup) or no date at all, because
  /// DateTime.tryParse('2001') is null. An unreleased title still gets the
  /// button; the loader warns and shows the usual no-sources message.
  Widget _playButton(BuildContext context, WatchHistory history) {
    if (_isMovie) {
      final plan = detailsPlayFor(_item, history);
      return DetailsPlayButton(
        label: _playLabel(plan),
        resume: plan.resume,
        busy: _starting,
        onPressed: () => _run(() => _playMovie(elapsed: plan.resume?.elapsed)),
      );
    }
    return SettledFutureBuilder<TVDetails>(
      future: _series,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return SkeletonBlock(height: 48, radius: AppRadii.button);
        }
        final details = snapshot.data;
        final seasons =
            details == null ? const <Seasons>[] : _orderedSeasons(details);
        final plan = detailsPlayFor(
          _item,
          history,
          firstSeason: seasons.isEmpty ? 1 : seasons.first.seasonNumber,
        );
        _prefetchEpisode(plan.episode);
        return DetailsPlayButton(
          label: _playLabel(plan),
          resume: plan.resume,
          busy: _starting,
          onPressed: () => _run(() => _playSeries(history)),
        );
      },
    );
  }

  String _playLabel(DetailsPlay plan) {
    final episode = <String, String>{'episode': plan.episode ?? ''};
    return switch (plan.kind) {
      DetailsPlayKind.play => tr('play'),
      DetailsPlayKind.resume => tr('resume_title'),
      DetailsPlayKind.playEpisode => tr('play_episode', namedArgs: episode),
      DetailsPlayKind.resumeEpisode => tr('resume_episode', namedArgs: episode),
      DetailsPlayKind.nextEpisode => tr('next_episode'),
    };
  }

  Widget _downloadButton(BuildContext context, {bool compact = false}) {
    final dependencies = context.watch<AppDependencyProvider?>();
    if (!(dependencies?.displayDownloadButton ?? false)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: EdgeInsets.only(top: compact ? 0 : AppSpace.sm),
      child: SizedBox(
        width: double.infinity,
        child: PillButton(
          label: tr('download_action'),
          icon: PhosphorIcons.downloadSimple(),
          height: 48,
          background: designSecondaryColors(context).$1,
          foreground: designSecondaryColors(context).$2,
          onPressed:
              _starting ? null : () => _run(() => _playMovie(download: true)),
        ),
      ),
    );
  }

  /// 4.6.1: the overview from the details request (app language, English
  /// per field when untranslated), not the one the item arrived with: an
  /// add-on catalog or an English list hands over English text.
  /// 4.7.0: the overview the item came with is only shown for an item
  /// TMDB doesn't know; it may be in another language.
  String get _storedOverview => _item.hasTmdbId ? '' : _item.overview;

  Widget _synopsis(BuildContext context) {
    if (_isMovie) {
      return SettledFutureBuilder<MovieDetails>(
        future: _movie,
        builder: (context, snapshot) => _synopsisText(
            context, pickText(snapshot.data?.overview, _storedOverview)),
      );
    }
    return SettledFutureBuilder<TVDetails>(
      future: _series,
      builder: (context, snapshot) => _synopsisText(
          context, pickText(snapshot.data?.overview, _storedOverview)),
    );
  }

  Widget _synopsisText(BuildContext context, String overview) {
    final palette = AppPalette.of(context);
    if (overview.isEmpty) return const SizedBox.shrink();
    if (isDesktop) {
      return DesktopSynopsis(
          text: overview,
          expanded: _synopsisOpen,
          onToggle: () => setState(() => _synopsisOpen = !_synopsisOpen),
          moreLabel: tr('read_more'),
          lessLabel: tr('read_less'));
    }
    return Semantics(
      button: true,
      onTapHint: _synopsisOpen ? tr('read_less') : tr('read_more'),
      child: PadGestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _synopsisOpen = !_synopsisOpen),
        child: AnimatedSize(
          duration: const Duration(milliseconds: 200),
          alignment: AlignmentDirectional.topStart,
          child: Text(
            overview,
            maxLines: _synopsisOpen ? null : 3,
            overflow: _synopsisOpen ? null : TextOverflow.ellipsis,
            style: AppType.body.copyWith(
                color: palette.secondaryText,
                fontSize: isDesktop && DesktopExperience.of(context).isTv
                    ? 20
                    : null),
          ),
        ),
      ),
    );
  }

  Widget _creditLines(BuildContext context) {
    final palette = AppPalette.of(context);
    Widget line(String key, List<String> names) => Padding(
          padding: const EdgeInsets.only(top: AppSpace.sm),
          child: Text(
            tr(key, namedArgs: <String, String>{'names': names.join(', ')}),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppType.metadata.copyWith(
              color: palette.mutedText,
              fontSize:
                  isDesktop && DesktopExperience.of(context).isTv ? 18 : 13,
            ),
          ),
        );
    return SettledFutureBuilder<Credits>(
      future: _credits,
      builder: (context, snapshot) {
        final cast = starring(snapshot.data);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            if (cast.isNotEmpty) line('starring_line', cast),
            if (_isMovie)
              if (directors(snapshot.data) case final names
                  when names.isNotEmpty)
                line('director_line', names)
              else
                const SizedBox.shrink()
            else
              SettledFutureBuilder<TVDetails>(
                future: _series,
                builder: (context, series) {
                  final names = creators(series.data);
                  return names.isEmpty
                      ? const SizedBox.shrink()
                      : line('creators_line', names);
                },
              ),
          ],
        );
      },
    );
  }

  /// Streams from the installed Stremio add-ons, by IMDb id (and TMDB id
  /// for add-ons that take `tmdb:` ids). Series ask for an episode first.
  Future<void> _addonStreams() async {
    if (_addonOpening) return;
    setState(() => _addonOpening = true);
    try {
      await _openAddonStreams();
    } catch (_) {
      if (mounted) {
        showToast(
            context, tx('Could not load add-on streams. Please try again.'));
      }
    } finally {
      if (mounted) setState(() => _addonOpening = false);
    }
  }

  Future<void> _openAddonStreams() async {
    final origin = widget.onAddonStreams;
    if (origin != null) return origin(context);
    String? imdb;
    try {
      imdb = (await _links).imdbId;
    } catch (_) {}
    if (!mounted) return;
    if (_isMovie) {
      await showAddonStreams(
        context,
        type: 'movie',
        ids: stremioIdsFor(imdbId: imdb, tmdbId: _item.id),
        title: _item.title,
        subtitle: _item.releaseDate?.split('-').first,
      );
      return;
    }
    TVDetails? details;
    try {
      details = await _series;
    } catch (_) {}
    if (!mounted) return;
    final seasons = <(int, int)>[
      for (final s in details?.seasons ?? const <Seasons>[])
        if ((s.seasonNumber ?? 0) > 0 && (s.episodeCount ?? 0) > 0)
          (s.seasonNumber!, s.episodeCount!),
    ];
    final picked = await pickAddonEpisode(context, seasons);
    if (picked == null || !mounted) return;
    final (season, episode) = picked;
    await showAddonStreams(
      context,
      type: 'series',
      ids: stremioIdsFor(
          imdbId: imdb, tmdbId: _item.id, season: season, episode: episode),
      title: _item.title,
      subtitle: 'S$season:E$episode',
    );
  }

  Widget _actions(BuildContext context) {
    final saved = MyList.contains(context, _item);
    final kind = AppDesign.of(context).kind;
    final round = kind == DesignKind.prime || kind == DesignKind.disney;
    final listIcon = saved
        ? PhosphorIcons.check(PhosphorIconsStyle.bold)
        : PhosphorIcons.plus();
    final listLabel = switch (kind) {
      DesignKind.prime => tx('Watchlist'),
      DesignKind.apple => tx('Up Next'),
      _ => tr('my_list'),
    };
    return SettledFutureBuilder<Videos>(
      future: _videos,
      builder: (context, snapshot) {
        final trailer = pickTrailer(snapshot.data);
        final actions = <Widget>[
          if (trailer != null && (isDesktop || kind != DesignKind.netflix))
            DetailsAction(
              key: const ValueKey<String>('details-action-trailer'),
              icon: PhosphorIcons.filmStrip(),
              label: tr('trailer'),
              round: round,
              onPressed: () => openVideo(trailer),
            ),
          DetailsAction(
            key: const ValueKey<String>('details-action-list'),
            icon: listIcon,
            label: listLabel,
            round: round,
            onPressed: _toggleMyList,
          ),
          DetailsAction(
            icon: PhosphorIcons.shareNetwork(),
            label: tr('share'),
            round: round,
            onPressed: _share,
          ),
          if (addonStore.enabledStremio.isNotEmpty ||
              widget.onAddonStreams != null)
            DetailsAction(
              key: const ValueKey<String>('details-action-addons'),
              icon: PhosphorIcons.puzzlePiece(),
              label: tx('Add-ons'),
              busy: _addonOpening,
              round: round,
              onPressed: _addonStreams,
            ),
        ];
        if (isDesktop) {
          return Wrap(spacing: 10, runSpacing: 8, children: actions);
        }
        return Row(
          mainAxisAlignment: kind == DesignKind.disney
              ? MainAxisAlignment.center
              : MainAxisAlignment.start,
          children: <Widget>[
            for (final a in actions) Flexible(child: a),
          ],
        );
      },
    );
  }

  Widget _episodes(BuildContext context, WatchHistory history,
      {bool heading = true}) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    final dependencies = context.watch<AppDependencyProvider?>();
    return SettledFutureBuilder<TVDetails>(
      future: _series,
      builder: (context, snapshot) {
        final Widget body;
        if (snapshot.connectionState != ConnectionState.done) {
          body = Padding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            child: const SkeletonBlock(width: 140, height: 34),
          );
        } else if (snapshot.hasError || snapshot.data == null) {
          body = Padding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            child: DetailsMessage(
              message: tr('episodes_load_failed'),
              onRetry: _retry,
            ),
          );
        } else {
          final seasons = _orderedSeasons(snapshot.data!);
          if (seasons.isEmpty) return const SizedBox.shrink();
          final next = upNextFor(
            _item,
            episodes: history.episodes,
            upNext: history.upNext,
          );
          final watching = next != null &&
                  seasons.any((season) => season.seasonNumber == next.season)
              ? next.season
              : initialSeasonNumber(
                  seasons,
                  ResumePoint.forItem(
                    _item,
                    movies: history.movies,
                    episodes: history.episodes,
                  ),
                );
          body = EpisodesSection(
            series: _item,
            seasons: seasons,
            initialSeason: watching,
            loadSeason: _seasonEpisodes,
            watched: history.episodes,
            canPlay: dependencies?.displayWatchNowButton ?? true,
            canDownload: dependencies?.displayDownloadButton ?? false,
            onPlay: (episode, episodes) =>
                _run(() => _playEpisode(episode, episodes)),
            onDownload: (episode) => _run(() async {
              final episodes = await _seasonEpisodes(episode.seasonNumber ?? 0);
              await _playEpisode(episode, episodes, download: true);
            }),
            onOpen: _openEpisode,
            onSeasonInfo: _openSeason,
            now: widget.now,
          );
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: AppSpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (heading)
                Padding(
                  padding: EdgeInsetsDirectional.fromSTEB(
                    gutter,
                    0,
                    gutter,
                    AppSpace.md,
                  ),
                  child: Text(
                    tr('episodes'),
                    style: AppType.scaled(context, AppType.sectionHeader)
                        .copyWith(color: palette.foreground),
                  ),
                ),
              body,
            ],
          ),
        );
      },
    );
  }

  // --- Tabs ----------------------------------------------------------------

  List<Widget> _tabContent(
          BuildContext context, WatchHistory history, DetailsTab tab) =>
      switch (tab) {
        DetailsTab.episodes => <Widget>[
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: AppSpace.md),
                child: _episodes(context, history, heading: false),
              ),
            ),
          ],
        DetailsTab.moreLikeThis => _moreLikeThis(context),
        DetailsTab.trailers => _trailers(context),
        DetailsTab.about => _about(context),
      }
          .map((sliver) => tab == DetailsTab.moreLikeThis ||
                  // Episodes flow into columns on wide panes instead.
                  tab == DetailsTab.episodes ||
                  _contentWidth(context) < readableWidth
              ? sliver
              : SliverConstrainedCrossAxis(
                  maxExtent: readableWidth, sliver: sliver))
          .toList();

  /// Widest a text-like tab gets on a big monitor (trailers, about); the
  /// similar-titles grid and the episode columns always use the whole pane.
  static const double readableWidth = 1280;

  List<Widget> _moreLikeThis(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    const spacing = 10.0;
    final paneWidth = _contentWidth(context);
    final available = paneWidth - gutter * 2;
    final columns =
        ((available + spacing) / (140 + spacing)).floor().clamp(3, 6);
    final width = (available - spacing * (columns - 1)) / columns;
    if (_like.isEmpty) {
      return <Widget>[
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          sliver: SliverToBoxAdapter(
            child: _likeLoading
                ? Wrap(
                    spacing: spacing,
                    runSpacing: spacing,
                    children: <Widget>[
                      for (var i = 0; i < 6; i++)
                        SkeletonBlock(
                          width: width,
                          height: width / PosterCard.aspectRatio,
                        ),
                    ],
                  )
                : DetailsMessage(
                    message: _likeFailed
                        ? tr('check_connection')
                        : tr('nothing_here_yet'),
                    onRetry: _likeFailed ? _loadMoreLikeThis : null,
                  ),
          ),
        ),
      ];
    }
    final delegate = DesignCards.gridDelegate(context, width: paneWidth)
        as SliverGridDelegateWithFixedCrossAxisCount;
    final cell = (available -
            delegate.crossAxisSpacing * (delegate.crossAxisCount - 1)) /
        delegate.crossAxisCount;
    final rows =
        (MediaQuery.sizeOf(context).height / (cell / delegate.childAspectRatio))
                .ceil() +
            1;
    _likeWant = delegate.crossAxisCount * rows;
    if (_like.length < _likeWant) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _fillLikeGrid());
    }
    return <Widget>[
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: gutter),
        sliver: SliverGrid.builder(
          gridDelegate: delegate,
          itemCount: _like.length,
          itemBuilder: (context, index) => LayoutBuilder(
            builder: (context, c) =>
                DesignCards.card(context, _like[index], width: c.maxWidth),
          ),
        ),
      ),
      if (!_likeDone)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: AppSpace.lg),
            child: Center(
              child: _likeFailed
                  ? DetailsMessage(
                      message: tr('check_connection'),
                      onRetry: _loadMoreLikeThis,
                    )
                  : PillButton(
                      label: tr('show_more'),
                      busy: _likeLoading,
                      onPressed: _likeLoading ? null : _loadMoreLikeThis,
                    ),
            ),
          ),
        ),
    ];
  }

  List<Widget> _trailers(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    return <Widget>[
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: gutter),
        sliver: SliverToBoxAdapter(
          child: SettledFutureBuilder<Videos>(
            future: _videos,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const SkeletonBlock(height: 200);
              }
              if (snapshot.hasError) {
                return DetailsMessage(
                  message: tr('check_connection'),
                  onRetry: _retry,
                );
              }
              final videos = (snapshot.data?.result ?? const <Results>[])
                  .where((video) => (video.videoLink ?? '').isNotEmpty)
                  .toList(growable: false);
              if (videos.isEmpty) {
                return DetailsMessage(message: tr('nothing_here_yet'));
              }
              if (isDesktop) {
                return LayoutBuilder(builder: (context, box) {
                  final tv = DesktopExperience.of(context).isTv;
                  final columns =
                      (box.maxWidth / (tv ? 380 : 280)).floor().clamp(1, 4);
                  final width = (box.maxWidth - 20 * (columns - 1)) / columns;
                  return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Wrap(spacing: 20, runSpacing: 24, children: [
                        for (final video in videos)
                          SizedBox(
                              width: width, child: VideoTile(video: video)),
                      ]));
                });
              }
              return Column(
                children: <Widget>[
                  for (final video in videos)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpace.xl),
                      child: VideoTile(video: video),
                    ),
                ],
              );
            },
          ),
        ),
      ),
      SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: gutter),
        sliver: SliverToBoxAdapter(
          child: SettledFutureBuilder<Images>(
            future: _images,
            builder: (context, snapshot) {
              final images = snapshot.data;
              final backdrops = images?.backdrop ?? const <Backdrops>[];
              final posters = images?.poster ?? const <Posters>[];
              if (backdrops.isEmpty && posters.isEmpty) {
                return const SizedBox.shrink();
              }
              if (isDesktop) {
                final tv = DesktopExperience.of(context).isTv;
                return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Wrap(spacing: 20, runSpacing: 20, children: [
                      if (backdrops.isNotEmpty)
                        SizedBox(
                            width: tv ? 380 : 300,
                            child: ArtworkCard(
                                url: tmdbImageUrl(
                                    context, backdrops.first.filePath,
                                    size: 'w780/'),
                                icon: PhosphorIcons.images(),
                                title: tr('backdrop_plural', namedArgs: {
                                  'backdrop': '${backdrops.length}'
                                }),
                                onTap: () =>
                                    _openGallery(backdrops: backdrops))),
                      if (posters.isNotEmpty)
                        SizedBox(
                            width: tv ? 380 : 300,
                            child: ArtworkCard(
                                url: tmdbImageUrl(
                                    context, posters.first.posterPath,
                                    size: 'w780/'),
                                icon: PhosphorIcons.images(),
                                title: tr('poster_plural',
                                    namedArgs: {'poster': '${posters.length}'}),
                                onTap: () => _openGallery(posters: posters))),
                    ]));
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Padding(
                    padding: const EdgeInsets.only(bottom: AppSpace.md),
                    child: Text(
                      tr('images'),
                      style: AppType.sectionHeader.copyWith(
                        color: AppPalette.of(context).foreground,
                      ),
                    ),
                  ),
                  if (backdrops.isNotEmpty)
                    ArtworkCard(
                      url: tmdbImageUrl(
                        context,
                        backdrops.first.filePath,
                        size: 'w780/',
                      ),
                      icon: PhosphorIcons.images(),
                      title: tr('backdrop_plural', namedArgs: <String, String>{
                        'backdrop': '${backdrops.length}',
                      }),
                      onTap: () => _openGallery(backdrops: backdrops),
                    ),
                  if (backdrops.isNotEmpty && posters.isNotEmpty)
                    const SizedBox(height: AppSpace.md),
                  if (posters.isNotEmpty)
                    ArtworkCard(
                      url: tmdbImageUrl(
                        context,
                        posters.first.posterPath,
                        size: 'w780/',
                      ),
                      icon: PhosphorIcons.images(),
                      title: tr('poster_plural', namedArgs: <String, String>{
                        'poster': '${posters.length}',
                      }),
                      onTap: () => _openGallery(posters: posters),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    ];
  }

  void _openGallery({List<Backdrops>? backdrops, List<Posters>? posters}) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => HeroPhotoView(
          backdrops: backdrops,
          posters: posters,
          name: _item.title,
          imageType: backdrops != null ? 'backdrop' : 'poster',
        ),
      ),
    );
  }

  List<Widget> _about(BuildContext context) {
    if (isDesktop) return _desktopAbout(context);
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    Widget heading(String title) => Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
            gutter,
            AppSpace.xl,
            gutter,
            AppSpace.md,
          ),
          child: Text(
            title,
            style: AppType.sectionHeader.copyWith(color: palette.foreground),
          ),
        );
    return <Widget>[
      SliverToBoxAdapter(
        child: SettledFutureBuilder<Credits>(
          future: _credits,
          builder: (context, snapshot) {
            final credits = snapshot.data;
            final cast = credits?.cast ?? const <Cast>[];
            if (snapshot.connectionState != ConnectionState.done) {
              return Padding(
                padding: EdgeInsets.symmetric(horizontal: gutter),
                child: const SkeletonBlock(height: 120),
              );
            }
            if (cast.isEmpty) return const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SectionHeader(
                  title: switch (AppDesign.of(context).kind) {
                    DesignKind.prime ||
                    DesignKind.apple ||
                    DesignKind.disney =>
                      tx('Cast & crew'),
                    _ => tr('cast'),
                  },
                  onSeeAll:
                      credits == null ? null : () => _openCredits(credits),
                ),
                CastRow(cast: cast),
              ],
            );
          },
        ),
      ),
      if (_isMovie)
        SliverToBoxAdapter(
          child: SettledFutureBuilder<BelongsToCollection?>(
            future: _collection,
            builder: (context, snapshot) {
              final collection = snapshot.data;
              if (collection == null) return const SizedBox.shrink();
              return Padding(
                padding: EdgeInsetsDirectional.fromSTEB(
                  gutter,
                  AppSpace.xl,
                  gutter,
                  0,
                ),
                child: ArtworkCard(
                  url: tmdbImageUrl(
                    context,
                    collection.backdropPath ?? collection.posterPath,
                    size: 'w780/',
                  ),
                  aspectRatio: 21 / 9,
                  title: collection.name ?? tr('view_collection'),
                  subtitle: tr('view_collection'),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) => CollectionDetailsWidget(
                        belongsToCollection: collection,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      SliverToBoxAdapter(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            heading(tr(_isMovie ? 'movie_info' : 'tv_series_info')),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: _isMovie ? _movieInfo(context) : _seriesInfo(context),
            ),
          ],
        ),
      ),
      SliverToBoxAdapter(
        child: SettledFutureBuilder<ExternalLinks>(
          future: _links,
          builder: (context, snapshot) {
            final links = snapshot.data;
            if (links == null || !SocialLinks.any(links)) {
              return const SizedBox.shrink();
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                heading(tr('social_media_links')),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: gutter),
                  child: SocialLinks(links: links),
                ),
              ],
            );
          },
        ),
      ),
    ];
  }

  List<Widget> _desktopAbout(BuildContext context) {
    final palette = AppPalette.of(context);
    final tv = DesktopExperience.of(context).isTv;
    Widget heading(String title) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Text(title,
            style: AppType.sectionHeader
                .copyWith(color: palette.foreground, fontSize: tv ? 26 : 20)));
    final info =
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      heading(tr(_isMovie ? 'movie_info' : 'tv_series_info')),
      _isMovie ? _movieInfo(context) : _seriesInfo(context),
      const SizedBox(height: 24),
      SettledFutureBuilder<ExternalLinks>(
          future: _links,
          builder: (context, snap) {
            final links = snap.data;
            if (links == null || !SocialLinks.any(links)) {
              return const SizedBox.shrink();
            }
            return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  heading(tr('social_media_links')),
                  SocialLinks(links: links),
                ]);
          }),
    ]);
    final people =
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SettledFutureBuilder<Credits>(
          future: _credits,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const CastRowSkeleton();
            }
            final credits = snap.data;
            if (credits == null) {
              return DetailsMessage(
                  message: tr('check_connection'), onRetry: _retry);
            }
            if ((credits.cast ?? []).isEmpty && (credits.crew ?? []).isEmpty) {
              return const SizedBox.shrink();
            }
            return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(child: heading(tx('Cast & crew'))),
                    TextButton(
                        onPressed: () => _openCredits(credits),
                        child: Text(tx('See all')))
                  ]),
                  if ((credits.cast ?? []).isNotEmpty)
                    CastRow(cast: credits.cast!),
                ]);
          }),
      _creditLines(context),
      if (_isMovie)
        SettledFutureBuilder<BelongsToCollection?>(
            future: _collection,
            builder: (context, snap) {
              final collection = snap.data;
              if (collection == null) return const SizedBox.shrink();
              return Padding(
                  padding: const EdgeInsets.only(top: 24),
                  child: ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: tv ? 460 : 400),
                      child: ArtworkCard(
                        aspectRatio: 3,
                        url: tmdbImageUrl(context,
                            collection.backdropPath ?? collection.posterPath,
                            size: 'w780/'),
                        title: collection.name ?? tr('view_collection'),
                        subtitle: tr('view_collection'),
                        onTap: () => Navigator.of(context).push<void>(
                            MaterialPageRoute<void>(
                                builder: (_) => CollectionDetailsWidget(
                                    belongsToCollection: collection))),
                      )));
            }),
    ]);
    return [
      SliverPadding(
          padding: EdgeInsets.all(tv ? 36 : 24),
          sliver:
              SliverToBoxAdapter(child: LayoutBuilder(builder: (context, box) {
            if (box.maxWidth < (tv ? 1150 : 850)) {
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [info, const SizedBox(height: 28), people]);
            }
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(flex: 5, child: info),
              const SizedBox(width: 40),
              Expanded(flex: 6, child: people),
            ]);
          })))
    ];
  }

  void _openCredits(Credits credits) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _isMovie
            ? MovieCastAndCrew(credits: credits, title: _item.title)
            : CreditsScreen(
                credits: Future.value(credits),
                reload: () => _source.credits(_item),
                title: _item.title,
              ),
      ),
    );
  }

  Widget _info(
    BuildContext context,
    AsyncSnapshot<Object?> snapshot,
    List<(String, String?)> Function() rows,
  ) {
    if (snapshot.connectionState != ConnectionState.done) {
      return const SkeletonBlock(height: 160);
    }
    if (snapshot.hasError) {
      return DetailsMessage(message: tr('check_connection'), onRetry: _retry);
    }
    return InfoTable(
      rows: <(String, String)>[
        for (final (label, value) in rows())
          if ((value ?? '').trim().isNotEmpty) (label, value!.trim()),
      ],
    );
  }

  String? _date(String? value) {
    final date = DateTime.tryParse(value ?? '');
    if (date == null) return null;
    return DateFormat.yMMMMd(Localizations.localeOf(context).toString())
        .format(date);
  }

  String? _joined(Iterable<String?>? values) {
    final list = (values ?? const <String?>[])
        .whereType<String>()
        .where((value) => value.trim().isNotEmpty)
        .toList();
    return list.isEmpty ? null : list.join(', ');
  }

  Widget _movieInfo(BuildContext context) {
    // TMDB reports these amounts in USD; the OS currency is not a conversion.
    final currency = NumberFormat.simpleCurrency(
        locale: Localizations.localeOf(context).toString(), name: 'USD');
    return SettledFutureBuilder<MovieDetails>(
      future: _movie,
      builder: (context, snapshot) => _info(context, snapshot, () {
        final details = snapshot.data!;
        final runtime = details.runtime ?? 0;
        return <(String, String?)>[
          (tr('original_title'), details.originalTitle),
          (tr('status'), tmdbStatusLabel(details.status)),
          (tr('release_date'), _date(details.releaseDate ?? _item.releaseDate)),
          (
            tr('runtime'),
            runtime > 0 ? formatRuntime(Duration(minutes: runtime)) : null,
          ),
          (
            tr('original_language'),
            (details.originalLanguage ?? _item.movie?.originalLanguage)
                ?.toUpperCase(),
          ),
          (
            tr('spoken_language'),
            _joined(details.spokenLanguages?.map((l) => l.displayName)),
          ),
          (
            tr('budget'),
            (details.budget ?? 0) > 0 ? currency.format(details.budget) : null,
          ),
          (
            tr('revenue'),
            (details.revenue ?? 0) > 0
                ? currency.format(details.revenue)
                : null,
          ),
          (tr('tagline'), details.tagline),
          (
            tr('production_companies'),
            _joined(details.productionCompanies?.map((c) => c.name)),
          ),
          (
            tr('production_countries'),
            _joined(details.productionCountries?.map((c) => c.name)),
          ),
        ];
      }),
    );
  }

  Widget _seriesInfo(BuildContext context) {
    return SettledFutureBuilder<TVDetails>(
      future: _series,
      builder: (context, snapshot) => _info(context, snapshot, () {
        final details = snapshot.data!;
        final minutes =
            details.runtime?.whereType<num>().where((n) => n > 0).firstOrNull;
        return <(String, String?)>[
          (tr('original_title'), details.originalTitle),
          (tr('status'), tmdbStatusLabel(details.status)),
          (tr('first_aired'), _date(details.firstAirDate ?? _item.releaseDate)),
          (
            tr('runtime'),
            minutes != null
                ? formatRuntime(Duration(minutes: minutes.toInt()))
                : null,
          ),
          (
            tr('seasons'),
            (details.numberOfSeasons ?? 0) > 0
                ? '${details.numberOfSeasons}'
                : null,
          ),
          (
            tr('episodes'),
            (details.numberOfEpisodes ?? 0) > 0
                ? '${details.numberOfEpisodes}'
                : null,
          ),
          (
            tr('networks'),
            _joined(details.networks?.map((n) => n.networkName))
          ),
          (
            tr('original_language'),
            (details.originalLanguage ?? _item.series?.originalLanguage)
                ?.toUpperCase(),
          ),
          (
            tr('spoken_language'),
            _joined(details.spokenLanguages?.map((l) => l.displayName)),
          ),
          (tr('tagline'), details.tagline),
          (
            tr('production_companies'),
            _joined(details.productionCompanies?.map((c) => c.name)),
          ),
          (
            tr('production_countries'),
            _joined(details.productionCountries?.map((c) => c.name)),
          ),
        ];
      }),
    );
  }
}

class _TabsHeader extends SliverPersistentHeaderDelegate {
  const _TabsHeader({
    required this.tab,
    required this.tabs,
    required this.kind,
    required this.accent,
    required this.foreground,
    required this.muted,
    required this.background,
    required this.hairline,
    required this.onSelect,
    this.wide = false,
  });

  /// PC two-pane page: no solid band. The tabs sit on the page's blurred
  /// artwork wash, start-aligned with the grid under them, and only frost
  /// (blur + translucent page colour) once content scrolls beneath.
  final bool wide;

  final DetailsTab tab;
  final List<DetailsTab> tabs;
  final DesignKind kind;
  final Color accent;
  final Color foreground;
  final Color muted;
  final Color background;
  final Color hairline;
  final ValueChanged<DetailsTab> onSelect;

  static const _height = FilterChips.height + AppSpace.md * 2;
  static const _wideHeight = _height + AppSpace.md;

  @override
  double get minExtent => wide ? _wideHeight : _height;

  @override
  double get maxExtent => wide ? _wideHeight : _height;

  Widget _surface(BuildContext context, bool scrolled, Widget child) {
    if (!wide) {
      return DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          border: Border(
            bottom: BorderSide(
              color: kind != DesignKind.classic || scrolled
                  ? hairline
                  : background,
            ),
          ),
        ),
        child: child,
      );
    }
    final body = AnimatedContainer(
      key: const ValueKey<String>('details-tabs-surface'),
      duration: const Duration(milliseconds: 160),
      padding: const EdgeInsets.only(top: AppSpace.md),
      decoration: BoxDecoration(
        color: scrolled
            ? background.withValues(alpha: .62)
            : background.withValues(alpha: 0),
        border: Border(
          bottom: BorderSide(
            color: scrolled ? hairline : hairline.withValues(alpha: 0),
          ),
        ),
      ),
      child: child,
    );
    if (!scrolled || MediaQuery.of(context).disableAnimations) return body;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: body,
      ),
    );
  }

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    final scrolled = overlapsContent || shrinkOffset > 0;
    if (kind == DesignKind.classic) {
      final chips = FilterChips(
        chips: <FilterChipSpec>[
          for (final option in tabs)
            FilterChipSpec(
              label: detailsTabLabel(option, kind),
              selected: option == tab,
              onTap: () => onSelect(option),
            ),
        ],
      );
      return _surface(
        context,
        scrolled,
        wide
            ? Align(
                alignment: AlignmentDirectional.centerStart,
                child: Padding(
                  padding: EdgeInsetsDirectional.only(
                      start: AppSpace.gutter(context)),
                  child: chips,
                ),
              )
            : Center(child: chips),
      );
    }
    // Text tabs. Netflix-style marks the open one with a red bar above it,
    // the others with a line under it.
    final top = kind == DesignKind.netflix;
    final bar = top ? const Color(0xFFE50914) : foreground;
    final gutter = AppSpace.gutter(context);
    return _surface(
      context,
      scrolled,
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter - AppSpace.sm),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            for (final option in tabs)
              Semantics(
                selected: option == tab,
                button: true,
                child: InkWell(
                  key: ValueKey<String>('details-tab-${option.name}'),
                  onTap: () {
                    HapticFeedback.selectionClick();
                    onSelect(option);
                  },
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                    // Bars hug the label (the Netflix-style red one right
                    // on top of it, the others right under it), as wide as
                    // the word, not floating at the header's edges.
                    child: Center(
                      child: IntrinsicWidth(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            if (top) ...<Widget>[
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                height: 4,
                                decoration: BoxDecoration(
                                  color:
                                      option == tab ? bar : Colors.transparent,
                                  borderRadius: const BorderRadius.vertical(
                                      bottom: Radius.circular(2)),
                                ),
                              ),
                              const SizedBox(height: 10),
                            ],
                            Text(
                              kind == DesignKind.disney
                                  ? detailsTabLabel(option, kind).toUpperCase()
                                  : detailsTabLabel(option, kind),
                              maxLines: 1,
                              textAlign: TextAlign.center,
                              style: AppType.button.copyWith(
                                fontFamily: option == tab
                                    ? AppType.bold
                                    : AppType.semiBold,
                                fontSize: kind == DesignKind.disney ? 14 : 15,
                                letterSpacing:
                                    kind == DesignKind.disney ? 1.2 : null,
                                color: option == tab ? foreground : muted,
                              ),
                            ),
                            if (!top) ...<Widget>[
                              const SizedBox(height: 8),
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                height: 3,
                                decoration: BoxDecoration(
                                  color:
                                      option == tab ? bar : Colors.transparent,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  bool shouldRebuild(_TabsHeader oldDelegate) =>
      tab != oldDelegate.tab ||
      kind != oldDelegate.kind ||
      tabs.length != oldDelegate.tabs.length ||
      wide != oldDelegate.wide ||
      background != oldDelegate.background ||
      foreground != oldDelegate.foreground ||
      hairline != oldDelegate.hairline;
}
