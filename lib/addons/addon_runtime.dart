import 'dart:convert';
import '../cloud/profile_storage.dart';
import '../cloud/addon_sources_sync.dart';
import '../desktop/platform.dart';
import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../constants/app_constants.dart';
import 'addon_discovery.dart';
import 'addon_resume.dart';
import 'addon_store.dart';
import 'flixquest_addon.dart';
import 'stremio_client.dart';

/// Keeps the add-on list in the app's shared preferences.
class PrefsAddonStorage implements AddonStorage {
  const PrefsAddonStorage([this.key = AddonStore.storageKey]);
  final String key;

  String get _scoped => ProfileStorage.preferenceKey(key, accountWide: true);
  static bool _design(Object? value) {
    try {
      return InstalledAddon.fromJson(
            Map<String, dynamic>.from(value as Map),
          ).lookSlot ==
          LookSlot.design;
    } catch (_) {
      return false;
    }
  }

  List<dynamic> _decode(String? value) {
    if (value == null) return [];
    final decoded = jsonDecode(value);
    return decoded is List ? decoded : [];
  }

  @override
  Future<String?> read() async {
    if (!isDesktop || _scoped == key)
      return sharedPrefsSingleton.getString(key);
    if (key != AddonStore.storageKey)
      return sharedPrefsSingleton.getString(_scoped);
    final local = _decode(sharedPrefsSingleton.getString(key));
    final account = _decode(sharedPrefsSingleton.getString(_scoped));
    return jsonEncode([
      ...local.where(_design),
      ...account.where((a) => !_design(a)),
    ]);
  }

  @override
  Future<void> write(String value) async {
    ProfileStorage.requireCurrent();
    final scoped = _scoped;
    if (isDesktop && key == AddonStore.sourcesKey) {
      await AddonSourcesSync.record(
        sharedPrefsSingleton.getString(scoped),
        value,
      );
    }
    if (!isDesktop || scoped == key || key != AddonStore.storageKey) {
      await sharedPrefsSingleton.setString(scoped, value);
      return;
    }
    final records = _decode(value);
    final guest = _decode(sharedPrefsSingleton.getString(key));
    await sharedPrefsSingleton.setString(
      scoped,
      jsonEncode(records.where((a) => !_design(a)).toList()),
    );
    await sharedPrefsSingleton.setString(
      key,
      jsonEncode([
        ...guest.where((a) => !_design(a)),
        ...records.where(_design),
      ]),
    );
  }
}

/// The app's one add-on store; loaded in main().
final AddonStore addonStore = AddonStore(
  const PrefsAddonStorage(),
  sourceStorage: const PrefsAddonStorage(AddonStore.sourcesKey),
  secrets: KeystoreSecretStore(),
  client: StremioClient(cacheResponses: true),
);

/// Add-on passwords and keys in the Android keystore.
class KeystoreSecretStore implements SecretStore {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );
  @override
  Future<String?> read(String key) =>
      _storage.read(key: ProfileStorage.preferenceKey(key, accountWide: true));
  @override
  Future<void> write(String key, String value) => _storage.write(
        key: ProfileStorage.preferenceKey(key, accountWide: true),
        value: value,
      );
  @override
  Future<void> delete(String key) => _storage.delete(
        key: ProfileStorage.preferenceKey(key, accountWide: true),
      );
}

final AddonDiscovery addonDiscovery = AddonDiscovery(
  addonStore.client,
  loadAsset: rootBundle.loadString,
  extraSources: () => <DiscoverySource>[
    for (final url in addonStore.customSources)
      DiscoverySource(Uri.tryParse(url)?.host ?? url, url, custom: true),
  ],
  installed: () => addonStore.enabled,
);

/// Plays the add-on UI sounds. Each sound gets its own low-latency player;
/// a sound that fails to load is simply silent.
class AddonSoundPlayer {
  AddonSoundPlayer._();
  static final AddonSoundPlayer instance = AddonSoundPlayer._();

  final Map<String, AudioPlayer> _players = <String, AudioPlayer>{};
  DateTime _lastTap = DateTime.fromMillisecondsSinceEpoch(0);
  bool _introPlayed = false;

  Future<void> _play(String? url) async {
    if (url == null) return;
    try {
      final volume = addonStore.sounds.volume ?? .6;
      final player = _players.putIfAbsent(url, () {
        final p = AudioPlayer()..setReleaseMode(ReleaseMode.stop);
        unawaited(
          p.setAudioContext(
            AudioContextConfig(
              focus: AudioContextConfigFocus.mixWithOthers,
            ).build(),
          ),
        );
        return p;
      });
      await player.stop();
      await player.play(
        url.startsWith('asset:')
            ? AssetSource(url.substring('asset:'.length))
            : UrlSource(url),
        volume: volume,
      );
    } catch (e) {
      debugPrint('[Addons] sound failed: $e');
    }
  }

