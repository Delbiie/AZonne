import 'package:flutter/material.dart';
import '../l10n/tx.dart';
import 'package:provider/provider.dart';

import '../provider/settings_provider.dart';
import 'ratings.dart';
import '../mobile/widgets/page_kit.dart';

/// Which ratings show where.
class RatingsSettingsScreen extends StatelessWidget {
  const RatingsSettingsScreen({this.prefs, super.key});

  final RatingsPrefs? prefs;

  static String summary(RatingsPrefs p) => !p.onCards || p.shown.isEmpty
      ? tx('Posters only')
      : p.shown
          .map((s) => s == RatingSource.rottenTomatoes
              ? tx('RT')
              : s == RatingSource.metacritic
                  ? tx('MC')
                  : s.label)
          .join(' · ');

  @override
  Widget build(BuildContext context) {
    final p = prefs ?? RatingsPrefs.instance;
    final settings = Provider.of<SettingsProvider?>(context);
    return Scaffold(
      appBar: PageAppBar(title: tx('Ratings')),
      body: ListenableBuilder(
        listenable: p,
        builder: (context, _) => ListView(
          children: <Widget>[
            if (settings != null)
              SwitchListTile(
                key: const ValueKey<String>('ratings-rpdb'),
                title: Text(tx('Rating posters (RPDB)')),
                subtitle: Text(
                    tx('Portrait posters with the ratings printed on them')),
                value: settings.rpdbPosters,
                onChanged: (v) => settings.rpdbPosters = v,
              ),
            SwitchListTile(
              key: const ValueKey<String>('ratings-on-cards'),
              title: Text(tx('Ratings on wide cards and heroes')),
              subtitle: Text(tx(
                  'Backdrops, billboards and Top 10 rows, styled to the design')),
              value: p.onCards,
              onChanged: (v) => p.update((p) => p.onCards = v),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(
                tx('Show (up to {0}, in the order picked)',
                    [RatingsPrefs.maxShown]),
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            for (final s in RatingSource.values)
              CheckboxListTile(
                key: ValueKey<String>('ratings-${s.name}'),
                enabled: p.onCards &&
                    (p.shown.contains(s) ||
                        p.shown.length < RatingsPrefs.maxShown),
                value: p.shown.contains(s),
                title: Text(s.label),
                subtitle: Text(_where(s)),
                secondary: p.shown.contains(s)
                    ? CircleAvatar(
                        radius: 11,
                        child: Text('${p.shown.indexOf(s) + 1}',
                            style: const TextStyle(fontSize: 12)),
                      )
                    : null,
                onChanged: (on) => p.update((p) {
                  p.shown = on == true
                      ? <RatingSource>[...p.shown, s]
                      : <RatingSource>[
                          for (final x in p.shown)
                            if (x != s) x
                        ];
                }),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                tx('Scores come from free, keyless sources: IMDb ratings via Cinemeta, Rotten Tomatoes and Metacritic via Wikidata, and TMDB\'s own vote. They are cached for five days. Titles without a score simply show fewer.'),
                style: const TextStyle(fontSize: 12.5),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static String _where(RatingSource s) => switch (s) {
        RatingSource.imdb => tx('IMDb user rating, out of 10'),
        RatingSource.tmdb => tx('TMDB user score'),
        RatingSource.rottenTomatoes => tx('Tomatometer (critics)'),
        RatingSource.metacritic => tx('Metascore (critics)'),
      };
}
