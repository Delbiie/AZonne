// 4.5.2: the built-in audio tracks of a (torrent) file. Every track is
// listed with its language, codec and channels; tracks this phone cannot
// decode are shown greyed out instead of being dropped; a manual pick
// sticks (it used to be undone at once) and is remembered for the series,
// also for untagged tracks; subtitles follow the new audio language.
import 'dart:io';

import 'package:better_player_plus/better_player_plus.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/functions/language_names.dart';
import 'package:flixquest/screens/common/player/player_language_sheet.dart';
import 'package:flixquest/screens/common/pro_about.dart';
import 'package:flutter/foundation.dart';
import 'package:flixquest/screens/common/player/player_sheet_ui.dart';
import 'package:flixquest/sources/audio_choice.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/player_language.dart';
import 'package:flixquest/sources/ui/audio_track_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';
import '../pro450/fake_video.dart';

/// A typical German release (German Dolby Digital 5.1 default, English
/// Dolby Digital Plus 5.1, a Japanese DTS track, an AAC commentary) plus one
/// in a format nothing on the phone decodes (AC-4). Since 4.5.2 the FFmpeg
/// extension decodes Dolby/DTS/TrueHD on phones without those decoders, so
/// they are reported supported; [noFfmpeg] is a build without it.
List<Map<String, Object?>> _release({bool noFfmpeg = false}) =>
    <Map<String, Object?>>[
      nativeTrack(0, 'de', null,
          channels: 6,
          mime: 'audio/ac3',
          isDefault: true,
          supported: !noFfmpeg),
      nativeTrack(1, 'en', null,
          channels: 6, mime: 'audio/eac3', supported: !noFfmpeg),
      nativeTrack(2, 'ja', null,
          channels: 6, mime: 'audio/vnd.dts', supported: !noFfmpeg),
      nativeTrack(3, 'en', "Director's Commentary"),
      nativeTrack(4, 'en', null,
          channels: 6, mime: 'audio/ac4', supported: false),
    ];

