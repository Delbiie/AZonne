import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../catalog/continue_watching.dart';
import '../../catalog/media_item.dart';
import '../../provider/bookmark_provider.dart';
import '../../provider/recently_watched_provider.dart';
import '../../mobile/app/mobile_tabs.dart';
import '../../mobile/widgets/media_rows.dart';
import '../../screens/common/bookmark_screen.dart';
import '../../screens/common/downloads_screen.dart';

class AzonneLibraryScreen extends StatelessWidget {
  const AzonneLibraryScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final recent = context.watch<RecentProvider>();
    final bookmarks = context.watch<BookmarkProvider>();
    final saved = [
      ...bookmarks.movies.map(MediaItem.fromMovie),
      ...bookmarks.tvShows.map(MediaItem.fromSeries),
    ];
    final continued = continueWatchingItems(
      movies: recent.movies,
      episodes: recent.episodes,
      upNext: recent.upNext,
    );
    void open(Widget page) => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => page));
    return Scaffold(
      body: SafeArea(
        child: ListView(
          controller: MobileTabScope.maybeOf(
            context,
          )?.scrollController(MobileTab.library),
          padding: const EdgeInsets.symmetric(vertical: 24),
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(
                'Meine Bibliothek',
                style: Theme.of(context).textTheme.headlineLarge,
              ),
            ),
            const SizedBox(height: 24),
            if (continued.isNotEmpty)
              ContinueRow(title: 'Weiterschauen', items: continued),
            const SizedBox(height: 24),
            if (saved.isNotEmpty)
              PosterRow(
                title: 'Meine Liste',
                items: saved,
                onSeeAll: () => open(const BookmarkScreen()),
              ),
            Padding(
              padding: const EdgeInsets.all(24),
              child: Wrap(
                spacing: 16,
                runSpacing: 16,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => open(const BookmarkScreen()),
                    icon: const Icon(Icons.bookmarks_outlined),
                    label: const Text('Listen verwalten'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => open(const DownloadsScreen()),
                    icon: const Icon(Icons.download_outlined),
                    label: const Text('Downloads'),
                  ),
                ],
              ),
            ),
            if (saved.isEmpty && continued.isEmpty)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Speichere Filme und Serien in deiner Liste. Hier findest du auch angefangene Titel wieder.',
                ),
              ),
          ],
        ),
      ),
    );
  }
}
