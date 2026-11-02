import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import '../desktop/experience/desktop_experience.dart';

import '../desktop/platform.dart';
import '../l10n/tx.dart';
import 'pad_core.dart';
import 'pad_nav.dart';

/// Above every screen while a controller is in use: a ring around whatever
/// has focus (in the design's primary colour, so it shows in every design),
/// a legend of what the buttons do here, and a note when a controller
/// connects or goes away. A mouse or a touch hides the ring and legend.
class GamepadOverlay extends StatefulWidget {
  const GamepadOverlay({required this.child, this.input, super.key});
  final Widget child;
  final GamepadInput? input;

  @override
  State<GamepadOverlay> createState() => _GamepadOverlayState();
}

class _GamepadOverlayState extends State<GamepadOverlay> {
  GamepadInput get _input => widget.input ?? GamepadInput.instance;
  Offset? _lastHover;
  final GlobalKey<_PadFocusRingState> _ring = GlobalKey<_PadFocusRingState>();

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_remoteKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_remoteKey);
    super.dispose();
  }

  KeyEventResult _remoteKey(KeyEvent event) {
    if (!isDesktop || !DesktopExperience.instance.isTv || event is KeyUpEvent)
      return KeyEventResult.ignored;
    final key = event.logicalKey;
    final node = FocusManager.instance.primaryFocus;
    final editing = node != null && PadDefaults.editableFor(node) != null;
    // TV remotes often identify as ordinary HID keyboards on Windows.
    // Only the virtual keyboard consumes arrows globally; normal text entry
    // and all other focused widgets retain their own editing/navigation keys.
    if (!_input.keyboardOpen &&
        !(editing &&
            (key == LogicalKeyboardKey.enter ||
                key == LogicalKeyboardKey.select)))
      return KeyEventResult.ignored;
    final button = switch (key) {
      LogicalKeyboardKey.arrowUp => PadButton.up,
      LogicalKeyboardKey.arrowDown => PadButton.down,
      LogicalKeyboardKey.arrowLeft => PadButton.left,
      LogicalKeyboardKey.arrowRight => PadButton.right,
      LogicalKeyboardKey.enter || LogicalKeyboardKey.select => PadButton.cross,
      LogicalKeyboardKey.escape ||
      LogicalKeyboardKey.browserBack =>
        PadButton.circle,
      _ => null,
    };
    return button != null &&
            _input.dispatch(PadEvent(button, repeat: event is KeyRepeatEvent))
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  void _pointer(PointerEvent e) {
    if (e is PointerHoverEvent) {
      final last = _lastHover;
      _lastHover = e.position;
      if (last == null || (e.position - last).distance < 6) return;
    }
    _input.pointerUsed();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _pointer,
      onPointerHover: _pointer,
      onPointerSignal: (e) => e is PointerScrollEvent ? _pointer(e) : null,
      child: Stack(
        fit: StackFit.passthrough,
        children: <Widget>[
          NotificationListener<ScrollNotification>(
            onNotification: (n) {
              _ring.currentState?.moved(n);
              return false;
            },
            // 4.7.9: on desktop the arrow keys take the pad's path.
            child: isDesktop
                ? Actions(actions: <Type, Action<Intent>>{
                    DirectionalFocusIntent: PadDirectionalFocusAction(),
                  }, child: widget.child)
                : widget.child,
          ),
          Positioned.fill(
              child: IgnorePointer(
                  child: PadFocusRing(key: _ring, input: _input))),
          Positioned(
            left: 0,
            right: 0,
            bottom: 12,
            child: IgnorePointer(child: PadLegend(input: _input)),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: 12,
            child: IgnorePointer(child: _PadToast(input: _input)),
          ),
        ],
      ),
    );
  }
}

/// The ring around the focused item.
class PadFocusRing extends StatefulWidget {
  const PadFocusRing({required this.input, super.key});
  final GamepadInput input;

  @override
  State<PadFocusRing> createState() => _PadFocusRingState();
}

