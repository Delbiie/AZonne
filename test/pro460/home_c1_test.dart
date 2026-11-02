import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('every design puts Continue Watching first, right under the hero', () {
    for (final d in AppDesign.presets) {
      final json = DesignPresets.addonJson(d);
      if (json == null) continue; // classic: built-in order, CW under hero
      final home = ((json['layout'] as Map)['home'] as List).cast<String>();
      final cw = home.indexOf('continue_watching');
      expect(cw, isNonNegative, reason: d.id);
      final before = home.sublist(0, cw);
      expect(before.every((id) => id == 'hero'), isTrue,
          reason: '${d.id}: $home');
    }
  });
}
