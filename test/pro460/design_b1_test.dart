import 'dart:io';

import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/design/app_tokens.dart';
import 'package:flixquest/design/skeleton.dart';
import 'package:flixquest/mobile/widgets/media_art.dart';
import 'package:flixquest/mobile/widgets/poster_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

MediaItem _item(String title) => MediaItem(
      kind: MediaKind.movie,
      id: 1,
      title: title,
      overview: '',
      posterPath: null,
      backdropPath: null,
      rating: 7.6,
      releaseDate: '2024-01-01',
    );

void main() {
  test('every type style falls back to the bundled ★ font', () {
    for (final style in <TextStyle>[
      AppType.heroTitle,
      AppType.pageTitle,
      AppType.sectionHeader,
      AppType.cardTitle,
      AppType.metadata,
      AppType.body,
      AppType.button,
    ]) {
      expect(style.fontFamilyFallback, contains('FQSymbols'));
    }
    expect(File('assets/fonts/FQSymbols/FQSymbols.ttf').existsSync(), isTrue);
    expect(File('pubspec.yaml').readAsStringSync(), contains('FQSymbols'));
  });

  test('readableOn picks the legible ink', () {
    expect(readableOn(const Color(0xFFFFE066)), const Color(0xFF111111));
    expect(readableOn(const Color(0xFF1A237E)), const Color(0xFFFFFFFF));
    expect(contrastRatio(Colors.white, Colors.black), closeTo(21, .01));
  });

  testWidgets('Pressable: Enter presses it once it has keyboard focus',
      (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: Pressable(
            focusable: true,
            onTap: () => taps++,
            child: const SizedBox(width: 80, height: 80),
          ),
        ),
      ),
    ));
    FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() => FocusManager.instance.highlightStrategy =
        FocusHighlightStrategy.automatic);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('Pressable is not a focus stop on touch', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Pressable(onTap: () {}, child: const SizedBox(width: 80)),
    ));
    expect(
        tester
            .widget<FocusableActionDetector>(
                find.byType(FocusableActionDetector))
            .enabled,
        isFalse);
  });

  testWidgets('a poster with no art shows its title; a wide panel does not',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Row(children: <Widget>[
        SizedBox(
            width: 120,
            height: 180,
            child: MediaArtFallback(item: _Fixtures.poster, labelled: true)),
        SizedBox(
            width: 300,
            height: 170,
            child: MediaArtFallback(item: _Fixtures.wide, labelled: true)),
        SizedBox(
            width: 120,
            height: 180,
            child: MediaArtFallback(item: _Fixtures.hero)),
      ]),
    ));
    expect(find.text('Poster title'), findsOneWidget);
    expect(find.text('Wide title'), findsNothing);
    expect(find.text('Hero title'), findsNothing);
  });

  testWidgets('shimmer holds still with animations off', (tester) async {
    await tester.pumpWidget(const MediaQuery(
      data: MediaQueryData(disableAnimations: true),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: SkeletonPulse(child: SkeletonBlock(width: 100, height: 20)),
      ),
    ));
    final box = tester.widget<Container>(find.byType(Container));
    final deco = box.decoration! as BoxDecoration;
    expect(deco.gradient, isNull);
    expect(deco.color, isNotNull);
  });
}

abstract final class _Fixtures {
  static final poster = _item('Poster title');
  static final wide = _item('Wide title');
  static final hero = _item('Hero title');
}
