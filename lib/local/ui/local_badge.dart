// 4.8.0 B5: "On this PC" marks on details pages and episode rows. Nothing
// at all on Android or when the title is not in the local library.
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../desktop/platform.dart';
import '../../l10n/tx.dart';
import '../local_library.dart';
import '../local_resolver.dart';

class LocalAvailabilityBadge extends StatelessWidget {
  const LocalAvailabilityBadge(
      {required this.type,
      required this.tmdbId,
      this.season,
      this.episode,
      this.compact = false,
      this.library,
      super.key});

  /// 'movie' or 'tv'.
  final String type;
  final int? tmdbId;

  /// For one episode; null on a series page means "any episode".
  final int? season, episode;
  final bool compact;
  final LocalLibrary? library;

  /// Whether the badge shows now; for layouts like a Wrap, where even an
  /// empty child adds spacing.
  static bool shows(
          {required String type, int? tmdbId, int? season, int? episode}) =>
      isDesktop &&
      tmdbId != null &&
      playableOffline(
          type: type, tmdbId: tmdbId, season: season, episode: episode);

  @override
  Widget build(BuildContext context) {
    if (!isDesktop || tmdbId == null) return const SizedBox.shrink();
    final lib = library ?? LocalResolver.instance.library;
    return ListenableBuilder(
      listenable: lib,
      builder: (context, _) {
        final on = playableOffline(
            type: type, tmdbId: tmdbId, season: season, episode: episode);
        if (!on) return const SizedBox.shrink();
        final scheme = Theme.of(context).colorScheme;
        return Container(
          key: ValueKey<String>(
              'local-badge-$type-$tmdbId-${season ?? ''}-${episode ?? ''}'),
          margin: EdgeInsets.only(top: compact ? 4 : 0),
          padding: EdgeInsets.symmetric(
              horizontal: compact ? 6 : 8, vertical: compact ? 1 : 3),
          decoration: BoxDecoration(
            color: scheme.primary.withValues(alpha: .18),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: scheme.primary.withValues(alpha: .5)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
            Icon(PhosphorIcons.hardDrives(), size: compact ? 12 : 14),
            const SizedBox(width: 4),
            Text(
                compact
                    ? tx('Local')
                    : episode != null || type == 'movie'
                        ? tx('On this PC')
                        : tx('Episodes on this PC'),
                style: TextStyle(
                    fontSize: compact ? 11 : 12, fontWeight: FontWeight.w600)),
          ]),
        );
      },
    );
  }
}
