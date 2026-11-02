import '../desktop/experience/desktop_experience.dart';
import '../desktop/platform.dart';
import '../gamepad/pad_tap.dart';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../l10n/tx.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../addons/addon_store.dart';
import '../catalog/media_item.dart';
import '../mobile/playback.dart';
import '../mobile/widgets/design_parts.dart' show LandscapeCard;
import '../mobile/widgets/media_art.dart';
import '../mobile/widgets/poster_card.dart';
import '../mobile/widgets/title_sheet.dart';
import 'app_design.dart';
import 'app_tokens.dart';
import 'media_badge.dart';

/// The one place title cards are made. Native titles and add-on titles
/// (as [MediaItem]s from `mediaItemForMeta`) both go through here, so each
/// design draws every card the same way: shape, crop, corners, badges,
/// ratings and press feedback.
abstract final class DesignCards {
  /// A card's width on a sideways row in the design in effect.
  static double rowWidth(BuildContext context) => isDesktop
      ? posterWidth(context,
          spacing: spacing(context),
          landscape: AppDesign.of(context).cards == CardShape.landscape)
      : AppDesign.of(context).cardWidth(posterWidth(context));

  /// Width ÷ height of the design's cards.
  static double aspectOf(BuildContext context) =>
      AppDesign.of(context).cardAspect;

  static double heightFor(BuildContext context, double width) =>
      width / aspectOf(context);

  /// Space between cards on a row.
  static double spacing(BuildContext context) =>
      switch (AppDesign.of(context).kind) {
        DesignKind.classic => 10,
        DesignKind.netflix => 7,
        DesignKind.prime => 10,
        DesignKind.apple => 12,
        DesignKind.disney => 12,
      };

  /// The card for [item], [width] wide, in the design's shape.
  static Widget card(
    BuildContext context,
    MediaItem item, {
    required double width,
    String? badge,
    VoidCallback? onTap,
    bool portrait = false,
    Key? key,
  }) {
    final design = AppDesign.of(context);
    if (design.cards == CardShape.landscape && !portrait) {
      return design.kind == DesignKind.prime
          ? PrimeCard(
              key: key, item: item, width: width, badge: badge, onTap: onTap)
          : LandscapeCard(
              key: key, item: item, width: width, badge: badge, onTap: onTap);
    }
    return switch (design.kind) {
      DesignKind.netflix => NetflixCard(
          key: key,
          item: item,
          width: width,
          badge: badge,
          onTap: onTap,
        ),
      DesignKind.apple => AppleCard(
          key: key,
          item: item,
          width: width,
          badge: badge,
          onTap: onTap,
        ),
      DesignKind.disney => DisneyCard(
          key: key,
          item: item,
          width: width,
          badge: badge,
          onTap: onTap,
        ),
      DesignKind.prime => PrimePosterCard(
          key: key,
          item: item,
          width: width,
          badge: badge,
          onTap: onTap,
        ),
      DesignKind.classic => PosterCard(
          key: key,
          item: item,
          width: width,
          badge: badge,
          onTap: onTap,
        ),
    };
  }

  /// A grid of the design's cards, at least [minColumns] across a phone.
  static SliverGridDelegate gridDelegate(
    BuildContext context, {
    double? width,
    int? columns,
  }) {
    final w = width ?? MediaQuery.sizeOf(context).width;
    final landscape = AppDesign.of(context).cards == CardShape.landscape;
    // Phones and tablets keep fixed counts; on a PC monitor the count grows
    // with the width so cards keep a comfortable size instead of turning
    // huge on 2560/3440 px (4.7.0 PC audit).
    final n = columns ??
        (isDesktop
            ? DesktopExperience.of(context).columns(w, landscape: landscape)
            : null) ??
        (landscape
            ? (w >= AppBreakpoints.wide
                ? math.max(4, (w / 340).floor())
                : w >= AppBreakpoints.tablet
                    ? 3
                    : 2)
            : (w >= AppBreakpoints.wide
                ? math.max(6, (w / 200).floor())
                : w >= AppBreakpoints.tablet
                    ? 5
                    : 3));
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: n,
      mainAxisSpacing: spacing(context),
      crossAxisSpacing: spacing(context),
      childAspectRatio: aspectOf(context),
    );
  }

  /// What a tap does: the native details page (add-on titles resolve to
  /// TMDB first).
  static VoidCallback open(BuildContext context, MediaItem item) =>
      () => MobilePlayback.openDetails(context, item);

  /// Long press: the quick sheet, for titles TMDB knows.
  static VoidCallback? sheet(BuildContext context, MediaItem item) =>
      item.hasTmdbId ? () => showTitleSheet(context, item) : null;
}

