import 'package:better_player_plus/better_player_plus.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/player_language.dart';
import 'package:flutter_test/flutter_test.dart';

SubtitleOffer o(String lang, SubtitleOrigin origin,
        {bool forced = false, bool hi = false}) =>
    SubtitleOffer(
        language: lang, origin: origin, forced: forced, hearingImpaired: hi);

void main() {
  group('normalizeLanguage', () {
    test('2/3-letter codes, regions and names', () {
      expect(normalizeLanguage('de'), 'de');
      expect(normalizeLanguage('ger'), 'de');
      expect(normalizeLanguage('deu'), 'de');
      expect(normalizeLanguage('de-DE'), 'de');
      expect(normalizeLanguage('German'), 'de');
      expect(normalizeLanguage('Deutsch'), 'de');
      expect(normalizeLanguage('eng'), 'en');
      expect(normalizeLanguage('English'), 'en');
      expect(normalizeLanguage('fre'), 'fr');
      expect(normalizeLanguage(''), isNull);
      expect(normalizeLanguage(null), isNull);
    });
  });

  // The 4.4.0 app-language rule was replaced in 4.5.0: see
  // test/pro450/subtitle_rule_test.dart.
  group('decideSubtitles', () {
    test('off for German or English audio, even with offers', () {
      for (final audio in <String>['de', 'en', 'ger', 'English']) {
        final d = decideSubtitles(
            audioLanguage: audio,
            appLanguage: 'de',
            offers: <SubtitleOffer>[o('de', SubtitleOrigin.embedded)]);
        expect(d.needed, isFalse, reason: audio);
        expect(d.pick, isNull);
      }
    });
    test('German preferred over English', () {
      final d = decideSubtitles(
          audioLanguage: 'ja',
          appLanguage: 'de',
          offers: <SubtitleOffer>[
            o('en', SubtitleOrigin.embedded),
            o('German', SubtitleOrigin.openSubtitles),
          ]);
      expect(d.language, 'de');
      expect(d.pick!.origin, SubtitleOrigin.openSubtitles);
    });
    test('English fallback when no German subtitle', () {
      final d = decideSubtitles(
          audioLanguage: 'ja',
          appLanguage: 'de',
          offers: <SubtitleOffer>[o('eng', SubtitleOrigin.addon)]);
      expect(d.needed, isTrue);
      expect(d.language, 'en');
      expect(d.pick!.code, 'en');
    });
    test('needed but nothing found: no pick (the caller fetches more)', () {
      final d = decideSubtitles(
          audioLanguage: 'ja',
          appLanguage: 'en',
          offers: <SubtitleOffer>[o('fr', SubtitleOrigin.embedded)]);
      expect(d.needed, isTrue);
      expect(d.pick, isNull, reason: 'caller may fetch; else shows none');
    });
    test('embedded > add-on > OpenSubtitles; forced ignored; HI last', () {
      final d = decideSubtitles(
          audioLanguage: 'fr',
          appLanguage: 'de',
          offers: <SubtitleOffer>[
            o('de', SubtitleOrigin.openSubtitles),
            o('de', SubtitleOrigin.addon),
            o('de', SubtitleOrigin.embedded, forced: true),
            o('de', SubtitleOrigin.embedded, hi: true),
            o('de', SubtitleOrigin.embedded),
          ]);
      expect(d.pick!.origin, SubtitleOrigin.embedded);
      expect(d.pick!.forced, isFalse);
      expect(d.pick!.hearingImpaired, isFalse);
      final d2 = decideSubtitles(
          audioLanguage: 'fr',
          appLanguage: 'de',
          offers: <SubtitleOffer>[
            o('de', SubtitleOrigin.openSubtitles),
            o('de', SubtitleOrigin.addon),
          ]);
      expect(d2.pick!.origin, SubtitleOrigin.addon);
    });
  });

  group('audio track and detection', () {
    const tracks = <AudioTrackInfo>[
      AudioTrackInfo(language: 'eng', label: 'English', isDefault: true),
      AudioTrackInfo(language: 'ger', label: 'Deutsch AD'),
      AudioTrackInfo(language: 'ger', label: 'Deutsch'),
      AudioTrackInfo(language: 'jpn', label: 'Japanese'),
    ];
    test('picks the app language, skipping audio description', () {
      expect(pickAudioTrack(tracks, 'de'), 2);
    });
    test('falls back to English, then keeps the default', () {
      expect(pickAudioTrack(tracks, 'es'), 0);
      expect(
          pickAudioTrack(const <AudioTrackInfo>[
            AudioTrackInfo(language: 'fra', isDefault: true),
            AudioTrackInfo(language: 'ita'),
          ], 'de'),
          isNull);
      expect(pickAudioTrack(const <AudioTrackInfo>[], 'de'), isNull);
    });
    test('detects from selected track, default, hint, tags, original', () {
      expect(
          detectAudioLanguage(
              tracks: tracks, selectedTrack: 3, appLanguage: 'de'),
          'ja');
      expect(detectAudioLanguage(tracks: tracks, appLanguage: 'de'), 'en');
      expect(
          detectAudioLanguage(
              hints: const StreamLanguageHints(hintLanguage: 'ita'),
              appLanguage: 'de'),
          'it');
      expect(
          detectAudioLanguage(
              hints: const StreamLanguageHints(titleLanguages: <String>{'de'}),
              appLanguage: 'en'),
          'de');
      expect(
          detectAudioLanguage(
              hints: const StreamLanguageHints(
                  titleLanguages: <String>{'de', 'en'}, multiAudio: true),
              appLanguage: 'de'),
          'de');
      expect(
          detectAudioLanguage(
              hints: const StreamLanguageHints(
                  titleLanguages: <String>{'fr', 'en'}, multiAudio: true),
              appLanguage: 'de'),
          'en');
      expect(
          detectAudioLanguage(
              hints: const StreamLanguageHints(originalLanguage: 'ko'),
              appLanguage: 'de'),
          'ko');
      expect(detectAudioLanguage(appLanguage: 'de'), isNull);
    });
    test('preferred audio order', () {
      expect(preferredAudioLanguages('de'), <String>['de', 'en']);
      expect(preferredAudioLanguages('en'), <String>['en']);
    });
  });

  group('player subtitle sources', () {
    BetterPlayerSubtitlesSource s(String name,
            {String url = 'https://x/a.srt',
            BetterPlayerSubtitlesSourceType type =
                BetterPlayerSubtitlesSourceType.network}) =>
        BetterPlayerSubtitlesSource(
            type: type, name: name, urls: <String>[url]);
    test('language and origin from names', () {
      expect(subtitleSourceLanguage(s('German · OpenSubtitles')), 'de');
      expect(subtitleSourceOrigin(s('German · OpenSubtitles')),
          SubtitleOrigin.openSubtitles);
      expect(subtitleSourceOrigin(s('English · SubDL')), SubtitleOrigin.addon);
      expect(subtitleSourceOrigin(s('English')), SubtitleOrigin.provider);
      final offers = offersFor(<BetterPlayerSubtitlesSource>[
        s('English'),
        s('Deutsch · Wyzie'),
      ]);
      expect(offers.map((x) => x.code), <String?>['en', 'de']);
      final d = decideSubtitles(
          audioLanguage: 'ja', appLanguage: 'de', offers: offers);
      expect(d.pick!.code, 'de');
    });
  });
}
