import 'package:flixquest/sources/language_policy.dart';
import 'package:flutter_test/flutter_test.dart';

// 4.5.0 subtitle rule (Winston): off by default; on only when the detected
// audio is neither English nor German, then German, else English.
void main() {
  group('wantedSubtitleLanguages', () {
    test('English or German audio: none, whatever the app language', () {
      for (final app in <String>['de', 'en', 'es']) {
        for (final audio in <String>[
          'en',
          'eng',
          'English',
          'de',
          'ger',
          'deu',
          'Deutsch',
          'German',
          'de-DE'
        ]) {
          expect(
              wantedSubtitleLanguages(audioLanguage: audio, appLanguage: app),
              isEmpty,
              reason: '$audio in $app');
        }
      }
    });
    test('unknown audio: none (off by default)', () {
      expect(wantedSubtitleLanguages(audioLanguage: null, appLanguage: 'de'),
          isEmpty);
      expect(wantedSubtitleLanguages(audioLanguage: 'und', appLanguage: 'de'),
          isEmpty);
    });
    test('other audio: German, then English', () {
      for (final audio in <String>['ja', 'jpn', 'Japanese', 'ko', 'fr', 'es']) {
        expect(wantedSubtitleLanguages(audioLanguage: audio, appLanguage: 'de'),
            <String>['de', 'en'],
            reason: audio);
      }
      expect(wantedSubtitleLanguages(audioLanguage: 'ja', appLanguage: 'es'),
          <String>['de', 'en']);
    });
    test('English app: English first, then German', () {
      expect(wantedSubtitleLanguages(audioLanguage: 'ko', appLanguage: 'en'),
          <String>['en', 'de']);
    });
    test('replaces 4.4.0: English audio in a German app has no subtitles', () {
      expect(wantedSubtitleLanguages(audioLanguage: 'en', appLanguage: 'de'),
          isEmpty);
    });
  });

  group('detectAudioLanguage order', () {
    const ja = <AudioTrackInfo>[
      AudioTrackInfo(language: 'jpn', label: 'Japanese', isDefault: true),
      AudioTrackInfo(language: 'eng', label: 'English'),
    ];
    test('the selected track wins over every hint', () {
      expect(
          detectAudioLanguage(
              tracks: ja,
              selectedTrack: 1,
              hints: const StreamLanguageHints(
                  titleLanguages: <String>{'ja'},
                  hintLanguage: 'ja',
                  originalLanguage: 'ja'),
              appLanguage: 'de'),
          'en');
    });
    test('track tags as names and 3-letter codes', () {
      expect(
          detectAudioLanguage(tracks: const <AudioTrackInfo>[
            AudioTrackInfo(label: 'Deutsch'),
          ], appLanguage: 'en'),
          'de');
      expect(
          detectAudioLanguage(tracks: const <AudioTrackInfo>[
            AudioTrackInfo(language: 'GER'),
          ], appLanguage: 'en'),
          'de');
    });
    test('title tags before the add-on hint', () {
      expect(
          detectAudioLanguage(
              hints: const StreamLanguageHints(
                  titleLanguages: <String>{'ja'}, hintLanguage: 'en'),
              appLanguage: 'de'),
          'ja');
    });
    test('MULTi/DUAL: the app language, else English', () {
      expect(
          detectAudioLanguage(
              hints: const StreamLanguageHints(
                  titleLanguages: <String>{'ja', 'de'}, multiAudio: true),
              appLanguage: 'de'),
          'de');
      expect(
          detectAudioLanguage(
              hints: const StreamLanguageHints(
                  titleLanguages: <String>{'ja', 'en'}, multiAudio: true),
              appLanguage: 'de'),
          'en');
    });
    test('the add-on hint, then TMDB original language, then anime', () {
      expect(
          detectAudioLanguage(
              hints: const StreamLanguageHints(
                  hintLanguage: 'kor', originalLanguage: 'en'),
              appLanguage: 'de'),
          'ko');
      expect(
          detectAudioLanguage(
              hints: const StreamLanguageHints(originalLanguage: 'ja'),
              appLanguage: 'de'),
          'ja');
      expect(
          detectAudioLanguage(
              hints: const StreamLanguageHints(isAnime: true),
              appLanguage: 'de'),
          'ja');
      expect(detectAudioLanguage(appLanguage: 'de'), isNull);
    });
  });

  group('end to end', () {
    SubtitleDecision run(String? audioTag,
            {StreamLanguageHints hints = const StreamLanguageHints(),
            List<SubtitleOffer> offers = const <SubtitleOffer>[]}) =>
        decideSubtitles(
          audioLanguage: detectAudioLanguage(
            tracks: audioTag == null
                ? const <AudioTrackInfo>[]
                : <AudioTrackInfo>[AudioTrackInfo(language: audioTag)],
            hints: hints,
            appLanguage: 'de',
          ),
          appLanguage: 'de',
          offers: offers,
        );
    const offers = <SubtitleOffer>[
      SubtitleOffer(language: 'English', origin: SubtitleOrigin.embedded),
      SubtitleOffer(language: 'ger', origin: SubtitleOrigin.addon),
    ];
    test('anime in Japanese: German subtitles', () {
      final d = run('jpn', offers: offers);
      expect(d.needed, isTrue);
      expect(d.pick!.code, 'de');
    });
    test('anime with no tracks or tags: anime flag gives Japanese', () {
      final d = run(null,
          hints: const StreamLanguageHints(isAnime: true), offers: offers);
      expect(d.pick!.code, 'de');
    });
    test('an English film: off', () {
      expect(run('eng', offers: offers).needed, isFalse);
    });
    test('a German dub: off', () {
      expect(
          run(null,
                  hints: const StreamLanguageHints(
                      titleLanguages: <String>{'de'}, originalLanguage: 'ja'),
                  offers: offers)
              .needed,
          isFalse);
    });
  });
}
