import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/settings/settings_migration.dart';
import 'package:flixquest/sources/playback_prefs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<SettingsProvider> _settings() async {
  final s = SettingsProvider();
  await s.getAutoLoadSources();
  await s.getVideoResolution();
  await s.getViewMode();
  await s.getSubtitleLanguage();
  await s.getAppLanguage();
  return s;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('carries removed settings over once', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'app_language': 'de',
    });
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    final prefs = sharedPrefsSingleton;
    final s = await _settings();
    s.autoLoadSources = false;
    s.defaultVideoResolution = 720;
    s.defaultViewMode = false;
    s.appLanguage = 'de';
    final playback = PlaybackPrefs()..resetForTest();

    expect(
        await SettingsMigration440.run(
            prefs: prefs, settings: s, playback: playback),
        isTrue);
    expect(playback.autoPlay, isFalse);
    expect(s.autoLoadSources, isTrue);
    expect(playback.maxHeight, 720);
    expect(s.defaultViewMode, isTrue);
    expect(s.defaultSubtitleLanguage, 'de');
    expect(prefs.getBool(SettingsMigration440.doneKey), isTrue);

    // A second launch leaves later choices alone.
    await playback.update((p) => p.autoPlay = true);
    expect(
        await SettingsMigration440.run(
            prefs: prefs, settings: s, playback: playback),
        isFalse);
    expect(playback.autoPlay, isTrue);
  });

  test('defaults stay as they are', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    final s = await _settings();
    final playback = PlaybackPrefs()..resetForTest();
    await SettingsMigration440.run(
        prefs: sharedPrefsSingleton, settings: s, playback: playback);
    expect(playback.autoPlay, isTrue);
    expect(playback.maxHeight, isNull);
    expect(preferredPlaybackHeight(), PlaybackPrefs.instance.maxHeight ?? 0);
  });
}
