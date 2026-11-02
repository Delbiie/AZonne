import '../../desktop/experience/desktop_experience.dart';
import '../../desktop/platform.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../catalog/media_item.dart';
import '../../constants/api_constants.dart';
import '../../constants/app_constants.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../design/outline_mark.dart';
import '../../functions/function.dart';
import '../../provider/app_dependency_provider.dart';
import '../../provider/settings_provider.dart';

/// TMDB sizes for artwork that isn't a poster. Posters follow the image
/// quality setting.
abstract final class ArtSize {
  static const backdrop = 'w1280/';
  static const still = 'w780/';
}

/// How many whole posters a browse row shows: three across a phone, five on
/// a tablet, six and seven as the page widens.
int posterRowCount(double width) => width >= 1300
    ? 7
    : width >= AppBreakpoints.wide
        ? 6
        : width >= AppBreakpoints.tablet
            ? 5
            : 3;

/// A poster's width on a browse row: [posterRowCount] whole posters and the
/// edge of the next across the page.
double posterWidth(BuildContext context,
    {double spacing = 10, bool landscape = false}) {
  final width = MediaQuery.sizeOf(context).width;
  final gutter = AppSpace.gutter(context);
  if (isDesktop) {
    final mode = DesktopExperience.of(context);
    final count = mode.columns(width - gutter * 2, landscape: landscape);
    return (width - gutter * 2 - spacing * (count - 1)) /
        (count + (mode.isTv ? .15 : 0));
  }
  final count = posterRowCount(width);
  final fit = (width - gutter * 2 - 10.0 * count) / (count + .15);
  return width >= AppBreakpoints.tablet
      ? fit.clamp(112.0, 190.0)
      : fit.clamp(104.0, 140.0);
}

/// [path] on TMDB's image server, through the proxy when it is on; posters
/// use the image quality setting unless [size] says otherwise.
///
/// From build, it rebuilds when those settings change; anywhere else (a
/// callback, a timer) pass [listen] false.
String? tmdbImageUrl(
  BuildContext context,
  String? path, {
  String? size,
  bool listen = true,
}) {
  if (path == null || path.isEmpty) return null;
  // Add-on artwork is already a whole URL.
  if (path.startsWith('http://') || path.startsWith('https://')) return path;
  final settings = Provider.of<SettingsProvider>(context, listen: listen);
  final proxy = Provider.of<AppDependencyProvider>(
    context,
    listen: listen,
  ).tmdbProxy;
  final base = buildImageUrl(
    TMDB_BASE_IMAGE_URL,
    proxy,
    settings.enableProxy,
    context,
  );
  return '$base${size ?? settings.imageQuality}$path';
}

/// RatingPosterDB poster for [item], looked up by TMDB id (no IMDb needed):
/// `{base}{key}/tmdb/poster-default/{movie|series}-{id}.jpg`.
String rpdbPosterUrl(MediaItem item) {
  final ext = item.externalId;
  if (item.id <= 0 && ext != null && ext.startsWith('tt')) {
    return '$RPDB_BASE_URL$RPDB_API_KEY/imdb/poster-default/${ext.split(':').first}.jpg';
  }
  final kind = item.kind == MediaKind.movie ? 'movie' : 'series';
  return '$RPDB_BASE_URL$RPDB_API_KEY/tmdb/poster-default/$kind-${item.id}.jpg';
}

/// A title's artwork filling its box: [path] decoded near the size it is
/// drawn, a quiet panel while it loads, and the AZonne mark when there is
/// none.
class MediaArt extends StatelessWidget {
  const MediaArt({
    required this.item,
    required this.path,
    required this.width,
    this.size,
    this.alignment = Alignment.center,
    this.placeholder,
    this.labelled = false,
    this.allowRatingsPoster = true,
    super.key,
  });

  final MediaItem item;
  final String? path;

  /// With no artwork, shows the title on the panel: for posters, which have
  /// no other text beside them.
  final bool labelled;
  final bool allowRatingsPoster;

  /// The drawn width, which sets the decode size.
  final double width;
  final String? size;
  final Alignment alignment;

  /// The tone shown while loading; the theme's raised surface by default.
  /// Artwork with its own dark overlay passes a fixed dark tone, so it loads
  /// the same in every theme.
  final Color? placeholder;

  /// The fixed dark tone for artwork surfaces (the hero, stills), as the
  /// service logo plates use.
  static const darkPlaceholder = Color(0xFF1E1F22);

  /// Tests set this to draw the fallbacks instead of loading images, which
  /// needs the platform cache directories.
  @visibleForTesting
  static bool offline = false;