class _PadFocusRingState extends State<PadFocusRing>
    with WidgetsBindingObserver {
  Rect? _rect;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    widget.input.active.addListener(_schedule);
    FocusManager.instance.addListener(_schedule);
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  @override
  void dispose() {
    widget.input.active.removeListener(_schedule);
    FocusManager.instance.removeListener(_schedule);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() => _schedule();

  /// The page under the ring scrolled.
  void moved([ScrollNotification? n]) {
    if (!widget.input.active.value) return;
    // 4.7.9 desktop: follow the scroll in the same frame (the notification
    // comes before layout), then measure exactly after it.
    if (isDesktop && n is ScrollUpdateNotification && _rect != null) {
      final d = n.scrollDelta;
      if (d != null && d != 0) _follow(n, d);
    }
    _schedule();
  }

  void _follow(ScrollUpdateNotification n, double delta) {
    final node = FocusManager.instance.primaryFocus;
    final ctx = node?.context;
    final s = Scrollable.maybeOf(n.context!);
    if (ctx == null || s == null) return;
    var x = Scrollable.maybeOf(ctx);
    while (x != null && x != s) {
      x = Scrollable.maybeOf(x.context);
    }
    if (x == null) return;
    final me = context.findRenderObject();
    final sb = s.context.findRenderObject();
    if (me is! RenderBox || sb is! RenderBox || !me.hasSize || !sb.attached) {
      return;
    }
    final v = switch (s.axisDirection) {
      AxisDirection.down => Offset(0, -delta),
      AxisDirection.up => Offset(0, delta),
      AxisDirection.right => Offset(-delta, 0),
      AxisDirection.left => Offset(delta, 0),
    };
    final m = sb.getTransformTo(me);
    final o = MatrixUtils.transformPoint(m, v) -
        MatrixUtils.transformPoint(m, Offset.zero);
    setState(() => _rect = _rect!.shift(o));
  }

  /// The visible part of the screen for the focused item (its scroll
  /// viewports minus a header over them), in the ring's space.
  Rect? _clip;

  int _framesLeft = 0;

  /// Measures again for the next few frames: after focus moves, the page
  /// scrolls it into view and cards grow a little.
  void _schedule() {
    _framesLeft = 24;
    if (_scheduled || !mounted) return;
    _scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback(_tick);
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _tick(Duration _) {
    _scheduled = false;
    if (!mounted) return;
    final r = _measure();
    if (r != _rect) setState(() => _rect = r);
    if (--_framesLeft > 0 && widget.input.active.value) {
      _scheduled = true;
      SchedulerBinding.instance.addPostFrameCallback(_tick);
      SchedulerBinding.instance.scheduleFrame();
    }
  }

  Rect? _measure() {
    if (!widget.input.active.value) return null;
    final node = FocusManager.instance.primaryFocus;
    if (node == null || node is FocusScopeNode || node.context == null) {
      return null;
    }
    final me = context.findRenderObject();
    if (me is! RenderBox || !me.hasSize) return null;
    final ro = node.context!.findRenderObject();
    if (ro is! RenderBox || !ro.attached || !ro.hasSize) return null;
    final global = node.rect;
    if (global.isEmpty) return null;
    final topLeft = me.globalToLocal(global.topLeft);
    final bottomRight = me.globalToLocal(global.bottomRight);
    final rect = Rect.fromPoints(topLeft, bottomRight);
    final size = me.size;
    // A whole page holding focus is not an item.
    if (rect.width * rect.height > size.width * size.height * .7) return null;
    if (!rect.overlaps(Offset.zero & size)) return null;
    if (isDesktop) {
      _clip = _visibleArea(node.context!, me, size);
      final c = _clip!;
      if (c.width <= 0 || c.height <= 0 || !c.overlaps(rect)) return null;
    }
    return rect;
  }

  Rect _visibleArea(BuildContext ctx, RenderBox me, Size size) {
    var clip = Offset.zero & size;
    var s = Scrollable.maybeOf(ctx);
    while (s != null) {
      final ro = s.context.findRenderObject();
      if (ro is RenderBox && ro.attached && ro.hasSize) {
        var vp = MatrixUtils.transformRect(
            ro.getTransformTo(me), Offset.zero & ro.size);
        if (s.axisDirection == AxisDirection.down && !_inHeader(ctx)) {
          final ob = PadNav.obscuredBottom(s);
          final top = me.globalToLocal(Offset(0, ob)).dy;
          if (top > vp.top) {
            vp = Rect.fromLTRB(
                vp.left, math.min(top, vp.bottom), vp.right, vp.bottom);
          }
        }
        clip = clip.intersect(vp);
      }
      s = Scrollable.maybeOf(s.context);
    }
    return clip;
  }

  static bool _inHeader(BuildContext ctx) {
    var hit = false;
    ctx.visitAncestorElements((e) {
      if (e.widget is PadObscure || e.widget is SliverPersistentHeader) {
        hit = true;
        return false;
      }
      return true;
    });
    return hit;
  }

  @override
  Widget build(BuildContext context) {
    final rect = _rect;
    if (rect == null) return const SizedBox.expand();
    final color = Theme.of(context).colorScheme.primary;
    final r = rect.inflate(4);
    if (isDesktop) return _desktopRing(rect, r, color);
    return Stack(children: <Widget>[
      AnimatedPositioned(
        key: const ValueKey('pad-ring'),
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
        left: r.left,
        top: r.top,
        width: r.width,
        height: r.height,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius:
                BorderRadius.circular(math.min(16, r.shortestSide / 2)),
            border: Border.all(color: color, width: 3),
            boxShadow: <BoxShadow>[
              BoxShadow(color: color.withValues(alpha: .45), blurRadius: 14),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(
                    math.max(0, math.min(13, r.shortestSide / 2 - 3))),
                border: Border.all(
                    color: Colors.white.withValues(alpha: .7), width: 1),
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}

extension on _PadFocusRingState {
  /// 4.7.9 desktop: no slide animation (it lagged behind the item), and
  /// cut where the item leaves its list or slides under a header.
  Widget _desktopRing(Rect item, Rect r, Color color) {
    final c = _clip ?? Rect.largest;
    const pad = 7.0;
    final clip = Rect.fromLTRB(
      item.left >= c.left ? r.left - pad : c.left,
      item.top >= c.top ? r.top - pad - 14 : c.top,
      item.right <= c.right ? r.right + pad : c.right,
      item.bottom <= c.bottom ? r.bottom + pad + 14 : c.bottom,
    );
    if (clip.width <= 0 || clip.height <= 0) return const SizedBox.expand();
    return Stack(children: <Widget>[
      Positioned.fromRect(
        rect: clip,
        child: ClipRect(
          child: Stack(clipBehavior: Clip.none, children: <Widget>[
            Positioned(
              key: const ValueKey('pad-ring'),
              left: r.left - clip.left,
              top: r.top - clip.top,
              width: r.width,
              height: r.height,
              child: _ringBox(r, color),
            ),
          ]),
        ),
      ),
    ]);
  }
}

Widget _ringBox(Rect r, Color color) => DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(math.min(16, r.shortestSide / 2)),
        border: Border.all(color: color, width: 3),
        boxShadow: <BoxShadow>[
          BoxShadow(color: color.withValues(alpha: .45), blurRadius: 14),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(
                math.max(0, math.min(13, r.shortestSide / 2 - 3))),
            border:
                Border.all(color: Colors.white.withValues(alpha: .7), width: 1),
          ),
        ),
      ),
    );

/// What the buttons do on this screen (the top screen's own hints, or the
/// app-wide ones). Shows while the controller is in use, fades when idle.
class PadLegend extends StatefulWidget {
  const PadLegend({required this.input, super.key});
  final GamepadInput input;

  static List<PadHint> defaults() => <PadHint>[
        PadHint(PadButton.cross, tx('Select')),
        PadHint(PadButton.circle, tx('Back')),
        PadHint(PadButton.triangle, tx('Info')),
        PadHint(PadButton.square, tx('Search')),
        PadHint(PadButton.options, tx('Menu')),
      ];

  @override
  State<PadLegend> createState() => _PadLegendState();
}

class _PadLegendState extends State<PadLegend> {
  Timer? _idle;
  bool _awake = false;

  @override
  void initState() {
    super.initState();
    widget.input.presses.addListener(_wake);
    widget.input.active.addListener(_wake);
  }

  @override
  void dispose() {
    _idle?.cancel();
    widget.input.presses.removeListener(_wake);
    widget.input.active.removeListener(_wake);
    super.dispose();
  }

  void _wake() {
    if (!mounted) return;
    _idle?.cancel();
    final on = widget.input.active.value;
    if (on) {
      _idle = Timer(const Duration(seconds: 5), () {
        if (mounted) setState(() => _awake = false);
      });
    }
    setState(() => _awake = on);
  }

  @override
  Widget build(BuildContext context) {
    // The on-screen keyboard carries its own hints.
    final show =
        _awake && widget.input.active.value && !widget.input.keyboardOpen;
    final hints = show
        ? (widget.input.currentHints ?? PadLegend.defaults())
        : const <PadHint>[];
    return AnimatedOpacity(
      opacity: show ? 1 : 0,
      duration: const Duration(milliseconds: 220),
      child: show && hints.isNotEmpty
          ? Center(child: PadHintBar(hints: hints))
          : const SizedBox.shrink(),
    );
  }
}

/// A row of button glyphs with their labels.
class PadHintBar extends StatelessWidget {
  const PadHintBar({required this.hints, super.key});
  final List<PadHint> hints;

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: .72),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Wrap(
          spacing: 16,
          runSpacing: 6,
          alignment: WrapAlignment.center,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            for (final h in hints)
              Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                PadGlyph(h.button),
                const SizedBox(width: 6),
                Text(h.label,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
              ]),
          ],
        ),
      ),
    );
  }
}

