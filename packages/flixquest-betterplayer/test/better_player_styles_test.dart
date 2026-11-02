// The controls laid out after each streaming app's player. Writes review
// shots to /workspace/screens/v441/player when run with --update-goldens.
import 'dart:io';

import 'package:better_player_plus/better_player_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:visibility_detector/visibility_detector.dart';

import 'better_player_mock_controller.dart';
import 'mock_video_player_controller.dart';

Future<void> _fonts() async {
  Future<void> load(String family, String file) async {
    if (!File(file).existsSync()) return;
    final loader = FontLoader(family)
      ..addFont(Future<ByteData>.value(ByteData.view(File(file).readAsBytesSync().buffer)));
    await loader.load();
  }

  const fig = '/workspace/flixquest/assets/fonts/Figtree/Figtree-';
  await load('Roboto', '${fig}Medium.ttf');
  await load('FigtreeSB', '${fig}Bold.ttf');
  final root = File('.dart_tool/package_config.json').readAsStringSync();
  final m = RegExp(r'"name": "phosphor_flutter",\s*"rootUri": "([^"]+)"').firstMatch(root);
  if (m != null) {
    final dir = Uri.parse(m.group(1)!).toFilePath();
    final base = dir.startsWith('/') ? dir : '.dart_tool/$dir';
    for (final (fam, file) in [
      ('PhosphorRegular', 'Phosphor.ttf'),
      ('PhosphorFill', 'Phosphor-Fill.ttf'),
      ('PhosphorBold', 'Phosphor-Bold.ttf'),
    ]) {
      await load('packages/phosphor_flutter/$fam', '$base/lib/fonts/$file');
    }
  }
}

void main() {
  setUpAll(() async {
    VisibilityDetectorController.instance.updateInterval = Duration.zero;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['better_player_channel', 'better_player_plus/brightness', 'better_player_plus/volume']) {
      messenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => name == 'better_player_channel' ? null : .5,
      );
    }
    await _fonts();
  });

  for (final style in BetterPlayerControlsStyle.values) {
    for (final playing in [true, false]) {
      testWidgets('${style.name} ${playing ? 'playing' : 'paused'}', (tester) async {
        tester.view.physicalSize = const Size(844 * 2, 390 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final videoController = MockVideoPlayerController();
        final controller = BetterPlayerMockController(
          BetterPlayerConfiguration(
            controlsConfiguration: BetterPlayerControlsConfiguration(
              name: 'The Night Train',
              subtitle: 'S1:E3 · Every Stop',
              emphasisFontFamily: 'FigtreeSB',
              controlsStyle: style,
              enablePip: false,
              showQualitiesButton: true,
              showSubtitlesButton: true,
              onSubtitlesTap: () {},
              enableEpisodeSelection: true,
              onEpisodeListTap: () {},
              onNextEpisodeTap: () {},
              progressBarPlayedColor: switch (style) {
                BetterPlayerControlsStyle.netflix => const Color(0xFFE50914),
                BetterPlayerControlsStyle.prime => const Color(0xFF1A98FF),
                _ => Colors.white,
              },
              pausedInfoBuilder: (_) => const Text('Year  2025', style: TextStyle(color: Colors.white)),
            ),
          ),
        );
        controller.videoPlayerController = videoController;
        await controller.setupDataSource(BetterPlayerDataSource.network('https://example.com/video.mp4'));
        videoController.value = VideoPlayerValue(
          duration: const Duration(minutes: 52),
          position: const Duration(minutes: 17, seconds: 4),
          isPlaying: playing,
        );
        await tester.pumpWidget(
          MaterialApp(
            debugShowCheckedModeBanner: false,
            home: ColoredBox(
              color: const Color(0xFF3A4A5C),
              child: BetterPlayer(controller: controller),
            ),
          ),
        );
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 150));
        }
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('better_player_back_button')), findsOneWidget);
        expect(find.byKey(const Key('better_player_material_controls_play_pause_button')), findsOneWidget);
        expect(find.byKey(const Key('better_player_subtitles_button')), findsOneWidget);
        expect(find.byKey(const Key('better_player_title')), findsOneWidget);
        final time = tester.widget<Text>(find.byKey(const Key('better_player_time_label'))).data!;
        if (style != BetterPlayerControlsStyle.standard) {
          expect(time, startsWith('-'), reason: 'time left');
        }
        expect(
          find.byKey(const Key('better_player_xray')),
          style == BetterPlayerControlsStyle.prime && !playing ? findsOneWidget : findsNothing,
        );
        if (style == BetterPlayerControlsStyle.prime && !playing) {
          // X-Ray stays left of the transport cluster.
          final panel = tester.getRect(find.byKey(const Key('better_player_xray')));
          final back = tester.getRect(find.byKey(const Key('better_player_material_controls_skip_back_button')));
          expect(panel.right - 32 + 16, lessThanOrEqualTo(back.left + .5), reason: 'X-Ray text clear of skip back');
        }
        expect(
          find.byKey(const Key('better_player_glass_panel')),
          style == BetterPlayerControlsStyle.apple ? findsOneWidget : findsNothing,
        );
        // Title placement: centred at the top (Netflix, Disney+), at the
        // foot (Prime Video, iOS), top left (classic).
        final player = tester.getRect(find.byType(BetterPlayer));
        final title = tester.getRect(find.byKey(const Key('better_player_title'))).shift(-player.topLeft);
        if (style == BetterPlayerControlsStyle.prime || style == BetterPlayerControlsStyle.apple) {
          expect(title.top, greaterThan(player.height / 2));
        } else {
          expect(title.top, lessThan(player.height / 3));
        }
        if (style == BetterPlayerControlsStyle.netflix || style == BetterPlayerControlsStyle.disney) {
          expect((title.center.dx - player.width / 2).abs(), lessThan(60));
        }
        final name = 'player_${style.name}_${playing ? 'playing' : 'paused'}';
        await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/styles/$name.png'));
        final f = File('test/goldens/styles/$name.png');
        if (autoUpdateGoldenFiles && f.existsSync()) {
          Directory('/workspace/screens/v441/player').createSync(recursive: true);
          f.copySync('/workspace/screens/v441/player/$name.png');
        }
      });
    }
  }
}
