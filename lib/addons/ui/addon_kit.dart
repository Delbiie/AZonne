import '../../l10n/tx.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../addon_classify.dart';
import '../addon_taxonomy.dart';
import 'addon_widgets.dart';

IconData categoryIcon(AddonCategory c) => switch (c) {
      AddonCategory.playlists => PhosphorIcons.playlist(),
      AddonCategory.designs => PhosphorIcons.palette(),
      AddonCategory.plugins => PhosphorIcons.plugs(),
      AddonCategory.features => PhosphorIcons.sparkle(),
    };

IconData kindIcon(AddonPurpose k) => switch (k) {
      AddonPurpose.catalogs => PhosphorIcons.playlist(),
      AddonPurpose.streamsDirect => PhosphorIcons.playCircle(),
      AddonPurpose.streamsTorrent => PhosphorIcons.magnet(),
      AddonPurpose.debrid => PhosphorIcons.lockKey(),
      AddonPurpose.subtitles => PhosphorIcons.subtitles(),
      AddonPurpose.metadata => PhosphorIcons.info(),
      AddonPurpose.searchOnly => PhosphorIcons.magnifyingGlass(),
      AddonPurpose.designs => PhosphorIcons.palette(),
      AddonPurpose.layouts => PhosphorIcons.layout(),
      AddonPurpose.sounds => PhosphorIcons.speakerHigh(),
      AddonPurpose.features => PhosphorIcons.wrench(),
      AddonPurpose.tv => PhosphorIcons.television(),
      AddonPurpose.anime => PhosphorIcons.sparkle(),
      AddonPurpose.regional => PhosphorIcons.globe(),
    };

/// "Torrents · Subtitles · Movies, Series · IT" from a profile.
String kindLine(AddonProfile p) => <String>[
      p.primary.label,
      for (final k in AddonPurpose.values)
        if (k != p.primary && p.has(k)) k.label,
      if (p.types.isNotEmpty) (p.types.toList()..sort()).join(', '),
      if (p.languages.isNotEmpty)
        (p.languages.toList()..sort()).map((l) => l.toUpperCase()).join(' '),
    ].join(' · ');

/// An add-on's logo in a soft rounded square; its category icon when it has
/// none or the logo fails.
class AddonLogo extends StatelessWidget {
  const AddonLogo({
    required this.url,
    required this.category,
    this.size = 40,
    this.icon,
    super.key,
  });

  final String? url;
  final AddonCategory category;
  final double size;

  /// Overrides the category's icon.
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final glyph = Center(
      child: Icon(icon ?? categoryIcon(category),
          size: size * .5, color: palette.mutedText),
    );
    return SizedBox(
      width: size,
      height: size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppRadii.button + 2),
        child: ColoredBox(
          color: palette.idleFillFaint,
          child: url == null
              ? glyph
              : FallbackImage(
                  urls: <String?>[url],
                  width: size,
                  fit: BoxFit.contain,
                  fallback: glyph,
                ),
        ),
      ),
    );
  }
}

/// "Playlists · Plugins" style line from a classification.
String categoryLine(AddonClass c) => <String>[
      c.primary.label,
      for (final t in AddonCategory.values)
        if (t != c.primary && c.has(t)) t.label,
    ].join(' · ');

/// An add-on's name for display: the bundled design add-ons ("Netflix-style")
/// in the app language, every other name as its manifest has it (4.7.1).
String addonDisplayName(String name) => switch (name) {
      'Netflix-style' => tx('Netflix-style'),
      'Prime Video-style' => tx('Prime Video-style'),
      'Apple TV-style' => tx('Apple TV-style'),
      'Disney+-style' => tx('Disney+-style'),
      _ => name,
    };
