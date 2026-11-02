import '../desktop/experience/desktop_experience.dart';
import 'package:flutter/services.dart';

import '../desktop/desktop_settings.dart';
import '../desktop/desktop_window.dart';
import '../desktop/platform.dart';

/// Every phone play path starts the same way: landscape, immersive
/// (status and navigation bars hidden until swiped in), and leaves back to
/// the app's free rotation with its bars.
abstract final class PlayerFullscreen {
  static const landscape = <DeviceOrientation>[
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ];

  /// How many players are open (a player can open another, e.g. Next
  /// episode); the bars come back only when the last one closes.
  static int _depth = 0;
  static int get depth => _depth;
  static bool _desktopWentFull = false;

  static Future<void> enter() async {
    _depth++;
    if (isDesktop) {
      // The PC: the window goes full screen (Settings › PC), once.
      if (_depth == 1 && DesktopSettings.instance.playerStartFullscreen &&
          !DesktopWindow.instance.compact.value) {
        _desktopWentFull = !DesktopWindow.instance.fullScreen.value;
        await DesktopWindow.instance.setFullScreen(true);
      }
      return;
    }
    try {
      await SystemChrome.setPreferredOrientations(landscape);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } catch (_) {}
  }

  static Future<void> exit() async {
    if (_depth > 0) _depth--;
    if (_depth > 0) return;
    if (isDesktop) {
      if (DesktopWindow.instance.compact.value) {
        await DesktopWindow.instance.setCompact(false);
      }
      if (_desktopWentFull) {
        _desktopWentFull = false;
        await DesktopWindow.instance.setFullScreen(DesktopExperience.instance.isTv);
      }
      return;
    }
    try {
      await SystemChrome.setPreferredOrientations(const <DeviceOrientation>[
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    } catch (_) {}
  }
}
