// 4.7.0 item L: content follows the app language in both directions; no
// text fetched in one language is shown in another.
import 'dart:async';

import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/l10n/content_language.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

MediaItem _item(int id, {String title = 'Stored', String overview = ''}) =>
    MediaItem(
      kind: MediaKind.movie,
      id: id,
      title: title,
      overview: overview,
      posterPath: null,
      backdropPath: null,
      rating: null,
      releaseDate: null,
    );

/// TMDB as a fake: text per language, counting requests.
class _Tmdb {
  int calls = 0;
  final Map<String, LocalizedText> byLang = <String, LocalizedText>{
    'en-us': const LocalizedText(title: 'The Dark', overview: 'English text'),
    'de-de':
        const LocalizedText(title: 'Das Dunkel', overview: 'Deutscher Text'),
  };
  Completer<void>? gate;

  Future<LocalizedText?> fetch(MediaKind kind, int id, String lang) async {
    calls++;
    if (gate != null) await gate!.future;
    return byLang[lang.toLowerCase()];
  }
}

class _Follower extends StatefulWidget {
  const _Follower(this.onChange);
  final VoidCallback onChange;
  @override
  State<_Follower> createState() => _FollowerState();
}

class _FollowerState extends State<_Follower> with FollowsContentLanguage {
  @override
  void onContentLanguageChanged() => widget.onChange();
  @override
  Widget build(BuildContext context) => Text(contentLanguage);
}

