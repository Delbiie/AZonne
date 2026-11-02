// 4.7.5 L1: audio languages as bundled round flags in the source list, in
// every design, with EN/DE tooltips and semantics; a neutral marker for
// unknown languages.
import 'dart:io';

import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/sources/language_policy.dart' show AppLanguage;
import 'package:flixquest/sources/source_list.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/ui/source_badges.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

import '../pro450/language_preference_test.dart' show torrent;
import '../sources/smart_play_ui_test.dart' show app;

Widget tile(String title, AppDesign d) => DesignScope(
    design: d,
    child: app(Material(
        child: SourceTile(
            ranked: RankedCandidate(torrent(title), Demotion.none, 1080),
            onTap: () {}))));

void main() {
  tearDown(() => AppLanguage.current = 'en');

  test('every flag a language maps to is bundled and listed in pubspec', () {
    final pub = File('pubspec.yaml').readAsStringSync();
    expect(pub, contains('assets/images/language_flags/'));
    for (final code in [
      'en', 'de', 'fr', 'it', 'es', 'pt', 'ru', 'ja', 'ko', 'zh', 'hi', //
      'nl', 'pl', 'tr', 'sv', 'uk', 'cs', 'el', 'he', 'ar', 'ta', 'ka'
    ]) {
      final a = languageFlagAsset(code);
      expect(a, isNotNull, reason: code);
      expect(File(a!).existsSync(), isTrue, reason: a);
    }
    expect(languageFlagAsset('xx'), isNull);
    expect(File(neutralFlagAsset).existsSync(), isTrue);
  });

  testWidgets('every bundled flag parses as SVG', (tester) async {
    final files = Directory('assets/images/language_flags')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.svg'))
        .toList();
    expect(files.length, greaterThanOrEqualTo(45));
    await tester.runAsync(() async {
      for (final f in files) {
        final info =
            await vg.loadPicture(SvgStringLoader(f.readAsStringSync()), null);
        expect(info.size, const Size(64, 64), reason: f.path);
        info.picture.dispose();
      }
    });
  });

  for (final d in AppDesign.presets) {
    for (final lang in const ['en', 'de']) {
      testWidgets('German DL: DE + GB flags, ${d.id} ($lang)', (tester) async {
        AppLanguage.current = lang;
        final h = tester.ensureSemantics();
        await tester.pumpWidget(tile('Film.2023.German.DL.1080p.WEB', d));
        expect(find.byKey(const ValueKey<String>('flag-de')), findsOneWidget);
        expect(find.byKey(const ValueKey<String>('flag-en')), findsOneWidget);
        final de = lang == 'en' ? 'German' : 'Deutsch';
        final en = lang == 'en' ? 'English' : 'Englisch';
        expect(find.byTooltip(de), findsOneWidget);
        expect(find.byTooltip(en), findsOneWidget);
        expect(
            find.bySemanticsLabel(
                RegExp('^${lang == 'en' ? 'Audio' : 'Ton'}: $de, $en')),
            findsOneWidget);
        // No letter codes left in the facts line.
        expect(find.textContaining('DE / EN'), findsNothing);
        expect(tester.takeException(), isNull);
        h.dispose();
      });
    }
  }

  testWidgets('no language named: the neutral marker (EN/DE)', (tester) async {
    for (final lang in const ['en', 'de']) {
      AppLanguage.current = lang;
      await tester.pumpWidget(tile('Film.2023.1080p.WEB', AppDesign.classic));
      expect(find.byKey(const ValueKey<String>('flag-und')), findsOneWidget);
      expect(
          find.byTooltip(
              lang == 'en' ? 'Audio language unknown' : 'Tonsprache unbekannt'),
          findsOneWidget);
    }
  });

  testWidgets('a language with no flag gets the marker with its name',
      (tester) async {
    await tester.pumpWidget(app(const Material(
        child: AudioLanguageFlags(languages: <String>['xx', 'de']))));
    expect(find.byKey(const ValueKey<String>('flag-und-xx')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('flag-de')), findsOneWidget);
  });
}
