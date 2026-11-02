// AZonne desktop (Windows x64, Linux as the dev/test proxy).
import 'dart:io';

import 'package:flutter/foundation.dart';

/// Overrides for tests (widget tests run on the host, which is desktop).
@visibleForTesting
bool? debugIsDesktopOverride;

/// True on Windows and Linux desktop builds. Android TV and phones are false.
/// Under `flutter test` (which runs on the Linux host) it is false unless a
/// test sets [debugIsDesktopOverride], so the Android behaviour stays the
/// default in the existing suite.
bool get isDesktop {
  final o = debugIsDesktopOverride;
  if (o != null) return o;
  if (kIsWeb) return false;
  if (_underTest) return false;
  return Platform.isWindows || Platform.isLinux || Platform.isMacOS;
}

final bool _underTest =
    !kIsWeb && Platform.environment['FLUTTER_TEST'] == 'true';

bool get isWindowsDesktop => !kIsWeb && Platform.isWindows;

/// Where the executable lives (the portable folder on Windows).
String get executableDir => File(Platform.resolvedExecutable).parent.path;

/// The path dart:ffi should open for a bundled native library [base]
/// ("fqtorrent" -> libfqtorrent.so on Android/Linux, fqtorrent.dll next to
/// the exe on Windows). Linux desktop bundles keep libraries in lib/.
String nativeLibraryPath(String base) {
  if (kIsWeb) return base;
  if (Platform.isWindows) {
    final local = File('$executableDir\\$base.dll');
    return local.existsSync() ? local.path : '$base.dll';
  }
  if (Platform.isLinux) {
    final bundled = File('$executableDir/lib/lib$base.so');
    if (bundled.existsSync()) return bundled.path;
  }
  return 'lib$base.so';
}
