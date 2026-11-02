// 4.5.0 item 1: the audio track is chosen by language tags, the same way
// every time (the "random pick" bug), and a manual pick is remembered per
// title.
import 'package:better_player_plus/better_player_plus.dart';
import 'package:flixquest/sources/audio_choice.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/player_language.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_video.dart';

List<List<T>> _perms<T>(List<T> xs) {
  if (xs.length <= 1) return <List<T>>[xs];
  return <List<T>>[
    for (var i = 0; i < xs.length; i++)
      for (final p in _perms(<T>[...xs.sublist(0, i), ...xs.sublist(i + 1)]))
        <T>[xs[i], ...p],
  ];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(mockPlayerChannels);
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('pickAudioTrack', () {
    test('every tag form of German and English', () {
      for (final de in <AudioTrackInfo>[
        const AudioTrackInfo(language: 'de'),
        const AudioTrackInfo(language: 'ger'),
        const AudioTrackInfo(language: 'deu'),
        const AudioTrackInfo(language: 'de-DE'),
        const AudioTrackInfo(label: 'Deutsch'),
        const AudioTrackInfo(label: 'German'),
        const AudioTrackInfo(label: 'GER'),
        const AudioTrackInfo(label: '[GER] AC3 5.1'),
        const AudioTrackInfo(label: 'Deutsch (Dolby Digital)'),
      ]) {
        final tracks = <AudioTrackInfo>[
          const AudioTrackInfo(
              language: 'eng', label: 'English', isDefault: true),
          de,
        ];
        expect(pickAudioTrack(tracks, 'de'), 1, reason: '$de ${de.label}');
        expect(pickAudioTrack(tracks, 'en'), 0);
      }
    });

    test('order of the tracks does not change the language (random-pick bug)',
        () {
      const tracks = <AudioTrackInfo>[
        AudioTrackInfo(language: 'jpn', label: 'Japanese', isDefault: true),
        AudioTrackInfo(language: 'eng', label: 'English'),
        AudioTrackInfo(language: 'ger', label: 'Deutsch'),
        AudioTrackInfo(language: 'ger', label: 'Deutsch Kommentar'),
      ];
      for (final p in _perms(tracks)) {
        final de = pickAudioTrack(p, 'de')!;
        expect(p[de].label, 'Deutsch');
        final en = pickAudioTrack(p, 'en')!;
        expect(p[en].label, 'English');
        // No app-language or English track: the stream default stays.
        expect(
            pickAudioTrack(
                p.where((t) => t.code == 'ja' || t.code == 'de').toList(),
                'fr'),
            isNull);
      }
    });

    test('app language, else English, else the default stays', () {
      const tracks = <AudioTrackInfo>[
        AudioTrackInfo(language: 'fre', isDefault: true),
        AudioTrackInfo(language: 'eng'),
      ];
      expect(pickAudioTrack(tracks, 'de'), 1);
      expect(
          pickAudioTrack(const <AudioTrackInfo>[
            AudioTrackInfo(language: 'fre', isDefault: true),
            AudioTrackInfo(language: 'ita'),
          ], 'de'),
          isNull);
    });

    test('a remembered pick beats the app language', () {
      const tracks = <AudioTrackInfo>[
        AudioTrackInfo(language: 'ger'),
        AudioTrackInfo(language: 'jpn'),
      ];
      expect(pickAudioTrack(tracks, 'de', remembered: 'ja'), 1);
      expect(audioLanguageOrder('de', remembered: 'jpn'),
          <String>['ja', 'de', 'en']);
      expect(audioLanguageOrder('en'), <String>['en']);
    });

    test('commentary only when nothing else is in the language', () {
      const tracks = <AudioTrackInfo>[
        AudioTrackInfo(language: 'eng'),
        AudioTrackInfo(language: 'ger', label: 'Audiodeskription'),
      ];
      expect(pickAudioTrack(tracks, 'de'), 1);
    });
  });

  group('PlayerLanguagePolicy on a player', () {
    Future<(BetterPlayerController, FakeVideo)> player() async {
      final video = FakeVideo();
      final c = BetterPlayerController(const BetterPlayerConfiguration());
      c.videoPlayerController = video;
      await c.setupDataSource(
          BetterPlayerDataSource.network('http://127.0.0.1/stream/x.mkv'));
      return (c, video);
    }

    test('MKV tracks reported late: German selected by native index', () async {
      final (c, video) = await player();
      final store = AudioChoiceStore.memory();
      final policy = PlayerLanguagePolicy(
          appLanguage: 'de', titleKey: 'movie:1', choices: store);
      await policy.attach(c);
      expect(video.calls, contains('prefer:de,en'));
      video.reportAudio(<Map<String, Object?>>[
        nativeTrack(0, 'eng', 'English', selected: true, isDefault: true),
        nativeTrack(1, 'jpn', null),
        nativeTrack(2, 'ger', 'Deutsch 5.1', channels: 6),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(video.calls, contains('audio:2/0'));
      expect(c.betterPlayerAsmsAudioTrack!.language, 'ger');
      expect(policy.lastAudioLanguage, 'de');
      expect(policy.lastDecision!.needed, isFalse, reason: 'German audio');
      policy.detach();
      c.dispose();
    });

    test('a manual pick is remembered for the title and turns subtitles on',
        () async {
      final (c, video) = await player();
      final store = AudioChoiceStore.memory();
      final policy = PlayerLanguagePolicy(
          appLanguage: 'de', titleKey: 'tv:42', choices: store);
      await policy.attach(c);
      video.reportAudio(<Map<String, Object?>>[
        nativeTrack(0, 'ger', 'Deutsch', selected: true),
        nativeTrack(1, 'jpn', 'Japanese'),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      c.setAudioTrack(c.betterPlayerAsmsAudioTracks![1], byUser: true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(store.remembered('tv:42'), 'ja');
      expect(policy.userChoseAudio, isTrue);
      expect(policy.lastAudioLanguage, 'ja');
      expect(policy.lastDecision!.needed, isTrue,
          reason: 'Japanese audio needs subtitles');
      // 4.5.2: the order is kept for a source change without clearing
      // the pick itself.
      expect(video.calls, contains('prefer:ja,de,en:keep'));
      policy.detach();
      c.dispose();

      // The next episode: Japanese again, without asking.
      final (c2, video2) = await player();
      final next = PlayerLanguagePolicy(
          appLanguage: 'de', titleKey: 'tv:42', choices: store);
      await next.attach(c2);
      expect(video2.calls, contains('prefer:ja,de,en'));
      video2.reportAudio(<Map<String, Object?>>[
        nativeTrack(0, 'ger', 'Deutsch', selected: true),
        nativeTrack(1, 'jpn', 'Japanese'),
      ]);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(video2.calls, contains('audio:1/0'));
      next.detach();
      c2.dispose();
    });

    test('same result on every run (no timing dependence)', () async {
      final picks = <String?>{};
      for (var run = 0; run < 5; run++) {
        final (c, video) = await player();
        final policy = PlayerLanguagePolicy(
            appLanguage: 'de', choices: AudioChoiceStore.memory());
        await policy.attach(c);
        final tracks = <Map<String, Object?>>[
          nativeTrack(0, 'eng', 'English', selected: run.isEven),
          nativeTrack(1, 'ger', 'Deutsch', selected: run.isOdd),
          nativeTrack(2, 'spa', 'Español'),
        ];
        // Several track events in a burst, as ExoPlayer sends them.
        video.reportAudio(tracks.sublist(0, 2));
        video.reportAudio(tracks);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        picks.add(c.betterPlayerAsmsAudioTrack?.language);
        policy.detach();
        c.dispose();
      }
      expect(picks, <String?>{'ger'});
    });
  });

  test('a pick made before the saved choices loaded survives a restart',
      () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      AudioChoiceStore.prefsKey: '{"movie:1":"ja"}',
    });
    final first = AudioChoiceStore.fresh();
    await first.remember('movie:2', 'de'); // before any ensureLoaded()
    final again = AudioChoiceStore.fresh();
    await again.ensureLoaded();
    expect(again.remembered('movie:2'), 'de');
    expect(again.remembered('movie:1'), 'ja', reason: 'older picks kept');
  });
}
