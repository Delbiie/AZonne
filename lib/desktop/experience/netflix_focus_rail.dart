import 'package:flutter/material.dart';
import '../../catalog/media_item.dart';
import '../../mobile/playback.dart';
import '../../mobile/widgets/media_art.dart';
import '../../mobile/widgets/poster_card.dart';
import '../../mobile/widgets/section_header.dart';
import '../../mobile/widgets/title_sheet.dart';
import '../../ratings/rating_strip.dart';
import 'desktop_experience.dart';

/// TV interaction observed in Netflix's official 2025 motion demonstration:
/// the focused portrait expands horizontally; the title information sits below.
class NetflixFocusRail extends StatefulWidget {
  const NetflixFocusRail({
    required this.items,
    this.title,
    this.kicker,
    this.onSeeAll,
    this.badgeFor,
    super.key,
  });
  final List<MediaItem> items;
  final String? title, kicker;
  final VoidCallback? onSeeAll;
  final String? Function(MediaItem)? badgeFor;
  @override
  State<NetflixFocusRail> createState() => _NetflixFocusRailState();
}

class _NetflixFocusRailState extends State<NetflixFocusRail> {
  int? _focused;
  @override
  Widget build(BuildContext context) {
    final base = posterWidth(context);
    final cardHeight = base * 1.5;
    final selected = _focused != null && _focused! < widget.items.length
        ? widget.items[_focused!]
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.title != null)
          SectionHeader(
            title: widget.title!,
            kicker: widget.kicker,
            onSeeAll: widget.onSeeAll,
          ),
        SizedBox(
          height: cardHeight + 12,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 6),
            itemCount: widget.items.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final item = widget.items[index];
              final active = _focused == index;
              final badge = widget.badgeFor?.call(item);
              return AnimatedContainer(
                key: ValueKey(item.stableId),
                duration: DesktopExperience.duration,
                curve: Curves.easeOutCubic,
                width: active ? cardHeight * 16 / 9 : base,
                child: Pressable(
                  semanticLabel: mediaSemanticLabel(item),
                  radius: 6,
                  onFocusChanged: (focused) {
                    if (focused) setState(() => _focused = index);
                  },
                  onTap: () => MobilePlayback.openDetails(context, item),
                  onLongPress: item.hasTmdbId
                      ? () => showTitleSheet(context, item)
                      : null,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        MediaArt(
                          item: item,
                          path: active
                              ? (item.backdropPath ?? item.posterPath)
                              : item.posterPath,
                          width: active ? cardHeight * 16 / 9 : base,
                          size: active ? ArtSize.backdrop : null,
                          labelled: true,
                        ),
                        if (active)
                          const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Colors.transparent, Color(0xCC000000)],
                                stops: [.45, 1],
                              ),
                            ),
                          ),
                        if (active)
                          Positioned(
                            left: 16,
                            right: 16,
                            bottom: 14,
                            child: Text(
                              item.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 25,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        if (badge != null)
                          Positioned(
                            top: 10,
                            left: 10,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: const Color(0xFFE50914),
                                borderRadius: BorderRadius.circular(3),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 4,
                                ),
                                child: Text(
                                  badge,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        SizedBox(
          height: 104,
          child: AnimatedSwitcher(
            duration: DesktopExperience.duration,
            child: selected == null
                ? const SizedBox.shrink()
                : Padding(
                    key: ValueKey(selected.stableId),
                    padding: const EdgeInsets.fromLTRB(28, 10, 28, 0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 850),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  [
                                    if (selected.year != null) selected.year!,
                                    selected.kind == MediaKind.movie
                                        ? 'Film'
                                        : 'Serie',
                                  ].join('  ·  '),
                                  style: const TextStyle(
                                    fontSize: 17,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(width: 18),
                                Flexible(
                                  child: RatingStrip(
                                    item: selected,
                                    dense: true,
                                    max: 3,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              selected.overview.isEmpty
                                  ? selected.title
                                  : selected.overview,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 18,
                                height: 1.35,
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
  }
}
