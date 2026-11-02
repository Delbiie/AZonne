import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/mobile/widgets/settings_kit.dart';
import 'package:flixquest/models/app_colors.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/screens/common/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Translations extends AssetLoader {
  const _Translations();

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async =>
      jsonDecode(File('$path/${locale.languageCode}.json').readAsStringSync())
          as Map<String, dynamic>;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await EasyLocalization.ensureInitialized();
    dotenv.testLoad(fileInput: '''
      TMDB_API_KEY=test
      MIXPANEL_API_KEY=test
      FLIXQUEST_API_URL=https://example.com
    ''');
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
  });

  Future<void> pump(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1179, 2556);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(
              value: SettingsProvider()),
          ChangeNotifierProvider(create: (_) => AppDependencyProvider()),
        ],
        child: EasyLocalization(
          supportedLocales: const <Locale>[Locale('en')],
          path: 'assets/translations',
          assetLoader: const _Translations(),
          child: Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: const Settings(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('settings search keeps only matching rows', (tester) async {
    await pump(tester);
    expect(find.byKey(const ValueKey('settings-search')), findsOneWidget);
    await tester.enterText(
        find.descendant(
            of: find.byKey(const ValueKey('settings-search')),
            matching: find.byType(TextField)),
        'ratings');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-ratings')), findsOneWidget);
    expect(find.byKey(const ValueKey('settings-sync')), findsNothing);
    expect(find.byKey(const ValueKey('settings-about-link')), findsNothing);

    // A group's title shows all of it.
    await tester.enterText(
        find.descendant(
            of: find.byKey(const ValueKey('settings-search')),
            matching: find.byType(TextField)),
        'about');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-server')), findsOneWidget);

    await tester.enterText(
        find.descendant(
            of: find.byKey(const ValueKey('settings-search')),
            matching: find.byType(TextField)),
        'zzqx');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('settings-search-empty')), findsOneWidget);
    expect(find.byType(SettingsGroup), findsNothing);
  });

  test('poster quality and accent rows are distinct', () {
    final featured = AppColorsList().featuredColors(true);
    expect(featured.length, AppColorsList.featured.length + 1);
    // A saved hue outside the featured set still shows.
    expect(
        AppColorsList().featuredColors(true, selected: 9).map((c) => c.index),
        contains(9));
    expect(SettingsGroup.rowMatches(const SearchPillStub(), 'x'), isFalse);
  });
}

class SearchPillStub extends StatelessWidget {
  const SearchPillStub({super.key});
  @override
  Widget build(BuildContext context) => const SizedBox();
}
