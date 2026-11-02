import '../../mobile/widgets/skeletons.dart';
import '../../l10n/tx.dart';
import '../../design/skeleton.dart';
import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../constants/api_constants.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../constants/app_constants.dart';
import '../../mobile/widgets/media_art.dart';
import '../../provider/settings_provider.dart';
import '../addon_runtime.dart';
import '../addon_store.dart';
import '../flixquest_addon.dart';
import '../stremio_models.dart';
import '../addon_media.dart';
import '../../catalog/media_item.dart';
import '../../design/design_cards.dart';
import '../../mobile/widgets/media_rows.dart' show PosterRow;
import '../../mobile/widgets/page_kit.dart';
import '../../mobile/playback.dart';
import '../../mobile/queue_playback.dart';
import 'package:flixquest/perf/settled_future.dart';

/// RPDB poster for an add-on title when RPDB is on and we know an IMDb or
/// TMDB id; null otherwise.
String? rpdbForMeta(BuildContext context, StremioMeta meta) {
  final on =
      Provider.of<SettingsProvider?>(context, listen: false)?.rpdbPosters ??
          false;
  if (!on) return null;
  final kind = meta.type == 'series' ? 'series' : 'movie';
  if (meta.imdbId != null) {
    return '$RPDB_BASE_URL$RPDB_API_KEY/imdb/poster-default/${meta.imdbId}.jpg';
  }
  if (meta.tmdbId != null) {
    return '$RPDB_BASE_URL$RPDB_API_KEY/tmdb/poster-default/$kind-${meta.tmdbId}.jpg';
  }
  return null;
}

/// The card style the theme add-ons ask for, or null.
AddonCardStyle? addonCardStyle(BuildContext context) =>
    Provider.of<AddonStore?>(context)?.theme.card;

/// An image with fallbacks: [urls] tried in order, then [fallback].
class FallbackImage extends StatelessWidget {
  const FallbackImage({
    required this.urls,
    required this.width,
    this.fit = BoxFit.cover,
    this.fallback,
    super.key,
  });

  final List<String?> urls;
  final double width;
  final BoxFit fit;
  final Widget? fallback;

  /// Tests set this to draw the fallbacks instead of loading images, which
  /// needs the platform cache directories.
  @visibleForTesting
  static bool offline = false;

  @override
  Widget build(BuildContext context) {
    if (offline) return fallback ?? const ArtPlaceholder();
    final list = urls.whereType<String>().where((u) => u.isNotEmpty).toList();
    return _build(context, list);
  }

  Widget _build(BuildContext context, List<String> list) {
    if (list.isEmpty) return fallback ?? const ArtPlaceholder();
    final palette = AppPalette.of(context);
    return CachedNetworkImage(
      cacheManager: cacheProp(),
      imageUrl: list.first,
      memCacheWidth: (width * MediaQuery.devicePixelRatioOf(context)).round(),
      fit: fit,
      fadeInDuration: const Duration(milliseconds: 160),
      placeholder: (_, __) => ColoredBox(color: palette.raisedSurface),
      errorWidget: (_, __, ___) => _build(context, list.sublist(1)),
    );
  }
}

/// A 2:3 poster for an add-on title; tap opens the add-on details page.
class AddonPosterTile extends StatelessWidget {
  const AddonPosterTile({required this.meta, required this.width, super.key});

  final StremioMeta meta;
  final double width;

  @override
  Widget build(BuildContext context) =>
      DesignCards.card(context, mediaItemForMeta(meta), width: width);
}

class PosterTitleOverlay extends StatelessWidget {
  const PosterTitleOverlay({required this.title, super.key});
  final String title;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.bottomCenter,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: <Color>[Colors.transparent, Color(0xCC000000)],
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 18, 6, 6),
            child: SizedBox(
              width: double.infinity,
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppType.metadata
                    .copyWith(color: Colors.white, fontSize: 12, height: 1.15),
              ),
            ),
          ),
        ),
      );
}

/// A horizontal row of add-on posters under a header.
class AddonMetaRow extends StatelessWidget {
  const AddonMetaRow({
    required this.title,
    required this.items,
    this.kicker,
    this.onSeeAll,
    this.playlist = false,
    super.key,
  });

  final String title;
  final String? kicker;
  final List<StremioMeta> items;
  final VoidCallback? onSeeAll;

  /// A catalog or playlist: Play on each card and "Play all" on the header,
  /// the rest queued.
  final bool playlist;