/// A PlayStation button as drawn on the pad.
class PadGlyph extends StatelessWidget {
  const PadGlyph(this.button, {this.size = 22, super.key});
  final PadButton button;
  final double size;

  static String? label(PadButton b) => switch (b) {
        PadButton.l1 => 'L1',
        PadButton.r1 => 'R1',
        PadButton.l2 => 'L2',
        PadButton.r2 => 'R2',
        PadButton.l3 => 'L3',
        PadButton.r3 => 'R3',
        PadButton.options => '≡',
        PadButton.create => '⋰',
        PadButton.ps => 'PS',
        PadButton.touchpad => '▭',
        PadButton.up => '▲',
        PadButton.down => '▼',
        PadButton.left => '◀',
        PadButton.right => '▶',
        _ => null,
      };

  @override
  Widget build(BuildContext context) {
    final text = label(button);
    if (text != null) {
      return Container(
        height: size,
        constraints: BoxConstraints(minWidth: size),
        padding: const EdgeInsets.symmetric(horizontal: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: .16),
          borderRadius: BorderRadius.circular(size / 3),
        ),
        child: Text(text,
            style: TextStyle(
                color: Colors.white,
                fontSize: size * .48,
                fontWeight: FontWeight.w800)),
      );
    }
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _FacePainter(button)),
    );
  }
}

