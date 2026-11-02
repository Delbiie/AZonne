import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/desktop/experience/desktop_experience.dart';
import 'package:flixquest/gamepad/pad_core.dart';
import 'package:flixquest/gamepad/pad_tap.dart';
import 'package:flixquest/mobile/widgets/page_kit.dart';
import 'package:flixquest/design/app_design.dart';

void main() {
  setUp(() async {
    debugIsDesktopOverride = true;
    GamepadInput.instance.reset();
    SharedPreferences.setMockInitialValues({
      DesktopExperience.setupKey: true,
      DesktopExperience.modeKey: 'television'
    });
    await DesktopExperience.instance.load();
  });
  tearDown(() {
    debugIsDesktopOverride = null;
    GamepadInput.instance.reset();
  });
  testWidgets('Windows gesture actions take keyboard focus without a gamepad',
      (t) async {
    var taps = 0;
    await t.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Center(
                child: PadGestureDetector(
                    onTap: () => taps++,
                    child: const Padding(
                        padding: EdgeInsets.all(20),
                        child: Text('Remote action')))))));
    expect(GamepadInput.instance.present, isFalse);
    await t.sendKeyEvent(LogicalKeyboardKey.tab);
    await t.pump();
    await t.sendKeyEvent(LogicalKeyboardKey.enter);
    await t.pump();
    expect(taps, 1);
    final box = t.widget<DecoratedBox>(find
        .descendant(
            of: find.byType(PadGestureDetector),
            matching: find.byType(DecoratedBox))
        .first);
    expect((box.decoration as BoxDecoration).border, isNotNull);
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pump();
    expect(taps, 2);
  });
  for (final design in AppDesign.presets) {
    testWidgets('${design.id}: TV segments accept remote keys without gamepad',
        (t) async {
      var chosen = 0;
      await t.pumpWidget(MaterialApp(
          home: DesignScope(
              design: design,
              child: DesktopExperienceScope(
                  child: Scaffold(
                      body: StatefulBuilder(
                          builder: (context, set) => SegmentSwitch<int>(
                                  segments: const [
                                    Segment(0, 'Installed'),
                                    Segment(1, 'Discover')
                                  ],
                                  selected: chosen,
                                  onChanged: (value) =>
                                      set(() => chosen = value))))))));
      expect(t.getSize(find.byType(SegmentSwitch<int>)).height, 72);
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.sendKeyEvent(LogicalKeyboardKey.select);
      await t.pumpAndSettle();
      expect(chosen, 1);
      expect(t.takeException(), isNull);
    });
  }
}
