// 4.7.9/4.8.0: the hero carousel turns with the pad's left/right and the
// focus follows onto the new card; Back leaves no trap.
import 'package:flixquest/gamepad/pad_core.dart';
import 'package:flixquest/gamepad/pad_nav.dart';
import 'package:flutter_test/flutter_test.dart';

import '../pro479/pad_harness.dart';

Object? _heroId() =>
    focused?.context?.findAncestorWidgetOfExactType<PadPage>()?.id;

void main() {
  setUpAll(padSetUpAll);
  tearDown(padTearDown);
  for (final d in ['classic', 'netflix', 'prime', 'apple', 'disney']) {
    testWidgets('hero pager turns: $d', (t) async {
      await pumpShell(t, design: d);
      await tap(t, PadButton.down);
      for (var i = 0; i < 4 && _heroId() == null; i++) {
        await tap(t, PadButton.down);
      }
      final first = _heroId();
      expect(first, isNotNull, reason: '$d: a hero card has focus');
      Object? now = first;
      for (var i = 0; i < 6 && now == first; i++) {
        await tap(t, PadButton.right);
        await t.pump(const Duration(milliseconds: 900));
        now = _heroId();
      }
      expect(now, isNotNull, reason: '$d: focus stays on the hero');
      expect(now, isNot(first), reason: '$d: right turned the card');
      // And back.
      Object? back = now;
      for (var i = 0; i < 6 && back == now; i++) {
        await tap(t, PadButton.left);
        await t.pump(const Duration(milliseconds: 900));
        back = _heroId();
      }
      expect(back, first, reason: '$d: left turned back');
      // Down leaves the hero for the rows; up comes back.
      await tap(t, PadButton.down);
      expect(_heroId(), isNull, reason: '$d: down leaves the hero');
      await tap(t, PadButton.up);
      expect(_heroId(), isNotNull, reason: '$d: up returns to the hero');
    }, variant: onWindows);
  }
}
