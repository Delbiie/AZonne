// 4.5.0 item 1: the audio picker in each design (English 844 dp landscape,
// German on the narrow 740 dp phone). `--update-goldens` copies the shots to
// /workspace/screens/v450/audio.
import 'dart:io';

import 'package:better_player_plus/better_player_plus.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/design/design_sheets.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/ui/audio_track_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';
import '../pro441/word_breaks.dart';

Future<void> _shot(WidgetTester tester, String name) async {
  await expectLater(
      find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
  final f = File('test/pro450/goldens/$name.png');
  if (autoUpdateGoldenFiles && f.existsSync()) {
    Directory('/workspace/screens/v450/audio').createSync(recursive: true);
    f.copySync('/workspace/screens/v450/audio/$name.png');
  }
}

final _tracks = <BetterPlayerAsmsAudioTrack>[
  BetterPlayerAsmsAudioTrack.fromNative(0, <String, Object?>{
    'group': 0, 'track': 0, 'language': 'ger', 'label': 'Deutsch',
    'channels': 6, 'mimeType': 'audio/eac3', 'selected': true, //
  }),
  BetterPlayerAsmsAudioTrack.fromNative(1, <String, Object?>{
    'group': 1, 'track': 0, 'language': 'eng', 'label': 'English',
    'channels': 8, 'mimeType': 'audio/true-hd', //
  }),
  BetterPlayerAsmsAudioTrack.fromNative(2, <String, Object?>{
    'group': 2, 'track': 0, 'language': 'jpn', 'label': null,
    'channels': 2, 'mimeType': 'audio/mp4a-latm', //
  }),
  BetterPlayerAsmsAudioTrack.fromNative(3, <String, Object?>{
    'group': 3, 'track': 0, 'language': 'eng',
    'label': "Director's commentary", 'channels': 2,
    'mimeType': 'audio/ac3', //
  }),
];

class _Sheet extends StatelessWidget {
  const _Sheet();
  @override
  Widget build(BuildContext context) {
    final look = SheetLook.of(context);
    return Scaffold(
      backgroundColor: const Color(0xFF202830),
      body: Align(
        alignment: Alignment.bottomCenter,
        child: Material(
          color: look.background,
          shape: look.shape,
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: <Widget>[
              if (look.grabber)
                look.grabberBar()
              else
                const SizedBox(height: 12),
              AudioTrackPicker(
                tracks: AudioTrackRowData.of(_tracks, _tracks.first),
                onSelect: (_) {},
              ),
              const SizedBox(height: 12),
            ]),
          ),
        ),
      ),
    );
  }
}

void main() {
  setUpAll(() async {
    dotenv.testLoad(
        fileInput: 'TMDB_API_KEY=key\nFLIXQUEST_API_URL=https://x.invalid');
    await loadTestFonts();
    FallbackImage.offline = true;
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

  test('row data: language in words, channels, codec, extra label', () {
    final rows = AudioTrackRowData.of(_tracks, _tracks.first);
    expect(rows.map((r) => r.code), <String?>['de', 'en', 'ja', 'en']);
    expect(rows[0].selected, isTrue);
    expect(rows[1].selected, isFalse);
    expect(rows[0].detail, 'Dolby Digital Plus 5.1');
    expect(rows[1].detail, 'Dolby TrueHD 7.1');
    expect(rows[3].detail, "Dolby Digital Stereo · Director's commentary");
  });

  for (final design in AppDesign.presets) {
    for (final lang in <String>['en', 'de']) {
      final id = 'audio_${design.id}_$lang';
      testWidgets(id, (tester) async {
        tester.view.physicalSize = lang == 'de'
            ? const Size(740 * 2, 360 * 2)
            : const Size(844 * 2, 390 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        AppLanguage.current = lang;
        await addonStore.chooseDesign(
            DesignPresets.addonJson(design), DesignPresets.keys);
        await tester
            .pumpWidget(testApp(design, const _Sheet(), locale: Locale(lang)));
        await tester.pump(const Duration(milliseconds: 300));
        expect(tester.takeException(), isNull, reason: 'no overflow');
        expect(
            find.text(lang == 'de' ? 'Deutsch' : 'German', findRichText: true),
            design.kind == DesignKind.disney ? findsNothing : findsOneWidget);
        for (var i = 0; i < _tracks.length; i++) {
          expect(
              find.byKey(ValueKey<String>('audio-track-$i')), findsOneWidget);
        }
        expectNoBrokenWords(tester, id);
        expectNoOverlappingText(tester, id);
        await _shot(tester, id);
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