/// Shared frame for the preset poster cards.
class _PresetPoster extends StatefulWidget {
  const _PresetPoster({
    required this.item,
    required this.width,
    required this.radius,
    required this.pressScale,
    this.border,
    this.glow = false,
    this.badge,
    this.onTap,
    this.badgeBuilder,
  });

  final MediaItem item;
  final double width;
  final double radius;
  final double pressScale;
  final Color? border;

  /// A bright edge and halo while pressed (Disney+'s focus).
  final bool glow;
  final String? badge;
  final VoidCallback? onTap;
  final Widget Function(String badge)? badgeBuilder;

  @override
  State<_PresetPoster> createState() => _PresetPosterState();
}

class _PresetPosterState extends State<_PresetPoster> {
  bool _down = false;

  void _press(bool v) {
    if (v != _down) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final style = Provider.of<AddonStore?>(context)?.theme.card;
    final r = BorderRadius.circular(style?.radius ?? widget.radius);
    final height = widget.width / PosterCard.aspectRatio;
    final sheet = DesignCards.sheet(context, item);
    final art = ClipRRect(
      borderRadius: r,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          MediaArt(
            item: item,
            labelled: true,
            path: item.posterPath ?? item.backdropPath,
            width: widget.width,
          ),
          if (style?.showTitles ?? false)
            Align(
              alignment: Alignment.bottomCenter,
              child: _TitleFoot(title: item.title),
            ),
          if (widget.badge case final b?)
            widget.badgeBuilder?.call(b) ??
                PositionedDirectional(
                  top: 6,
                  start: 6,
                  child: MediaBadge(label: b),
                ),
          if (widget.border != null || style?.borderColor != null)
            DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: r,
                border: Border.all(
                  color: style?.borderColor != null
                      ? Color(style!.borderColor!)
                      : widget.border!,
                  width: style?.borderWidth ?? .6,
                ),
              ),
            ),
        ],
      ),
    );
    final framed = widget.glow
        ? AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOut,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.radius + 2),
              border: Border.all(
                color:
                    _down ? const Color(0xFFF9F9F9) : const Color(0x00F9F9F9),
                width: 2.5,
              ),
              boxShadow: _down
                  ? const <BoxShadow>[
                      BoxShadow(
                        color: Color(0x66FFFFFF),
                        blurRadius: 16,
                        spreadRadius: -2,
                      ),
                    ]
                  : const <BoxShadow>[],
            ),
            child: art,
          )
        : art;
    return Semantics(
      button: true,
      label: mediaSemanticLabel(item),
      excludeSemantics: true,
      child: PadGestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _press(true),
        onTapUp: (_) => _press(false),
        onTapCancel: () => _press(false),
        onTap: widget.onTap ?? DesignCards.open(context, item),
        onLongPress: sheet == null
            ? null
            : () {
                _press(false);
                HapticFeedback.mediumImpact();
                sheet();
              },
        child: AnimatedScale(
          scale: _down ? widget.pressScale : 1,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
          child: SizedBox(width: widget.width, height: height, child: framed),
        ),
      ),
    );
  }
}

class _TitleFoot extends StatelessWidget {
  const _TitleFoot({required this.title});
  final String title;
  @override
  Widget build(BuildContext context) => DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[Color(0x00000000), Color(0xCC000000)],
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
              style: AppType.metadata.copyWith(
                color: Colors.white,
                fontSize: 12,
                height: 1.15,
              ),
            ),
          ),
        ),
      );
}

/// Netflix: sharp 2:3 boxart, 4 px corners, no frame; a red "TOP 10" tag at
/// the top end and a red ribbon at the foot for new titles.
class NetflixCard extends StatelessWidget {
  const NetflixCard({
    required this.item,
    required this.width,
    this.badge,
    this.onTap,
    super.key,
  });
  final MediaItem item;
  final double width;
  final String? badge;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => _PresetPoster(
        item: item,
        width: width,
        radius: AppDesign.of(context).cardRadius ?? 4,
        pressScale: .95,
        badge: badge,
        onTap: onTap,
        badgeBuilder: (b) => b == MediaBadge.top10
            ? const PositionedDirectional(
                top: 0, end: 0, child: _NetflixTopTag())
            : Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Center(child: _NetflixRibbon(label: b)),
              ),
      );
}

