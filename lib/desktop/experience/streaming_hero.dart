import 'package:flutter/material.dart';
import '../../catalog/home_hero.dart';
import '../../design/app_design.dart';
import '../../design/title_logo.dart';
import '../../mobile/playback.dart';
import '../../mobile/widgets/media_art.dart';
import '../../ratings/rating_strip.dart';
import 'desktop_experience.dart';
import 'streaming_tokens.dart';

class DesktopStreamingHero extends StatelessWidget {
  const DesktopStreamingHero({
    required this.hero,
    required this.onPlay,
    required this.playLabel,
    required this.busy,
    this.genres = const [],
    super.key,
  });
  final HomeHero hero;
  final VoidCallback onPlay;
  final String playLabel;
  final bool busy;
  final List<String> genres;
  @override
  Widget build(BuildContext context) {
    final mode = DesktopExperience.of(context);
    final design = AppDesign.of(context);
    final tokens = StreamingTokens.of(design);
    final size = MediaQuery.sizeOf(context);
    final height = (size.height * (mode.isTv ? .58 : .40)).clamp(240.0, 640.0);
    final item = hero.item;
    final page = Theme.of(context).scaffoldBackgroundColor;
    final inset = mode.isTv ? 40.0 : 28.0;
    return AnimatedContainer(
      duration: DesktopExperience.duration,
      curve: Curves.easeOutCubic,
      height: height,
      margin: EdgeInsets.symmetric(horizontal: tokens.heroInset),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(tokens.heroInset == 0 ? 0 : 18),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          MediaArt(
            item: item,
            path: item.backdropPath ?? item.posterPath,
            width: size.width,
            size: ArtSize.backdrop,
            alignment: Alignment.centerRight,
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  Color(0xF5080A0F),
                  Color(0xCC080A0F),
                  Color(0x26080A0F),
                  Color(0x00080A0F),
                ],
                stops: [0, .30, .65, 1],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.transparent,
                  Colors.transparent,
                  page.withValues(alpha: .55),
                  page,
                ],
                stops: const [0, .62, .88, 1],
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(inset, 20, inset, mode.isTv ? 36 : 22),
            child: Align(
              alignment: Alignment.centerLeft,
              child: SizedBox(
                width: (size.width * tokens.heroTextFraction).clamp(
                  280.0,
                  640.0,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (hero.continuing)
                        const Padding(
                          padding: EdgeInsets.only(bottom: 8),
                          child: Text(
                            'WEITERSCHAUEN',
                            style: TextStyle(
                              color: Colors.white70,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 2,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      TitleLogo(
                        item: item,
                        maxHeight: mode.isTv ? 100 : 64,
                        settleDelay: const Duration(milliseconds: 250),
                        fallback: Text(
                          item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: mode.isTv ? 38 : 28,
                            height: 1.05,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        [
                          if (item.year != null) item.year!,
                          item.kind.name == 'movie' ? 'Film' : 'Serie',
                          ...genres.take(2),
                        ].join('  ·  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: mode.isTv ? 18 : 13,
                        ),
                      ),
                      const SizedBox(height: 10),
                      RatingStrip(item: item, dense: !mode.isTv, max: 4),
                      if (item.overview.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            item.overview,
                            maxLines: mode.isTv ? 3 : 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: mode.isTv ? 20 : 14,
                              height: 1.4,
                            ),
                          ),
                        ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: busy ? null : onPlay,
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: Colors.black,
                              padding: EdgeInsets.symmetric(
                                horizontal: mode.isTv ? 28 : 20,
                                vertical: mode.isTv ? 20 : 14,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  tokens.buttonRadius,
                                ),
                              ),
                            ),
                            icon: busy
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.play_arrow_rounded),
                            label: Text(
                              playLabel,
                              style: TextStyle(
                                fontSize: mode.isTv ? 20 : 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: () =>
                                MobilePlayback.openDetails(context, item),
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.white.withValues(
                                alpha: .17,
                              ),
                              foregroundColor: Colors.white,
                              padding: EdgeInsets.symmetric(
                                horizontal: mode.isTv ? 28 : 20,
                                vertical: mode.isTv ? 20 : 14,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  tokens.buttonRadius,
                                ),
                              ),
                            ),
                            icon: const Icon(Icons.info_outline),
                            label: Text(
                              'Details',
                              style: TextStyle(fontSize: mode.isTv ? 20 : 15),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
