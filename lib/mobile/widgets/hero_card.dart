import '../../desktop/experience/streaming_hero.dart';
import '../../desktop/experience/desktop_experience.dart';
import '../../desktop/playback_activity.dart';
import '../../gamepad/pad_nav.dart';
import '../../gamepad/pad_tap.dart';
import '../../l10n/content_language.dart';
import '../../ratings/rating_strip.dart';
import 'dart:async';

import 'package:easy_localization/easy_localization.dart' hide TextDirection;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../catalog/home_hero.dart';
import '../../catalog/media_item.dart';
import '../../constants/app_constants.dart';
import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../design/title_logo.dart';
import '../../widgets/playback_action.dart';
import '../my_list.dart';
import '../playback.dart';
import 'design_parts.dart';
import 'media_art.dart';
import 'pill_button.dart';
import 'poster_card.dart';

import '../../l10n/number_format.dart';
import '../../desktop/platform.dart';

/// Home's featured title as a card: its artwork, its logo, what it is, and
/// Play and My List under it. The card is artwork, so it looks the same in
/// every theme; the page around it follows the theme.
class HeroCard extends StatefulWidget {
  const HeroCard({required this.hero, this.genres = const [], super.key});

  final HomeHero hero;

  /// The title's genre names, shown after its year.
  final List<String> genres;

  /// The card's height for a page [width] wide: tall like a poster on
  /// phones, a wide frame on tablets.
  static double heightFor(
    double width,
    double gutter, [
    AppDesign? design,
    double? viewHeight,
  ]) {
    final h = _heightFor(width, gutter, design);
    // 4.7.7: on a PC the window can be short (snapped to a quarter, a
    // 16:10 laptop, the 800 x 500 minimum): the hero never takes more than
    // ~60 % of it, so the rows under it stay in view. Before, a 1024 x 640
    // window was nothing but hero.
    if (isDesktop && viewHeight != null && viewHeight > 0) {
      return (viewHeight * (DesktopExperience.instance.isTv ? .58 : .40)).clamp(
        240.0,
        640.0,
      );
    }
    return h;
  }

  static double _heightFor(double width, double gutter, [AppDesign? design]) {
    final d = design ?? AppDesign.current;
    final tablet = width >= AppBreakpoints.tablet;
    switch (d.hero) {
      case HeroStyle.wide:
        return wideCardWidth(width, gutter) * 9 / 16;
      case HeroStyle.fullBleed:
        return tablet
            ? (width * 9 / 16).clamp(0, 620).toDouble()
            : (width * 1.32).clamp(0, 600).toDouble();
      case HeroStyle.card:
        final cardWidth = width - gutter * 2;
        if (billboard(width)) {
          return (cardWidth * .36).clamp(400, 600).toDouble();
        }
        return tablet
            ? (cardWidth * 9 / 16).clamp(0, 460).toDouble()
            : (cardWidth * 1.3).clamp(0, 520).toDouble();
    }
  }

  /// On a wide PC window the card hero is a billboard: the art across the
  /// page, the title, facts and buttons at the start edge.
  static bool billboard(double width) =>
      isDesktop && width >= AppBreakpoints.wide;

  /// A wide hero slide's width: the next one peeks in beside it.
  static double wideCardWidth(double width, double gutter) => billboard(width)
      // PC: the slide stays a comfortable height on wide and ultrawide
      // windows; more of the neighbours peek in.
      ? (width * .55).clamp(0, 1100).toDouble()
      : width >= AppBreakpoints.tablet
          ? width * .62
          : width - gutter * 2 - 22;

  /// The artwork the card shows for [item] on this screen: the poster on
  /// phones, the backdrop on tablets or when there's no poster.
  static (String?, String?) artworkFor(BuildContext context, MediaItem item) {
    final wide = MediaQuery.sizeOf(context).width >= AppBreakpoints.tablet ||
        AppDesign.of(context).hero == HeroStyle.wide;
    return wide || item.posterPath == null
        ? (item.backdropPath ?? item.posterPath, ArtSize.backdrop)
        : (item.posterPath, null);
  }

  /// Where that artwork is, for loading it ahead. Outside build.
  static String? artworkUrl(BuildContext context, MediaItem item) {
    final (path, size) = artworkFor(context, item);
    return tmdbImageUrl(context, path, size: size, listen: false);
  }