  @override
  Widget build(BuildContext context) {
    if (offline) {
      return MediaArtFallback(
        item: item,
        background: placeholder,
        labelled: labelled,
      );
    }
    final url = tmdbImageUrl(context, path, size: size);
    final palette = AppPalette.of(context);
    final useRpdb = allowRatingsPoster &&
        (Provider.of<SettingsProvider?>(context)?.rpdbPosters ?? false) &&
        (item.id > 0 || (item.externalId?.startsWith('tt') ?? false)) &&
        path != null &&
        path == item.posterPath;
    if (useRpdb) {
      // RPDB first; on any error fall back to the TMDB poster.
      return CachedNetworkImage(
        cacheManager: cacheProp(),
        imageUrl: rpdbPosterUrl(item),
        memCacheWidth: (width * MediaQuery.devicePixelRatioOf(context)).round(),
        fit: BoxFit.cover,
        alignment: alignment,
        fadeInDuration: const Duration(milliseconds: 180),
        placeholder: (_, __) =>
            ColoredBox(color: placeholder ?? palette.raisedSurface),
        errorWidget: (_, __, ___) => _tmdb(context, url, palette),
      );
    }
    return _tmdb(context, url, palette);
  }

  Widget _tmdb(BuildContext context, String? url, AppPalette palette) {
    if (url == null) {
      return MediaArtFallback(
        item: item,
        background: placeholder,
        labelled: labelled,
      );
    }
    return CachedNetworkImage(
      cacheManager: cacheProp(),
      imageUrl: url,
      memCacheWidth: (width * MediaQuery.devicePixelRatioOf(context)).round(),
      fit: BoxFit.cover,
      alignment: alignment,
      fadeInDuration: const Duration(milliseconds: 180),
      placeholder: (_, __) =>
          ColoredBox(color: placeholder ?? palette.raisedSurface),
      errorWidget: (_, __, ___) => MediaArtFallback(
        item: item,
        background: placeholder,
        labelled: labelled,
      ),
    );
  }
}

/// A title's artwork that isn't there. A poster-shaped box shows the mark
/// with the title under it, since a poster row has no other text (4.6.0:
/// a row of bare marks said nothing); a wide box keeps the bare mark, as
/// its title is printed beside it.
class MediaArtFallback extends StatelessWidget {
  const MediaArtFallback({
    required this.item,
    this.background,
    this.labelled = false,
    super.key,
  });

  final MediaItem item;
  final Color? background;

  /// Prints the title in a poster-shaped box (add-on titles always do).
  final bool labelled;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final ink =
        background == null ? palette.secondaryText : const Color(0xB3FFFFFF);
    if (item.title.trim().isEmpty || (!labelled && !item.fromAddon)) {
      return ArtPlaceholder(background: background);
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final box = constraints.biggest;
        final tall =
            labelled && box.height.isFinite && box.height > box.width * 1.15;
        // An add-on title often has no art: its name instead of a bare mark.
        if (!tall && !item.fromAddon) {
          return ArtPlaceholder(background: background);
        }
        final small = box.width < 90;
        return ColoredBox(
          color: background ?? palette.raisedSurface,
          child: Padding(
            padding: EdgeInsets.all(small ? 6 : 10),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                if (tall && box.height > 110) ...<Widget>[
                  OutlineMark(
                    height: OutlineMark.heightFor(box.shortestSide) * .7,
                    color: background == null
                        ? palette.mutedText
                        : const Color(0x61FFFFFF),
                  ),
                  SizedBox(height: small ? 6 : 10),
                ],
                Flexible(
                  child: Text(
                    item.title,
                    textAlign: TextAlign.center,
                    maxLines: small ? 3 : 4,
                    overflow: TextOverflow.ellipsis,
                    style: (small ? AppType.metadata : AppType.cardTitle)
                        .copyWith(color: ink),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Any artwork that isn't there (a poster, a still, a face): the AZonne
/// mark in outline, quiet on the panel and sized to the box.
class ArtPlaceholder extends StatelessWidget {
  const ArtPlaceholder({this.background, super.key});

  /// The panel; the theme's raised surface by default. A fixed tone means
  /// dark artwork ground, where the mark is translucent white in every theme.
  final Color? background;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return ColoredBox(
      color: background ?? palette.raisedSurface,
      child: LayoutBuilder(
        builder: (context, constraints) {
          return Center(
            child: OutlineMark(
              height: OutlineMark.heightFor(constraints.biggest.shortestSide),
              color: background == null
                  ? palette.mutedText
                  : const Color(0x61FFFFFF),
            ),
          );
        },
      ),
    );
  }
}