void main() {
  setUp(() => ContentLanguage.app.value = 'en');
  tearDown(() => ContentLanguage.app.value = 'en');

  group('LocalizedTexts', () {
    test('keys by language: German rows never answer for English', () {
      final texts = LocalizedTexts();
      texts.remember(
          <MediaItem>[_item(1, title: 'Das Dunkel', overview: 'Deutsch')],
          'de');
      expect(texts.peek(_item(1), 'de')!.overview, 'Deutsch');
      expect(texts.peek(_item(1), 'en'), isNull);
      texts.remember(
          <MediaItem>[_item(1, title: 'The Dark', overview: 'English')], 'en');
      expect(texts.peek(_item(1), 'en')!.overview, 'English');
      expect(texts.peek(_item(1), 'de')!.overview, 'Deutsch');
      expect(LocalizedTexts.keyFor('de-DE', MediaKind.movie, 1),
          isNot(LocalizedTexts.keyFor('en-US', MediaKind.movie, 1)));
    });

    test('an empty overview does not overwrite a known one', () {
      final texts = LocalizedTexts();
      texts.remember(<MediaItem>[_item(1, overview: 'Deutsch')], 'de');
      texts.remember(<MediaItem>[_item(1)], 'de');
      expect(texts.peek(_item(1), 'de')!.overview, 'Deutsch');
    });

    test('items without a TMDB id are not registered', () {
      final texts = LocalizedTexts();
      texts.remember(<MediaItem>[_item(0, overview: 'x')], 'de');
      expect(texts.length, 0);
    });

    test('resolve asks TMDB once per title and language', () async {
      final tmdb = _Tmdb()..gate = Completer<void>();
      final texts = LocalizedTexts(fetch: tmdb.fetch);
      final a = texts.resolve(_item(7), 'de');
      final b = texts.resolve(_item(7), 'de');
      tmdb.gate!.complete();
      expect((await a)!.overview, 'Deutscher Text');
      expect((await b)!.overview, 'Deutscher Text');
      expect(tmdb.calls, 1);
      // Known now: no new request.
      await texts.resolve(_item(7), 'de');
      expect(tmdb.calls, 1);
      // Another language is another request.
      expect((await texts.resolve(_item(7), 'en'))!.overview, 'English text');
      expect(tmdb.calls, 2);
    });

    test('a stored overview is never the answer', () async {
      final tmdb = _Tmdb();
      final texts = LocalizedTexts(fetch: tmdb.fetch);
      final stored = _item(9, overview: 'English text saved in My List');
      final de = await texts.resolve(stored, 'de');
      expect(de!.overview, 'Deutscher Text');
      // TMDB down: nothing rather than the stored text.
      final offline = LocalizedTexts(
          fetch: (_, __, ___) async => throw Exception('offline'));
      expect((await offline.resolve(stored, 'de'))?.overview ?? '', isEmpty);
    });

    test('limit evicts the oldest', () {
      final texts = LocalizedTexts(limit: 2);
      texts.remember(<MediaItem>[_item(1), _item(2), _item(3)], 'en');
      expect(texts.length, 2);
      expect(texts.peek(_item(1), 'en'), isNull);
      expect(texts.peek(_item(3), 'en'), isNotNull);
    });
  });

  group('FollowsContentLanguage', () {
    testWidgets('calls back once per change, both directions', (tester) async {
      var changes = 0;
      await tester.pumpWidget(MaterialApp(home: _Follower(() => changes++)));
      expect(changes, 0);
      ContentLanguage.app.value = 'de';
      await tester.pump();
      expect(changes, 1);
      ContentLanguage.app.value = 'de';
      await tester.pump();
      expect(changes, 1);
      ContentLanguage.app.value = 'en';
      await tester.pump();
      expect(changes, 2);
    });

    testWidgets('a screen opened after a change does not refetch',
        (tester) async {
      ContentLanguage.app.value = 'de';
      var changes = 0;
      await tester.pumpWidget(MaterialApp(home: _Follower(() => changes++)));
      expect(find.text('de'), findsOneWidget);
      expect(changes, 0);
    });
  });

  group('LocalizedItemText', () {
    Widget host(MediaItem item, LocalizedTexts texts) => MaterialApp(
          home: LocalizedItemText(
            item: item,
            texts: texts,
            builder: (context, title, overview) => Column(
                children: <Widget>[Text('T:$title'), Text('O:$overview')]),
          ),
        );

    testWidgets('de -> en -> de: hero text follows, stored text never shows',
        (tester) async {
      final tmdb = _Tmdb();
      final texts = LocalizedTexts(fetch: tmdb.fetch);
      final item =
          _item(5, title: 'The Dark', overview: 'Old English text from a sync');
      ContentLanguage.app.value = 'de';
      await tester.pumpWidget(host(item, texts));
      expect(find.text('O:Old English text from a sync'), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('O:Deutscher Text'), findsOneWidget);
      expect(find.text('T:Das Dunkel'), findsOneWidget);

      ContentLanguage.app.value = 'en';
      await tester.pumpWidget(host(item, texts));
      await tester.pumpAndSettle();
      expect(find.text('O:English text'), findsOneWidget);
      expect(find.text('T:The Dark'), findsOneWidget);
      expect(find.text('O:Deutscher Text'), findsNothing);

      ContentLanguage.app.value = 'de';
      await tester.pumpWidget(host(item, texts));
      await tester.pump();
      // Known from before: shown at once, no new request.
      expect(find.text('O:Deutscher Text'), findsOneWidget);
      expect(tmdb.calls, 2);
    });

    testWidgets('a row fetched in the app language shows without a request',
        (tester) async {
      final tmdb = _Tmdb();
      final texts = LocalizedTexts(fetch: tmdb.fetch);
      final row = _item(6, title: 'Neu', overview: 'Aus der Zeile');
      texts.remember(<MediaItem>[row], 'de');
      ContentLanguage.app.value = 'de';
      await tester.pumpWidget(host(row, texts));
      expect(find.text('O:Aus der Zeile'), findsOneWidget);
      expect(tmdb.calls, 0);
    });

    testWidgets('add-on items keep their own text', (tester) async {
      final texts = LocalizedTexts(fetch: _Tmdb().fetch);
      ContentLanguage.app.value = 'de';
      await tester.pumpWidget(
          host(_item(0, title: 'Addon', overview: 'Add-on text'), texts));
      expect(find.text('O:Add-on text'), findsOneWidget);
    });
  });
}
