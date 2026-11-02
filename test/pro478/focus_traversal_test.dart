// 4.7.8: controller focus traversal — no dead ends, focus visible, scrolling
// follows focus, dialogs capture focus, focus survives a resize.
import 'package:flixquest/gamepad/pad_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

GamepadInput get pad => GamepadInput.instance;

String? focusedLabel() {
  final ctx = FocusManager.instance.primaryFocus?.context;
  if (ctx == null) return null;
  String? label;
  ctx.visitAncestorElements((e) {
    final w = e.widget;
    if (w is KeyedSubtree && w.key is ValueKey<String>) {
      label = (w.key! as ValueKey<String>).value;
      return false;
    }
    return true;
  });
  return label;
}

Widget card(String id, {double w = 160, double h = 100}) => KeyedSubtree(
      key: ValueKey<String>(id),
      child: SizedBox(
        width: w,
        height: h,
        child: InkWell(onTap: () {}, child: Text(id)),
      ),
    );

/// Like the home screen: a vertical list of horizontal rows of cards.
Widget home({int rows = 30, int cards = 20, Key? listKey}) => MaterialApp(
      home: Scaffold(
        body: ListView.builder(
          key: listKey,
          itemCount: rows,
          itemBuilder: (_, r) => SizedBox(
            height: 140,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              itemCount: cards,
              itemBuilder: (_, c) => Padding(
                  padding: const EdgeInsets.all(8), child: card('r$r c$c')),
            ),
          ),
        ),
      ),
    );

Future<void> press(WidgetTester t, PadButton b, {int times = 1}) async {
  for (var i = 0; i < times; i++) {
    pad.press(b);
    pad.release(b);
    await t.pump();
    await t.pump(const Duration(milliseconds: 50));
  }
  await t.pumpAndSettle();
}

bool onScreen(WidgetTester t) {
  final ctx = FocusManager.instance.primaryFocus!.context!;
  final box = ctx.findRenderObject()! as RenderBox;
  final r = box.localToGlobal(Offset.zero) & box.size;
  final screen = Offset.zero & t.view.physicalSize / t.view.devicePixelRatio;
  return screen.contains(r.topLeft) &&
      screen.contains(r.bottomRight - const Offset(1, 1));
}

