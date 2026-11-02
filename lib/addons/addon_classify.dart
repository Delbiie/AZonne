import 'flixquest_addon.dart';
import 'stremio_models.dart';

/// What an add-on is for, as Discover and the Add-on Browser group them.
enum AddonCategory {
  playlists('Playlists'),
  designs('Designs'),
  plugins('Plugins'),
  features('Features');

  const AddonCategory(this.label);
  final String label;
}

/// One primary category plus every tag that applies.
class AddonClass {
  const AddonClass(this.primary, this.tags);
  final AddonCategory primary;

  /// Includes [primary]; e.g. {playlists, plugins} for a catalog add-on
  /// that also serves streams.
  final Set<AddonCategory> tags;

  bool has(AddonCategory c) => tags.contains(c);
}

/// Stremio add-ons, from their manifest (README_ADDONS.md, "Categories"):
///
/// - tags: `catalog` with at least one catalog -> Playlists;
///   `stream` / `subtitles` / `meta` -> Plugins;
///   `addon_catalog` -> Features (it lists other add-ons).
/// - primary: Playlists when it has a browsable catalog (a catalog that
///   needs no required extra); otherwise Plugins when it provides streams,
///   subtitles or meta; otherwise Playlists for search-only catalogs;
///   otherwise Features.
AddonClass classifyStremio(StremioManifest m) {
  final names = <String>{for (final r in m.resources) r.name};
  final hasCatalogs = names.contains('catalog') && m.catalogs.isNotEmpty;
  final provides = names.contains('stream') ||
      names.contains('subtitles') ||
      names.contains('meta');
  final tags = <AddonCategory>{
    if (hasCatalogs) AddonCategory.playlists,
    if (provides) AddonCategory.plugins,
    if (names.contains('addon_catalog')) AddonCategory.features,
  };
  final AddonCategory primary;
  if (hasCatalogs && m.catalogs.any((c) => c.isBrowsable)) {
    primary = AddonCategory.playlists;
  } else if (provides) {
    primary = AddonCategory.plugins;
  } else if (hasCatalogs) {
    primary = AddonCategory.playlists;
  } else {
    primary = AddonCategory.features;
  }
  return AddonClass(primary, <AddonCategory>{primary, ...tags});
}

/// AZonne add-ons: a theme makes it a Design; sounds, layout or a
/// bundle are Features. Primary is Designs when it has a theme.
AddonClass classifyAZonne(AZonneAddon a) {
  final tags = <AddonCategory>{
    if (!a.theme.isEmpty || a.design != null) AddonCategory.designs,
    if (!a.sounds.isEmpty || !a.layout.isEmpty || a.stremioAddons.isNotEmpty)
      AddonCategory.features,
  };
  final primary = tags.contains(AddonCategory.designs)
      ? AddonCategory.designs
      : AddonCategory.features;
  return AddonClass(primary, <AddonCategory>{primary, ...tags});
}
