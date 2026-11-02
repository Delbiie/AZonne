import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 4.3.0-pro: no ads, no telemetry, no upstream update prompts, no Telegram
/// popup. Guards against a merge bringing any of them back.
void main() {
  final pubspec = File('pubspec.yaml').readAsStringSync();

  test('telemetry and ad packages are gone from pubspec', () {
    for (final pkg in <String>[
      'firebase_analytics',
      'firebase_crashlytics',
      'firebase_in_app_messaging',
      'firebase_messaging',
      'mixpanel_flutter',
      'google_mobile_ads',
    ]) {
      expect(RegExp('^\\s+$pkg:', multiLine: true).hasMatch(pubspec), isFalse,
          reason: pkg);
    }
    // Remote Config stays: it carries the TMDB key and server list.
    expect(pubspec, contains('firebase_remote_config:'));
  });

  test('no ad, update-prompt or Telegram code is left in lib/', () {
    final banned = RegExp(
        r'Adsterra|VastClient|HostedAdsRepository|HomeAdSlot|BannerAdSlot|'
        r'AppUpdateService|UpdateBottom|TelegramChannelPrompt|t\.me/|'
        r'FirebaseCrashlytics|FirebaseAnalytics|Mixpanel|'
        r'FirebaseInAppMessaging|FirebaseMessaging');
    final hits = <String>[];
    for (final f in Directory('lib').listSync(recursive: true)) {
      if (f is! File || !f.path.endsWith('.dart')) continue;
      if (f.path.contains('/translations/')) continue;
      // The About page keeps the upstream project's credit links.
      if (f.path.endsWith('screens/common/about.dart')) continue;
      final m = banned.firstMatch(f.readAsStringSync());
      if (m != null) hits.add('${f.path}: ${m[0]}');
    }
    expect(hits, isEmpty);
  });

  test('the Crashlytics Gradle plugin is gone', () {
    for (final path in <String>[
      'android/app/build.gradle',
      'android/build.gradle',
      'android/settings.gradle',
    ]) {
      final f = File(path);
      if (!f.existsSync()) continue;
      expect(f.readAsStringSync(), isNot(contains('crashlytics')),
          reason: path);
    }
  });
}
