import 'addons/local/built_in_addons.dart';
import 'settings/settings_migration.dart';
import 'perf/perf_tuning.dart';
import 'constants/api_constants.dart' show TMDB_API_KEY;
import 'ratings/ratings.dart';
import 'dart:async';
import 'dart:io';
import 'dart:ui' show PlatformDispatcher;
import 'package:flixquest/services/app_remote_config.dart';
import 'package:flixquest/services/tmdb_key_store.dart';
import 'package:flixquest/flixquest_main.dart';
import '../models/translation.dart';
import '../provider/app_dependency_provider.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'addons/addon_runtime.dart';
import 'desktop/desktop_overrides.dart';
import 'screens/common/pro_about.dart' show registerProFontLicenses;
import 'package:flutter_downloader/flutter_downloader.dart';
// import 'package:media_kit/media_kit.dart';
import 'constants/app_constants.dart';
import 'functions/function.dart';
import 'provider/bookmark_provider.dart';
import 'provider/recently_watched_provider.dart';
import 'package:flutter/material.dart';
import 'sources/speed_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'translations/codegen_loader.g.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'provider/settings_provider.dart';
import 'provider/wellness_provider.dart';
import 'services/bookmark_sync_service.dart';
import 'services/recently_watched_sync_service.dart';
import 'services/media_link_navigation_service.dart';
import 'services/device_presentation_service.dart';
import 'services/home_widget_navigation_service.dart';
import 'singleton/sharedpreferences_singleton.dart';
import 'tv/platform/device_presentation.dart';
import 'tv/platform/device_presentation_detector.dart';
import 'sources/audio_evidence.dart';
import 'sources/playback_prefs.dart';
import 'sources/resume_cache.dart';
import 'torrent/torrent_runtime.dart';
import 'desktop/desktop_bootstrap.dart';
import 'desktop/desktop_app.dart';
import 'services/addon_sync_service.dart';
import 'desktop/platform.dart';
import 'desktop/legacy_import.dart';
import 'cloud/sync_preferences.dart';
import 'cloud/sync_coordinator.dart';

@pragma('vm:entry-point')
bool isTablet(BuildContext context) {
  double screenWidth = MediaQuery.of(context).size.width;
  double threshold = 1000.0;
  return screenWidth > threshold;
}

SettingsProvider settingsProvider = SettingsProvider();
RecentProvider recentProvider = RecentProvider();
BookmarkProvider bookmarkProvider = BookmarkProvider();
AppDependencyProvider appDependencyProvider = AppDependencyProvider();
WellnessProvider wellnessProvider = WellnessProvider.instance;
final Future<FirebaseApp> _initialization = Firebase.initializeApp();

bool _isRecoverableImageError(FlutterErrorDetails details) {
  final context = details.context?.toString() ?? '';
  final stack = details.stack?.toString() ?? '';

  // cached_network_image reports failed downloads and evicted cache files
  // through Flutter's image error channel. These are expected per-image
  // failures and widgets already provide their own fallback content.
  return context.contains('resolving an image codec') ||
      context.contains('loading an image') ||
      stack.contains('MultiImageStreamCompleter');
}

