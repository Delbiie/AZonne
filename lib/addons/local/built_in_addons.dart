import 'archive_addons.dart';
import 'local_host.dart';
import 'more_addons.dart';
import 'tmdb_addons.dart';

/// Every add-on that runs inside the app, by category (two or more each
/// where an in-app add-on makes sense).
List<LocalAddon> builtInLocalAddons() => <LocalAddon>[
      // Catalogs
      tmdbTrendingAddon,
      tmdbGenresAddon,
      // Streams (direct)
      const ArchiveFilmsAddon(),
      const OpenMoviesAddon(),
      // Streams (torrent)
      const ArchiveTorrentsAddon(),
      const OpenMoviesTorrentsAddon(),
      // Subtitles
      const OpenSubtitlesFreeAddon(),
      const ArchiveCaptionsAddon(),
      // Metadata / info
      tmdbInfoAddon,
      const WikipediaInfoAddon(),
      // Search-only
      tmdbSearchAddon,
      const KitsuAddon(searchOnly: true),
      // TV / live
      const IptvOrgAddon(),
      const FreeTvAddon(),
      // Anime
      const KitsuAddon(),
      tmdbAnimeAddon,
      // Regional
      tmdbAsiaAddon,
      tmdbWorldAddon,
    ];

/// Registers them on [LocalAddonHost.instance].
void installLocalAddonHost(String Function() tmdbKey) {
  LocalAddonHost.instance =
      LocalAddonHost(tmdbKey: tmdbKey, addons: builtInLocalAddons());
}