  @override
  Widget build(BuildContext context) {
    final media = <MediaItem>[for (final m in items) mediaItemForMeta(m)];
    final canPlay = playlist && MobilePlayback.canPlay(context);
    // The same row and cards as the app's own rows.
    return PosterRow(
      title: title,
      kicker: kicker,
      items: media,
      badgeFor: (_) => null,
      onSeeAll: onSeeAll,
      onPlayItem: canPlay
          ? (i) => unawaited(QueuePlayback.playFrom(context, title, media, i))
          : null,
    );
  }
}

/// One add-on catalog as a home row. Loads once per session; hides itself
/// when the catalog is empty or fails.
class AddonCatalogRow extends StatefulWidget {
  const AddonCatalogRow({required this.ref, this.showAddon = true, super.key});
  final AddonCatalogRef ref;

  /// The add-on's name over the title; off under a section already named.
  final bool showAddon;

  /// Session cache, so switching tabs doesn't refetch.
  static final Map<String, Future<List<StremioMeta>>> _cache =
      <String, Future<List<StremioMeta>>>{};
  static void clearCache() => _cache.clear();

  @override
  State<AddonCatalogRow> createState() => _AddonCatalogRowState();
}

class _AddonCatalogRowState extends State<AddonCatalogRow> {
  late Future<List<StremioMeta>> _items;

  @override
  void initState() {
    super.initState();
    final key = '${widget.ref.addon.key}|${widget.ref.rowId}';
    _items = AddonCatalogRow._cache.putIfAbsent(
      key,
      () => widget.ref.load(addonStore.client).catchError((Object e) {
        AddonCatalogRow._cache.remove(key);
        debugPrint('[Addons] ${widget.ref.rowId}: $e');
        return const <StremioMeta>[];
      }),
    );
  }

  @override
  Widget build(BuildContext context) => SettledFutureBuilder<List<StremioMeta>>(
        future: _items,
        builder: (context, snap) {
          final items = snap.data;
          if (items == null || items.isEmpty) {
            // Keep the place while loading so the page doesn't jump much.
            return snap.connectionState == ConnectionState.done
                ? const SizedBox.shrink()
                : SkeletonPulse(
                    label: tx('Loading'), child: const PosterRowSkeleton());
          }
          return Padding(
            padding: EdgeInsets.zero,
            child: AddonMetaRow(
              title: widget.ref.title,
              kicker:
                  widget.showAddon ? widget.ref.addon.name.toUpperCase() : null,
              items: items,
              playlist: true,
              onSeeAll: () => Navigator.of(context).push<void>(
                MaterialPageRoute<void>(
                  builder: (_) => AddonCatalogScreen(ref: widget.ref),
                ),
              ),
            ),
          );
        },
      );
}

/// A whole catalog as a grid, paged with `skip`, filtered by `genre`.
class AddonCatalogScreen extends StatefulWidget {
  const AddonCatalogScreen({required this.ref, super.key});
  final AddonCatalogRef ref;

  @override
  State<AddonCatalogScreen> createState() => _AddonCatalogScreenState();
}

class _AddonCatalogScreenState extends State<AddonCatalogScreen> {
  final List<StremioMeta> _items = <StremioMeta>[];
  final Set<String> _ids = <String>{};
  final ScrollController _scroll = ScrollController();
  String? _genre;
  bool _loading = false;
  bool _done = false;
  Object? _error;

  bool get _pages => widget.ref.catalog.supportsExtra('skip');