Future<DevicePresentation> appInitialize({
  DevicePresentationDetector? devicePresentationDetector,
}) async {
  WidgetsFlutterBinding.ensureInitialized();
  registerProFontLicenses();
  applyImageCacheTuning();

  // Desktop (Windows/Linux): portable data folder, sqlite FFI, libmpv,
  // Firebase over REST and the window, before anything below reads them.
  await desktopPreInit();

  // Let Flutter paint behind Android's transparent gesture-navigation area.
  // Individual surfaces remain responsible for applying SafeArea padding to
  // interactive content.
  if (!isDesktop) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  // Firebase-dependent services and providers must not be accessed until the
  // default app has finished initializing.
  await _initialization;
  await desktopPostFirebase();

  // Errors stay on the device: no crash reporting service.
  FlutterError.onError = (details) {
    if (_isRecoverableImageError(details)) return;
    FlutterError.presentError(details);
  };
  PlatformDispatcher.instance.onError = (error, stackTrace) {
    debugPrint('Uncaught error: $error\n$stackTrace');
    return true;
  };

  final devicePresentation = await resolveDevicePresentation(
    detector: devicePresentationDetector,
  );

  // Initialize MediaKit for video playback with multiple codec support
  // MediaKit.ensureInitialized();

  // Reset orientation to all orientations on app start
  // This is CRITICAL for handling ungraceful app termination (force-close, system kill)
  // When the app is killed while streaming in landscape mode, this ensures
  // orientation is reset on next app launch since dispose() never gets called
  if (!isDesktop) {
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  // ByteData data =
  //     await PlatformAssetBundle().load('assets/ca/lets-encrypt-r3.pem');
  // SecurityContext.defaultContext
  //     .setTrustedCertificatesBytes(data.buffer.asUint8List());
  await dotenv.load(fileName: '.env');
  // easy_localization's own saved locale would override the app setting
  // (with saveLocale off it even falls back to the device locale), so drop
  // it before it is read.
  await (await SharedPreferences.getInstance()).remove('locale');
  await EasyLocalization.ensureInitialized();
  // Seed the shared version with the installed build so any synchronous reader
  // matches the binary instead of a hardcoded string that drifts.
  currentAppVersion = (await PackageInfo.fromPlatform()).version;
  sharedPrefsSingleton = await SharedPreferencesSingleton.getInstance();
  if (isDesktop) await LegacyImport.run(sharedPrefsSingleton);
  if (isDesktop) sharedPrefsSingleton = SyncedPreferences(sharedPrefsSingleton);
  TmdbKeyStore.restore(sharedPrefsSingleton);
  if (isDesktop) await TmdbKeyStore.restorePrivateConfiguration();
  installLocalAddonHost(() => TMDB_API_KEY);
  unawaited(RatingsPrefs.instance.load(sharedPrefsSingleton));
  unawaited(RatingsService.instance.restore(sharedPrefsSingleton));
  AppRemoteConfig.cachePrefs = sharedPrefsSingleton;
  await addonStore.load();
  await applyDesktopOverrides(addonStore);
  await PlaybackPrefs.instance.ensureLoaded();
  await AudioEvidence.instance.ensureLoaded();
  unawaited(
    TorrentRuntime.instance
        .startupCleanup(PlaybackPrefs.instance)
        // Watched (> 90 %), older than 8 days or over budget: out (4.5.0).
        .whenComplete(() => ResumeCache.instance.sweep()),
  );
  await settingsProvider.getCurrentAppMode();
  DevicePresentationService.instance.isTelevision =
      settingsProvider.appMode.resolve(devicePresentation) ==
          DevicePresentation.television;
  await clearVideoPlaybackCache();
  if (!isDesktop) {
    await FlutterDownloader.initialize(debug: true, ignoreSsl: true);
  }

  await settingsProvider.getCurrentThemeMode();
  await settingsProvider.getCurrentMaterial3Mode();
  await settingsProvider.getCurrentAdultMode();
  await settingsProvider.getCurrentDefaultScreen();
  await settingsProvider.getCurrentImageQuality();
  await settingsProvider.getCurrentRpdbPosters();
  await settingsProvider.getCurrentWatchCountry();
  await settingsProvider.getSeekDuration();
  await settingsProvider.getMaxBufferDuration();
  await settingsProvider.getVideoResolution();
  await settingsProvider.getSubtitleLanguage();
  await settingsProvider.getSubtitleMode();
  await settingsProvider.getViewMode();
  await settingsProvider.getSubtitleSize();
  await settingsProvider.getForegroundSubtitleColor();
  await settingsProvider.getBackgroundSubtitleColor();
  await settingsProvider.getAppLanguage();
  await settingsProvider.getAppColorIndex();
  await settingsProvider.getCustomAppColor();
  await settingsProvider.getStreamProviderOrder();
  await settingsProvider.getPlayerTimeStyle();
  await settingsProvider.getUseProxyMode();
  await settingsProvider.getSubtitleStyle();
  await settingsProvider.getEnableNextEpisodeButton();
  await settingsProvider.getIntroDbSettings();
  await settingsProvider.getPlayerAmbientGlowEnabled();
  await settingsProvider.getAutoPipOnLeave();
  await settingsProvider.getAutoLoadSources();
  await SettingsMigration440.run(
    prefs: sharedPrefsSingleton,
    settings: settingsProvider,
    playback: PlaybackPrefs.instance,
  );
  settingsProvider.completeHydration();
  if (sharedPrefsSingleton case SyncedPreferences prefs) prefs.tracking = true;
  await recentProvider.fetchMovies();
  await recentProvider.fetchEpisodes();
  await bookmarkProvider.fetchBookmarks();
  await wellnessProvider.initialize();
  await appDependencyProvider.getAZonneLogo();
  await appDependencyProvider.getOccasionalTheme();
  await appDependencyProvider.getAmbientMode();
  await appDependencyProvider.getFQUrl();
  await appDependencyProvider.getTmdbProxy();

  await BookmarkSyncService.instance.init();
  await RecentlyWatchedSyncService.instance.init();
  await AddonSyncService.instance.init();
  await desktopPostInit();
  if (isDesktop) AzonneSyncCoordinator.instance.start();

  return devicePresentation;
}

void main([List<String> args = const <String>[]]) async {
  DesktopAppShell.launchArgs = args;
  final devicePresentation = await appInitialize();
  HttpOverrides.global = MyHttpOverrides();
  if (!isDesktop) {
    HomeWidgetNavigationService.configure(
      source: () => (
        language: settingsProvider.appLanguage,
        useProxy: settingsProvider.enableProxy,
        proxy: appDependencyProvider.tmdbProxy,
      ),
    );
    await MediaLinkNavigationService.initialize();
  }
  WidgetsBinding.instance.addPostFrameCallback((_) {
    AddonSoundPlayer.instance.intro();
    // 4.7.0 item S: background speed test, low priority, never awaited.
    unawaited(SpeedTestService.instance.start());
  });
  runApp(
    EasyLocalization(
      supportedLocales: Translation.all,
      path: 'assets/translations',
      // Compiled tables: the switch needs no asset round trip.
      assetLoader: const CodegenLoader(),
      fallbackLocale: Translation.all[0],
      startLocale: Locale(settingsProvider.appLanguage),
      // The app setting is the only source of truth; easy_localization's own
      // saved copy used to win over it on the next start.
      saveLocale: false,
      child: DesktopAppShell(
        child: AZonne(
          settingsProvider: settingsProvider,
          recentProvider: recentProvider,
          bookmarkProvider: bookmarkProvider,
          appDependencyProvider: appDependencyProvider,
          devicePresentation: devicePresentation,
        ),
      ),
    ),
  );
}