  /// Once per launch.
  void intro() {
    if (_introPlayed) return;
    _introPlayed = true;
    unawaited(_play(addonStore.sounds.intro));
  }

  void tap() {
    final now = DateTime.now();
    if (now.difference(_lastTap) < const Duration(milliseconds: 90)) return;
    _lastTap = now;
    unawaited(_play(addonStore.sounds.tap));
  }

  void navigate() => unawaited(_play(addonStore.sounds.navigate));
}

/// The one observer instance MaterialApp keeps across rebuilds.
final AddonSoundNavigatorObserver addonSoundObserver =
    AddonSoundNavigatorObserver();

/// Plays the navigate sound on every push and pop.
class AddonSoundNavigatorObserver extends NavigatorObserver {
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null && route is PageRoute) {
      AddonSoundPlayer.instance.navigate();
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (route is PageRoute) AddonSoundPlayer.instance.navigate();
  }
}

/// Plays the tap sound for any tap in [child], without taking the gesture.
class AddonTapSounds extends StatelessWidget {
  const AddonTapSounds({required this.child, super.key});
  final Widget child;

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerUp: (_) {
          if (addonStore.sounds.tap != null) AddonSoundPlayer.instance.tap();
        },
        child: child,
      );
}

Color? _c(int? argb) => argb == null ? null : Color(argb);

/// The app theme with the enabled theme add-ons laid over it.
ThemeData applyAddonTheme(ThemeData base, AddonTheme t) {
  if (t.isEmpty) return base;
  final accent = _c(t.accent);
  final background = _c(t.background);
  final surface = _c(t.surface);
  final text = _c(t.text);
  var scheme = base.colorScheme.copyWith(
    primary: accent,
    secondary: accent,
    surface: surface ?? background,
    onSurface: text,
  );
  if (accent != null) {
    // Material selection containers must follow the add-on too. Keeping the
    // base scheme here left orange navigation highlights in blue/red designs.
    final accentScheme = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: base.brightness,
    );
    final onAccent =
        ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
            ? Colors.white
            : Colors.black;
    scheme = scheme.copyWith(
      onPrimary: onAccent,
      onSecondary: onAccent,
      primaryContainer: accentScheme.primaryContainer,
      onPrimaryContainer: accentScheme.onPrimaryContainer,
      secondaryContainer: accentScheme.secondaryContainer,
      onSecondaryContainer: accentScheme.onSecondaryContainer,
      tertiary: accentScheme.tertiary,
      onTertiary: accentScheme.onTertiary,
      tertiaryContainer: accentScheme.tertiaryContainer,
      onTertiaryContainer: accentScheme.onTertiaryContainer,
      surfaceTint: accent,
    );
  }
  if (surface != null || background != null) {
    // Elevated controls (keyboard, menus and sheets) must use the add-on's
    // neutrals too, rather than retaining the original orange seed palette.
    final neutral = surface ?? background!;
    final neutralInk = text ??
        (ThemeData.estimateBrightnessForColor(neutral) == Brightness.dark
            ? Colors.white
            : Colors.black);
    Color level(double opacity) =>
        Color.alphaBlend(neutralInk.withValues(alpha: opacity), neutral);
    scheme = scheme.copyWith(
      surfaceDim:
          Color.alphaBlend(Colors.black.withValues(alpha: .08), neutral),
      surfaceBright: level(.10),
      surfaceContainerLowest: background ?? neutral,
      surfaceContainerLow: level(.02),
      surfaceContainer: level(.04),
      surfaceContainerHigh: level(.07),
      surfaceContainerHighest: level(.11),
      onSurfaceVariant: neutralInk.withValues(alpha: .75),
      outline: neutralInk.withValues(alpha: .45),
      outlineVariant: neutralInk.withValues(alpha: .22),
    );
  }
  var textTheme = base.textTheme;
  if (text != null || t.fontFamily != null) {
    textTheme = textTheme.apply(
      bodyColor: text,
      displayColor: text,
      fontFamily: t.fontFamily,
    );
  }
  return base.copyWith(
    colorScheme: scheme,
    primaryColor: accent ?? base.primaryColor,
    scaffoldBackgroundColor: background ?? base.scaffoldBackgroundColor,
    canvasColor: background ?? base.canvasColor,
    cardColor: surface ?? base.cardColor,
    textTheme: textTheme,
    progressIndicatorTheme: accent == null
        ? base.progressIndicatorTheme
        : base.progressIndicatorTheme.copyWith(color: accent),
  );
}

class _PrefsResumeKv implements ResumeKv {
  @override
  int? getInt(String key) => sharedPrefsSingleton.getInt(key);
  @override
  Future<void> setInt(String key, int value) =>
      sharedPrefsSingleton.setInt(key, value);
  @override
  Future<void> remove(String key) => sharedPrefsSingleton.remove(key);
}

/// Resume positions for add-on playback.
final AddonResume addonResume = AddonResume(_PrefsResumeKv());
