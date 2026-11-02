import 'package:shared_preferences/shared_preferences.dart';

import '../provider/settings_provider.dart';
import '../sources/playback_prefs.dart';

/// The 4.4.0 settings overhaul removed settings that other parts of the app
/// now decide. Their stored values are carried over once, so nobody's
/// choices are lost:
///
/// - "Load sources automatically" off → "Auto-play the best source" off
///   (Play then shows the sorted list, as before).
/// - "Video resolution" → "Highest quality", when that has no cap yet.
/// - "Auto full screen" → always on: every player opens full screen.
/// - "Subtitle language" → the app language, which the subtitle rule
///   (off unless the audio isn't in the app language) now follows.
abstract final class SettingsMigration440 {
  static const doneKey = 'fqpro_settings_v440';

  /// Runs the move once; true when it ran now.
  static Future<bool> run({
    required SharedPreferences prefs,
    required SettingsProvider settings,
    required PlaybackPrefs playback,
  }) async {
    if (prefs.getBool(doneKey) ?? false) return false;
    await playback.ensureLoaded();
    if (!settings.autoLoadSources) {
      await playback.update((p) => p.autoPlay = false);
      settings.autoLoadSources = true;
    }
    final resolution = settings.defaultVideoResolution;
    if (resolution > 0 && playback.maxHeight == null) {
      await playback.update((p) => p.maxHeight = resolution);
    }
    if (!settings.defaultViewMode) settings.defaultViewMode = true;
    syncSubtitleLanguage(settings);
    await prefs.setBool(doneKey, true);
    return true;
  }

  /// Keeps the stored subtitle language on the app language (the built-in
  /// servers still ask for subtitles in it).
  static void syncSubtitleLanguage(SettingsProvider settings) {
    final app = settings.appLanguage.split(RegExp('[-_]')).first.toLowerCase();
    if (app.isNotEmpty && settings.defaultSubtitleLanguage != app) {
      settings.defaultSubtitleLanguage = app;
    }
  }
}

/// The height the player starts adaptive streams at: "Highest quality",
/// or 0 (the stream's best) when it has no cap.
int preferredPlaybackHeight() => PlaybackPrefs.instance.maxHeight ?? 0;
