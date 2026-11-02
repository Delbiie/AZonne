// 4.8.0 B5: "On this PC" on Home (PC only). Matched local titles, newest
// first; a series shows once. Tapping opens the details page, where Play
// picks the local file through the central resolver.
import 'package:flutter/material.dart';

import '../../catalog/home_feed_controller.dart';
import '../../catalog/media_item.dart';
import '../../desktop/platform.dart';
import '../../l10n/tx.dart';
import '../../mobile/widgets/media_rows.dart';
import '../../models/movie.dart';
import '../../models/tv.dart';
import '../local_library.dart';
import '../local_models.dart';
import '../local_settings.dart';
import 'local_files_screen.dart';

/// The row's titles from [files]: assigned and present, one per series,
/// newest added first, at most [limit].
List<MediaItem> localHomeItems(Iterable<LocalFile> files,
    {HomeFilter filter = HomeFilter.all, int limit = 30}) {
  final list = files
      .where((f) => f.assigned && !f.missing && f.match != null)
      .toList()
    ..sort((a, b) => b.added.compareTo(a.added));
  final seen = <String>{};
  final out = <MediaItem>[];
  for (final f in list) {
    final m = f.match!;
    if (filter == HomeFilter.movies && m.type != 'movie') continue;
    if (filter == HomeFilter.series && m.type != 'tv') continue;
    if (!seen.add('${m.type}:${m.tmdbId}')) continue;
    out.add(m.type == 'tv'
        ? MediaItem.fromSeries(
            TV(id: m.tmdbId, name: m.title, posterPath: m.posterPath))
        : MediaItem.fromMovie(Movie(
            id: m.tmdbId,
            title: m.title,
            originalTitle: m.title,
            posterPath: m.posterPath,
            releaseDate: m.year == null ? null : '${m.year}-01-01')));
    if (out.length >= limit) break;
  }
  return out;
}

class LocalHomeRow extends StatelessWidget {
  const LocalHomeRow(
      {this.filter = HomeFilter.all, this.library, this.settings, super.key});

  final HomeFilter filter;
  final LocalLibrary? library;
  final LocalSettings? settings;

  @override
  Widget build(BuildContext context) {
    if (!isDesktop) return const SizedBox.shrink();
    final lib = library ?? LocalLibrary.instance;
    final s = settings ?? LocalSettings.instance;
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[lib, s]),
      builder: (context, _) {
        if (!s.homeRow) return const SizedBox.shrink();
        final items = localHomeItems(lib.files, filter: filter);
        if (items.isEmpty) return const SizedBox.shrink();
        return PosterRow(
          key: const ValueKey<String>('home-local-row'),
          title: tx('On this PC'),
          items: items,
          badgeFor: (_) => tx('Local'),
          onSeeAll: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                  builder: (_) => const LocalFilesScreen())),
        );
      },
    );
  }
}