class _FacePainter extends CustomPainter {
  _FacePainter(this.button);
  final PadButton button;

  // The pad's own colours.
  static const Color _cross = Color(0xFF7CB2E8);
  static const Color _circle = Color(0xFFFF6672);
  static const Color _square = Color(0xFFE29BD5);
  static const Color _triangle = Color(0xFF40E2A0);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final rad = size.shortestSide / 2;
    canvas.drawCircle(
        c, rad, Paint()..color = Colors.white.withValues(alpha: .16));
    final s = rad * .42;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.6, rad * .16)
      ..strokeCap = StrokeCap.round;
    switch (button) {
      case PadButton.cross:
        p.color = _cross;
        canvas.drawLine(c + Offset(-s, -s), c + Offset(s, s), p);
        canvas.drawLine(c + Offset(s, -s), c + Offset(-s, s), p);
      case PadButton.circle:
        p.color = _circle;
        canvas.drawCircle(c, s * 1.05, p);
      case PadButton.square:
        p.color = _square;
        canvas.drawRect(Rect.fromCircle(center: c, radius: s * .9), p);
      case PadButton.triangle:
        p.color = _triangle;
        final path = Path()
          ..moveTo(c.dx, c.dy - s * 1.1)
          ..lineTo(c.dx + s * 1.05, c.dy + s * .7)
          ..lineTo(c.dx - s * 1.05, c.dy + s * .7)
          ..close();
        canvas.drawPath(path, p..strokeJoin = StrokeJoin.round);
      default:
        break;
    }
  }

  @override
  bool shouldRepaint(_FacePainter old) => old.button != button;
}

class _PadToast extends StatefulWidget {
  const _PadToast({required this.input});
  final GamepadInput input;

  @override
  State<_PadToast> createState() => _PadToastState();
}

class _PadToastState extends State<_PadToast> {
  PadNotice? _shown;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    widget.input.notice.addListener(_onNotice);
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.input.notice.removeListener(_onNotice);
    super.dispose();
  }

  void _onNotice() {
    final n = widget.input.notice.value;
    if (n == null || !mounted) return;
    _timer?.cancel();
    setState(() => _shown = n);
    _timer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _shown = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final n = _shown;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: n == null
          ? const SizedBox.shrink()
          : Center(
              key: ValueKey(n),
              child: Material(
                color: Colors.black.withValues(alpha: .8),
                borderRadius: BorderRadius.circular(20),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                    Icon(
                        n.connected
                            ? Icons.sports_esports_rounded
                            : Icons.videogame_asset_off_rounded,
                        color: Colors.white,
                        size: 20),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        n.connected
                            ? tx('{0} connected', [n.name])
                            : tx('{0} disconnected', [n.name]),
                        style: const TextStyle(
                            color: Colors.white, fontWeight: FontWeight.w600),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
    );
  }
}
