import '../../desktop/platform.dart';
import '../../desktop/experience/desktop_experience.dart';
import '../../ratings/rating_strip.dart';
import '../../l10n/tx.dart';
import 'package:flutter/material.dart';

import '../../design/design_cards.dart';

import '../../catalog/media_item.dart';
import '../../design/app_design.dart';
import '../../design/app_tokens.dart';
import '../playback.dart';
import 'media_art.dart';
import 'poster_card.dart';
import 'title_sheet.dart';

/// Slow drift and zoom over [child], like a trailer starting under the
/// billboard. Still when the system asks for less motion.
class KenBurns extends StatefulWidget {
  const KenBurns({
    required this.child,
    this.enabled = true,
    this.duration = const Duration(seconds: 16),
    super.key,
  });

  final Widget child;
  final bool enabled;
  final Duration duration;

  @override
  State<KenBurns> createState() => _KenBurnsState();
}

class _KenBurnsState extends State<KenBurns>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController(vsync: this, duration: widget.duration);

  bool get _moving =>
      widget.enabled && !MediaQuery.disableAnimationsOf(context);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_moving) {
      if (!_c.isAnimating) _c.repeat(reverse: true);
    } else {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final t = Curves.easeInOut.transform(_c.value);
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..translateByDouble(-10 * t, -6 * t, 0, 1)
            ..scaleByDouble(1.04 + .08 * t, 1.04 + .08 * t, 1, 1),
          child: child,
        );
      },
    );
  }
}

/// Segmented bars under a full-bleed hero: those before the current one
/// full, the current one filling over [interval].
class HeroProgressBars extends StatelessWidget {
  const HeroProgressBars({
    required this.count,
    required this.index,
    required this.interval,
    super.key,
  });

  final int count;
  final int index;
  final Duration interval;

  @override
  Widget build(BuildContext context) {
    final still = MediaQuery.disableAnimationsOf(context);
    return ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (var i = 0; i < count; i++)
            Container(
              width: 22,
              height: 3,
              margin: const EdgeInsets.symmetric(horizontal: 2.5),
              decoration: BoxDecoration(
                color: const Color(0x4DFFFFFF),
                borderRadius: BorderRadius.circular(2),
              ),
              alignment: AlignmentDirectional.centerStart,
              child: i < index
                  ? const _Fill(1)
                  : i == index
                      ? (still
                          ? const _Fill(1)
                          : TweenAnimationBuilder<double>(
                              key: ValueKey<int>(index),
                              tween: Tween<double>(begin: 0, end: 1),
                              duration: interval,
                              builder: (_, v, __) => _Fill(v),
                            ))
                      : const SizedBox.shrink(),
            ),
        ],
      ),
    );
  }
}

class _Fill extends StatelessWidget {
  const _Fill(this.value);
  final double value;
  @override
  Widget build(BuildContext context) => FractionallySizedBox(
        widthFactor: value,
        heightFactor: 1,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0xFFFFFFFF),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      );
}

/// A landscape card for designs with wide rows: the backdrop, the title
/// over its foot, and an optional overlay (top-10 ribbon, badge).
class LandscapeCard extends StatelessWidget {
  const LandscapeCard({
    required this.item,
    required this.width,
    this.radius,
    this.badge,
    this.overlay,
    this.showTitle = true,
    this.showRatings = true,
    this.onTap,
    super.key,
  });

  final MediaItem item;
  final double width;
  final double? radius;
  final String? badge;
  final Widget? overlay;
  final bool showTitle;
  final VoidCallback? onTap;

  /// Native ratings (IMDb, TMDB, RT, Metacritic) over the backdrop, since
  /// backdrops carry no RPDB ratings.
  final bool showRatings;

  @override
  Widget build(BuildContext context) {
    final r = BorderRadius.circular(
        radius ?? AppDesign.of(context).cardRadius ?? AppRadii.card);
    return Pressable(
      semanticLabel: mediaSemanticLabel(item),
      onTap: onTap ?? () => MobilePlayback.openDetails(context, item),
      onLongPress: item.hasTmdbId ? () => showTitleSheet(context, item) : null,
      child: SizedBox(
        width: width,
        height: width * 9 / 16,
        child: ClipRRect(
          borderRadius: r,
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
              if (showTitle)
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[Color(0x00000000), Color(0xB3000000)],
                      stops: <double>[.5, 1],
                    ),
                  ),
                ),
              if (showTitle)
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
                      fontFamily: AppType.bold,
                      fontSize: isDesktop && DesktopExperience.of(context).isTv
                          ? 20
                          : 13,
                      shadows: const <Shadow>[
                        Shadow(color: Color(0x99000000), blurRadius: 6),
                      ],
                    ),
                  ),
                ),
              if (badge != null)
                PositionedDirectional(
                  top: 6,
                  start: CardPlayButton.tagStart(context),
                  child: _Tag(badge!),
                ),
              if (overlay != null) overlay!,
              if (showRatings)
                PositionedDirectional(
                  top: overlay == null ? 6 : null,
                  bottom: overlay == null ? null : 6,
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

class _Tag extends StatelessWidget {
  const _Tag(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primary,
          borderRadius: BorderRadius.circular(3),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: AppType.bold,
            fontSize: 9.5,
            height: 1,
            letterSpacing: .6,
            color: Theme.of(context).colorScheme.onPrimary,
          ),
        ),
      );
}

/// The ribbon and rank for a top-10 card in badge style: a "TOP 10" tab in
/// the accent at the top end corner and the rank large at the foot.
class TopTenRibbon extends StatelessWidget {
  const TopTenRibbon({required this.rank, super.key});
  final int rank;

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final on = Theme.of(context).colorScheme.onPrimary;
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        PositionedDirectional(
          top: 0,
          end: 8,
          child: Container(
            width: 26,
            padding: const EdgeInsets.fromLTRB(0, 4, 0, 5),
            decoration: BoxDecoration(
              color: accent,
              borderRadius:
                  const BorderRadius.vertical(bottom: Radius.circular(3)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(tx('TOP'),
                    style: TextStyle(
                        fontFamily: AppType.bold,
                        fontSize: 7.5,
                        height: 1,
                        color: on)),
                Text('10',
                    style: TextStyle(
                        fontFamily: AppType.bold,
                        fontSize: 12,
                        height: 1.05,
                        color: on)),
              ],
            ),
          ),
        ),
        PositionedDirectional(
          start: 8,
          bottom: 4,
          child: Text(
            '$rank',
            style: TextStyle(
              fontFamily: AppType.bold,
              fontSize: 34,
              height: 1,
              color: const Color(0xFFFFFFFF),
              letterSpacing: -1,
              shadows: const <Shadow>[
                Shadow(color: Color(0xCC000000), blurRadius: 10),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The design's wash behind a page; nothing for designs without one.
class DesignWash extends StatelessWidget {
  const DesignWash({super.key});

  @override
  Widget build(BuildContext context) {
    final wash = AppDesign.of(context).wash;
    if (wash == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[wash.$1, wash.$2],
          ),
        ),
      ),
    );
  }
}
