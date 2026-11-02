import 'package:better_player_plus/better_player_plus.dart';
import 'package:flutter/material.dart';

import '../../../design/app_design.dart';
import '../../../l10n/tx.dart';

/// The player's control layout for the design in effect: each streaming
/// app's own player, the circled classic one otherwise.
BetterPlayerControlsStyle designControlsStyle() =>
    switch (AppDesign.current.kind) {
      DesignKind.netflix => BetterPlayerControlsStyle.netflix,
      DesignKind.prime => BetterPlayerControlsStyle.prime,
      DesignKind.apple => BetterPlayerControlsStyle.apple,
      DesignKind.disney => BetterPlayerControlsStyle.disney,
      DesignKind.classic => BetterPlayerControlsStyle.standard,
    };

/// Prime Video's X-Ray while paused: what is playing and its facts. Null in
/// the other designs (they have no such panel).
Widget Function(BuildContext context)? designXRay({
  required String title,
  String? episode,
  String? overview,
  String? year,
  List<String> genres = const <String>[],
  List<String> languages = const <String>[],
  List<String> countries = const <String>[],
}) {
  if (AppDesign.current.kind != DesignKind.prime) return null;
  return (context) => PlayerXRay(
        title: title,
        episode: episode,
        overview: overview,
        facts: <(String, String)>[
          if (year != null && year.isNotEmpty) (tx('Year'), year),
          if (genres.isNotEmpty) (tx('Genres'), genres.take(3).join(', ')),
          if (languages.isNotEmpty)
            (tx('Languages'), languages.take(3).join(', ')),
          if (countries.isNotEmpty)
            (tx('Countries'), countries.take(3).join(', ')),
        ],
      );
}

class PlayerXRay extends StatelessWidget {
  const PlayerXRay({
    required this.title,
    required this.facts,
    this.episode,
    this.overview,
    super.key,
  });

  final String title;
  final String? episode;
  final String? overview;
  final List<(String, String)> facts;

  @override
  Widget build(BuildContext context) {
    const muted = Color(0xFFAAB4BE);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontFamily: 'FigtreeBold',
                height: 1.15)),
        if (episode != null && episode!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(episode!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: muted, fontSize: 13)),
          ),
        if (overview != null && overview!.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(overview!,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: Colors.white, fontSize: 13, height: 1.35)),
          ),
        const SizedBox(height: 14),
        for (final (k, v) in facts)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(
                  width: 92,
                  child: Text(k,
                      style: const TextStyle(color: muted, fontSize: 12)),
                ),
                Expanded(
                  child: Text(v,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style:
                          const TextStyle(color: Colors.white, fontSize: 12)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
