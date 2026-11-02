import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/widgets.dart';

import '../provider/settings_provider.dart';
import '../settings/settings_migration.dart';

Completer<void>? _running;
String? _wanted;

/// Switches the app language at once, without a restart.
///
/// Root cause of the 4.4.x "sometimes stays English/German" bug, fixed here:
/// * the two string sources flipped at different moments: `tx()` (pro
///   strings) switched synchronously with the setting, `tr()` only after
///   easy_localization had loaded the new file asynchronously, so frames
///   in between and anything rebuilt in that window were mixed;
/// * the "rebuild everything" pass was a post-frame callback, which does
///   not schedule a frame: when nothing else was dirty it waited for the
///   next touch, so screens on the stack, the nav bar and open sheets kept
///   the old text;
/// * two quick taps ran two `setLocale` calls at once; the slower load
///   could win and leave the strings of the first choice;
/// * easy_localization saved its own copy of the locale and preferred it
///   over the app setting on the next start.
///
/// Now switches run one after another (latest wins), the `tr()` strings are
/// loaded first, then both sources flip in the same frame, and the full
/// rebuild runs on a frame scheduled for it.
Future<void> switchAppLanguage(
    BuildContext context, SettingsProvider settings, String code,
    {bool updateSettings = true}) async {
  _wanted = code;
  final setLocale = EasyLocalization.of(context)?.setLocale;
  while (_running != null) {
    await _running!.future;
  }
  if (_wanted != code) return; // a newer choice follows
  final running = _running = Completer<void>();
  try {
    // The `tr()` strings first, then both sources flip together.
    if (setLocale != null) await setLocale(Locale(code));
    if (updateSettings) {
      settings.appLanguage = code;
      SettingsMigration440.syncSubtitleLanguage(settings);
    }
  } finally {
    _running = null;
    running.complete();
  }
  await _refresh();
}

/// Rebuilds everything on frames scheduled for it.
Future<void> _refresh() async {
  final binding = WidgetsBinding.instance;
  binding.scheduleFrame();
  await binding.endOfFrame; // MaterialApp + Localizations took the locale
  rebuildAllElements();
  binding.scheduleFrame();
  await binding.endOfFrame;
}

/// Marks the whole element tree dirty, including routes below the top one,
/// offstage pages and open sheets/dialogs.
void rebuildAllElements() {
  final root = WidgetsBinding.instance.rootElement;
  if (root == null) return;
  void mark(Element e) {
    e.markNeedsBuild();
    e.visitChildren(mark);
  }

  root.visitChildren(mark);
}
