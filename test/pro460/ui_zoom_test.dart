// 4.6.0: the PC interface grows with the window (Auto) or a fixed size.
import 'package:flixquest/desktop/ui_zoom.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('auto factor: 100 % to 1600 px, 120 % at 1920, 135 % at 1440p, 200 % on 4K', () {
    expect(UiZoom.factorFor(const Size(1280, 800), 0), 1.0);
    expect(UiZoom.factorFor(const Size(1920, 1080), 0), closeTo(1.2, .001));
    // 4.7.7: a 4K monitor at 100 % Windows scaling gets 200 %.
    expect(UiZoom.factorFor(const Size(3840, 2160), 0), 2.0);
    expect(UiZoom.factorFor(const Size(2560, 1440), 0), 1.35);
    // A fixed size never squeezes the layout under 960 px.
    expect(UiZoom.factorFor(const Size(1280, 800), 1.5), closeTo(1.33, .001));
  });

  test('4.7.7: auto follows the monitor, not the window being dragged', () {
    const display = Size(2560, 1440);
    final seen = <double>{
      for (var w = 1400.0; w <= 2560; w += 37)
        UiZoom.factorFor(Size(w, 900), 0, display),
    };
    // One factor while the window is dragged wider: it reflows, no zoom.
    expect(seen, <double>{1.35});
    // Half of a 1920 monitor: the layout stays at least 960 px wide.
    expect(UiZoom.factorFor(const Size(960, 1040), 0, const Size(1920, 1080)),
        1.0);
    // Unknown monitor (zero): the window decides, as before.
    expect(UiZoom.factorFor(const Size(1920, 1080), 0, Size.zero),
        closeTo(1.2, .001));
  });

  test('Ctrl +/-/0 steps the size', () {
    const w = Size(1920, 1080);
    expect(UiZoom.step(w, 0, LogicalKeyboardKey.equal), closeTo(1.3, .001));
    expect(UiZoom.step(w, 1.3, LogicalKeyboardKey.minus), closeTo(1.2, .001));
    expect(UiZoom.step(w, 1.0, LogicalKeyboardKey.minus), 1.0);
    expect(UiZoom.step(w, 1.3, LogicalKeyboardKey.digit0), 0);
  });

  testWidgets('lays out at window / factor and taps still land', (t) async {
    t.view.physicalSize = const Size(1920, 1080);
    t.view.devicePixelRatio = 1;
    t.view.display.size = const Size(1920, 1080);
    t.view.display.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(t.view.display.reset);
    Size? seen;
    var taps = 0;
    await t.pumpWidget(MaterialApp(
      builder: (c, child) => UiZoom(enabled: true, child: child!),
      home: Builder(builder: (c) {
        seen = MediaQuery.sizeOf(c);
        return Align(
          alignment: Alignment.bottomRight,
          child: SizedBox(
              width: 100,
              height: 50,
              child:
                  TextButton(onPressed: () => taps++, child: const Text('x'))),
        );
      }),
    ));
    expect(seen!.width, closeTo(1600, .5));
    expect(seen!.height, closeTo(900, .5));
    // The button's bottom-right corner is the window's.
    await t.tapAt(const Offset(1920 - 30, 1080 - 20));
    expect(taps, 1);
  });

  testWidgets('4.7.7: the tree survives the factor crossing 100 %', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.display.size = const Size(1920, 1080);
    t.view.display.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    addTearDown(t.view.display.reset);
    final field = GlobalKey<_CounterState>();
    t.view.physicalSize = const Size(1920, 1080);
    await t.pumpWidget(MaterialApp(
      builder: (c, child) => UiZoom(enabled: true, child: child!),
      home: _Counter(key: field),
    ));
    field.currentState!.n = 7;
    final state = field.currentState;
    for (final w in <double>[900, 1100, 960, 1920, 800]) {
      t.view.physicalSize = Size(w, 700);
      await t.pump();
      expect(field.currentState, same(state), reason: 'width $w');
      expect(t.takeException(), isNull);
    }
    expect(field.currentState!.n, 7);
  });
}

class _Counter extends StatefulWidget {
  const _Counter({super.key});
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int n = 0;
  @override
  Widget build(BuildContext context) => Text('$n');
}
