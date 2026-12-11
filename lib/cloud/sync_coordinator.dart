import 'dart:async';
import 'package:flutter/widgets.dart';
import '../constants/app_constants.dart' show sharedPrefsSingleton;
import '../main.dart'
    show settingsProvider, recentProvider, bookmarkProvider, wellnessProvider;
import '../ratings/ratings.dart';
import '../sources/audio_choice.dart';
import '../sources/playback_prefs.dart';
import '../services/bookmark_sync_service.dart';
import '../services/recently_watched_sync_service.dart';
import '../services/addon_sync_service.dart';
import 'azonne_account.dart';
import 'profile_storage.dart';
import 'sync_preferences.dart';
import 'addon_sources_sync.dart';
import '../desktop/now_playing.dart';
import 'media_mappings_sync.dart';
import '../l10n/live_language.dart';
import '../services/app_navigator.dart';

/// One bounded refresh loop per installation. All writes remain locally
/// journaled when offline; retries never reset a profile or its databases.
class AzonneSyncCoordinator extends ChangeNotifier with WidgetsBindingObserver {
  AzonneSyncCoordinator._();
  static final instance = AzonneSyncCoordinator._();
  Timer? _timer;
  Future<void>? _running;
  Future<void> _hydration = Future<void>.value();
  bool _started = false;
  bool _rerun = false;
  int _failures = 0;
  DateTime? lastSuccess;
  String? error;
  bool get busy => _running != null;
  String get description => AzonneAccount.instance.folderMode
      ? busy
          ? 'Cloud-Ordner wird abgeglichen …'
          : error ??
              (lastSuccess == null
                  ? 'Cloud-Ordner wird vorbereitet'
                  : 'Cloud-Ordner zuletzt abgeglichen: ${_time(lastSuccess!)}')
      : !AzonneAccount.instance.signedIn
          ? 'Nur auf diesem Gerät gespeichert'
          : busy
              ? 'Daten werden abgeglichen …'
              : error ??
                  (lastSuccess == null
                      ? 'Abgleich wird vorbereitet'
                      : 'Alle Daten zuletzt abgeglichen: ${_time(lastSuccess!)}');
  String _time(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  void start() {
    if (_started) return;
    _started = true;
    MediaMappingsSync.instance.start();
    WidgetsBinding.instance.addObserver(this);
    AzonneAccount.instance.onProfileChanging = (_, __) async {
      final controls = NowPlaying.instance.controls;
      if (controls is ProfilePlaybackControls) {
        await (controls as ProfilePlaybackControls).finishForProfileChange();
      }
    };
    AzonneAccount.instance.onProfileChanged =
        () => ProfileStorage.runCurrent(() async {
              lastSuccess = null;
              error = null;
              await reloadPreferences();
              _timer?.cancel();
              // A previous profile's request finishes against its captured partition.
              // The next run starts in the new profile's zone after it has drained.
              if (busy) {
                _rerun = true;
              } else {
                unawaited(syncNow());
              }
            });
    unawaited(syncNow());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(syncNow());
  }

  Future<void> reloadPreferences() {
    final run = _hydration.catchError((Object _) {}).then(
          (_) => ProfileStorage.run(
            () => SyncedPreferences.withoutTracking(() async {
              await settingsProvider.getCurrentAdultMode();
              await settingsProvider.getCurrentDefaultScreen();
              await settingsProvider.getCurrentImageQuality();
              await settingsProvider.getCurrentRpdbPosters();
              await settingsProvider.getCurrentWatchCountry();
              await settingsProvider.getSeekDuration();
              await settingsProvider.getVideoResolution();
              await settingsProvider.getSubtitleLanguage();
              await settingsProvider.getSubtitleMode();
              await settingsProvider.getSubtitleSize();
              await settingsProvider.getForegroundSubtitleColor();
              await settingsProvider.getBackgroundSubtitleColor();
              await settingsProvider.getAppLanguage();
              ProfileStorage.requireCurrent();
              final context = AppNavigator.navigatorKey.currentContext;
              if (context != null && context.mounted) {
                await switchAppLanguage(
                    context, settingsProvider, settingsProvider.appLanguage,
                    updateSettings: false);
              }
              await settingsProvider.getStreamProviderOrder();
              await settingsProvider.getUseProxyMode();
              await settingsProvider.getSubtitleStyle();
              await settingsProvider.getEnableNextEpisodeButton();
              await settingsProvider.getIntroDbSettings();
              await settingsProvider.getAutoLoadSources();
              ProfileStorage.requireCurrent();
              AudioChoiceStore.changeProfile();
              await AudioChoiceStore.instance.ensureLoaded();
              await RatingsPrefs.instance.load(sharedPrefsSingleton);
              await PlaybackPrefs.instance.load();
              await recentProvider.fetchEpisodes();
            }),
          ),
        );
    _hydration = run;
    return run;
  }

  Future<void> syncNow() {
    if (_running != null) return _running!;
    _timer?.cancel();
    final run = ProfileStorage.run(_sync);
    _running = run;
    notifyListeners();
    return run.whenComplete(() {
      _running = null;
      notifyListeners();
      // 30 s normally, bounded exponential backoff after network failures.
      final seconds = 30 * (1 << _failures.clamp(0, 4));
      final delay = _rerun ? Duration.zero : Duration(seconds: seconds);
      _rerun = false;
      _timer =
          Timer(delay, () => unawaited(ProfileStorage.runCurrent(syncNow)));
    });
  }

  Future<void> _sync() async {
    if (!AzonneAccount.instance.signedIn) return;
    try {
      await AzonneAccount.instance.refreshProfiles();
      ProfileStorage.requireCurrent();
      final prefs = sharedPrefsSingleton;
      if (prefs is SyncedPreferences &&
          await ProfilePreferencesSync(prefs).sync()) {
        await reloadPreferences();
      }
      ProfileStorage.requireCurrent();
      await BookmarkSyncService.instance.syncNow();
      await RecentlyWatchedSyncService.instance.syncNow();
      await wellnessProvider.syncNow();
      await AddonSyncService.instance.syncNow();
      await AddonSourcesSync.sync();
      await MediaMappingsSync.instance.sync();
      ProfileStorage.requireCurrent();
      await bookmarkProvider.fetchBookmarks();
      await recentProvider.fetchMovies();
      await recentProvider.fetchEpisodes();
      await AzonneAccount.instance.refreshDevices();
      final failed = BookmarkSyncService.instance.statusNotifier.value ==
              SyncStatus.error ||
          RecentlyWatchedSyncService.instance.statusNotifier.value ==
              RecentSyncStatus.error ||
          wellnessProvider.syncService.status.value.name == 'error' ||
          AddonSyncService.instance.statusNotifier.value ==
              AddonSyncStatus.error;
      if (failed) throw StateError('A sync component is pending');
      lastSuccess = DateTime.now();
      error = null;
      _failures = 0;
    } catch (_) {
      if (ProfileStorage.isCurrent) {
        _failures++;
        error =
            'Abgleich ausstehend. Deine Daten bleiben lokal gespeichert; AZonne versucht es erneut.';
      }
    }
  }
}
