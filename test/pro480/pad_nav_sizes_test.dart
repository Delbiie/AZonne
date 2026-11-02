// 4.7.9/4.8.0: the pad reaches the end of every home page and row at four
// window sizes (one zoomed), and the ring sits on the focused item.
import 'package:flixquest/gamepad/pad_core.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../pro479/pad_harness.dart';

class _Size {
  const _Size(this.name, this.size, {this.zoom});
  final String name;
  final Size size;
  final double? zoom;
}

const _sizes = <_Size>[
  _Size('800x500', Size(800, 500)),
  _Size('1280x720', Size(1280, 720)),
  _Size('1920x1080', Size(1920, 1080)),
  _Size('3840x2160 zoom 2', Size(3840, 2160), zoom: 2),
];

const _designs = <String>['classic', 'netflix', 'prime', 'apple', 'disney'];

ScrollPosition? _page() {
  final ctx = focused?.context;
  return ctx == null
      ? null
      : Scrollable.maybeOf(ctx, axis: Axis.vertical)?.position;
}

ScrollPosition? _row() {
  final ctx = focused?.context;
  return ctx == null
      ? null
      : Scrollable.maybeOf(ctx, axis: Axis.horizontal)?.position;
}

var _ringChecks = 0;

/// The ring is the focused rect grown by 4 logical px (times the zoom).
void _expectRing(WidgetTester t, String where) {
  final f = focusRect();
  final ring = ringRect(t);
  if (f == null || ring == null) return; // nothing drawn (off screen)
  _ringChecks++;
  final logical = t.view.physicalSize.width / t.view.devicePixelRatio;
  final zoom = logical / MediaQuery.sizeOf(focused!.context!).width;
  final want = f.inflate(4 * zoom);
  for (final (a, b, s) in [
    (ring.left, want.left, 'left'),
    (ring.top, want.top, 'top'),
    (ring.right, want.right, 'right'),
    (ring.bottom, want.bottom, 'bottom'),
  ]) {
    expect((a - b).abs(), lessThanOrEqualTo(2),
        reason: '$where: ring $s $a vs item $b ($ring vs $f)');
  }
}

/// Presses [b] until the focus and page stop changing (3 presses in a row).
Future<int> _until(WidgetTester t, PadButton b, String where,
    {int max = 90}) async {
  var still = 0;
  var presses = 0;
  String key() =>
      '${focused.hashCode} ${_page()?.pixels.round()} ${_row()?.pixels.round()}';
  var last = key();
  while (still < 3 && presses < max) {
    await tap(t, b);
    presses++;
    _expectRing(t, '$where ${b.name} $presses');
    final k = key();
    still = k == last ? still + 1 : 0;
    last = k;
  }
  return presses;
}

void main() {
  setUpAll(padSetUpAll);
  tearDown(padTearDown);
  for (final s in _sizes) {
    for (final d in _designs) {
      testWidgets('pad reaches every end: $d at ${s.name}', (t) async {
        _ringChecks = 0;
        await pumpShell(t, design: d, size: s.size, zoom: s.zoom);
        await tap(t, PadButton.down);
        expect(focused?.context, isNotNull, reason: 'first press focuses');

        // Down to the very last row.
        final downs = await _until(t, PadButton.down, '$d ${s.name}');
        expect(downs, lessThan(90), reason: 'down never settled');
        final page = _page();
        expect(page, isNotNull, reason: 'last item is in the page');
        expect(page!.pixels, closeTo(page.maxScrollExtent, 1),
            reason:
                '$d ${s.name}: page end ${page.pixels}/${page.maxScrollExtent}'
                ' at ${describeFocus()}');

        // Back up to the top.
        await _until(t, PadButton.up, '$d ${s.name} up');
        expect(_page()?.pixels ?? 0, closeTo(0, 1),
            reason: '$d ${s.name}: back at the top (${describeFocus()})');

        // The first long row: right to its last item.
        for (var i = 0; i < 6 && _row() == null; i++) {
          await tap(t, PadButton.down);
        }
        // Skip short rows (continue watching): find one that scrolls.
        for (var i = 0; i < 8 && (_row()?.maxScrollExtent ?? 0) < 100; i++) {
          await tap(t, PadButton.down);
        }
        final row = _row();
        expect(row, isNotNull, reason: '$d ${s.name}: a row is focused');
        // Right until the row ends (the focus may then go on to the row's
        // header actions, which is fine).
        Rect? last;
        String? lastKey;
        RenderBox? vp;
        var still = 0;
        for (var i = 0; i < 60 && still < 3; i++) {
          await tap(t, PadButton.right);
          _expectRing(t, '$d ${s.name} right $i');
          if (!identical(_row(), row)) break;
          final key = '${focused.hashCode} ${row!.pixels}';
          still = key == lastKey ? still + 1 : 0;
          lastKey = key;
          last = focusRect();
          vp = Scrollable.of(focused!.context!, axis: Axis.horizontal)
              .context
              .findRenderObject()! as RenderBox;
        }
        expect(row!.pixels, closeTo(row.maxScrollExtent, 1),
            reason:
                '$d ${s.name}: row end ${row.pixels}/${row.maxScrollExtent}');
        final vpRect = MatrixUtils.transformRect(
            vp!.getTransformTo(null), Offset.zero & vp.size);
        expect(last!.right, lessThanOrEqualTo(vpRect.right + 1),
            reason: '$d ${s.name}: last item fully shown');
        // And left all the way back to the sidebar or the row start.
        await _until(t, PadButton.left, '$d ${s.name} left');
        expect(_ringChecks, greaterThan(20), reason: 'the ring was drawn');
      }, variant: onWindows);
    }
  }
}