  @override
  void initState() {
    super.initState();
    final genre = widget.ref.catalog.extraNamed('genre');
    if (genre != null && genre.isRequired && genre.options.isNotEmpty) {
      _genre = genre.options.first;
    }
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 600) _more();
    });
    _more();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _more() async {
    if (_loading || _done) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    final genre = _genre;
    try {
      final page =
          await widget.ref.load(addonStore.client, extra: <String, String>{
        if (genre != null) 'genre': genre,
        if (_items.isNotEmpty) 'skip': '${_items.length}',
      });
      if (!mounted || genre != _genre) return;
      final fresh = page.where((m) => _ids.add(m.id)).toList();
      setState(() {
        _items.addAll(fresh);
        _done = !_pages || fresh.isEmpty;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<MediaItem> _media() =>
      <MediaItem>[for (final m in _items) mediaItemForMeta(m)];

  void _pick(String? genre) {
    setState(() {
      _genre = genre;
      _items.clear();
      _ids.clear();
      _done = false;
      _loading = false;
    });
    _more();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    final genres = widget.ref.catalog.genres;
    final genreRequired =
        widget.ref.catalog.extraNamed('genre')?.isRequired ?? false;
    return Scaffold(
      backgroundColor: palette.page,
      appBar: PageAppBar(
        title: widget.ref.title,
      ),
      // The grid's width comes from the box, not a SliverLayoutBuilder:
      // sliver constraints change every scrolled frame, which rebuilt every
      // card on every frame.
      body: LayoutBuilder(
          builder: (context, box) => CustomScrollView(
                controller: _scroll,
                slivers: <Widget>[
                  if (genres.isNotEmpty)
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 48,
                        child: ListView(
                          scrollDirection: Axis.horizontal,
                          padding: EdgeInsets.symmetric(
                              horizontal: gutter, vertical: 6),
                          children: <Widget>[
                            if (!genreRequired)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(tx('All')),
                                  selected: _genre == null,
                                  onSelected: (_) => _pick(null),
                                ),
                              ),
                            for (final g in genres)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                  label: Text(g),
                                  selected: _genre == g,
                                  onSelected: (_) => _pick(g),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                        gutter, AppSpace.md, gutter, AppSpace.md),
                    sliver: Builder(
                      builder: (context) {
                        return SliverGrid.builder(
                          gridDelegate: DesignCards.gridDelegate(context,
                              width: box.maxWidth - 2 * gutter),
                          itemCount: _items.length,
                          itemBuilder: (context, i) => LayoutBuilder(
                            builder: (context, c) {
                              final item = mediaItemForMeta(_items[i]);
                              final card = DesignCards.card(context, item,
                                  width: c.maxWidth);
                              if (!MobilePlayback.canPlay(context)) return card;
                              return CardPlayButton(
                                title: item.title,
                                onPlay: () => unawaited(QueuePlayback.playFrom(
                                    context, widget.ref.title, _media(), i)),
                                child: card,
                              );
                            },
                          ),
                        );
                      },
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(AppSpace.xl),
                      child: Center(
                        child: _loading
                            ? const CircularProgressIndicator()
                            : _error != null
                                ? TextButton(
                                    onPressed: _more, child: Text(tx('Retry')))
                                : _items.isEmpty && _done
                                    ? Text(tx('Nothing here.'),
                                        style: AppType.body
                                            .copyWith(color: palette.mutedText))
                                    : const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ],
              )),
    );
  }
}

/// Add-on search results for [query]: one row per searchable catalog that
/// found something. Waits for typing to pause.
class AddonSearchSection extends StatefulWidget {
  const AddonSearchSection({required this.query, this.addonKey, super.key});
  final String query;

  /// Only this add-on's catalogs, when set.
  final String? addonKey;

  @override
  State<AddonSearchSection> createState() => _AddonSearchSectionState();
}

class _AddonSearchSectionState extends State<AddonSearchSection> {
  Timer? _debounce;
  String _searched = '';
  List<(AddonCatalogRef, Future<List<StremioMeta>>)> _rows = const [];

  @override
  void initState() {
    super.initState();
    _schedule();
  }

  @override
  void didUpdateWidget(AddonSearchSection old) {
    super.didUpdateWidget(old);
    if (old.query != widget.query || old.addonKey != widget.addonKey) {
      _searched = '';
      _schedule();
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () {
      final q = widget.query.trim();
      if (!mounted || q == _searched) return;
      setState(() {
        _searched = q;
        _rows = q.length < 2
            ? const []
            : <(AddonCatalogRef, Future<List<StremioMeta>>)>[
                for (final ref in addonStore.searchCatalogs())
                  if (widget.addonKey == null ||
                      ref.addon.key == widget.addonKey)
                    (
                      ref,
                      ref.load(addonStore.client, extra: <String, String>{
                        'search': q
                      }).catchError((Object _) => const <StremioMeta>[]),
                    ),
              ];
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_rows.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        const SizedBox(height: AppSpace.lg),
        for (final (ref, future) in _rows)
          SettledFutureBuilder<List<StremioMeta>>(
            key: ValueKey<String>('${ref.addon.key}|${ref.rowId}|$_searched'),
            future: future,
            builder: (context, snap) {
              final items = snap.data ?? const <StremioMeta>[];
              if (items.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(bottom: AppSpace.rowGap),
                child: AddonMetaRow(
                  title: ref.title,
                  kicker: tx('{0} · add-on', [ref.addon.name]).toUpperCase(),
                  items: items,
                ),
              );
            },
          ),
      ],
    );
  }
}
