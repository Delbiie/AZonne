import '../../l10n/content_language.dart';
import '../../desktop/platform.dart';
import '../../desktop/experience/desktop_experience.dart';
import '../../desktop/experience/details_layout.dart';
import '../../mobile/widgets/details_parts.dart';
import '../../mobile/widgets/pill_button.dart';
import '../../models/videos.dart';
import '../addon_media.dart';
import 'dart:async';
import '../../l10n/tx.dart';

import 'package:flutter/material.dart';
import 'package:easy_localization/easy_localization.dart' show tr;
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/endpoints.dart';
import '../../catalog/media_item.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../functions/network.dart';
import '../../functions/tmdb_localize.dart';
import '../../mobile/playback.dart';
import '../../mobile/widgets/poster_card.dart';
import '../../provider/app_dependency_provider.dart';
import '../../provider/settings_provider.dart';
import '../addon_aggregate.dart';
import '../addon_runtime.dart';
import '../stremio_models.dart';
import 'addon_streams.dart';
import 'addon_widgets.dart';
import '../../sources/addon_smart_play.dart';
import 'package:flixquest/perf/settled_future.dart';
import '../../design/toast.dart';

Future<void> openAddonMeta(BuildContext context, StremioMeta meta) =>
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => AddonMetaScreen(preview: meta)),
    );

/// Resolves an IMDb id to a AZonne (TMDB) title, or null.
Future<MediaItem?> tmdbItemForImdb(
  BuildContext context,
  String imdbId,
  String type,
) async {
  final settings = context.read<SettingsProvider>();
  final deps = context.read<AppDependencyProvider>();
  final found = await findByExternalId(
    Endpoints.findByExternalId(
        imdbId, 'imdb_id', tmdbLanguage(settings.appLanguage)),
    settings.enableProxy,
    deps.tmdbProxy,
  );
  final series = type == 'series';
  final match = series ? (found.tv ?? found.movie) : (found.movie ?? found.tv);
  if (match == null) return null;
  final isTv = identical(match, found.tv);
  return MediaItem(
    kind: isTv ? MediaKind.series : MediaKind.movie,
    id: match.id,
    title: match.title ?? '',
    overview: match.overview ?? '',
    posterPath: match.posterPath,
    backdropPath: match.backdropPath,
    rating: null,
    releaseDate: null,
  );
}

/// An add-on title: what the add-on says about it, its episodes, and its
/// streams from every add-on that has some.
class AddonMetaScreen extends StatefulWidget {
  const AddonMetaScreen({required this.preview, super.key});
  final StremioMeta preview;

  @override
  State<AddonMetaScreen> createState() => _AddonMetaScreenState();
}

