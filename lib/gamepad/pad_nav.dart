// AZonne 4.7.9: desktop (Windows) controller / arrow-key navigation.
//
// Flutter's directional traversal (ReadingOrder + the same-scrollable
// filter and band fallback) can't reach rows that are not built yet, jumps
// diagonally, loops between the hero and the top bar and does not know
// about pinned or floating headers. PadNav replaces it on desktop only;
// Android keeps PadDefaults._moveOnce unchanged.
//
// The rules:
//  * up/down picks the nearest row in that direction (its items must lie
//    under the current item's band), then inside that row the remembered
//    item, else the visible item nearest by centre x. When nothing is built
//    that way, the page scrolls on and tries again until the real end.
//  * left/right stays in the current row (scrolling it, which builds lazy
//    items), then tries items beside it on the same line; no diagonals.
//  * the hero carousel is a [PadPager]: left/right turns its pages.
//  * every scrollable around the new focus reveals it, minus the part a
//    pinned header or a [PadObscure] overlay covers.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

/// Marks a widget that floats over the top of a vertical list (a header
/// drawn in a Stack over a CustomScrollView). Content under it counts as
/// hidden, and revealing keeps focused items below it.
class PadObscure extends StatefulWidget {
  const PadObscure({required this.child, super.key});
  final Widget child;

  @override
  State<PadObscure> createState() => _PadObscureState();
}

class _PadObscureState extends State<PadObscure> {
  static final Set<_PadObscureState> live = {};

  @override
  void initState() {
    super.initState();
    live.add(this);
  }