class _NetflixTopTag extends StatelessWidget {
  const _NetflixTopTag();
  @override
  Widget build(BuildContext context) => Container(
        width: 22,
        padding: const EdgeInsets.symmetric(vertical: 2),
        decoration: const BoxDecoration(
          color: Color(0xFFE50914),
          borderRadius: BorderRadiusDirectional.only(
            bottomStart: Radius.circular(2),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              tx('TOP'),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 6.5,
                height: 1,
                fontFamily: 'RobotoBold',
              ),
            ),
            const Text(
              '10',
              style: TextStyle(
                color: Colors.white,
                fontSize: 11,
                height: 1,
                fontFamily: 'RobotoBold',
              ),
            ),
          ],
        ),
      );
}

class _NetflixRibbon extends StatelessWidget {
  const _NetflixRibbon({required this.label});
  final String label;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(6, 2, 6, 2),
        decoration: const BoxDecoration(
          color: Color(0xFFE50914),
          borderRadius: BorderRadius.vertical(top: Radius.circular(2)),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: MediaBadgeText(label: label, size: 9.5),
        ),
      );
}

/// A badge's words in [MediaBadge]'s translations, plain.
class MediaBadgeText extends StatelessWidget {
  const MediaBadgeText({required this.label, this.size = 10, super.key});
  final String label;
  final double size;
  @override
  Widget build(BuildContext context) {
    final text = MediaBadge.textOf(label);
    return Text(
      text,
      maxLines: 1,
      style: TextStyle(
        color: Colors.white,
        fontFamily: AppType.bold,
        fontSize: size,
        height: 1.1,
        letterSpacing: .2,
      ),
    );
  }
}

/// Apple TV (iOS 26): tall "theatrical" posters with soft 10 px corners, a
/// faint glass edge, and a gentle sink on press.
class AppleCard extends StatelessWidget {
  const AppleCard({
    required this.item,
    required this.width,
    this.badge,
    this.onTap,
    super.key,
  });
  final MediaItem item;
  final double width;
  final String? badge;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => _PresetPoster(
        item: item,
        width: width,
        radius: AppDesign.of(context).cardRadius ?? 10,
        pressScale: .96,
        border: const Color(0x1FFFFFFF),
        badge: badge,
        onTap: onTap,
        badgeBuilder: (b) => PositionedDirectional(
          start: 6,
          bottom: 6,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xB3000000),
              borderRadius: BorderRadius.circular(99),
            ),
            child: MediaBadgeText(label: b, size: 9),
          ),
        ),
      );
}

/// Disney+: posters with 6 px corners that light up with a white edge and
/// halo while held, the way its focus ring does.
class DisneyCard extends StatelessWidget {
  const DisneyCard({
    required this.item,
    required this.width,
    this.badge,
    this.onTap,
    super.key,
  });
  final MediaItem item;
  final double width;
  final String? badge;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => _PresetPoster(
        item: item,
        width: width,
        radius: AppDesign.of(context).cardRadius ?? 6,
        pressScale: 1.04,
        glow: true,
        border: const Color(0x14FFFFFF),
        badge: badge,
        onTap: onTap,
        badgeBuilder: (b) => Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            padding: const EdgeInsets.fromLTRB(6, 14, 6, 5),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[Color(0x00040714), Color(0xE6040714)],
              ),
            ),
            child: MediaBadgeText(label: b, size: 9.5),
          ),
        ),
      );
}

/// Prime Video's portrait art (Top 10 lists, people pages): 8 px corners,
/// no frame.
class PrimePosterCard extends StatelessWidget {
  const PrimePosterCard({
    required this.item,
    required this.width,
    this.badge,
    this.onTap,
    super.key,
  });
  final MediaItem item;
  final double width;
  final String? badge;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => _PresetPoster(
        item: item,
        width: width,
        radius: AppDesign.of(context).cardRadius ?? 8,
        pressScale: .96,
        badge: badge,
        onTap: onTap,
      );
}

