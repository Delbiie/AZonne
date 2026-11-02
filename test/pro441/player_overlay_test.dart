// 4.4.1 item 1: the player overlay as each design's app shows it, built the
// way the app builds it (designControlsStyle, designXRay, the design's bar
// and accent, Phosphor icons) inside the app's theme and fonts. Playing and
// paused, English and German. `--update-goldens` copies the shots to
// /workspace/screens/v441/player_app.
import 'dart:io';

import 'package:better_player_plus/better_player_plus.dart';
// ignore: implementation_imports
import 'package:better_player_plus/src/video_player/video_player.dart';
// ignore: implementation_imports
import 'package:better_player_plus/src/video_player/video_player_platform_interface.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/design/design_theme.dart';
import 'package:flixquest/screens/common/player/player_design.dart';
import 'package:flixquest/screens/common/player/player_strings.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:visibility_detector/visibility_detector.dart';

import '../pro440/harness.dart';
import 'word_breaks.dart';

class _Video extends VideoPlayerController {
  _Video() : super(autoCreate: false) {
    value = VideoPlayerValue(duration: Duration.zero);
  }
  @override
  Future<void> play() async => value = value.copyWith(isPlaying: true);
  @override
  Future<void> pause() async => value = value.copyWith(isPlaying: false);
  @override
  Future<void> setLooping(bool looping) async {}
  @override
  Future<void> seekTo(Duration? position) async =>
      value = value.copyWith(position: position);
  @override
  Future<Duration?> get position async => value.position;
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> setSpeed(double speed) async {}
  // Without this the base class waits for a native player that a test
  // never creates, and setupDataSource hangs.
  @override
  Future<void> setNetworkDataSource(
    String dataSource, {
    VideoFormat? formatHint,
    Map<String, String?>? headers,
    bool useCache = false,
    int? maxCacheSize,
    int? maxCacheFileSize,
    String? cacheKey,
    bool? showNotification,
    String? title,
    String? author,
    String? imageUrl,
    String? notificationChannelName,
    Duration? overriddenDuration,
    String? licenseUrl,
    String? certificateUrl,
    Map<String, String>? drmHeaders,
    String? activityName,
    String? clearKey,
    String? videoExtension,
    bool isLive = false,
    DataSource? preRollDataSource,
    Duration? contentStartPosition,
  }) async {}
}