void main() {
  setUp(() {
    pad.reset();
    pad.setControllers(const <String>['DualSense Wireless Controller']);
  });
  tearDown(() => pad.reset());

  testWidgets('nothing focused: the D-pad focuses the first item', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(home());
    await press(t, PadButton.down);
    expect(focusedLabel(), isNotNull);
  });

  testWidgets(
      'down through 30 rows and right through 20 cards: no dead end, '
      'always on screen', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(home());
    await press(t, PadButton.down);
    expect(focusedLabel(), 'r0 c0');
    for (var r = 1; r < 30; r++) {
      await press(t, PadButton.down);
      expect(focusedLabel(), startsWith('r$r '), reason: 'row $r');
      expect(onScreen(t), isTrue, reason: 'row $r visible');
    }
    for (var c = 1; c < 20; c++) {
      await press(t, PadButton.right);
      expect(focusedLabel(), endsWith(' c$c'), reason: 'card $c');
      expect(onScreen(t), isTrue, reason: 'card $c visible');
    }
    for (var r = 28; r >= 0; r--) {
      await press(t, PadButton.up);
      expect(focusedLabel(), startsWith('r$r '), reason: 'back up to row $r');
      expect(onScreen(t), isTrue);
    }
  });

  testWidgets('a held D-pad (fast repeat) never loses focus', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(home());
    await press(t, PadButton.down);
    pad.press(PadButton.down);
    for (var i = 0; i < 100; i++) {
      await t.pump(const Duration(milliseconds: 16));
    }
    pad.release(PadButton.down);
    await t.pumpAndSettle();
    expect(focusedLabel(), startsWith('r'));
    expect(onScreen(t), isTrue);
    final row = int.parse(focusedLabel()!.split(' ').first.substring(1));
    expect(row, greaterThan(10));
  });

  testWidgets('focus survives a resize that removes the focused card',
      (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    var cards = 20;
    late StateSetter set;
    await t.pumpWidget(StatefulBuilder(builder: (_, s) {
      set = s;
      return home(cards: cards);
    }));
    await press(t, PadButton.down);
    await press(t, PadButton.right, times: 5);
    expect(focusedLabel(), 'r0 c5');
    // A narrower window shows fewer cards: the focused one goes away.
    t.view.physicalSize = const Size(800, 500);
    set(() => cards = 3);
    await t.pumpAndSettle();
    await press(t, PadButton.down);
    expect(focusedLabel(), isNotNull, reason: 'the D-pad still finds focus');
    expect(onScreen(t), isTrue);
  });

  testWidgets('a dialog captures focus; Circle returns it', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final nav = GlobalKey<NavigatorState>();
    pad.defaults = PadDefaults(navigator: nav);
    await t.pumpWidget(MaterialApp(
      navigatorKey: nav,
      home: Scaffold(
        body: Column(children: <Widget>[
          KeyedSubtree(
            key: const ValueKey<String>('open'),
            child: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showDialog<void>(
                  context: ctx,
                  builder: (_) => AlertDialog(
                    content: const Text('?'),
                    actions: <Widget>[
                      KeyedSubtree(
                          key: const ValueKey<String>('no'),
                          child: TextButton(
                              onPressed: () {}, child: const Text('No'))),
                      KeyedSubtree(
                          key: const ValueKey<String>('yes'),
                          child: TextButton(
                              onPressed: () {}, child: const Text('Yes'))),
                    ],
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
          card('below'),
        ]),
      ),
    ));
    await press(t, PadButton.down);
    expect(focusedLabel(), 'open');
    await press(t, PadButton.cross);
    expect(find.byType(AlertDialog), findsOneWidget);
    await press(t, PadButton.down);
    expect(focusedLabel(), anyOf('no', 'yes'));
    for (final b in <PadButton>[
      PadButton.right,
      PadButton.down,
      PadButton.left,
      PadButton.up,
      PadButton.right
    ]) {
      await press(t, b);
      expect(focusedLabel(), anyOf('no', 'yes'), reason: 'stays in the dialog');
    }
    await press(t, PadButton.circle);
    expect(find.byType(AlertDialog), findsNothing);
    expect(focusedLabel(), 'open');
  });

  testWidgets(
      'a tall block without anything focusable is not a dead end; '
      'the page scrolls on to the next item and back', (t) async {
    t.view.physicalSize = const Size(1280, 720);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final list = ScrollController();
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListView(controller: list, children: <Widget>[
          card('top'),
          const SizedBox(height: 2000, child: Text('a long overview')),
          card('after'),
          const SizedBox(height: 1500, child: Text('trailing text')),
        ]),
      ),
    ));
    await press(t, PadButton.down);
    expect(focusedLabel(), 'top');
    var presses = 0;
    while (focusedLabel() != 'after' && presses < 10) {
      await press(t, PadButton.down);
      presses++;
    }
    expect(focusedLabel(), 'after', reason: 'reached after $presses presses');
    expect(presses, lessThanOrEqualTo(5));
    expect(onScreen(t), isTrue);
    // Past the last item, the D-pad still scrolls the trailing text into view.
    final before = list.offset;
    await press(t, PadButton.down);
    expect(list.offset, greaterThan(before));
    await press(t, PadButton.down, times: 4);
    expect(list.offset, list.position.maxScrollExtent);
    // And back up: the first visible item takes focus again, then 'top'.
    presses = 0;
    while (focusedLabel() != 'top' && presses < 15) {
      await press(t, PadButton.up);
      presses++;
      if (focusedLabel() != null) expect(onScreen(t), isTrue);
    }
    expect(focusedLabel(), 'top');
    expect(onScreen(t), isTrue);
  });
}