class _AddonMetaScreenState extends State<AddonMetaScreen>
    with FollowsContentLanguage {
  late Future<StremioMeta?> _meta;

  /// 4.6.1: the TMDB overview in the app language for an add-on title with
  /// an IMDb id. Stremio add-ons send English text unless their own config
  /// sets a language.
  late Future<String?> _localOverview;
  int? _season;
  String? _section;
  bool _expandedOverview = false;
  final ScrollController _scroll = ScrollController();
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _meta = fetchMeta(addonStore, widget.preview.type, widget.preview.id)
        .catchError((Object _) => null);
    _localOverview = _askLocalOverview();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// 4.7.0 item L: the overview again in the new app language.
  @override
  void onContentLanguageChanged() {
    setState(() => _localOverview = _askLocalOverview());
  }

  Future<String?> _askLocalOverview() {
    final language = context.read<SettingsProvider>().appLanguage;
    return isEnglish(tmdbLanguage(language))
        ? Future<String?>.value()
        : _meta.then((meta) async {
            final imdb = meta?.imdbId ?? widget.preview.imdbId;
            if (imdb == null || !mounted) return null;
            final item = await tmdbItemForImdb(
                context, imdb, meta?.type ?? widget.preview.type);
            return item?.overview;
          }).catchError((Object _) => null);
  }

  Future<void> _openNative(StremioMeta meta) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final item = await nativeItemFor(mediaItemForMeta(meta));
      if (!mounted) return;
      if (item == null) {
        showToast(context, tx('Not found on TMDB.'));
      } else {
        await MobilePlayback.openDetails(context, item, addon: meta);
      }
    } catch (_) {
      if (mounted) {
        showToast(context, tx('Could not reach TMDB.'));
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  List<String> _ids(StremioMeta meta, StremioVideo? video) => <String>{
        if (video != null) video.id else meta.playId,
        ...stremioIdsFor(
          imdbId: meta.imdbId,
          tmdbId: meta.tmdbId,
          season: video?.season,
          episode: video?.episode,
        ),
      }.toList();

  /// Play: every stream add-on at once, the best auto-played.
  void _play(StremioMeta meta, {StremioVideo? video}) {
    unawaited(smartPlayAddonTitle(
      context,
      type: meta.type.isEmpty ? 'movie' : meta.type,
      ids: _ids(meta, video),
      title: meta.name,
      subtitle: video == null
          ? meta.releaseInfo
          : 'S${video.season ?? 0}:E${video.episode ?? 0} · ${video.title}',
    ));
  }

  void _streams(StremioMeta meta, {StremioVideo? video}) {
    final ids = <String>{
      if (video != null) video.id else meta.id,
      ...stremioIdsFor(
        imdbId: meta.imdbId,
        tmdbId: meta.tmdbId,
        season: video?.season,
        episode: video?.episode,
      ),
    }.toList();
    showAddonStreams(
      context,
      type: meta.type.isEmpty ? 'movie' : meta.type,
      ids: ids,
      title: meta.name,
      subtitle: video == null
          ? meta.releaseInfo
          : 'S${video.season ?? 0}:E${video.episode ?? 0} · ${video.title}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Scaffold(
      backgroundColor: palette.page,
      body: SettledFutureBuilder<StremioMeta?>(
        future: _meta,
        builder: (context, snap) {
          final meta = snap.data ?? widget.preview;
          final loading = snap.connectionState != ConnectionState.done;
          return isDesktop
              ? _desktopBody(context, meta, loading,
                  failed: !loading && snap.data == null)
              : _body(context, meta, loading);
        },
      ),
    );
  }

  Widget _desktopBody(BuildContext context, StremioMeta meta, bool loading,
      {required bool failed}) {
    final tv = DesktopExperience.of(context).isTv;
    final palette = AppPalette.of(context);
    final seasons = meta.seasons;
    final season = _season ?? seasons.firstOrNull;
    final episodes = season == null ? meta.videos : meta.episodesOf(season);
    final series = meta.type == 'series' ||
        seasons.isNotEmpty ||
        (meta.type == 'anime' || meta.type == 'tv') && meta.videos.isNotEmpty;
    final section = _section ?? (series ? 'episodes' : 'about');
    final facts = [
      meta.releaseInfo,
      meta.runtime,
      if (meta.imdbRating != null) 'IMDb ${meta.imdbRating}'
    ].whereType<String>().where((s) => s.isNotEmpty).join('  ·  ');
    final inset = tv ? 36.0 : 24.0;
    Widget spaced(Widget child) => Padding(
        padding: EdgeInsets.symmetric(horizontal: inset, vertical: 16),
        child: child);
    return DesktopDetailsLayout(
        title: meta.name,
        controller: _scroll,
        slivers: [
          SliverToBoxAdapter(
              child: DesktopDetailsHero(
            artwork: FallbackImage(
                urls: [meta.background, meta.poster],
                width: MediaQuery.sizeOf(context).width),
            poster: FallbackImage(
                urls: [rpdbForMeta(context, meta), meta.poster], width: 152),
            summary: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(meta.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.heroTitle.copyWith(
                          color: palette.foreground,
                          fontSize: tv ? 42 : 30,
                          height: 1.1)),
                  if (facts.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(facts,
                        style: TextStyle(
                            color: palette.mutedText, fontSize: tv ? 20 : 14)),
                  ],
                  if (meta.genres.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Text(meta.genres.join('  ·  '),
                        maxLines: 2,
                        style: TextStyle(
                            color: palette.secondaryText,
                            fontSize: tv ? 19 : 13)),
                  ],
                  const SizedBox(height: 14),
                  SettledFutureBuilder<String?>(
                      future: _localOverview,
                      builder: (context, snap) {
                        final description =
                            pickText(snap.data, meta.description);
                        if (description.isEmpty) return const SizedBox.shrink();
                        return DesktopSynopsis(
                            text: description,
                            expanded: _expandedOverview,
                            onToggle: () => setState(
                                () => _expandedOverview = !_expandedOverview),
                            moreLabel: tr('read_more'),
                            lessLabel: tr('read_less'));
                      }),
                  const SizedBox(height: 18),
                  Wrap(spacing: 12, runSpacing: 10, children: [
                    PillButton(
                        key: const ValueKey('addon-play'),
                        label: series && episodes.isNotEmpty
                            ? '${tx('Play')} · S${episodes.first.season ?? 1}:E${episodes.first.episode ?? 1}'
                            : tx('Play'),
                        primary: true,
                        icon: Icons.play_arrow_rounded,
                        onPressed: () => _play(meta,
                            video: series ? episodes.firstOrNull : null)),
                    PillButton(
                        label: tx('Streams'),
                        icon: Icons.list_rounded,
                        onPressed: () => _streams(meta,
                            video: series ? episodes.firstOrNull : null)),
                  ]),
                  const SizedBox(height: 10),
                  TextButton.icon(
                      onPressed: _opening ? null : () => _openNative(meta),
                      icon: const Icon(Icons.info_outline_rounded),
                      label: Text(tx('Open in AZonne details'),
                          style: TextStyle(fontSize: tv ? 18 : 13))),
                ]),
          )),
          SliverPersistentHeader(
              pinned: true,
              delegate: DesktopDetailsTabs(
                tabs: [
                  if (series) ('episodes', tx('Episodes')),
                  ('about', tx('Details')),
                  if (meta.trailerYtIds.isNotEmpty) ('trailers', tx('Trailers'))
                ],
                selected: section,
                tv: tv,
                onSelected: (value) => setState(() => _section = value),
              )),
          if (loading)
            const SliverToBoxAdapter(child: LinearProgressIndicator()),
          if (failed)
            SliverToBoxAdapter(
                child: spaced(DetailsMessage(
                    message: tx('Could not load add-on details.'),
                    onRetry: () => setState(() {
                          _meta = fetchMeta(addonStore, widget.preview.type,
                                  widget.preview.id)
                              .catchError((Object _) => null);
                          _localOverview = _askLocalOverview();
                        })))),
          if (section == 'episodes') ...[
            if (seasons.isNotEmpty)
              SliverToBoxAdapter(
                  child: spaced(Align(
                alignment: AlignmentDirectional.centerStart,
                child: SizedBox(
                    width: tv ? 340 : 260,
                    child: DropdownButtonFormField<int>(
                      key: ValueKey('addon-season-$season'),
                      initialValue: season,
                      isExpanded: true,
                      menuMaxHeight: MediaQuery.sizeOf(context).height * .6,
                      itemHeight: tv ? 64 : 48,
                      decoration: InputDecoration(
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12)),
                          contentPadding: EdgeInsets.symmetric(
                              horizontal: 18, vertical: tv ? 16 : 10)),
                      items: [
                        for (final number in seasons)
                          DropdownMenuItem(
                              value: number,
                              child: Text(
                                  number == 0
                                      ? tx('Specials')
                                      : tx('Season {0}', [number]),
                                  style: TextStyle(fontSize: tv ? 21 : 15)))
                      ],
                      onChanged: (number) => setState(() => _season = number),
                    )),
              ))),
            if (episodes.isEmpty && !loading)
              SliverToBoxAdapter(
                  child: spaced(Text(tx('No episodes available.'),
                      style: TextStyle(color: palette.mutedText)))),
            SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: inset),
                sliver: SliverList.builder(
                    itemCount: episodes.length,
                    itemBuilder: (context, index) => _desktopEpisode(
                        context, meta, episodes[index], index))),
          ],
          if (section == 'about')
            SliverToBoxAdapter(
                child: spaced(Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  if ((meta.description ?? '').isNotEmpty) ...[
                    Text(meta.description!,
                        style: TextStyle(
                            color: palette.secondaryText,
                            fontSize: tv ? 21 : 15,
                            height: 1.5)),
                    const SizedBox(height: 24),
                  ],
                  InfoTable(rows: [
                    if (meta.cast.isNotEmpty)
                      (tx('Cast'), meta.cast.join(', ')),
                    if (meta.directors.isNotEmpty)
                      (tx('Director'), meta.directors.join(', ')),
                    if (meta.writers.isNotEmpty)
                      (tx('Writer'), meta.writers.join(', ')),
                    if (meta.genres.isNotEmpty)
                      (tx('Genres'), meta.genres.join(', ')),
                    if (meta.releaseInfo != null)
                      (tx('Year'), meta.releaseInfo!),
                    if (meta.runtime != null) (tx('Runtime'), meta.runtime!),
                    if (meta.country != null) (tx('Country'), meta.country!),
                    if (meta.language != null) (tx('Language'), meta.language!),
                    if (meta.imdbRating != null) ('IMDb', meta.imdbRating!),
                  ]),
                  Wrap(spacing: 12, runSpacing: 8, children: [
                    for (final link in meta.links)
                      if (Uri.tryParse(link.url ?? '') case final uri?
                          when {'http', 'https'}.contains(uri.scheme))
                        TextButton.icon(
                            onPressed: () => launchUrl(uri,
                                mode: LaunchMode.externalApplication),
                            icon: const Icon(Icons.open_in_new_rounded),
                            label:
                                Text(link.name.isEmpty ? uri.host : link.name)),
                  ]),
                ]))),
          if (section == 'trailers')
            SliverToBoxAdapter(
                child: spaced(Wrap(
              spacing: 16,
              runSpacing: 16,
              children: [
                for (final id in meta.trailerYtIds.toSet())
                  SizedBox(
                      width: tv ? 360 : 280,
                      child: ArtworkCard(
                        url:
                            'https://i.ytimg.com/vi/${Uri.encodeComponent(id)}/hqdefault.jpg',
                        title: tx('Trailer'),
                        icon: Icons.play_arrow_rounded,
                        onTap: () =>
                            openVideo(Results(videoLink: id, site: 'YouTube')),
                      ))
              ],
            ))),
        ]);
  }

  Widget _desktopEpisode(
      BuildContext context, StremioMeta meta, StremioVideo video, int index) {
    final tv = DesktopExperience.of(context).isTv;
    final palette = AppPalette.of(context);
    final imageWidth = tv ? 208.0 : 144.0;
    return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          color: palette.surface,
          borderRadius: BorderRadius.circular(12),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _play(meta, video: video),
            child: Padding(
              padding: EdgeInsets.all(tv ? 20 : 14),
              child:
                  Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
                SizedBox(
                    width: imageWidth,
                    height: imageWidth * 9 / 16,
                    child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: FallbackImage(
                            urls: [video.thumbnail, meta.background],
                            width: imageWidth))),
                SizedBox(width: tv ? 24 : 16),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text('${video.episode ?? index + 1}. ${video.title}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: palette.foreground,
                              fontSize: tv ? 23 : 16,
                              fontWeight: FontWeight.w700)),
                      if (video.released != null)
                        Text(video.released!.split('T').first,
                            style: TextStyle(
                                color: palette.mutedText,
                                fontSize: tv ? 18 : 12)),
                      if ((video.overview ?? '').isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(video.overview!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: palette.secondaryText,
                                fontSize: tv ? 19 : 13)),
                      ],
                    ])),
                const SizedBox(width: 12),
                IconButton(
                    tooltip: tx('Streams'),
                    constraints: BoxConstraints.tightFor(
                        width: tv ? 64 : 44, height: tv ? 64 : 44),
                    onPressed: () => _streams(meta, video: video),
                    icon: Icon(Icons.list_rounded, size: tv ? 30 : 22)),
              ]),
            ),
          ),
        ));
  }

  Widget _body(BuildContext context, StremioMeta meta, bool loading) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    final width = MediaQuery.sizeOf(context).width;
    final seasons = meta.seasons;
    final season = _season ?? (seasons.isEmpty ? null : seasons.first);
    final episodes =
        season == null ? const <StremioVideo>[] : meta.episodesOf(season);
    final isSeries = meta.type == 'series' || seasons.isNotEmpty;
    final info = <String>[
      if (meta.releaseInfo != null) meta.releaseInfo!,
      if (meta.runtime != null) meta.runtime!,
      if (meta.imdbRating != null) '★ ${meta.imdbRating}',
      if (meta.genres.isNotEmpty) meta.genres.take(3).join(', '),
    ].join('  ·  ');
    return CustomScrollView(
      slivers: <Widget>[
        SliverAppBar(
          pinned: true,
          expandedHeight: width * 9 / 16,
          backgroundColor: palette.page,
          flexibleSpace: FlexibleSpaceBar(
            background: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                FallbackImage(
                  urls: <String?>[meta.background, meta.poster],
                  width: width,
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[Colors.transparent, palette.page],
                      stops: const <double>[.45, 1],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverPadding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          sliver: SliverList.list(
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: <Widget>[
                  SizedBox(
                    width: 96,
                    height: 96 / PosterCard.aspectRatio,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadii.card),
                      child: FallbackImage(
                        urls: <String?>[
                          rpdbForMeta(context, meta),
                          meta.poster
                        ],
                        width: 96,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpace.lg),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(meta.name,
                            style: AppType.pageTitle
                                .copyWith(color: palette.foreground)),
                        if (info.isNotEmpty) ...<Widget>[
                          const SizedBox(height: AppSpace.xs),
                          Text(info,
                              style: AppType.metadata
                                  .copyWith(color: palette.mutedText)),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpace.lg),
              if (!isSeries)
                Row(
                  children: <Widget>[
                    Expanded(
                      child: FilledButton.icon(
                        key: const ValueKey<String>('addon-play'),
                        onPressed: () => _play(meta),
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: Text(tx('Play')),
                      ),
                    ),
                    const SizedBox(width: AppSpace.sm),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _streams(meta),
                        icon: const Icon(Icons.list_rounded),
                        label: Text(tx('Streams')),
                      ),
                    ),
                  ],
                ),
              if (meta.imdbId != null) ...<Widget>[
                const SizedBox(height: AppSpace.sm),
                OutlinedButton.icon(
                  onPressed: _opening ? null : () => _openNative(meta),
                  icon: _opening
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.open_in_new_rounded),
                  label: Text(tx('Open in AZonne details')),
                ),
              ],
              SettledFutureBuilder<String?>(
                future: _localOverview,
                builder: (context, snapshot) {
                  final text = pickText(snapshot.data, meta.description);
                  if (text.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: AppSpace.lg),
                    child: Text(text,
                        style: AppType.body
                            .copyWith(color: palette.secondaryText)),
                  );
                },
              ),
              if (meta.cast.isNotEmpty) ...<Widget>[
                const SizedBox(height: AppSpace.sm),
                Text(tx('Starring: {0}', [meta.cast.take(5).join(', ')]),
                    style: AppType.metadata.copyWith(color: palette.mutedText)),
              ],
              if (loading)
                const Padding(
                  padding: EdgeInsets.all(AppSpace.xl),
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (isSeries && seasons.isNotEmpty) ...<Widget>[
                const SizedBox(height: AppSpace.xl),
                SizedBox(
                  height: 40,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children: <Widget>[
                      for (final s in seasons)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(s == 0
                                ? tx('Specials')
                                : tx('Season {0}', [s])),
                            selected: s == season,
                            onSelected: (_) => setState(() => _season = s),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpace.sm),
              ],
              if (isSeries && seasons.isEmpty && !loading)
                FilledButton.icon(
                  onPressed: () => _play(meta),
                  icon: const Icon(Icons.play_arrow_rounded),
                  label: Text(tx('Play')),
                ),
            ],
          ),
        ),
        if (isSeries)
          SliverList.builder(
            itemCount: episodes.length,
            itemBuilder: (context, i) {
              final v = episodes[i];
              return ListTile(
                contentPadding: EdgeInsets.symmetric(horizontal: gutter),
                leading: SizedBox(
                  width: 96,
                  height: 54,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadii.card),
                    child:
                        FallbackImage(urls: <String?>[v.thumbnail], width: 96),
                  ),
                ),
                title: Text('${v.episode ?? i + 1}. ${v.title}',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: v.overview == null
                    ? (v.released == null
                        ? null
                        : Text(v.released!.split('T').first))
                    : Text(v.overview!,
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                onTap: () => _play(meta, video: v),
                trailing: IconButton(
                  tooltip: tx('Streams'),
                  icon: const Icon(Icons.list_rounded),
                  onPressed: () => _streams(meta, video: v),
                ),
              );
            },
          ),
        SliverToBoxAdapter(
          child: SizedBox(
              height: MediaQuery.paddingOf(context).bottom + AppSpace.xxl),
        ),
      ],
    );
  }
}
