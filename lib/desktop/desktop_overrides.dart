// Start-up switches for the PC build, used by the screenshot/smoke scripts
// (and handy for support): FQ_DESIGN=<classic|netflix|prime|apple|disney>
// turns that design on before the first frame, the same way Settings ▸
// Layout & design does.
import 'dart:io';

import '../addons/addon_store.dart';
import '../addons/ui/design_picker.dart';
import '../design/app_design.dart';
import 'platform.dart';

Future<void> applyDesktopOverrides(AddonStore store,
    {Map<String, String>? environment}) async {
  if (!isDesktop) return;
  final env = environment ?? Platform.environment;
  final id = env['FQ_DESIGN']?.trim().toLowerCase();
  if (id == null || id.isEmpty) return;
  for (final d in AppDesign.presets) {
    if (d.id == id) {
      await chooseDesign(d, store: store);
      return;
    }
  }
}