/// Prime Video: 16:9 cards with 8 px corners, the title over the foot,
/// ratings on dark plates, and a blue "TOP 10"/"NEW" tag.
class PrimeCard extends StatelessWidget {
  const PrimeCard({
    required this.item,
    required this.width,
    this.badge,
    this.overlay,
    this.onTap,
    super.key,
  });
  final MediaItem item;
  final double width;
  final String? badge;
  final Widget? overlay;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final b = badge;
    final tag = b == null
        ? null
        : PositionedDirectional(
            top: CardPlayButton.reservesStart(context) ? 6 : 0,
            start: CardPlayButton.reservesStart(context)
                ? CardPlayButton.tagStart(context)
                : 0,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: const BoxDecoration(
                color: Color(0xFF1A98FF),
                borderRadius: BorderRadiusDirectional.only(
                  bottomEnd: Radius.circular(6),
                ),
              ),
              child: MediaBadgeText(label: b, size: 9),
            ),
          );
    return LandscapeCard(
      item: item,
      width: width,
      onTap: onTap,
      radius: AppDesign.of(context).cardRadius ?? 8,
      overlay: overlay == null && tag == null
          ? null
          : Stack(
              fit: StackFit.expand,
              children: <Widget>[
                if (overlay != null) overlay!,
                if (tag != null) tag,
              ],
            ),
    );
  }
}

/// A card with a round Play button on its artwork: plays the title at once
/// (playlist rows and grids) while a tap elsewhere still opens details.
///
/// 4.7.1: the button never sits on text or ratings. RPDB posters carry
/// their rating bar (IMDb, TMDB %, RT) along the foot and the title foot
/// and badges sit there too, so on posters it takes the top-end corner of
/// the art (top-start when Netflix's TOP 10 tag holds that corner). On
/// 16:9 cards the title runs along the foot, the native ratings hold the
/// top-end corner and an art-less card shows its name in the middle, so it
/// takes the top-start corner and the card moves its tag past it (see
/// [CardPlayButton.reservesStart]).
class CardPlayButton extends StatelessWidget {
  const CardPlayButton({
    required this.child,
    required this.onPlay,
    required this.title,
    this.badge,
    super.key,
  });

  final Widget child;
  final VoidCallback onPlay;
  final String title;

  /// The card's badge, if any (a TOP 10 tag moves the button aside).
  final String? badge;

  static const double size = 32;
  static const double inset = 6;

  /// Where the button goes on a card of this design.
  static AlignmentDirectional slotFor(BuildContext context, {String? badge}) {
    final design = AppDesign.of(context);
    if (design.cards == CardShape.landscape) {
      return AlignmentDirectional.topStart;
    }
    if (design.kind == DesignKind.netflix && badge == MediaBadge.top10) {
      return AlignmentDirectional.topStart;
    }
    return AlignmentDirectional.topEnd;
  }

  /// Whether a 16:9 card sits under a Play button that holds its top-start
  /// corner; the card then starts its tag after the button.
  static bool reservesStart(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_PlaySlot>() != null &&
      AppDesign.of(context).cards == CardShape.landscape;

  /// Where a 16:9 card's top-start tag begins.
  static double tagStart(BuildContext context) =>
      reservesStart(context) ? inset + size + inset : inset;

  @override
  Widget build(BuildContext context) => Stack(
        children: <Widget>[
          _PlaySlot(child: child),
          Positioned.fill(
            child: Padding(
              padding: const EdgeInsets.all(inset),
              child: Align(
                alignment: slotFor(context, badge: badge),
                child: Semantics(
                  button: true,
                  label: tx('Play {0}', <Object?>[title]),
                  excludeSemantics: true,
                  child: Material(
                    key: const ValueKey<String>('card-play'),
                    color: const Color(0xE6FFFFFF),
                    shape: const CircleBorder(),
                    elevation: 2,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: onPlay,
                      child: const SizedBox(
                        width: size,
                        height: size,
                        child: Icon(
                          Icons.play_arrow_rounded,
                          size: 22,
                          color: Color(0xFF111111),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
}

class _PlaySlot extends InheritedWidget {
  const _PlaySlot({required super.child});
  @override
  bool updateShouldNotify(_PlaySlot oldWidget) => false;
}
