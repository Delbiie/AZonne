// 4.7.1: the round Play button on a card must never cover the ratings
// (IMDb, TMDB %, RT) or any text, in every design, at the narrowest card.
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_cards.dart';
import 'package:flixquest/mobile/widgets/media_art.dart';
import 'package:flixquest/ratings/rating_strip.dart';
import 'package:flixquest/ratings/ratings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../pro430/support.dart';

const _item = MediaItem(
  kind: MediaKind.movie,
  id: 1023922,
  title: 'MaXXXine',
  overview: '',
  posterPath: null,
  backdropPath: null,
  rating: 6.4,
  releaseDate: '2024-07-04',
);

// An add-on title with no art: its card prints the name in the middle.
const _addonItem = MediaItem(
  kind: MediaKind.movie,
  id: 1023922,
  title: 'MaXXXine',
  overview: '',
  posterPath: null,
  backdropPath: null,
  rating: 6.4,
  releaseDate: '2024-07-04',
  addonMeta: 'test',
);

void main() {
  setUpAll(loadTestFonts);
  tearDown(() => MediaArt.offline = false);
  setUp(() {
    // Draw the art-less fallback, which prints the title on the card.
    MediaArt.offline = true;
    RatingsService.instance.clearForTest();
    RatingsService.instance.seed(
        MediaKind.movie,
        _item.id,
        const TitleRatings(
            imdb: 6.2, tmdb: 6.4, rottenTomatoes: 72, metacritic: 64));
  });

  for (final design in AppDesign.presets) {
    for (final badge in <String?>[null, 'top10', 'new']) {
      for (final item in <MediaItem>[_item, _addonItem]) {
        testWidgets(
            '${design.id} badge=$badge addon=${item.fromAddon}: Play clears ratings and text',
            (tester) async {
          phoneView(tester);
          final landscape = design.cards == CardShape.landscape;
          // The narrowest cards the app lays out: 3 posters or 2 stills
          // across a 360 px phone.
          final width = landscape ? 150.0 : 96.0;
          await tester.pumpWidget(MaterialApp(
            home: DesignScope(
              design: design,
              child: Scaffold(
                body: Center(
                  child: Builder(
                    builder: (context) => CardPlayButton(
                      title: item.title,
                      badge: badge,
                      onPlay: () {},
                      child: DesignCards.card(context, item,
                          width: width, badge: badge),
                    ),
                  ),
                ),
              ),
            ),
          ));
          await tester.pump();
          final play = tester.getRect(find.byKey(const ValueKey('card-play')));
          final card = tester.getRect(find.byType(CardPlayButton));
          expect(card.contains(play.topLeft) && card.contains(play.bottomRight),
              isTrue,
              reason: 'on the artwork');
          // Native rating chips and every text on the card.
          final strips = find.byType(RatingStrip);
          for (final e in strips.evaluate()) {
            final r = tester.getRect(find.byWidget(e.widget));
            if (r.isEmpty) continue;
            expect(r.overlaps(play), isFalse,
                reason: 'covers the ratings $r vs $play');
          }
          for (final e in find.byType(RichText).evaluate()) {
            final box = e.renderObject! as RenderBox;
            if (!box.hasSize || box.size.isEmpty) continue;
            final r = box.localToGlobal(Offset.zero) & box.size;
            final inPlay = find
                .descendant(
                    of: find.byKey(const ValueKey('card-play')),
                    matching: find.byWidget(e.widget))
                .evaluate()
                .isNotEmpty;
            if (inPlay) continue;
            expect(r.overlaps(play), isFalse,
                reason:
                    'covers text "${(e.widget as RichText).text.toPlainText()}"');
          }
          // RPDB posters draw IMDb / TMDB / RT along their foot: keep clear of
          // the bottom 30 % of a poster.
          if (!landscape) {
            expect(play.bottom, lessThan(card.top + card.height * .7),
                reason: 'off the poster rating bar');
          }
        });
      }
    }
  }
}
