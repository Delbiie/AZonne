import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../design/app_design.dart';
import '../design/design_nav.dart';
import '../desktop/desktop_window.dart';
import '../mobile/app/mobile_tabs.dart';
import '../screens/common/settings.dart' as app_settings;
import '../services/app_navigator.dart';
import 'pad_android.dart';
import 'pad_core.dart';
import 'pad_keyboard.dart';
import 'pad_windows.dart';

/// The pages pushed by the Create button, by name, so a second press does not
/// stack another.
const String padSettingsRoute = 'pad-settings';

/// The app's wiring of the controller layer (phones, tablets and PC; the TV
/// app has its own remote handling).
PadDefaults appPadDefaults({GlobalKey<NavigatorState>? navigator}) {
  final nav = navigator ?? AppNavigator.navigatorKey;
  MobileTabController? tabs() => MobileTabController.primary;
  return PadDefaults(
    navigator: nav,
    onSearch: () => tabs()?.select(MobileTab.search),
    onHome: () {
      final t = tabs();
      if (t != null && t.current != MobileTab.home) t.select(MobileTab.home);
    },
    onMenu: () => tabs()?.select(MobileTab.mine),
    onSettings: () {
      if (!kIsWeb && (Platform.isWindows || Platform.isLinux)) {
        tabs()?.select(MobileTab.settings);
        return;
      }
      final state = nav.currentState;
      if (state == null) return;
      var onTop = false;
      state.popUntil((r) {
        onTop = r.settings.name == padSettingsRoute;
        return true;
      });
      if (onTop) return;
      unawaited(
        state.push<void>(
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: padSettingsRoute),
            builder: (_) => const app_settings.Settings(),
          ),
        ),
      );
    },
    onMainTab: (delta) {
      final t = tabs();
      final ctx = nav.currentContext;
      if (t == null || ctx == null) return false;
      final order = <MobileTab>[
        for (final d in DesignNav.destinations(AppDesign.of(ctx))) d.tab,
      ];
      if (order.isEmpty) return false;
      var i = order.indexOf(t.current);
      if (i < 0) i = 0;
      t.select(order[(i + delta) % order.length]);
      return true;
    },
    onTextField: PadKeyboard.open,
  );
}

WindowsPadSource? _windows;
AndroidPadSource? _android;

/// Starts listening for controllers. Safe to call more than once.
bool _started = false;

void startAppPad() {
  if (_started) return;
  _started = true;
  final pad = GamepadInput.instance;
  pad.defaults = appPadDefaults();
  if (kIsWeb) return;
  if (Platform.isWindows) {
    pad.acceptInput = DesktopWindow.instance.focused;
    DesktopWindow.instance.focused.addListener(() {
      if (!DesktopWindow.instance.focused.value) pad.releaseAll();
    });
    _windows ??= WindowsPadSource(pad);
    unawaited(_windows!.start());
  } else if (Platform.isAndroid) {
    _android ??= AndroidPadSource(pad);
    unawaited(_android!.start());
  }
}
