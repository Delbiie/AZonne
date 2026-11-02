// Start-up steps that only run on the desktop builds (Windows, Linux).
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';

import '../cloud/desktop_firebase.dart';
import '../local/local_services.dart';
import 'desktop_settings.dart';
import 'experience/desktop_experience.dart';
import 'desktop_window.dart';
import 'diag_log.dart';
import 'dpapi.dart';
import 'platform.dart';
import 'portable.dart';

/// Before Firebase and before anything reads preferences or databases.
Future<void> desktopPreInit({String appVersion = ''}) async {
  if (!isDesktop) return;
  final dirs = PortableDirs.resolve();
  if (dirs != null) installPortableDirs(dirs);
  // 4.7.9: Windows diagnostics log (resize / controller), see diag_log.dart.
  DiagLog.instance.start(version: appVersion);
  await installDesktopSqlite();
  MediaKit.ensureInitialized();
  if (!dotenv.isInitialized) {
    try {
      await dotenv.load(fileName: '.env');
    } catch (e) {
      debugPrint('[desktop] .env missing: $e');
    }
  }
  final support =
      dirs?.support ?? (await getApplicationSupportDirectory()).path;
  await installDesktopFirebase(
    dataDir: support,
    env: dotenv.isInitialized ? dotenv.env : const {},
    appVersion: appVersion,
    languageCode: Platform.localeName.split(RegExp('[_-]')).first,
    protect: Platform.isWindows ? dpapiProtect : null,
    unprotect: Platform.isWindows ? dpapiUnprotect : null,
  );
  await DesktopWindow.instance.init();
}

/// After Firebase.initializeApp(): the stored account is signed in again.
Future<void> desktopPostFirebase() async {
  if (!isDesktop) return;
  try {
    await restoreDesktopSession();
  } catch (e) {
    debugPrint('[desktop] session restore failed: $e');
  }
}

/// After preferences are loaded: PC-only settings.
Future<void> desktopPostInit() async {
  if (!isDesktop) return;
  await DesktopSettings.instance.load();
  await DesktopExperience.instance.load();
  // 4.8.0: local files library (load, rescan, background recognition).
  unawaited(LocalServices.start());
}