  @override
  State<HeroCard> createState() => _HeroCardState();
}

class _HeroCardState extends State<HeroCard> {
  bool _starting = false;

  MediaItem get _item => widget.hero.item;

  Future<void> _play() async {
    if (_starting) return;
    setState(() => _starting = true);
    try {
      await PlaybackAction.run(
        context,
        () => MobilePlayback.play(context, _item),
      );
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  /// "Resume S2:E4" for an episode in progress, "Play S2:E5" for the one
  /// after a finished episode, "Resume" for a movie, else "Play".
  String _playLabel() {
    if (!widget.hero.continuing) return tr('play');
    if (_item.upNext case final next?) {
      return tr(
        'play_episode',
        namedArgs: <String, String>{'episode': next.label},
      );
    }
    final episode = _item.recentEpisode;
    final season = episode?.seasonNum;
    final number = episode?.episodeNum;
    if (season == null || number == null) return tr('resume_title');
    return tr(
      'resume_episode',
      namedArgs: <String, String>{'episode': 'S$season:E$number'},
    );
  }

  @override
  Widget build(BuildContext context) {
    final design = AppDesign.of(context);
    if (isDesktop)
      return DesktopStreamingHero(
        hero: widget.hero,
        onPlay: _play,
        playLabel: _playLabel(),
        busy: _starting,
        genres: widget.genres,
      );
    switch (design.hero) {
      case HeroStyle.wide:
        return _wide(context, design);
      case HeroStyle.fullBleed:
        return _fullBleed(context, design);
      case HeroStyle.card:
        if (HeroCard.billboard(MediaQuery.sizeOf(context).width)) {
          return _billboard(context, design);
        }
        return _card(context, design);
    }
  }

  /// The card hero on a wide PC window.
  Widget _billboard(BuildContext context, AppDesign design) {
    final item = _item;
    final media = MediaQuery.sizeOf(context);
    final gutter = AppSpace.gutter(context);
    final height = HeroCard.heightFor(
      media.width,
      gutter,
      design,
      media.height,
    );
    // A short window (capped hero): a smaller logo and less text, so the
    // kicker is not cut off at the top.
    final compact = height < 380;
    final art = HeroCard.artworkFor(context, item);
    final accent = Theme.of(context).colorScheme.primary;
    final saved = MyList.contains(context, item);
    final radius = design.isClassic ? AppRadii.hero : 8.0;
    final kicker = widget.hero.continuing
        ? tr('continue_watching')
        : tr(item.kind == MediaKind.movie ? 'movie' : 'series_one');
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: gutter),
      child: PadGestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => MobilePlayback.openDetails(context, item),
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          child: SizedBox(
            height: height,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(radius),
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  Semantics(
                    button: true,
                    label: mediaSemanticLabel(item),
                    onTapHint: tr('details'),
                    child: KenBurns(
                      enabled: design.heroMotion,
                      child: MediaArt(
                        item: item,
                        path: art.$1,
                        width: media.width,
                        size: art.$2,
                        alignment: const Alignment(0, -.35),
                        placeholder: MediaArt.darkPlaceholder,
                      ),
                    ),
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: AlignmentDirectional.centerStart,
                        end: AlignmentDirectional.centerEnd,
                        colors: <Color>[
                          Color(0xD9000000),
                          Color(0x66000000),
                          Color(0x00000000),
                        ],
                        stops: <double>[0, .38, .7],
                      ),
                    ),
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: <Color>[Color(0x00000000), Color(0x99000000)],
                        stops: <double>[.55, 1],
                      ),
                    ),
                  ),
                  PositionedDirectional(
                    start: 40,
                    bottom: compact ? 24 : 36,
                    child: ConstrainedBox(
                      // 4.7.7: at least the two 180 px buttons wide (a
                      // narrow window overflowed them by 8 px).
                      constraints: BoxConstraints(
                        maxWidth: (media.width * .4).clamp(380, 620),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          _HeroKicker(label: kicker, accent: accent),
                          const SizedBox(height: AppSpace.sm),
                          _logo(
                            item,
                            compact ? 64 : 96,
                            alignment: Alignment.bottomLeft,
                            textAlign: TextAlign.start,
                          ),
                          const SizedBox(height: AppSpace.md),
                          _factsLine(
                            design,
                            _facts(design),
                            AppType.metadata.copyWith(
                              color: const Color(0xD9FFFFFF),
                              fontSize: 14,
                            ),
                          ),
                          if (item.hasTmdbId ||
                              item.overview.isNotEmpty) ...<Widget>[
                            const SizedBox(height: AppSpace.sm),
                            LocalizedItemText(
                              item: item,
                              builder: (context, _, overview) => Text(
                                overview,
                                maxLines: compact ? 2 : 3,
                                overflow: TextOverflow.ellipsis,
                                style: AppType.metadata.copyWith(
                                  color: const Color(0xCCFFFFFF),
                                  fontSize: 14,
                                  height: 1.4,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(height: AppSpace.lg),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              if (MobilePlayback.canPlay(context)) ...<Widget>[
                                SizedBox(
                                  width: 180,
                                  child: PillButton(
                                    onArtwork: true,
                                    primary: true,
                                    busy: _starting,
                                    icon: PhosphorIcons.play(
                                      PhosphorIconsStyle.fill,
                                    ),
                                    label: _playLabel(),
                                    onPressed: _play,
                                  ),
                                ),
                                const SizedBox(width: AppSpace.sm),
                              ],
                              SizedBox(
                                width: 180,
                                child: PillButton(
                                  onArtwork: true,
                                  icon: saved
                                      ? PhosphorIcons.check()
                                      : PhosphorIcons.plus(),
                                  label: tr('my_list'),
                                  onPressed: () => MyList.toggle(context, item),
                                ),
                              ),
                            ],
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
      ),
    );
  }

  String _facts(AppDesign design) => design.isClassic
      // What AZonne's hero always said: the year, the rating, and now
      // the genres too.
      ? <String>[
          if (_item.year case final year?) year,
          ...widget.genres.take(2),
          if (_item.rating case final rating? when rating > 0)
            '★ ${rating.toLocalFixed(1)}',
        ].join('  ·  ')
      : <String>[
          ...widget.genres.take(3),
          if (widget.genres.isEmpty)
            if (_item.year case final year?) year,
        ].join('  •  ');

  /// The facts line; the designs other than classic lead it with the
  /// native ratings (classic keeps its ★ TMDB score in the text).
  Widget _factsLine(
    AppDesign design,
    String facts,
    TextStyle style, {
    bool center = false,
  }) {
    final text = Text(
      facts,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: center ? TextAlign.center : TextAlign.start,
      style: style,
    );
    if (design.isClassic) return text;
    return Row(
      mainAxisSize: center ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment:
          center ? MainAxisAlignment.center : MainAxisAlignment.start,
      children: <Widget>[
        RatingStrip(
          key: const ValueKey<String>('hero-ratings'),
          item: _item,
          gapAfter: 8,
        ),
        Flexible(child: text),
      ],
    );
  }

  Widget _logo(
    MediaItem item,
    double maxHeight, {
    Alignment alignment = Alignment.bottomCenter,
    TextAlign textAlign = TextAlign.center,
  }) =>
      SizedBox(
        height: maxHeight,
        child: TitleLogo(
          item: item,
          maxHeight: maxHeight,
          alignment: alignment,
          fallback: Align(
            alignment: alignment,
            child: Text(
              item.title,
              maxLines: 2,
              textAlign: textAlign,
              overflow: TextOverflow.ellipsis,
              style: AppType.heroTitle.copyWith(
                color: const Color(0xFFFFFFFF),
                fontSize: maxHeight < 60 ? 22 : null,
              ),
            ),
          ),
        ),
      );

  /// A 16:9 slide, logo and facts over its foot; the slide opens details.
  Widget _wide(BuildContext context, AppDesign design) {
    final item = _item;
    final media = MediaQuery.sizeOf(context);
    final gutter = AppSpace.gutter(context);
    final width = HeroCard.wideCardWidth(media.width, gutter);
    final radius = BorderRadius.circular(design.cardRadius ?? AppRadii.hero);
    return Semantics(
      button: true,
      label: mediaSemanticLabel(item),
      onTapHint: tr('details'),
      child: PadGestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => MobilePlayback.openDetails(context, item),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: const <BoxShadow>[
              BoxShadow(
                color: Color(0x80000000),
                blurRadius: 14,
                offset: Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                KenBurns(
                  enabled: design.heroMotion,
                  child: MediaArt(
                    item: item,
                    path: item.backdropPath ?? item.posterPath,
                    width: width,
                    size: item.backdropPath == null ? null : ArtSize.backdrop,
                    placeholder: MediaArt.darkPlaceholder,
                  ),
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[Color(0x00000000), Color(0xCC000000)],
                      stops: <double>[.4, 1],
                    ),
                  ),
                ),
                PositionedDirectional(
                  start: 14,
                  end: 14,
                  bottom: 12,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      _logo(
                        item,
                        46,
                        alignment: Alignment.bottomLeft,
                        textAlign: TextAlign.start,
                      ),
                      const SizedBox(height: 6),
                      _factsLine(
                        design,
                        _facts(design),
                        AppType.metadata.copyWith(
                          color: const Color(0xD9FFFFFF),
                          fontFamily: AppType.semiBold,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Edge to edge under the status bar, the art drifting, everything at
  /// the start edge, a white Play and a round My List.
  Widget _fullBleed(BuildContext context, AppDesign design) {
    final item = _item;
    final media = MediaQuery.sizeOf(context);
    final gutter = AppSpace.gutter(context);
    final height = HeroCard.heightFor(
      media.width,
      gutter,
      design,
      media.height,
    );
    final saved = MyList.contains(context, item);
    final art = HeroCard.artworkFor(context, item);
    return PadGestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => MobilePlayback.openDetails(context, item),
      child: SizedBox(
        height: height,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            Semantics(
              button: true,
              label: mediaSemanticLabel(item),
              onTapHint: tr('details'),
              child: ClipRect(
                child: KenBurns(
                  enabled: design.heroMotion,
                  child: MediaArt(
                    item: item,
                    path: art.$1,
                    width: media.width,
                    size: art.$2,
                    alignment: Alignment.topCenter,
                    placeholder: MediaArt.darkPlaceholder,
                  ),
                ),
              ),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: <Color>[
                    const Color(0x66000000),
                    const Color(0x00000000),
                    const Color(0x26000000),
                    AppPalette.of(context).page,
                  ],
                  stops: const <double>[0, .25, .55, 1],
                ),
              ),
            ),
            PositionedDirectional(
              start: gutter,
              end: gutter,
              bottom: 34,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    (widget.hero.continuing
                            ? tr('continue_watching')
                            : tr(
                                item.kind == MediaKind.movie
                                    ? 'movie'
                                    : 'series_one',
                              ))
                        .toUpperCase(),
                    style: AppType.kicker.copyWith(
                      color: const Color(0xB3FFFFFF),
                      letterSpacing: 1.6,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _logo(
                    item,
                    78,
                    alignment: Alignment.bottomLeft,
                    textAlign: TextAlign.start,
                  ),
                  const SizedBox(height: 10),
                  _factsLine(
                    design,
                    _facts(design),
                    AppType.metadata.copyWith(
                      color: const Color(0xCCFFFFFF),
                      fontSize: 13,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: <Widget>[
                      if (MobilePlayback.canPlay(context))
                        SizedBox(
                          width: 156,
                          child: PillButton(
                            primary: true,
                            onArtwork: true,
                            busy: _starting,
                            icon: PhosphorIcons.play(PhosphorIconsStyle.fill),
                            label: _playLabel(),
                            onPressed: _play,
                          ),
                        ),
                      const SizedBox(width: 10),
                      _RoundButton(
                        icon: saved
                            ? PhosphorIcons.check()
                            : PhosphorIcons.plus(),
                        label: tr('my_list'),
                        onTap: () => MyList.toggle(context, item),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card(BuildContext context, AppDesign design) {
    final item = _item;
    final media = MediaQuery.sizeOf(context);
    final gutter = AppSpace.gutter(context);
    final height = HeroCard.heightFor(
      media.width,
      gutter,
      design,
      media.height,
    );
    final art = HeroCard.artworkFor(context, item);
    final accent = Theme.of(context).colorScheme.primary;
    final saved = MyList.contains(context, item);
    final facts = _facts(design);
    final radius = design.isClassic ? AppRadii.hero : 8.0;
    final kicker = widget.hero.continuing
        ? tr('continue_watching')
        : tr(item.kind == MediaKind.movie ? 'movie' : 'series_one');
    const white = Color(0xFFFFFFFF);

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: gutter),
      // Not a Pressable: its buttons must stay reachable by screen readers,
      // and the card shouldn't sink while one of them is held.
      child: PadGestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => MobilePlayback.openDetails(context, item),
        child: Container(
          height: height,
          decoration: design.isClassic
              ? null
              : BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  boxShadow: <BoxShadow>[
                    BoxShadow(
                      color: accent.withValues(alpha: .22),
                      blurRadius: 28,
                      spreadRadius: 1,
                    ),
                  ],
                ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                Semantics(
                  button: true,
                  label: mediaSemanticLabel(item),
                  onTapHint: tr('details'),
                  child: KenBurns(
                    enabled: design.heroMotion,
                    child: MediaArt(
                      item: item,
                      path: art.$1,
                      width: media.width,
                      size: art.$2,
                      alignment: Alignment.topCenter,
                      placeholder: MediaArt.darkPlaceholder,
                    ),
                  ),
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: <Color>[
                        Color(0x00000000),
                        Color(0x33000000),
                        Color(0xE0000000),
                      ],
                      stops: <double>[.35, .6, 1],
                    ),
                  ),
                ),
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        _HeroKicker(label: kicker, accent: accent),
                        const SizedBox(height: AppSpace.sm),
                        SizedBox(
                          height: 72,
                          child: Center(
                            child: TitleLogo(
                              item: item,
                              maxHeight: 72,
                              alignment: Alignment.bottomCenter,
                              fallback: Align(
                                alignment: Alignment.bottomCenter,
                                child: Text(
                                  item.title,
                                  maxLines: 2,
                                  textAlign: TextAlign.center,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppType.heroTitle.copyWith(
                                    color: white,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: AppSpace.md),
                        _factsLine(
                          design,
                          facts,
                          AppType.metadata.copyWith(
                            color: const Color(0xD9FFFFFF),
                            fontSize: 13,
                          ),
                          center: true,
                        ),
                        const SizedBox(height: AppSpace.lg),
                        Row(
                          children: <Widget>[
                            if (MobilePlayback.canPlay(context)) ...<Widget>[
                              Expanded(
                                child: PillButton(
                                  onArtwork: true,
                                  primary: true,
                                  busy: _starting,
                                  icon: PhosphorIcons.play(
                                    PhosphorIconsStyle.fill,
                                  ),
                                  label: _playLabel(),
                                  onPressed: _play,
                                ),
                              ),
                              const SizedBox(width: AppSpace.sm),
                            ],
                            Expanded(
                              child: PillButton(
                                onArtwork: true,
                                icon: saved
                                    ? PhosphorIcons.check()
                                    : PhosphorIcons.plus(),
                                label: tr('my_list'),
                                onPressed: () => MyList.toggle(context, item),
                              ),
                            ),
                          ],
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
    );
  }
}

/// What a hero card is, the way Netflix marks its own: the AZonne mark
/// in the accent, then SERIES, MOVIE or CONTINUE WATCHING in wide white
/// capitals, shadowed so bright artwork can't swallow it.
class _HeroKicker extends StatelessWidget {
  const _HeroKicker({required this.label, required this.accent});

  final String label;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SvgPicture.asset(
          'assets/images/fq_mark.svg',
          height: 18,
          colorFilter: ColorFilter.mode(accent, BlendMode.srcIn),
        ),
        const SizedBox(width: 6),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label.toUpperCase(),
              style: TextStyle(
                color: const Color(0xFFFFFFFF),
                fontFamily: AppType.bold,
                fontSize: 13,
                height: 1,
                letterSpacing: 3,
                shadows: const <Shadow>[
                  Shadow(color: Color(0x99000000), blurRadius: 8),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _RoundButton extends StatelessWidget {
  const _RoundButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: label,
        excludeSemantics: true,
        child: Material(
          color: const Color(0x38FFFFFF),
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox.square(
              dimension: 48,
              child: Icon(icon, size: 22, color: const Color(0xFFFFFFFF)),
            ),
          ),
        ),
      );
}

/// Home's hero: [heroes] as cards the viewer can swipe through, turning on
/// their own every [interval] as AZonne's hero always has, with dots
/// under them to show where the viewer is.
///
/// It holds still while touched, while scrolled out of sight, while its tab
/// is hidden, and when the system asks for less motion; it runs round from
/// the last card to the first.
class HeroCarousel extends StatefulWidget {
  const HeroCarousel({
    required this.heroes,
    required this.genresFor,
    this.onShown,
    this.interval = const Duration(seconds: 7),
    super.key,
  });

  final List<HomeHero> heroes;
  final List<String> Function(MediaItem item) genresFor;

  /// Told which hero is showing, first and after every turn.
  final ValueChanged<HomeHero>? onShown;
  final Duration interval;

  @override
  State<HeroCarousel> createState() => _HeroCarouselState();
}

class _HeroCarouselState extends State<HeroCarousel> {
  Timer? _timer;
  bool _held = false;

  /// Whether gamepad, remote or keyboard focus is on a card. A turn would
  /// swap the focused card out from under it and drop focus elsewhere.
  bool _focused = false;
  int _index = 0;

  /// The page a turn is heading for (the wide pager settles later).
  int _target = 0;
  PageController? _pages;

  int get _count => widget.heroes.length;

  @override
  void initState() {
    super.initState();
    _restart();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _announce();
      _preloadNext();
    });
  }

  @override
  void didUpdateWidget(HeroCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_index >= _count) _index = 0;
    if (_target >= _count) _target = _index;
    if (oldWidget.interval != widget.interval ||
        oldWidget.heroes.length != _count) {
      _restart();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pages?.dispose();
    super.dispose();
  }

  void _restart() {
    _timer?.cancel();
    if (_count > 1) _timer = Timer.periodic(widget.interval, (_) => _turn());
  }

  /// Whether a turn would be seen and welcome right now.
  bool get _canTurn {
    if (!mounted || _held || _focused) return false;
    // The page under the player keeps its state, so its carousel would go on
    // downloading and decoding backdrops behind the film.
    if (PlaybackActivity.playing) return false;
    if (!TickerMode.of(context)) return false;
    if (MediaQuery.disableAnimationsOf(context)) return false;
    final page = Scrollable.maybeOf(context)?.position;
    final height = context.size?.height ?? 0;
    return page == null || page.pixels < height * .6;
  }

  void _turn() {
    if (_canTurn) _go(1);
  }

  void _go(int step) {
    if (_count <= 1) return;
    final pages = _pages;
    _target = (_index + step) % _count;
    if (pages != null && pages.hasClients) {
      final next = _target;
      if (next == 0 && step > 0) {
        pages.animateToPage(
          0,
          duration: const Duration(milliseconds: 500),
          curve: Curves.easeInOutCubic,
        );
      } else {
        pages.animateToPage(
          next,
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeInOutCubic,
        );
      }
      return; // onPageChanged takes it from here.
    }
    setState(() => _index = (_index + step) % _count);
    _announce();
    _preloadNext();
  }

  void _settled(int page) {
    _target = page;
    if (page == _index) return;
    setState(() => _index = page);
    _announce();
    _preloadNext();
  }

  Widget _wide(BuildContext context, AppDesign design) {
    final media = MediaQuery.sizeOf(context);
    final gutter = AppSpace.gutter(context);
    final cardWidth = HeroCard.wideCardWidth(media.width, gutter);
    final height = cardWidth * 9 / 16;
    final fraction = (cardWidth + 10) / media.width;
    final pages = _pages ??= PageController(
      viewportFraction: fraction,
      initialPage: _index,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SizedBox(
          height: height,
          child: Listener(
            onPointerDown: (_) => _held = true,
            onPointerUp: (_) {
              _held = false;
              _restart();
            },
            onPointerCancel: (_) => _held = false,
            child: PageView.builder(
              controller: pages,
              padEnds: false,
              itemCount: _count,
              onPageChanged: _settled,
              itemBuilder: (context, i) => Padding(
                padding: EdgeInsetsDirectional.only(
                  start: i == 0 ? gutter : 5,
                  end: 5,
                ),
                child: PadPage(
                  id: widget.heroes[i].item.stableId,
                  child: HeroCard(
                    key: ValueKey<String>(widget.heroes[i].item.stableId),
                    hero: widget.heroes[i],
                    genres: widget.genresFor(widget.heroes[i].item),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (_count > 1) ...<Widget>[
          const SizedBox(height: AppSpace.md),
          _Dots(count: _count, index: _index),
        ],
      ],
    );
  }

  void _announce() {
    if (mounted && _count > 0) widget.onShown?.call(widget.heroes[_index]);
  }

  /// Fetches the next card's artwork ahead, so it fades in whole rather than
  /// over an empty frame.
  void _preloadNext() {
    if (!mounted || _count <= 1) return;
    final item = widget.heroes[(_index + 1) % _count].item;
    final url = HeroCard.artworkUrl(context, item);
    if (url == null) return;
    precacheImage(
      CachedNetworkImageProvider(url, cacheManager: cacheProp()),
      context,
      onError: (_, __) {},
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_count == 0) return const SizedBox.shrink();
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (focused) {
        _focused = focused;
        if (!focused) _restart();
      },
      // The pad's left/right turns the cards (a card's own buttons first).
      child: PadPager(
        onPage: (step) {
          if (_count <= 1) return false;
          _go(step);
          _restart();
          return true;
        },
        current: () => _count == 0
            ? null
            : widget.heroes[_target.clamp(0, _count - 1)].item.stableId,
        child: _layout(context),
      ),
    );
  }

  Widget _layout(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    final design = AppDesign.of(context);
    if (!isDesktop && design.hero == HeroStyle.wide)
      return _wide(context, design);
    if (_pages != null) {
      _pages!.dispose();
      _pages = null;
    }
    final height = HeroCard.heightFor(
      media.width,
      AppSpace.gutter(context),
      design,
      media.height,
    );
    final hero = widget.heroes[_index];
    final full = design.hero == HeroStyle.fullBleed;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : DesktopExperience.duration,
          curve: Curves.easeOutCubic,
          height: height,
          child: Listener(
            onPointerDown: (_) => _held = true,
            onPointerUp: (_) {
              _held = false;
              _restart();
            },
            onPointerCancel: (_) => _held = false,
            child: PadGestureDetector(
              // A flick sideways moves on or back, as AZonne's hero did.
              onHorizontalDragEnd: _count <= 1
                  ? null
                  : (details) {
                      final velocity = details.primaryVelocity ?? 0;
                      if (velocity.abs() < 120) return;
                      final forward = velocity < 0;
                      final rtl =
                          Directionality.of(context) == TextDirection.rtl;
                      _go(forward != rtl ? 1 : -1);
                      _restart();
                    },
              // AZonne's crossfade: the next card fades in as it settles
              // from a touch larger.
              child: AnimatedSwitcher(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 350),
                reverseDuration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 200),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                layoutBuilder: (current, previous) => Stack(
                  fit: StackFit.expand,
                  children: <Widget>[...previous, if (current != null) current],
                ),
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: ScaleTransition(
                    scale: Tween<double>(
                      begin: 1.025,
                      end: 1,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: PadPage(
                  key: ValueKey<String>(hero.item.stableId),
                  id: hero.item.stableId,
                  child: HeroCard(
                    key: ValueKey<String>('card-${hero.item.stableId}'),
                    hero: hero,
                    genres: widget.genresFor(hero.item),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (_count > 1 && full && design.heroProgress)
          Transform.translate(
            offset: const Offset(0, -18),
            child: HeroProgressBars(
              count: _count,
              index: _index,
              interval: widget.interval,
            ),
          )
        else if (_count > 1) ...<Widget>[
          const SizedBox(height: AppSpace.md),
          _Dots(count: _count, index: _index),
        ],
      ],
    );
  }
}

/// Where the carousel is: a short ink bar for the card showing, dots for the
/// rest.
class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.index});

  final int count;
  final int index;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return ExcludeSemantics(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (var i = 0; i < count; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeOutCubic,
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: i == index ? 16 : 5,
              height: 5,
              decoration: BoxDecoration(
                color: i == index
                    ? palette.foreground
                    : palette.mutedText.withValues(alpha: .45),
                borderRadius: BorderRadius.circular(3),
              ),
            ),
        ],
      ),
    );
  }
}
