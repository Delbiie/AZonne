import '../../desktop/experience/netflix_focus_rail.dart';
import '../../desktop/platform.dart';
import '../../desktop/experience/desktop_experience.dart';
import '../../ratings/rating_strip.dart';
import 'service_tile.dart';
import 'dart:math' as math;

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:flutter/material.dart';
import '../../design/design_theme.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../catalog/media_item.dart';
import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../design/media_badge.dart';
import '../../design/top_ten_rank.dart';
import '../../widgets/common_widgets.dart' show AppStreamingService;
import '../../widgets/playback_action.dart';
import '../playback.dart';
import 'media_art.dart';
import 'pill_button.dart';
import 'poster_card.dart';
import 'continue_sheet.dart';
import 'design_parts.dart';
import '../../design/design_cards.dart';
import 'section_header.dart';
import 'title_sheet.dart';

/// The phone's badge for [item] on an ordinary row: NEW for a recent release.
String? recencyBadge(MediaItem item) =>
    MediaBadge.recencyOf(item) == null ? null : tr('badge_new');

/// A titled, sideways-scrolling row with its header above it.
class _Row extends StatefulWidget {
  const _Row({
    this.title,
    this.kicker,
    required this.height,
    required this.itemCount,
    required this.itemBuilder,
    this.onSeeAll,
    this.onPlayAll,
    this.spacing = 10,
  });

  /// The header; none for a row that continues the one above it.
  final String? title;
  final String? kicker;
  final double height;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final VoidCallback? onSeeAll;
  final VoidCallback? onPlayAll;
  final double spacing;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  bool _expanded = false;
  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    final mode = DesktopExperience.of(context);
    final desktopGrid = isDesktop && !mode.isTv;
    final limit = mode.columns(
          MediaQuery.sizeOf(context).width - gutter * 2,
          landscape: AppDesign.of(context).cards == CardShape.landscape,
        ) *
        2;
    final count = desktopGrid && !_expanded
        ? math.min(widget.itemCount, limit)
        : widget.itemCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (widget.title case final title?)
          SectionHeader(
            title: title,
            kicker: widget.kicker,
            onSeeAll: widget.onSeeAll,
            onPlayAll: widget.onPlayAll,
          ),
        if (desktopGrid)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            child: Wrap(
              spacing: widget.spacing,
              runSpacing: widget.spacing + 6,
              children: [
                for (var index = 0; index < count; index++)
                  SizedBox(
                    height: widget.height,
                    child: widget.itemBuilder(context, index),
                  ),
              ],
            ),
          )
        else
          SizedBox(
            height: widget.height,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: gutter),
              itemCount: widget.itemCount,
              separatorBuilder: (_, __) => SizedBox(width: widget.spacing),
              itemBuilder: widget.itemBuilder,
            ),
          ),
        if (desktopGrid && widget.itemCount > limit)
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              child: TextButton.icon(
                onPressed: () => setState(() => _expanded = !_expanded),
                icon: Icon(_expanded ? Icons.expand_less : Icons.expand_more),
                label: Text(
                  _expanded
                      ? 'Weniger anzeigen'
                      : 'Alle ${widget.itemCount} anzeigen',
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Posters in a row, each with its own badge if it has one.
class PosterRow extends StatelessWidget {
  const PosterRow({
    this.title,
    this.kicker,
    required this.items,
    this.badgeFor = recencyBadge,
    this.onSeeAll,
    this.onPlayAll,
    this.onPlayItem,
    super.key,
  });

  final String? title;
  final String? kicker;
  final List<MediaItem> items;
  final String? Function(MediaItem item) badgeFor;
  final VoidCallback? onSeeAll;

  /// A playlist row: "Play all" on the header…
  final VoidCallback? onPlayAll;

  /// …and a Play button on each card, playing from that card on.
  final void Function(int index)? onPlayItem;

  @override
  Widget build(BuildContext context) {
    if (isDesktop &&
        DesktopExperience.of(context).isTv &&
        AppDesign.of(context).kind == DesignKind.netflix &&
        onPlayItem == null &&
        onPlayAll == null) {
      return NetflixFocusRail(
        items: items,
        title: title,
        kicker: kicker,
        onSeeAll: onSeeAll,
        badgeFor: badgeFor,
      );
    }
    final width = DesignCards.rowWidth(context);
    return _Row(
      title: title,
      kicker: kicker,
      height: DesignCards.heightFor(context, width),
      itemCount: items.length,
      onSeeAll: onSeeAll,
      onPlayAll: onPlayAll,
      spacing: DesignCards.spacing(context),
      itemBuilder: (context, index) {
        final card = DesignCards.card(
          context,
          items[index],
          width: width,
          badge: badgeFor(items[index]),
        );
        final play = onPlayItem;
        return play == null
            ? card
            : CardPlayButton(
                title: items[index].title,
                badge: badgeFor(items[index]),
                onPlay: () => play(index),
                child: card,
              );
      },
    );
  }
}

/// Today's ten, each poster with its rank drawn tall beside it.
class TopTenRow extends StatelessWidget {
  const TopTenRow({required this.title, required this.items, super.key});

  final String title;
  final List<MediaItem> items;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final top = items.take(10).toList(growable: false);
    if (design.topTen == TopTenStyle.badge) {
      final w = design.cardWidth(posterWidth(context));
      final landscape = design.cards == CardShape.landscape;
      return _Row(
        title: title,
        height: landscape ? w * 9 / 16 : w / PosterCard.aspectRatio,
        itemCount: top.length,
        spacing: 8,
        itemBuilder: (context, index) => landscape
            ? (design.kind == DesignKind.prime
                ? PrimeCard(
                    item: top[index],
                    width: w,
                    overlay: TopTenRibbon(rank: index + 1),
                  )
                : LandscapeCard(
                    item: top[index],
                    width: w,
                    showTitle: false,
                    overlay: TopTenRibbon(rank: index + 1),
                  ))
            : Stack(
                children: <Widget>[
                  DesignCards.card(context, top[index], width: w),
                  Positioned.fill(
                    child: IgnorePointer(child: TopTenRibbon(rank: index + 1)),
                  ),
                ],
              ),
      );
    }
    final width = posterWidth(context) * .92 * design.cardScale;
    final height = width / PosterCard.aspectRatio;
    return _Row(
      title: title,
      height: height,
      itemCount: top.length,
      spacing: 4,
      // A rank tucks under its poster's left edge, so each pair is laid
      // out left to right in every language; the row still runs the
      // reader's way.
      itemBuilder: (context, index) => Directionality(
        textDirection: TextDirection.ltr,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TopTenRank(rank: index + 1, cardWidth: width, height: height),
            DesignCards.card(context, top[index], width: width),
          ],
        ),
      ),
    );
  }
}

