import 'package:flutter/material.dart';

/// The app's root navigator, for code that runs outside the widget tree
/// (deep links, sign-out).
class AppNavigator {
  const AppNavigator._();

  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();
}