Future<(BetterPlayerController, FakeVideo)> _player() async {
  final video = FakeVideo();
  final c = BetterPlayerController(const BetterPlayerConfiguration());
  c.videoPlayerController = video;
  await c.setupDataSource(
      BetterPlayerDataSource.network('http://127.0.0.1/stream/x.mkv'));
  return (c, video);
}

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 30));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('codec names', () {
    test('as viewers know them', () {
      String? n(String mime, [String? codecs]) =>
          AudioTrackRowData.codecName(mime, codecs);
      expect(n('audio/ac3'), 'Dolby Digital');
      expect(n('audio/eac3'), 'Dolby Digital Plus');
      expect(n('audio/eac3-joc'), 'Dolby Atmos');
      expect(n('audio/eac3', 'ec+3'), 'Dolby Atmos');
      expect(n('audio/true-hd'), 'Dolby TrueHD');
      expect(n('audio/vnd.dts'), 'DTS');
      expect(n('audio/vnd.dts.hd'), 'DTS-HD');
      expect(n('audio/vnd.dts.uhd'), 'DTS:X');
      expect(n('audio/mp4a-latm'), 'AAC');
      expect(n('audio/opus'), 'Opus');
      expect(n('audio/flac'), 'FLAC');
      expect(n('audio/raw'), 'PCM');
      expect(n(''), isNull);
    });
  });

  group('rows', () {
    setUp(() => AppLanguage.current = 'de');
    tearDown(() => AppLanguage.current = 'en');

    test('language in the app language, codec and channels, title', () {
      final tracks = <BetterPlayerAsmsAudioTrack>[
        for (final (i, m) in _release().indexed)
          BetterPlayerAsmsAudioTrack.fromNative(i, m),
      ];
      final rows = AudioTrackRowData.of(tracks, null);
      // (The names themselves are localized; the sheet test below checks
      // them in German.)
      final de = languageDisplayName('de'), en = languageDisplayName('en');
      expect(rows.map((r) => r.spoken).toList(), <String>[
        '$de, Dolby Digital 5.1',
        '$en, Dolby Digital Plus 5.1',
        '${languageDisplayName('ja')}, DTS 5.1',
        '$en, AAC Stereo',
        '$en, Dolby AC-4 5.1',
      ]);
      expect(rows[3].detail, "AAC Stereo · Director's Commentary");
      // Nothing reported as selected yet: the file's default is ticked.
      expect(rows.map((r) => r.selected),
          <bool>[true, false, false, false, false]);
      expect(rows[4].supported, isFalse);
      expect(rows[4].detail, contains('Auf diesem Gerät nicht abspielbar'));
    });

    test('untagged tracks: "Track n" or their own title', () {
      final rows = AudioTrackRowData.of(<BetterPlayerAsmsAudioTrack>[
        BetterPlayerAsmsAudioTrack.fromNative(0, nativeTrack(0, 'und', null)),
        BetterPlayerAsmsAudioTrack.fromNative(
            1, nativeTrack(1, null, 'Synchro', selected: true)),
      ], null);
      expect(rows.map((r) => r.title), <String>['Spur 1', 'Synchro']);
      expect(rows.map((r) => r.selected), <bool>[false, true]);
    });
  });

  test('the FFmpeg licence (LGPL v2.1+) is on the licences page', () async {
    registerProFontLicenses();
    final entries = await LicenseRegistry.licenses.toList();
    final ffmpeg = entries.where((e) => e.packages.contains('FFmpeg')).toList();
    expect(ffmpeg, hasLength(1));
    final text = ffmpeg.single.paragraphs.map((p) => p.text).join('\n');
    expect(text, contains('GNU Lesser General Public License version 2.1'));
    expect(text, contains('GNU LESSER GENERAL PUBLIC LICENSE'));
    expect(text, contains('jellyfin-androidx-media'));
  });

  group('picking', () {
    // What the AAC-only 'Pixel' reports for german_release.mkv now that the
    // FFmpeg extension decodes Dolby (native NativeAudioTracksAacOnlyPhoneTest).
    List<AudioTrackInfo> fromNative(List<Map<String, Object?>> l) =>
        <AudioTrackInfo>[
          for (final (i, m) in l.indexed)
            () {
              final t = BetterPlayerAsmsAudioTrack.fromNative(i, m);
              return AudioTrackInfo(
                  language: t.language,
                  label: t.label,
                  isDefault: t.isDefault,
                  supported: t.supported);
            }(),
        ];

    test('Dolby German is picked on a phone without Dolby decoders', () {
      final t = fromNative(_release());
      expect(pickAudioTrack(t, 'de'), 0);
      expect(pickAudioTrack(t, 'fr'), 1,
          reason: 'else English, not the commentary');
      expect(pickAudioTrack(t, 'en'), 1);
      expect(pickAudioTrack(t, 'ja'), 2);
    });

    test('a build without FFmpeg falls back to what plays', () {
      final t = fromNative(_release(noFfmpeg: true));
      expect(pickAudioTrack(t, 'de'), 3);
    });

    test('never picks a track the phone cannot play', () {
      const tracks = <AudioTrackInfo>[
        AudioTrackInfo(language: 'ger', isDefault: true, supported: false),
        AudioTrackInfo(language: 'eng'),
        AudioTrackInfo(language: 'ger', label: 'Kommentar'),
      ];
      // German commentary is playable and German: better than English.
      expect(pickAudioTrack(tracks, 'de'), 2);
      expect(
          pickAudioTrack(const <AudioTrackInfo>[
            AudioTrackInfo(language: 'ger', supported: false),
            AudioTrackInfo(language: 'eng'),
          ], 'de'),
          1);
    });

    test('a remembered untagged track is found by its title', () {
      const tracks = <AudioTrackInfo>[
        AudioTrackInfo(label: 'Original', isDefault: true),
        AudioTrackInfo(label: 'Synchro'),
      ];
      expect(pickAudioTrack(tracks, 'de', rememberedLabel: 'synchro'), 1);
      expect(pickAudioTrack(tracks, 'de'), isNull);
    });

    test('the store keeps a label when there is no language', () async {
      final store = AudioChoiceStore.memory();
      await store.remember('tv:7', null, label: 'Synchro');
      expect(store.remembered('tv:7'), isNull);
      expect(store.rememberedLabel('tv:7'), 'Synchro');
      await store.remember('tv:7', 'jpn', label: 'Japanese');
      expect(store.remembered('tv:7'), 'ja');
      expect(store.rememberedLabel('tv:7'), isNull);
    });
  });

  group('PlayerLanguagePolicy', () {
    setUpAll(mockPlayerChannels);
    setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

    test('a manual pick stays picked (4.5.1 cleared it at once)', () async {
      final (c, video) = await _player();
      final store = AudioChoiceStore.memory();
      final policy = PlayerLanguagePolicy(
          appLanguage: 'de', titleKey: 'tv:1', choices: store);
      await policy.attach(c);
      video.reportAudio(_release()
          .map((m) => m['group'] == 0
              ? (Map<String, Object?>.of(m)..['selected'] = true)
              : m)
          .toList());
      await _settle();
      expect(c.betterPlayerAsmsAudioTrack!.language, 'de');
      video.calls.clear();
      c.setAudioTrack(c.betterPlayerAsmsAudioTracks![1], byUser: true);
      await _settle();
      expect(video.calls, contains('audio:1/0'));
      expect(video.calls, contains('prefer:en,de:keep'),
          reason: 'the order changes, the override stays');
      expect(
          video.calls
              .where((x) => x.startsWith('prefer:') && !x.endsWith(':keep')),
          isEmpty);
      expect(video.calls.where((x) => x.startsWith('audio:')),
          <String>['audio:1/0'],
          reason: 'no automatic re-pick afterwards');
      expect(c.betterPlayerAsmsAudioTrack!.language, 'en');
      expect(store.remembered('tv:1'), 'en');
      policy.detach();
      c.dispose();
    });

    test('unsupported tracks cannot be chosen; the default skips them',
        () async {
      final (c, video) = await _player();
      final policy = PlayerLanguagePolicy(
          appLanguage: 'de',
          titleKey: 'movie:5',
          choices: AudioChoiceStore.memory());
      await policy.attach(c);
      video.reportAudio(_release(noFfmpeg: true)
          .map((m) => m['group'] == 3
              ? (Map<String, Object?>.of(m)..['selected'] = true)
              : m)
          .toList());
      await _settle();
      // All five are listed (4.5.1 showed only the commentary).
      expect(c.betterPlayerAsmsAudioTracks, hasLength(5));
      video.calls.clear();
      c.setAudioTrack(c.betterPlayerAsmsAudioTracks![0], byUser: true);
      await _settle();
      expect(video.calls.where((x) => x.startsWith('audio:')), isEmpty);
      expect(c.betterPlayerAsmsAudioTrack!.groupIndex, 3);
      policy.detach();
      c.dispose();
    });

    test(
        'with FFmpeg the German Dolby track is selected by default (DE), '
        'else English', () async {
      for (final (lang, group) in <(String, int)>[('de', 0), ('fr', 1)]) {
        final (c, video) = await _player();
        final policy = PlayerLanguagePolicy(
            appLanguage: lang,
            titleKey: 'movie:6',
            choices: AudioChoiceStore.memory());
        await policy.attach(c);
        // ExoPlayer started on the commentary (4.5.1 on an AAC-only phone).
        video.reportAudio(_release()
            .map((m) => m['group'] == 3
                ? (Map<String, Object?>.of(m)..['selected'] = true)
                : m)
            .toList());
        await _settle();
        expect(video.calls, contains('audio:$group/0'), reason: lang);
        expect(c.betterPlayerAsmsAudioTrack!.groupIndex, group, reason: lang);
        policy.detach();
        c.dispose();
      }
    });

    test('subtitles after a manual switch: off for German/English, else on',
        () async {
      final (c, video) = await _player();
      final policy = PlayerLanguagePolicy(
          appLanguage: 'de',
          titleKey: 'tv:9',
          choices: AudioChoiceStore.memory());
      await policy.attach(c);
      video.reportAudio(<Map<String, Object?>>[
        nativeTrack(0, 'de', null, selected: true),
        nativeTrack(1, 'ja', null),
        nativeTrack(2, 'en', null),
      ]);
      await _settle();
      expect(policy.lastDecision!.needed, isFalse);
      c.setAudioTrack(c.betterPlayerAsmsAudioTracks![1], byUser: true);
      await _settle();
      expect(policy.lastAudioLanguage, 'ja');
      expect(policy.lastDecision!.needed, isTrue);
      expect(policy.lastDecision!.language, 'de');
      c.setAudioTrack(c.betterPlayerAsmsAudioTracks![2], byUser: true);
      await _settle();
      expect(policy.lastAudioLanguage, 'en');
      expect(policy.lastDecision!.needed, isFalse);
      policy.detach();
      c.dispose();
    });

    test('an untagged pick is remembered for the next episode', () async {
      final store = AudioChoiceStore.memory();
      final (c, video) = await _player();
      final policy = PlayerLanguagePolicy(
          appLanguage: 'de', titleKey: 'tv:3', choices: store);
      await policy.attach(c);
      List<Map<String, Object?>> untagged() => <Map<String, Object?>>[
            nativeTrack(0, 'und', 'Original', selected: true, isDefault: true),
            nativeTrack(1, 'und', 'Synchro'),
          ];
      video.reportAudio(untagged());
      await _settle();
      c.setAudioTrack(c.betterPlayerAsmsAudioTracks![1], byUser: true);
      await _settle();
      expect(store.rememberedLabel('tv:3'), 'Synchro');
      policy.detach();
      c.dispose();

      final (c2, video2) = await _player();
      final next = PlayerLanguagePolicy(
          appLanguage: 'de', titleKey: 'tv:3', choices: store);
      await next.attach(c2);
      video2.reportAudio(untagged());
      await _settle();
      expect(video2.calls, contains('audio:1/0'));
      next.detach();
      c2.dispose();
    });
  });

  group('Language sheet', () {
    setUpAll(() async {
      dotenv.testLoad(
          fileInput: 'TMDB_API_KEY=key\nFLIXQUEST_API_URL=https://x.invalid');
      await loadTestFonts();
    });
    setUp(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
              const MethodChannel('better_player_channel'), (call) async {
        if (call.method == 'create') return <String, Object?>{'textureId': 1};
        return null;
      });
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await EasyLocalization.ensureInitialized();
    });
    tearDown(() {
      DesignHost.apply(AppDesign.classic);
      AppLanguage.current = 'en';
    });

    for (final (design, lang) in <(AppDesign, String)>[
      (AppDesign.netflix, 'de'),
      (AppDesign.classic, 'en'),
    ]) {
      final id = 'audio_tracks_${design.id}_$lang';
      testWidgets(id, (tester) async {
        tester.view.physicalSize = const Size(844 * 2, 390 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        AppLanguage.current = lang;
        final video = FakeVideo();
        final c = BetterPlayerController(const BetterPlayerConfiguration());
        await tester.runAsync(() async {
          c.videoPlayerController = video;
          await c.setupDataSource(
              BetterPlayerDataSource.network('http://127.0.0.1/stream/x.mkv'));
        });
        await tester.pumpWidget(testApp(
            design,
            Scaffold(
              backgroundColor: Colors.black,
              body: Builder(
                builder: (context) => Center(
                  child: TextButton(
                    onPressed: () => showPlayerSheet<void>(
                      context: context,
                      builder: (sheet) => PlayerLanguageSheet(
                        controller: c,
                        onClose: () => Navigator.pop(sheet),
                      ),
                    ),
                    child: const Text('open'),
                  ),
                ),
              ),
            ),
            locale: Locale(lang)));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.runAsync(() async {
          video.reportAudio(_release()
              .map((m) => m['group'] == 0
                  ? (Map<String, Object?>.of(m)..['selected'] = true)
                  : m)
              .toList());
          await _settle();
        });
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        expect(
            find.text(lang == 'de'
                ? 'Tonspuren in dieser Datei'
                : 'Audio tracks in this file'),
            findsOneWidget);
        expect(
            find.bySemanticsLabel(lang == 'de'
                ? 'Deutsch, Dolby Digital 5.1'
                : 'German, Dolby Digital 5.1'),
            findsOneWidget);
        expect(tester.takeException(), isNull);
        await expectLater(
            find.byType(MaterialApp), matchesGoldenFile('goldens/$id.png'));
        final f = File('test/pro452/goldens/$id.png');
        if (autoUpdateGoldenFiles && f.existsSync()) {
          Directory('/workspace/screens/v452').createSync(recursive: true);
          f.copySync('/workspace/screens/v452/$id.png');
        }
        // The greyed-out AC-4 track does nothing.
        await tester.tap(find.byKey(const ValueKey<String>('audio-track-4')),
            warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 100));
        expect(find.byKey(const ValueKey<String>('player-language-sheet')),
            findsOneWidget);
        expect(video.calls.where((x) => x == 'audio:4/0'), isEmpty);
        // English: switches in place (no new source, no seek) and closes.
        final before = video.calls.length;
        await tester.tap(find.byKey(const ValueKey<String>('audio-track-1')));
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        final after = video.calls.sublist(before);
        expect(after, contains('audio:1/0'));
        expect(
            after
                .where((x) => x.startsWith('source:') || x.startsWith('seek:')),
            isEmpty);
        expect(c.betterPlayerAsmsAudioTrack?.groupIndex, 1);
        expect(find.byKey(const ValueKey<String>('player-language-sheet')),
            findsNothing);
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() async => c.dispose());
      });
    }
  });
}