  @override
  void dispose() {
    live.remove(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// A carousel the pad pages with left/right. [onPage] turns by `step`
/// (+1 forward / -1 back in reading order) and returns false at an end that
/// does not wrap. [current] names the page now shown; the [PadPage] with
/// that id gets the focus after the turn.
class PadPager extends StatefulWidget {
  const PadPager(
      {required this.onPage,
      required this.current,
      required this.child,
      super.key});
  final bool Function(int step) onPage;
  final Object? Function() current;
  final Widget child;

  @override
  State<PadPager> createState() => PadPagerState();
}

class PadPagerState extends State<PadPager> {
  @override
  Widget build(BuildContext context) => widget.child;
}

/// One page of a [PadPager].
class PadPage extends StatelessWidget {
  const PadPage({required this.id, required this.child, super.key});
  final Object id;
  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}

/// The arrow keys on desktop: the same path as the pad's d-pad.
class PadDirectionalFocusAction extends Action<DirectionalFocusIntent> {
  @override
  void invoke(DirectionalFocusIntent intent) {
    final f = FocusManager.instance.primaryFocus;
    if (intent.ignoreTextFields && f?.context?.widget is EditableText) {
      return;
    }
    PadNav.instance.move(intent.direction, fromKeyboard: true);
  }
}

class _Cand {
  _Cand(this.node, this.rect, this.row, this.page, this.pager);
  final FocusNode node;
  final Rect rect; // global (root view) space
  final ScrollableState? row; // nearest horizontal scrollable
  final PadPage? page;
  final PadPagerState? pager;
}

class PadNav {
  PadNav._();
  static final PadNav instance = PadNav._();

  /// Remembered item per horizontal row.
  final Expando<FocusNode> _rowMemory = Expando('padRowMemory');
  bool _listening = false;
  DateTime? _busySince;

  /// The preferred column for up/down (like a text caret): kept while the
  /// focus passes through header actions so a row is re-entered where it
  /// was left.
  double? _stickyX;
  FocusNode? _stickyNode;

  /// Test hook: the duration of reveal / scroll animations.
  @visibleForTesting
  static Duration revealDuration = const Duration(milliseconds: 160);

  void _ensureListening() {
    if (_listening) return;
    _listening = true;
    FocusManager.instance.addListener(_remember);
  }

  void _remember() {
    final f = FocusManager.instance.primaryFocus;
    final ctx = f?.context;
    if (f == null || ctx == null || f is FocusScopeNode) return;
    final row = _rowOf(ctx);
    if (row != null) _rowMemory[row] = f;
  }

  @visibleForTesting
  void debugReset() {
    _busySince = null;
    _stickyX = null;
    _stickyNode = null;
  }

  /// Moves the focus one step. Returns true when the press was used.
  bool move(TraversalDirection dir, {bool fromKeyboard = false}) {
    _ensureListening();
    final busy = _busySince;
    if (busy != null) {
      if (DateTime.now().difference(busy) < const Duration(seconds: 2)) {
        return true; // a scroll-and-retry is running; drop the repeat
      }
      _busySince = null;
    }
    final focus = FocusManager.instance.primaryFocus;
    final ctx = focus?.context;
    // A focused widget with its own arrow handling (a slider, a custom
    // grid) keeps it.
    if (!fromKeyboard && ctx != null && ctx.mounted) {
      final a = Actions.maybeFind<DirectionalFocusIntent>(ctx);
      if (a != null &&
          a is! PadDirectionalFocusAction &&
          a.runtimeType != DirectionalFocusAction &&
          a.isEnabled(DirectionalFocusIntent(dir))) {
        Actions.invoke(ctx, DirectionalFocusIntent(dir));
        return true;
      }
    }
    final r = _step(dir);
    if (r == _Result.moved || r == _Result.end) return r == _Result.moved;
    // r == scroll: the page or row moved on; try again after the frame.
    _busySince = DateTime.now();
    unawaited(_retry(dir, 24));
    return true;
  }

  Future<void> _retry(TraversalDirection dir, int left) async {
    try {
      for (var i = 0; i < left; i++) {
        await SchedulerBinding.instance.endOfFrame;
        final r = _step(dir);
        if (r != _Result.scrolled) return;
      }
    } finally {
      _busySince = null;
    }
  }

  // ---------------------------------------------------------------------

  /// Test hook: traces each step.
  @visibleForTesting
  static void Function(String)? debugTrace;

  _Result _step(TraversalDirection dir) {
    final r = _step0(dir);
    debugTrace?.call('step $dir -> $r');
    return r;
  }

  _Result _step0(TraversalDirection dir) {
    final focus = FocusManager.instance.primaryFocus;
    final scope = _scopeFor(focus);
    if (scope == null) return _Result.end;
    final cands = _candidates(scope);
    final cur = (focus != null && focus is! FocusScopeNode)
        ? cands.where((c) => c.node == focus).firstOrNull
        : null;
    final curVisible = cur != null && _visibleFraction(cur) > 0.2;
    final others = cands.where((c) => c.node != focus).toList();
    debugTrace?.call('cands=${cands.length} cur=${cur?.rect} vis=$curVisible '
        'dir=${cur == null ? '-' : others.where((c) => _inDir(dir, cur.rect, c.rect)).map((c) => '${c.rect.top.round()}/${c.rect.left.round()}${c.row == cur.row ? 'R' : ''}').take(12).join(',')} row=${cur?.row == null ? null : _viewportRect(cur!.row!)} rowpx=${cur?.row?.position.pixels}/${cur?.row?.position.maxScrollExtent}');
    if (others.isEmpty && cur == null) return _Result.end;

    final vertical =
        dir == TraversalDirection.up || dir == TraversalDirection.down;
    if (!curVisible) {
      final start = _virtualStart(dir, cur, scope);
      if (start == null) return _Result.end;
      final pick = vertical
          ? _pickVertical(dir, start, null, others)
          : _pickHorizontal(dir, start, null, others);
      if (pick != null) return _focus(pick);
      if (cur != null) return _focus(cur);
      return _Result.end;
    }

    if (vertical) {
      final refX = (_stickyNode == cur.node && _stickyX != null)
          ? _stickyX!
          : cur.rect.center.dx;
      _Result go(_Cand c) {
        _stickyX = c.row != null ? c.rect.center.dx : refX;
        final r = _focus(c);
        _stickyNode = c.node;
        return r;
      }

      final own = _verticalScrollable(cur.node.context!);
      // Stay inside the current item's own page (never slip sideways into
      // a sidebar or rail while the page can still go on).
      final inPage = own == null
          ? others
          : others
              .where((c) => _hasAncestorScrollable(c.node.context!, own))
              .toList();
      final pick = _pickVertical(dir, cur.rect, cur, inPage, refX: refX);
      if (pick != null) return go(pick);
      final page = own ?? _firstVerticalScrollable(scope);
      if (page != null && _scrollOn(page, dir, .5)) {
        _stickyX = refX;
        _stickyNode = cur.node;
        return _Result.scrolled;
      }
      // The real end: anything further that way in the same page.
      final far = _pickAny(dir, cur, others, page);
      if (far != null) return go(far);
      // Then leave the page (top bar above it, footer below it).
      if (own != null) {
        final out = _pickVertical(dir, cur.rect, cur, others, refX: refX);
        if (out != null) return go(out);
      }
      return _Result.end;
    }

    // Left / right.
    final step = _forward(dir, cur.node.context!) ? 1 : -1;
    if (cur.pager != null && cur.page != null) {
      final same = others
          .where((c) =>
              c.pager == cur.pager &&
              c.page?.id == cur.page!.id &&
              _inDir(dir, cur.rect, c.rect) &&
              _overlapV(cur.rect, c.rect) > 0)
          .toList();
      if (same.isNotEmpty) return _focus(_nearest(dir, cur.rect, same));
      return _turn(cur, step);
    }
    final row = cur.row;
    if (row != null) {
      final inRow = others
          .where((c) => c.row == row && _inDir(dir, cur.rect, c.rect))
          .toList();
      if (inRow.isNotEmpty) return _focus(_nearest(dir, cur.rect, inRow));
      if (_scrollOn(row, dir, .8)) return _Result.scrolled;
    }
    final side = others
        .where((c) =>
            (row == null || c.row != row) &&
            _inDir(dir, cur.rect, c.rect) &&
            _overlapV(cur.rect, c.rect) >=
                0.3 * math.min(cur.rect.height, c.rect.height))
        .toList();
    if (side.isNotEmpty) return _focus(_nearest(dir, cur.rect, side));
    // At a row's end: its header actions ("See all", the row title) just
    // above it.
    if (row != null) {
      final vp = _viewportRect(row);
      if (vp != null) {
        final own = _verticalScrollable(cur.node.context!);
        final hdr = others
            .where((c) =>
                c.row == null &&
                (own == null || _hasAncestorScrollable(c.node.context!, own)) &&
                c.rect.bottom <= vp.top + 2 &&
                vp.top - c.rect.bottom < 120 &&
                c.rect.height < .5 * cur.rect.height &&
                (step > 0
                    ? c.rect.center.dx > vp.center.dx
                    : c.rect.center.dx < vp.center.dx))
            .toList();
        if (hdr.isNotEmpty) {
          hdr.sort((a, b) {
            final g =
                (vp.top - a.rect.bottom).compareTo(vp.top - b.rect.bottom);
            if (g.abs() > 0 && (a.rect.bottom - b.rect.bottom).abs() > 4) {
              return g;
            }
            return step > 0
                ? b.rect.right.compareTo(a.rect.right)
                : a.rect.left.compareTo(b.rect.left);
          });
          return _focus(hdr.first);
        }
      }
    }
    return _Result.end;
  }

  _Result _turn(_Cand cur, int step) {
    final pager = cur.pager!;
    final ordinal = _ordinalInPage(cur);
    if (!pager.mounted || !pager.widget.onPage(step)) return _Result.end;
    // Refocus the same button on the new page once it is built.
    var tries = 0;
    void again(Duration _) {
      if (!pager.mounted) return;
      final id = pager.widget.current();
      final scope = _scopeFor(cur.node) ?? _scopeFor(null);
      final cands = scope == null ? <_Cand>[] : _candidates(scope);
      final page = cands
          .where((c) => c.pager == pager && c.page?.id == id)
          .toList()
        ..sort(_readingOrder);
      if (page.isEmpty) {
        if (++tries < 30) {
          SchedulerBinding.instance.addPostFrameCallback(again);
          SchedulerBinding.instance.scheduleFrame();
        }
        return;
      }
      final pick = page[math.min(ordinal, page.length - 1)];
      if (pick.node != FocusManager.instance.primaryFocus) {
        pick.node.requestFocus();
      }
    }

    SchedulerBinding.instance.addPostFrameCallback(again);
    SchedulerBinding.instance.scheduleFrame();
    return _Result.moved;
  }

  int _ordinalInPage(_Cand cur) {
    final scope = _scopeFor(cur.node);
    if (scope == null) return 0;
    final same = _candidates(scope)
        .where((c) => c.pager == cur.pager && c.page?.id == cur.page?.id)
        .toList()
      ..sort(_readingOrder);
    final i = same.indexWhere((c) => c.node == cur.node);
    return i < 0 ? 0 : i;
  }

  static int _readingOrder(_Cand a, _Cand b) {
    final dy = a.rect.top - b.rect.top;
    if (dy.abs() > 4) return dy.sign.toInt();
    return a.rect.left.compareTo(b.rect.left);
  }

  _Result _focus(_Cand c) {
    if (c.node != FocusManager.instance.primaryFocus) c.node.requestFocus();
    reveal(c.node);
    return _Result.moved;
  }

  // ---------------------------------------------------------------------
  // Picking.

  _Cand? _pickVertical(
      TraversalDirection dir, Rect from, _Cand? cur, List<_Cand> others,
      {double? refX}) {
    final x = refX ?? from.center.dx;
    // The band below / above the current item: the width of its row's
    // viewport when it sits in a row, else its own width (stretched to the
    // preferred column).
    var band = from;
    final rowVp = cur?.row == null ? null : _viewportRect(cur!.row!);
    if (rowVp != null) {
      band = Rect.fromLTRB(rowVp.left, from.top, rowVp.right, from.bottom);
    } else if (refX != null) {
      band = Rect.fromLTRB(math.min(from.left, x - 1), from.top,
          math.max(from.right, x + 1), from.bottom);
    }
    var inDir = others.where((c) => _inDir(dir, from, c.rect)).toList();
    // From inside a header that floats over the list, items hidden under
    // that header are not "below" it.
    if (cur != null && dir == TraversalDirection.down) {
      final hdr = _obscurerOf(cur);
      if (hdr != null) {
        inDir = inDir
            .where((c) => _overlapArea(hdr, c.rect) < .5 * _area(c.rect))
            .toList();
        // A full-width hero is one destination even when its actions are on
        // the left. Down from Search/Downloads on the right must not skip it
        // and jump into a provider row much further below (notably Disney).
        final heroes = inDir.where((c) {
          final pager = c.pager;
          if (pager == null || c.page?.id != pager.widget.current())
            return false;
          final bounds = _boxRect(pager.context);
          return bounds != null &&
              bounds.bottom > hdr.bottom &&
              bounds.top <= hdr.bottom + 24 &&
              bounds.left <= x &&
              bounds.right >= x &&
              _visibleFraction(c) > .2;
        }).toList();
        if (heroes.isNotEmpty) return _nearest(dir, from, heroes);
      }
    }
    final under = inDir.where((c) => _overlapH(band, c.rect) > 0).toList();
    if (under.isEmpty) return null;
    under.sort((a, b) {
      final g = _gap(dir, from, a.rect).compareTo(_gap(dir, from, b.rect));
      if (g != 0) return g;
      return (a.rect.center.dx - x)
          .abs()
          .compareTo((b.rect.center.dx - x).abs());
    });
    var best = under.first;
    // Going down from a row: skip the next row's header actions ("See all",
    // a focusable title) and land in the row itself. Up still stops there.
    // Both ways: header actions are reached from the row's ends (left /
    // right), not by up / down.
    if (cur?.row != null && best.row == null) {
      final rowed = under.where((c) => c.row != null && c.row != cur!.row);
      final next = rowed.isEmpty
          ? null
          : rowed.reduce((a, b) =>
              _gap(dir, from, a.rect) <= _gap(dir, from, b.rect) ? a : b);
      final between = next == null
          ? double.infinity
          : (dir == TraversalDirection.down
              ? next.rect.top - best.rect.bottom
              : best.rect.top - next.rect.bottom);
      if (next != null &&
          between < 120 &&
          best.rect.height < .5 * next.rect.height) {
        best = next;
      }
    }
    final row = best.row;
    List<_Cand> line;
    if (row != null && row != cur?.row) {
      // The row's first line: a card's inner buttons sit below its top.
      line = inDir
          .where((c) =>
              c.row == row &&
              _overlapV(best.rect, c.rect) >=
                  .5 * math.min(best.rect.height, c.rect.height))
          .toList();
      if (line.isEmpty) line = [best];
      final mem = _rowMemory[row];
      if (mem != null) {
        final m = line.where((c) => c.node == mem).firstOrNull;
        if (m != null && _visibleIn(row, m.rect)) return m;
      }
      final vis = line.where((c) => _visibleIn(row, c.rect)).toList();
      if (vis.isNotEmpty) line = vis;
    } else {
      // The line: items whose near edge is level with the best one's (a
      // tall hero does not pull in everything beside it).
      double edge(Rect r) => dir == TraversalDirection.down ? r.top : r.bottom;
      line = under
          .where((c) =>
              _overlapV(best.rect, c.rect) >=
                  .5 * math.min(best.rect.height, c.rect.height) &&
              (edge(c.rect) - edge(best.rect)).abs() <=
                  .5 * math.min(best.rect.height, c.rect.height))
          .toList();
      if (line.isEmpty) line = [best];
    }
    // Nearest to the column: an item spanning it (a wide hero) is at 0.
    double off(Rect r) =>
        x < r.left ? r.left - x : (x > r.right ? x - r.right : 0);
    line.sort((a, b) {
      final o = off(a.rect).compareTo(off(b.rect));
      if (o != 0) return o;
      return (a.rect.center.dx - x)
          .abs()
          .compareTo((b.rect.center.dx - x).abs());
    });
    return line.first;
  }

  _Cand? _pickHorizontal(
      TraversalDirection dir, Rect from, _Cand? cur, List<_Cand> others) {
    final side = others
        .where((c) => _inDir(dir, from, c.rect) && _overlapV(from, c.rect) > 0)
        .toList();
    if (side.isEmpty) return null;
    return _nearest(dir, from, side);
  }

  _Cand? _pickAny(TraversalDirection dir, _Cand cur, List<_Cand> others,
      ScrollableState? page) {
    final pool = others.where((c) {
      if (!_inDir(dir, cur.rect, c.rect)) return false;
      if (page == null) return true;
      return _hasAncestorScrollable(c.node.context!, page);
    }).toList();
    if (pool.isEmpty) return null;
    return _nearest(dir, cur.rect, pool);
  }

  _Cand _nearest(TraversalDirection dir, Rect from, List<_Cand> l) {
    final vertical =
        dir == TraversalDirection.up || dir == TraversalDirection.down;
    l.sort((a, b) {
      final g = _gap(dir, from, a.rect).compareTo(_gap(dir, from, b.rect));
      if (g != 0) return g;
      double cross(Rect r) => vertical
          ? (r.center.dx - from.center.dx).abs()
          : (r.center.dy - from.center.dy).abs();
      return cross(a.rect).compareTo(cross(b.rect));
    });
    return l.first;
  }

  static bool _inDir(TraversalDirection dir, Rect from, Rect r) {
    switch (dir) {
      case TraversalDirection.down:
        return r.center.dy >
                from.center.dy + .25 * math.min(from.height, r.height) &&
            r.bottom > from.bottom - .5;
      case TraversalDirection.up:
        return r.center.dy <
                from.center.dy - .25 * math.min(from.height, r.height) &&
            r.top < from.top + .5;
      case TraversalDirection.right:
        return r.center.dx >
                from.center.dx + .25 * math.min(from.width, r.width) &&
            r.right > from.right - .5;
      case TraversalDirection.left:
        return r.center.dx <
                from.center.dx - .25 * math.min(from.width, r.width) &&
            r.left < from.left + .5;
    }
  }

  static double _gap(TraversalDirection dir, Rect from, Rect r) {
    switch (dir) {
      case TraversalDirection.down:
        return math.max(0, r.top - from.bottom);
      case TraversalDirection.up:
        return math.max(0, from.top - r.bottom);
      case TraversalDirection.right:
        return math.max(0, r.left - from.right);
      case TraversalDirection.left:
        return math.max(0, from.left - r.right);
    }
  }

  static double _overlapH(Rect a, Rect b) =>
      math.min(a.right, b.right) - math.max(a.left, b.left);
  static double _overlapV(Rect a, Rect b) =>
      math.min(a.bottom, b.bottom) - math.max(a.top, b.top);
  static double _area(Rect r) => math.max(0, r.width) * math.max(0, r.height);
  static double _overlapArea(Rect a, Rect b) {
    final i = a.intersect(b);
    if (i.width <= 0 || i.height <= 0) return 0;
    return i.width * i.height;
  }

  bool _forward(TraversalDirection dir, BuildContext ctx) {
    final rtl = Directionality.maybeOf(ctx) == TextDirection.rtl;
    final right = dir == TraversalDirection.right;
    return rtl ? !right : right;
  }

  /// When the focus is gone, off screen or covered: a line at the viewport
  /// edge opposite [dir], so the first visible item that way is picked.
  Rect? _virtualStart(
      TraversalDirection dir, _Cand? cur, FocusScopeNode scope) {
    ScrollableState? page;
    final cctx = cur?.node.context;
    if (cctx != null) page = _verticalScrollable(cctx);
    page ??= _firstVerticalScrollable(scope);
    Rect? vp = page == null ? null : _viewportRect(page);
    if (vp != null && page != null) {
      final top = _obscuredBottom(page, vp);
      if (top > vp.top && top < vp.bottom) {
        vp = Rect.fromLTRB(vp.left, top, vp.right, vp.bottom);
      }
    }
    vp ??= _rootRect(scope);
    if (vp == null) return null;
    const t = 1.0;
    switch (dir) {
      case TraversalDirection.down:
        return Rect.fromLTRB(vp.left, vp.top - t, vp.right, vp.top);
      case TraversalDirection.up:
        return Rect.fromLTRB(vp.left, vp.bottom, vp.right, vp.bottom + t);
      case TraversalDirection.right:
        return Rect.fromLTRB(vp.left - t, vp.top, vp.left, vp.bottom);
      case TraversalDirection.left:
        return Rect.fromLTRB(vp.right, vp.top, vp.right + t, vp.bottom);
    }
  }

  Rect? _rootRect(FocusScopeNode scope) {
    final ro = scope.context?.findRenderObject();
    if (ro is RenderBox && ro.hasSize && ro.attached) {
      return MatrixUtils.transformRect(
          ro.getTransformTo(null), Offset.zero & ro.size);
    }
    return null;
  }

  // ---------------------------------------------------------------------
  // Candidates.

  /// The top-most focus scope of the focused route: the sidebar and the
  /// page stay reachable, other routes (and the page under a dialog) not.
  FocusScopeNode? _scopeFor(FocusNode? focus) {
    final ctx = focus?.context;
    if (ctx == null || !ctx.mounted) return FocusManager.instance.rootScope;
    final route = ModalRoute.of(ctx);
    var scope = focus is FocusScopeNode ? focus : focus!.enclosingScope;
    while (scope != null) {
      final up = scope.enclosingScope;
      if (up == null) break;
      final uctx = up.context;
      if (uctx == null || !uctx.mounted) break;
      if (route != null && ModalRoute.of(uctx) != route) break;
      if (route == null && up == FocusManager.instance.rootScope) break;
      scope = up;
    }
    return scope;
  }

  List<_Cand> _candidates(FocusScopeNode scope) {
    final out = <_Cand>[];
    for (final n in scope.traversalDescendants) {
      if (n is FocusScopeNode) continue;
      if (!n.canRequestFocus || n.skipTraversal) continue;
      final ctx = n.context;
      if (ctx == null || !ctx.mounted) continue;
      final ro = ctx.findRenderObject();
      if (ro is! RenderBox || !ro.attached || !ro.hasSize) continue;
      if (ro.size.isEmpty) continue;
      if (!_painted(ctx, ro)) continue;
      final rect = n.rect;
      if (rect.isEmpty || !rect.isFinite) continue;
      final pg = ctx.findAncestorWidgetOfExactType<PadPage>();
      final pager =
          pg == null ? null : ctx.findAncestorStateOfType<PadPagerState>();
      out.add(_Cand(n, rect, _rowOf(ctx), pg, pager));
    }
    return out;
  }

  /// False for hidden tabs (Offstage / muted TickerMode).
  bool _painted(BuildContext ctx, RenderObject ro) {
    if (!TickerMode.getNotifier(ctx).value) return false;
    RenderObject? p = ro;
    while (p != null) {
      if (p is RenderOffstage && p.offstage) return false;
      if (p is RenderOpacity && p.opacity == 0) return false;
      p = p.parent;
    }
    return true;
  }

  // ---------------------------------------------------------------------
  // Scrollables and geometry.

  static ScrollableState? _rowOf(BuildContext ctx) {
    var s = Scrollable.maybeOf(ctx);
    while (s != null) {
      if (s.axisDirection == AxisDirection.left ||
          s.axisDirection == AxisDirection.right) {
        return s;
      }
      s = Scrollable.maybeOf(s.context);
    }
    return null;
  }

  static ScrollableState? _verticalScrollable(BuildContext ctx) {
    var s = Scrollable.maybeOf(ctx);
    ScrollableState? first;
    while (s != null) {
      if (s.axisDirection == AxisDirection.down ||
          s.axisDirection == AxisDirection.up) {
        first ??= s;
        final p = s.position;
        if (p.hasContentDimensions && p.maxScrollExtent > p.minScrollExtent) {
          return s;
        }
      }
      s = Scrollable.maybeOf(s.context);
    }
    return first;
  }

  static bool _hasAncestorScrollable(BuildContext ctx, ScrollableState s) {
    var x = Scrollable.maybeOf(ctx);
    while (x != null) {
      if (x == s) return true;
      x = Scrollable.maybeOf(x.context);
    }
    return false;
  }

  /// The largest vertical scrollable of [scope] that can scroll (the page).
  ScrollableState? _firstVerticalScrollable(FocusScopeNode scope) {
    final ctx = scope.context;
    if (ctx == null || !ctx.mounted) return null;
    ScrollableState? best;
    double bestArea = 0;
    void visit(Element e) {
      if (e is StatefulElement && e.state is ScrollableState) {
        final s = e.state as ScrollableState;
        if ((s.axisDirection == AxisDirection.down ||
                s.axisDirection == AxisDirection.up) &&
            _painted(e, e.renderObject ?? _dummy)) {
          final p = s.position;
          final vp = _viewportRect(s);
          if (vp != null &&
              p.hasContentDimensions &&
              p.maxScrollExtent > p.minScrollExtent &&
              _area(vp) > bestArea) {
            best = s;
            bestArea = _area(vp);
          }
        }
      }
      e.visitChildElements(visit);
    }

    (ctx as Element).visitChildElements(visit);
    return best;
  }

  static final RenderObject _dummy =
      RenderConstrainedBox(additionalConstraints: const BoxConstraints());

  static Rect? _viewportRect(ScrollableState s) {
    final ro = s.context.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize) return null;
    return MatrixUtils.transformRect(
        ro.getTransformTo(null), Offset.zero & ro.size);
  }

  bool _visibleIn(ScrollableState s, Rect r) {
    final vp = _viewportRect(s);
    if (vp == null) return true;
    final i = vp.intersect(r);
    return i.width > r.width * .5 && i.height > 0;
  }

  /// How much of [c] shows inside all its scroll viewports, minus covered
  /// header areas.
  double _visibleFraction(_Cand c) {
    final ctx = c.node.context;
    if (ctx == null) return 0;
    var vis = c.rect;
    var s = Scrollable.maybeOf(ctx);
    while (s != null) {
      final vp = _viewportRect(s);
      if (vp != null) {
        var v = vp;
        if (s.axisDirection == AxisDirection.down) {
          final top = _obscuredBottom(s, vp, except: ctx);
          if (top > v.top) {
            v = Rect.fromLTRB(
                v.left, math.min(top, v.bottom), v.right, v.bottom);
          }
        }
        vis = vis.intersect(v);
        if (vis.width <= 0 || vis.height <= 0) return 0;
      }
      s = Scrollable.maybeOf(s.context);
    }
    return _area(vis) / math.max(1, _area(c.rect));
  }

  /// The header (pinned sliver or [PadObscure]) [c] sits in, if any.
  Rect? _obscurerOf(_Cand c) {
    final ctx = c.node.context!;
    final st = ctx.findAncestorStateOfType<_PadObscureState>();
    if (st != null && _PadObscureState.live.contains(st)) {
      return _boxRect(st.context);
    }
    final ro = ctx.findRenderObject();
    RenderObject? p = ro;
    while (p != null) {
      if (p is RenderSliverPersistentHeader) {
        final ch = p.child;
        if (ch != null && ch.attached && ch.hasSize) {
          return MatrixUtils.transformRect(
              ch.getTransformTo(null), Offset.zero & ch.size);
        }
      }
      p = p.parent;
    }
    return null;
  }

  static Rect? _boxRect(BuildContext ctx) {
    if (!ctx.mounted) return null;
    final ro = ctx.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize) return null;
    return MatrixUtils.transformRect(
        ro.getTransformTo(null), Offset.zero & ro.size);
  }

  /// The global y below which the top of vertical scrollable [s] (global
  /// viewport [vp]) is not covered by a stuck pinned header or a
  /// [PadObscure]. Headers containing [except] are ignored.
  static double obscuredBottom(ScrollableState s) {
    final vp = _viewportRect(s);
    if (vp == null) return 0;
    return _obscuredBottom(s, vp);
  }

  static double _obscuredBottom(ScrollableState s, Rect vp,
      {BuildContext? except}) {
    var bottom = vp.top;
    final route = ModalRoute.of(s.context);
    for (final o in _PadObscureState.live) {
      if (!o.mounted) continue;
      if (route != null && ModalRoute.of(o.context) != route) continue;
      if (except != null && _isAncestor(o.context, except)) continue;
      final r = _boxRect(o.context);
      if (r == null || r.isEmpty) continue;
      if (_overlapH(r, vp) <= 0) continue;
      if (r.top <= vp.top + 2 && r.bottom > bottom) bottom = r.bottom;
    }
    final vpRo = _findViewport(s.context.findRenderObject());
    if (vpRo != null) {
      vpRo.visitChildren((child) {
        if (child is! RenderSliverPersistentHeader) return;
        final pinned = child is RenderSliverPinnedPersistentHeader ||
            child is RenderSliverFloatingPinnedPersistentHeader;
        if (!pinned) return;
        final g = child.geometry;
        if (g == null || g.paintExtent <= 0) return;
        if (child.constraints.scrollOffset <= 0) return; // not stuck yet
        final ch = child.child;
        if (ch == null || !ch.attached || !ch.hasSize) return;
        if (except != null) {
          final ero = except.findRenderObject();
          RenderObject? p = ero;
          while (p != null) {
            if (p == child) return;
            p = p.parent;
          }
        }
        final r = MatrixUtils.transformRect(
            ch.getTransformTo(null), Offset.zero & ch.size);
        if (r.bottom > bottom) bottom = r.bottom;
      });
    }
    return bottom;
  }

  static bool _isAncestor(BuildContext anc, BuildContext ctx) {
    if (anc == ctx) return true;
    var found = false;
    ctx.visitAncestorElements((e) {
      if (e == anc) {
        found = true;
        return false;
      }
      return true;
    });
    return found;
  }

  static RenderViewportBase? _findViewport(RenderObject? ro) {
    if (ro == null) return null;
    if (ro is RenderViewportBase) return ro;
    RenderViewportBase? out;
    var depth = 0;
    void visit(RenderObject c) {
      if (out != null || depth > 12) return;
      if (c is RenderViewportBase) {
        out = c;
        return;
      }
      depth++;
      c.visitChildren(visit);
      depth--;
    }

    ro.visitChildren(visit);
    return out;
  }

  /// Scrolls [s] one step towards [dir] when it can. Returns false at the
  /// end (or when [s] scrolls on the other axis).
  bool _scrollOn(ScrollableState s, TraversalDirection dir, double frac) {
    final ad = s.axisDirection;
    final vertical =
        dir == TraversalDirection.up || dir == TraversalDirection.down;
    if (vertical != (ad == AxisDirection.down || ad == AxisDirection.up)) {
      return false;
    }
    final p = s.position;
    if (!p.hasContentDimensions || !p.hasViewportDimension) return false;
    final towardsEnd = switch (dir) {
      TraversalDirection.down => ad == AxisDirection.down,
      TraversalDirection.up => ad == AxisDirection.up,
      TraversalDirection.right => ad == AxisDirection.right,
      TraversalDirection.left => ad == AxisDirection.left,
    };
    final to = (p.pixels + (towardsEnd ? 1 : -1) * p.viewportDimension * frac)
        .clamp(p.minScrollExtent, p.maxScrollExtent);
    if ((to - p.pixels).abs() < .5) return false;
    p.jumpTo(to.toDouble());
    return true;
  }

  // ---------------------------------------------------------------------
  // Reveal.

  /// Scrolls every scrollable around [node] so it shows with a margin,
  /// below any header that covers the top of the list.
  void reveal(FocusNode node, {Duration? duration}) {
    final ctx = node.context;
    if (ctx == null || !ctx.mounted) return;
    final item = ctx.findRenderObject();
    if (item is! RenderBox || !item.attached || !item.hasSize) return;
    final d = duration ?? revealDuration;
    var s = Scrollable.maybeOf(ctx);
    while (s != null) {
      _revealIn(s, item, ctx, d);
      s = Scrollable.maybeOf(s.context);
    }
  }

  void _revealIn(
      ScrollableState s, RenderBox item, BuildContext ctx, Duration d) {
    if (s.widget.controller is PageController) return; // pagers page
    final box = s.context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return;
    final p = s.position;
    if (!p.hasContentDimensions || !p.hasViewportDimension) return;
    final r = MatrixUtils.transformRect(
        item.getTransformTo(box), Offset.zero & item.size);
    final ad = s.axisDirection;
    final vertical = ad == AxisDirection.down || ad == AxisDirection.up;
    double lo, hi, a, b;
    if (vertical) {
      lo = 0;
      hi = box.size.height;
      if (ad == AxisDirection.down) {
        final vpG = MatrixUtils.transformRect(
            box.getTransformTo(null), Offset.zero & box.size);
        final ob = _obscuredBottom(s, vpG, except: ctx);
        if (ob > vpG.top) {
          lo = box.globalToLocal(Offset(vpG.left, ob)).dy.clamp(0, hi);
        }
      }
      a = r.top;
      b = r.bottom;
    } else {
      lo = 0;
      hi = box.size.width;
      a = r.left;
      b = r.right;
    }
    final extent = hi - lo;
    if (extent <= 0) return;
    final margin =
        vertical ? math.min(24.0, extent * .08) : math.min(48.0, extent * .08);
    double delta = 0;
    if (b - a > extent - 2 * margin) {
      delta = a - (lo + margin); // too big: align its start
    } else if (a < lo + margin) {
      delta = a - (lo + margin);
    } else if (b > hi - margin) {
      delta = b - (hi - margin);
    }
    if (delta.abs() < .5) return;
    // For reversed axes the offset grows the other way.
    if (ad == AxisDirection.up || ad == AxisDirection.left) delta = -delta;
    final to = (p.pixels + delta).clamp(p.minScrollExtent, p.maxScrollExtent);
    if ((to - p.pixels).abs() < .5) return;
    if (d == Duration.zero) {
      p.jumpTo(to.toDouble());
    } else {
      unawaited(
          p.animateTo(to.toDouble(), duration: d, curve: Curves.easeOutCubic));
    }
  }
}

enum _Result { moved, scrolled, end }