/// Titles the viewer is part way through: a wide still, progress along its
/// foot, and what is left under it. Tap resumes.
class ContinueRow extends StatelessWidget {
  const ContinueRow({required this.title, required this.items, super.key});

  final String title;
  final List<MediaItem> items;

  @override
  Widget build(BuildContext context) {
    final width = posterWidth(context) *
        1.55 *
        AppDesign.of(context).cardScale.clamp(.9, 1.15);
    return _Row(
      title: title,
      height: width * 9 / 16 + ContinueCard.detailsHeight(context),
      itemCount: items.length,
      itemBuilder: (context, index) =>
          ContinueCard(item: items[index], width: width),
    );
  }
}

class ContinueCard extends StatelessWidget {
  const ContinueCard({required this.item, required this.width, super.key});

  final MediaItem item;
  final double width;

  /// Room for the two lines under the still, at the viewer's text size, or
  /// for the 48 dp menu button beside them.
  static double detailsHeight(BuildContext context) =>
      math.max(
        MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.3).scale(1) *
            34,
        48,
      ) +
      8;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final accent = designAccent(context);
    final progress = (item.progress ?? 0).clamp(0.0, 1.0);
    final subtitle = continueSubtitle(item);
    return PlaybackAction(
      onStart: () => MobilePlayback.play(context, item),
      builder: (context, busy, start) =>
          _buildCard(context, palette, accent, progress, subtitle, busy, start),
    );
  }

  Widget _buildCard(
    BuildContext context,
    AppPalette palette,
    Color accent,
    double progress,
    String subtitle,
    bool busy,
    VoidCallback start,
  ) {
    return SizedBox(
      width: width,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Pressable(
            semanticLabel: '${item.title}, $subtitle',
            onTap: start,
            onLongPress: () => showContinueSheet(context, item),
            child: AspectRatio(
              aspectRatio: 16 / 9,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(
                  AppDesign.of(context).cardRadius ?? AppRadii.card,
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: <Widget>[
                    MediaArt(
                      item: item,
                      path: item.backdropPath ?? item.posterPath,
                      width: width,
                      size: item.backdropPath == null ? null : ArtSize.still,
                      placeholder: MediaArt.darkPlaceholder,
                    ),
                    // A shade at the foot so the play mark and the bar read
                    // on bright stills.
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: <Color>[Color(0x00000000), Color(0x8C000000)],
                          stops: <double>[.45, 1],
                        ),
                      ),
                    ),
                    Center(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0x66000000),
                          border: Border.all(
                            color: const Color(0xE6FFFFFF),
                            width: 1.5,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(9),
                          child: busy
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : PlaybackIcon(
                                  PhosphorIcons.play(PhosphorIconsStyle.fill),
                                  size: 18,
                                  color: const Color(0xFFFFFFFF),
                                ),
                        ),
                      ),
                    ),
                    // A next episode has no progress yet.
                    if (item.upNext == null)
                      PositionedDirectional(
                        start: 0,
                        end: 0,
                        bottom: 0,
                        child: SizedBox(
                          height: 3,
                          child: Stack(
                            fit: StackFit.expand,
                            children: <Widget>[
                              const ColoredBox(color: Color(0x3DFFFFFF)),
                              FractionallySizedBox(
                                alignment: AlignmentDirectional.centerStart,
                                widthFactor: progress,
                                child: ColoredBox(color: accent),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      item.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.cardTitle.copyWith(
                        color: palette.foreground,
                        fontSize: 13,
                        height: 17 / 13,
                      ),
                    ),
                    if (subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.metadata.copyWith(
                          color: palette.mutedText,
                        ),
                      ),
                  ],
                ),
              ),
              SizedBox.square(
                dimension: 48,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  tooltip: tr('more_options'),
                  iconSize: 20,
                  color: palette.mutedText,
                  onPressed: () => showContinueSheet(context, item),
                  icon: Icon(PhosphorIcons.dotsThreeVertical()),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// The services' logos on their own plates; each opens its catalog.
class ServiceRow extends StatelessWidget {
  const ServiceRow({
    required this.title,
    required this.services,
    required this.onOpen,
    super.key,
  });

  final String title;
  final List<AppStreamingService> services;
  final ValueChanged<AppStreamingService> onOpen;

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    final w = posterWidth(context) * (design.brandTiles ? 1.25 : 1.3);
    return _Row(
      title: title,
      height: w * 9 / 16 + (design.brandTiles ? 14 : 0),
      itemCount: services.length,
      itemBuilder: (context, index) {
        final service = services[index];
        return Padding(
          padding: EdgeInsets.only(bottom: design.brandTiles ? 14 : 0),
          child: ServiceTile(
            service: service,
            width: w,
            onTap: () => onOpen(service),
          ),
        );
      },
    );
  }
}

/// A title's wide still with its name over the foot: for rows that vary the
/// poster rhythm. Artwork, so fixed colours in every theme.
class StillCard extends StatelessWidget {
  const StillCard({required this.item, required this.width, super.key});

  final MediaItem item;
  final double width;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      semanticLabel: mediaSemanticLabel(item),
      onTap: () => MobilePlayback.openDetails(context, item),
      onLongPress: () => showTitleSheet(context, item),
      child: SizedBox(
        width: width,
        height: width * 9 / 16,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppRadii.card),
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              MediaArt(
                item: item,
                path: item.backdropPath ?? item.posterPath,
                width: width,
                size: item.backdropPath == null ? null : ArtSize.still,
                placeholder: MediaArt.darkPlaceholder,
              ),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[Color(0x00000000), Color(0xB3000000)],
                    stops: <double>[.45, 1],
                  ),
                ),
              ),
              PositionedDirectional(
                start: 10,
                end: 10,
                bottom: 8,
                child: Text(
                  item.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.cardTitle.copyWith(
                    color: const Color(0xFFFFFFFF),
                    fontSize: 13,
                  ),
                ),
              ),
              PositionedDirectional(
                top: 6,
                end: 6,
                child: RatingStrip(item: item, dense: true, max: 2),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Wide stills in a row.
class StillRow extends StatelessWidget {
  const StillRow({
    this.title,
    this.kicker,
    required this.items,
    this.onSeeAll,
    super.key,
  });

  final String? title;
  final String? kicker;
  final List<MediaItem> items;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final width = posterWidth(context) * 2;
    return _Row(
      title: title,
      kicker: kicker,
      height: width * 9 / 16,
      itemCount: items.length,
      onSeeAll: onSeeAll,
      itemBuilder: (context, index) =>
          StillCard(item: items[index], width: width),
    );
  }
}
