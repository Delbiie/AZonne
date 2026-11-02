// 4.4.1 overflow pass: no word may be split across two lines (a label too
// narrow for a long German word wraps inside it, "Speicheror|t").
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart' show AppBar, Text;
import 'package:flutter_test/flutter_test.dart';

/// Words split over two lines in the visible text, as "word (text)".
List<String> brokenWords(WidgetTester tester) {
  final out = <String>[];
  void visit(RenderObject o) {
    if (o is RenderParagraph && o.attached && o.hasSize && o.size.width > 0) {
      final text = o.text.toPlainText(includeSemanticsLabels: false);
      for (final m in RegExp(r'[^\s\u00AD\uFFFC/\-–—·]{4,}').allMatches(text)) {
        final boxes = o.getBoxesForSelection(
            TextSelection(baseOffset: m.start, extentOffset: m.end));
        final lines = boxes.map((b) => b.top.round()).toSet();
        if (lines.length > 1) out.add('${m.group(0)} ($text)');
      }
    }
    o.visitChildren(visit);
  }

  visit(tester.binding.rootElement!.renderObject!);
  return out;
}

void expectNoBrokenWords(WidgetTester tester, String where) =>
    expect(brokenWords(tester), isEmpty, reason: '$where: words split');

/// Nothing below the first page bar (AppBar, including the ones PageAppBar
/// and SliverAppBar build) starts under it: unscrolled body text must begin
/// at or below the bar's bottom edge.
void expectClearOfBar(WidgetTester tester, String where) {
  final bars = find.byType(AppBar);
  if (bars.evaluate().isEmpty) return;
  final barEls = bars.evaluate().toSet();
  final bottom = tester.getRect(bars.first).bottom;
  for (final e in find.byType(Text).evaluate()) {
    var inBar = false;
    e.visitAncestorElements((a) {
      if (barEls.contains(a)) inBar = true;
      return !inBar;
    });
    if (inBar) continue;
    final r = tester.getRect(find.byElementPredicate((x) => x == e));
    if (r.isEmpty || r.bottom <= bottom) continue; // scrolled away
    expect(r.top, greaterThanOrEqualTo(bottom - 0.5),
        reason: '$where: "${(e.widget as Text).data}" under the page bar');
  }
}

/// The part of [o] actually painted on screen: clipped by every ancestor
/// (scroll viewports, tab pages, clips), or null if hidden (offstage, zero
/// opacity, an IndexedStack child not shown, or clipped away).
Rect? paintedRect(RenderObject o, Rect screen) {
  var rect = MatrixUtils.transformRect(
      o.getTransformTo(null), Offset.zero & (o as RenderBox).size);
  RenderObject child = o;
  for (var p = o.parent; p != null; child = p, p = p.parent) {
    if (p is RenderOffstage && p.offstage) return null;
    if (p is RenderOpacity && p.opacity == 0) return null;
    if (p is RenderAnimatedOpacity && p.opacity.value == 0) return null;
    if (p is RenderIndexedStack) {
      final kids = <RenderObject>[];
      p.visitChildren(kids.add);
      if (p.index != null && kids.indexOf(child) != p.index) return null;
    }
    final clip = p.describeApproximatePaintClip(child);
    if (clip != null) {
      final r = MatrixUtils.transformRect(child.getTransformTo(null), clip);
      if (!rect.overlaps(r)) return null;
      rect = rect.intersect(r);
    }
  }
  if (!rect.overlaps(screen)) return null;
  return rect.intersect(screen);
}

bool _isLayering(RenderObject o) =>
    o is RenderStack ||
    o is RenderCustomMultiChildLayoutBox ||
    o.runtimeType.toString().contains('Theater') ||
    o.runtimeType.toString().contains('Overlay');

/// No two painted, non-empty labels collide (a long German label running
/// into its neighbour). Labels nested in one another, and deliberate
/// layering (a Stack, the Scaffold's floating parts, overlays: a sticky
/// button over a scrolling list) are not collisions.
void expectNoOverlappingText(WidgetTester tester, String where) {
  final view = tester.view.physicalSize / tester.view.devicePixelRatio;
  final screen = Offset.zero & view;
  final boxes = <(String, Rect, RenderParagraph)>[];
  void visit(RenderObject o) {
    if (o is RenderParagraph && o.attached && o.hasSize && o.size.width > 1) {
      final text = o.text
          .toPlainText(includeSemanticsLabels: false)
          .replaceAll('\uFFFC', '')
          .trim();
      if (text.isNotEmpty) {
        final rect = paintedRect(o, screen);
        if (rect != null && !rect.isEmpty) boxes.add((text, rect, o));
      }
    }
    o.visitChildren(visit);
  }

  List<RenderObject> chain(RenderObject o) {
    final out = <RenderObject>[];
    for (RenderObject? p = o; p != null; p = p.parent) {
      out.add(p);
    }
    return out;
  }

  visit(tester.binding.rootElement!.renderObject!);
  final hits = <String>[];
  for (var i = 0; i < boxes.length; i++) {
    for (var j = i + 1; j < boxes.length; j++) {
      final a = boxes[i].$2.deflate(1), b = boxes[j].$2.deflate(1);
      if (!a.overlaps(b)) continue;
      final ca = chain(boxes[i].$3);
      final cb = chain(boxes[j].$3).toSet();
      final lca = ca.firstWhere(cb.contains);
      if (_isLayering(lca)) continue;
      hits.add('"${boxes[i].$1}" x "${boxes[j].$1}"');
    }
  }
  expect(hits, isEmpty, reason: '$where: labels overlap');
}
