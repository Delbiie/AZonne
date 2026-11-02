import 'package:flixquest/addons/addon_media.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_cards.dart';
import 'package:flixquest/mobile/widgets/design_parts.dart';
import 'package:flixquest/mobile/widgets/media_rows.dart';
import 'package:flixquest/mobile/widgets/poster_card.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _cardTypes = <Type>{
  NetflixCard,
  AppleCard,
  DisneyCard,
  PrimePosterCard,
  PrimeCard,
  PosterCard,
  LandscapeCard,
};

const _meta = StremioMeta(
  id: 'tt0111161',
  type: 'movie',
  name: 'The Shawshank Redemption',
  poster: 'https://images.metahub.space/poster/medium/tt0111161/img',
  background: 'https://images.metahub.space/background/medium/tt0111161/img',
  releaseInfo: '1994',
  imdbRating: '9.3',
  imdbId: 'tt0111161',
);

const _native = MediaItem(
  kind: MediaKind.movie,
  id: 278,
  title: 'The Shawshank Redemption',
  overview: '',
  posterPath: '/9cqNxx0GxF0bflZmeSMuL5tnGzr.jpg',
  backdropPath: '/kXfqcdQKsToO0OUXHcrrNCHDBzO.jpg',
  rating: 8.7,
  releaseDate: '1994-09-23',
);

Widget _host(AppDesign d, Widget child) => MultiProvider(
      providers: [
        ChangeNotifierProvider<AddonStore>.value(value: addonStore),
        ChangeNotifierProvider(create: (_) => SettingsProvider()),
        ChangeNotifierProvider(create: (_) => AppDependencyProvider()),
      ],
      child: MaterialApp(
        home: DesignScope(
          design: d,
          child: Scaffold(body: SingleChildScrollView(child: child)),
        ),
      ),
    );

Set<Type> _cardsIn(WidgetTester tester, Finder scope) => <Type>{
      for (final w in tester.widgetList(find.descendant(
          of: scope,
          matching: find
              .byWidgetPredicate((w) => _cardTypes.contains(w.runtimeType)))))
        w.runtimeType,
    };

void main() {
  setUpAll(() {
    dotenv.testLoad(
        fileInput: 'TMDB_API_KEY=key\nFLIXQUEST_API_URL=https://x.invalid');
    FallbackImage.offline = true;
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    await addonStore.load();
  });

  for (final d in AppDesign.presets) {
    for (final portrait in <bool>[false, true]) {
      testWidgets(
          '${d.id}: add-on and native items share the card type '
          '(portrait: $portrait)', (tester) async {
        Widget? a, n;
        await tester.pumpWidget(_host(d, Builder(builder: (context) {
          a = DesignCards.card(context, mediaItemForMeta(_meta),
              width: 120, portrait: portrait);
          n = DesignCards.card(context, _native,
              width: 120, portrait: portrait);
          return Row(children: <Widget>[
            SizedBox(width: 160, height: 260, child: a),
            SizedBox(width: 160, height: 260, child: n),
          ]);
        })));
        expect(a.runtimeType, n.runtimeType);
        expect(_cardTypes, contains(a.runtimeType));
      });
    }

    testWidgets('${d.id}: add-on rows draw the same cards as native rows',
        (tester) async {
      await tester.pumpWidget(_host(
          d,
          Column(children: <Widget>[
            const AddonMetaRow(
                key: ValueKey<String>('addon'),
                title: 'Add-on',
                items: <StremioMeta>[_meta, _meta]),
            PosterRow(
                key: const ValueKey<String>('native'),
                title: 'Native',
                items: const <MediaItem>[_native, _native],
                badgeFor: (_) => null),
          ])));
      await tester.pump();
      final addon =
          _cardsIn(tester, find.byKey(const ValueKey<String>('addon')));
      final native =
          _cardsIn(tester, find.byKey(const ValueKey<String>('native')));
      expect(addon, isNotEmpty);
      expect(addon, native);
    });
  }
}