void main() {
  setUpAll(() async {
    dotenv.testLoad(
        fileInput: 'TMDB_API_KEY=key\nFLIXQUEST_API_URL=https://x.invalid');
    await loadTestFonts();
    FallbackImage.offline = true;
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in <String>[
      'better_player_channel',
      'better_player_plus/brightness',
      'better_player_plus/volume',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(name),
          (call) async => name == 'better_player_channel' ? null : .5);
    }
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    await EasyLocalization.ensureInitialized();
    await addonStore.load();
    for (final a in List<InstalledAddon>.of(addonStore.all)) {
      await addonStore.remove(a.key);
    }
  });

  tearDown(() {
    DesignHost.apply(AppDesign.classic);
    AppLanguage.current = 'en';
  });

  for (final design in AppDesign.presets) {
    for (final lang in <String>['en', 'de']) {
      for (final playing in <bool>[true, false]) {
        final id = '${design.id}_${lang}_${playing ? 'playing' : 'paused'}';
        testWidgets('player $id', (tester) async {
          // Landscape: a 393 dp phone in English, the narrow 360 dp one
          // (about 740 x 360 turned) in German.
          tester.view.physicalSize = lang == 'de'
              ? const Size(740 * 2, 360 * 2)
              : const Size(844 * 2, 390 * 2);
          tester.view.devicePixelRatio = 2;
          addTearDown(tester.view.reset);
          AppLanguage.current = lang;
          await addonStore.chooseDesign(
              DesignPresets.addonJson(design), DesignPresets.keys);
          DesignHost.apply(design);
          // Load the language first: the app builds the player's strings
          // inside its localized tree, so tr() must answer in [lang].
          await tester.pumpWidget(
              testApp(design, const SizedBox(), locale: Locale(lang)));
          await tester.pump();
          final video = _Video();
          final controller = BetterPlayerController(
            BetterPlayerConfiguration(
              controlsConfiguration: BetterPlayerControlsConfiguration(
                name: 'The Night Train',
                subtitle: 'S1:E3 · Every Stop',
                emphasisFontFamily: 'FigtreeSB',
                controlsStyle: designControlsStyle(),
                strings: playerControlsStrings(),
                pausedInfoBuilder: designXRay(
                  title: 'The Night Train',
                  episode: 'S1:E3 · Every Stop',
                  year: '2025',
                  genres: const <String>['Drama', 'Mystery'],
                  languages: const <String>[
                    'English',
                    'Deutsch',
                    'Français',
                    'Español'
                  ],
                  countries: const <String>['Germany'],
                ),
                enablePip: false,
                enableCast: false,
                showQualitiesButton: true,
                showSubtitlesButton: true,
                onSubtitlesTap: () {},
                enableEpisodeSelection: true,
                onEpisodeListTap: () {},
                onNextEpisodeTap: () {},
                backgroundColor: Colors.black,
                progressBarBackgroundColor: Colors.white24,
                progressBarPlayedColor:
                    designPlayerAccent(const Color(0xFFF57C00)),
                progressBarHandleColor:
                    designPlayerAccent(const Color(0xFFF57C00)),
                progressBarBufferedColor: Colors.white38,
                controlBarColor: designControlBar(),
                loadingColor: Colors.white,
                iconsColor: Colors.white,
                muteIcon: PhosphorIcons.speakerSimpleSlash(),
                unMuteIcon: PhosphorIcons.speakerHigh(),
                pauseIcon: PhosphorIcons.pause(PhosphorIconsStyle.fill),
                playIcon: PhosphorIcons.play(PhosphorIconsStyle.fill),
                skipForwardIcon: PhosphorIcons.arrowClockwise(),
                skipBackIcon: PhosphorIcons.arrowCounterClockwise(),
                fullscreenEnableIcon: PhosphorIcons.cornersOut(),
                fullscreenDisableIcon: PhosphorIcons.cornersIn(),
                overflowMenuIcon: PhosphorIcons.dotsThreeVertical(),
                subtitlesIcon: PhosphorIcons.closedCaptioning(),
                qualitiesIcon: PhosphorIcons.highDefinition(),
                controlBarHeight: 56,
              ),
            ),
          );
          controller.videoPlayerController = video;
          await controller.setupDataSource(
              BetterPlayerDataSource.network('https://example.invalid/v.mp4'));
          video.value = VideoPlayerValue(
            duration: const Duration(minutes: 52),
            position: const Duration(minutes: 17, seconds: 4),
            isPlaying: playing,
          );
          await tester.pumpWidget(testApp(
            design,
            Scaffold(
              backgroundColor: const Color(0xFF3A4A5C),
              body: BetterPlayer(controller: controller),
            ),
            locale: Locale(lang),
          ));
          for (var i = 0; i < 10; i++) {
            await tester.pump(const Duration(milliseconds: 150));
          }
          expect(tester.takeException(), isNull, reason: 'no overflow');
          expect(
              find.byKey(const Key('better_player_xray')),
              design.kind == DesignKind.prime && !playing
                  ? findsOneWidget
                  : findsNothing);
          if (design.kind == DesignKind.prime && !playing) {
            // Long X-Ray facts wrap before the skip-back button.
            final back = tester.getRect(find.byKey(
                const Key('better_player_material_controls_skip_back_button')));
            for (final e in find
                .descendant(
                    of: find.byKey(const Key('better_player_xray')),
                    matching: find.byType(RichText))
                .evaluate()) {
              final r = tester.getRect(find.byElementPredicate((x) => x == e));
              expect(r.right, lessThanOrEqualTo(back.left),
                  reason: 'X-Ray text under skip back');
            }
          }
          expect(find.byKey(const Key('better_player_glass_panel')),
              design.kind == DesignKind.apple ? findsOneWidget : findsNothing);
          if (lang == 'de') {
            final lock = tester.widget<BetterPlayerControlButton>(
                find.byKey(const Key('better_player_lock_button')));
            expect(lock.label, 'Sperren', reason: 'the controls speak German');
          }
          expectNoBrokenWords(tester, id);
          expectNoOverlappingText(tester, id);
          await expectLater(find.byType(MaterialApp),
              matchesGoldenFile('goldens/player/$id.png'));
          final f = File('test/pro441/goldens/player/$id.png');
          if (autoUpdateGoldenFiles && f.existsSync()) {
            Directory('/workspace/screens/v441/player_app')
                .createSync(recursive: true);
            f.copySync('/workspace/screens/v441/player_app/$id.png');
          }
          await tester.pumpWidget(const SizedBox());
          controller.dispose(forceDispose: true);
        });
      }
    }
  }
}
