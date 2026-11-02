/// AZonne 4.5.0 item 4: the mini player.
///
/// Swiping down on the landscape full-screen video collapses the player
/// into a small floating window while the rest of the app can be browsed,
/// like YouTube. It is the same player (the same controller, nothing is
/// reloaded): the player's widget subtree is moved with a [GlobalKey] from
/// its route into an entry on top of the root navigator's overlay, and the
/// route is removed. Tapping the window moves it back into a new route and
/// full screen; dragging it snaps to the nearest corner; flinging it off the
/// side or the X closes it.
library;

import '../../gamepad/pad_tap.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../design/app_design.dart';
import '../../design/design_sheets.dart';

/// Hooks the player registers with its session.
class MiniPlayerHooks {
  const MiniPlayerHooks({
    this.onCollapsed,
    this.onExpanded,
    this.beforeClose,
    this.progress,
    this.playing,
    this.onPlayPause,
  });

  /// Now in the window (hide controls, leave full screen).
  final VoidCallback? onCollapsed;

  /// Back in a route (controls, full screen).
  final VoidCallback? onExpanded;

  /// Before the window closes for good (save the watch position).
  final Future<void> Function()? beforeClose;

  /// 0..1 for the progress line; null: none.
  final ValueListenable<double>? progress;
  final ValueListenable<bool>? playing;
  final VoidCallback? onPlayPause;
}

/// One player that can live in a route or in the window.
class MiniPlayerSession extends ChangeNotifier {
  MiniPlayerSession(this.child);

  final GlobalKey contentKey = GlobalKey(debugLabel: 'mini-player-content');

  /// The player subtree (latest widget from the route builder).
  Widget child;
  MiniPlayerHooks hooks = const MiniPlayerHooks();

  /// Where the content is built: a [_MiniPlayerSlotState] or the window.
  Object? _owner;
  bool get inWindow => _owner == _window;
  static final Object _window = Object();

  /// Hidden while the platform's picture in picture shows the video.
  bool _hidden = false;
  bool get hidden => _hidden;
  set hidden(bool v) {
    if (_hidden == v) return;
    _hidden = v;
    notifyListeners();
  }

  NavigatorState? _navigator;
  Route<Object?>? _route;
  OverlayEntry? _entry;
  bool _closed = false;
  bool get closed => _closed;

  /// A route to take the player back is pushed and not yet built (a second
  /// tap must not push another one).
  bool _expanding = false;

  void _own(Object owner) {
    if (_owner == owner) return;
    _owner = owner;
    notifyListeners();
  }
}

/// Collapses, expands and closes the (single) mini player.
class MiniPlayerController extends ChangeNotifier {
  MiniPlayerController._();
  static final MiniPlayerController instance = MiniPlayerController._();

  MiniPlayerSession? _active;

  /// The session in the window, if any.
  MiniPlayerSession? get active => _active;

  /// Moves [session] (its player route must be on top) into the window.
  Future<bool> collapse(MiniPlayerSession session) async {
    final route = session._route;
    final nav = session._navigator;
    if (session.inWindow || route == null || nav == null || !route.isActive) {
      return false;
    }
    // Another mini player goes first.
    final other = _active;
    if (other != null && other != session) await close(other);
    // Sheets and the full-screen route above the player close.
    if (!route.isCurrent) nav.popUntil((r) => r == route);
    final overlay = nav.overlay;
    if (overlay == null) return false;
    final entry =
        OverlayEntry(builder: (_) => MiniPlayerWindow(session: session));
    session._entry = entry;
    _active = session;
    overlay.insert(entry);
    session._own(MiniPlayerSession._window);
    session.hooks.onCollapsed?.call();
    notifyListeners();
    // The content left the route in this frame; the route goes next.
    await WidgetsBinding.instance.endOfFrame;
    if (route.isActive) nav.removeRoute(route);
    session._route = null;
    return true;
  }

  /// Moves the window's player back into a new route.
  Future<void> expand(MiniPlayerSession session) async {
    final nav = session._navigator;
    if (!session.inWindow ||
        nav == null ||
        session._closed ||
        session._expanding) {
      return;
    }
    session._expanding = true;
    final done = nav.push<Object?>(PageRouteBuilder<Object?>(
      pageBuilder: (_, __, ___) => MiniPlayerSlot._resume(session),
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
    ));
    // What the player's own exit hands back (saves the watch position).
    unawaited(done.then((v) async {
      if (v is Function) {
        try {
          await (v as dynamic)();
        } catch (_) {}
      }
    }));
  }

  void _expanded(MiniPlayerSession session) {
    session._expanding = false;
    session._entry?.remove();
    session._entry = null;
    if (_active == session) _active = null;
    session.hooks.onExpanded?.call();
    notifyListeners();
  }

  /// Closes the window (the player is disposed).
  Future<void> close([MiniPlayerSession? session]) async {
    final s = session ?? _active;
    if (s == null || s._closed || !s.inWindow || s._expanding) return;
    s._closed = true;
    try {
      await s.hooks.beforeClose?.call().timeout(const Duration(seconds: 3));
    } catch (_) {}
    s._entry?.remove();
    s._entry = null;
    s._owner = null;
    if (_active == s) _active = null;
    notifyListeners();
  }

  @visibleForTesting
  void resetForTest() {
    _active?._entry?.remove();
    _active = null;
  }
}

/// What the player sees: whether it is in the window, and its session.
class MiniPlayerScope extends InheritedWidget {
  const MiniPlayerScope({
    super.key,
    required this.session,
    required this.inWindow,
    required super.child,
  });

  final MiniPlayerSession session;
  final bool inWindow;

  static MiniPlayerScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MiniPlayerScope>();

  static bool isMini(BuildContext context) =>
      maybeOf(context)?.inWindow ?? false;

  @override
  bool updateShouldNotify(MiniPlayerScope old) =>
      old.inWindow != inWindow || old.session != session;
}

/// The player route's body: builds the player here unless it is in the
/// window.
class MiniPlayerSlot extends StatefulWidget {
  const MiniPlayerSlot({super.key, required Widget this.child})
      : _session = null;
  const MiniPlayerSlot._resume(MiniPlayerSession session)
      : _session = session,
        child = null;

  final Widget? child;
  final MiniPlayerSession? _session;

  @override
  State<MiniPlayerSlot> createState() => _MiniPlayerSlotState();
}

class _MiniPlayerSlotState extends State<MiniPlayerSlot> {
  late final MiniPlayerSession session;
  late final bool _resumed;

  @override
  void initState() {
    super.initState();
    _resumed = widget._session != null;
    session = widget._session ?? MiniPlayerSession(widget.child!);
    session.addListener(_changed);
    if (_resumed) {
      // Take the player from the window once this route is built (both
      // places rebuild in the same frame, so it moves without a restart).
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || session._closed) {
          session._expanding = false;
          return;
        }
        session._own(this);
        MiniPlayerController.instance._expanded(session);
      });
    } else {
      session._owner = this;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    session._navigator = Navigator.maybeOf(context);
    session._route = ModalRoute.of(context);
  }

  @override
  void didUpdateWidget(MiniPlayerSlot old) {
    super.didUpdateWidget(old);
    final c = widget.child;
    if (c != null) session.child = c;
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    session.removeListener(_changed);
    if (session._owner == this) session._owner = null;
    // Popped before it took the player: the window keeps it, and may be
    // tapped again.
    if (_resumed && session.inWindow) session._expanding = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (session._owner != this) {
      return const ColoredBox(color: Colors.black, child: SizedBox.expand());
    }
    return MiniPlayerScope(
      session: session,
      inWindow: false,
      child: KeyedSubtree(key: session.contentKey, child: session.child),
    );
  }
}

/// Corners the window snaps to.
enum MiniCorner { topLeft, topRight, bottomLeft, bottomRight }

/// The window's geometry: size, corner positions, where a drag ends.
@immutable
class MiniPlayerGeometry {
  const MiniPlayerGeometry(this.screen, this.insets);

  final Size screen;

  /// Safe area plus room for the app's navigation bar at the bottom.
  final EdgeInsets insets;
  static const margin = 12.0;

  bool get landscape => screen.width > screen.height;

  Size get size {
    final w = math.min(screen.width * (landscape ? .34 : .56), 360.0);
    return Size(w, w * 9 / 16);
  }

  Offset cornerOffset(MiniCorner c) {
    final s = size;
    final left = insets.left + margin;
    final right = screen.width - insets.right - margin - s.width;
    final top = insets.top + margin;
    final bottom = screen.height - insets.bottom - margin - s.height;
    return switch (c) {
      MiniCorner.topLeft => Offset(left, top),
      MiniCorner.topRight => Offset(right, top),
      MiniCorner.bottomLeft => Offset(left, bottom),
      MiniCorner.bottomRight => Offset(right, bottom),
    };
  }

  /// The corner nearest to where the window would glide to.
  MiniCorner snap(Offset topLeft, Offset velocity) {
    final s = size;
    final c = topLeft +
        Offset(s.width / 2, s.height / 2) +
        velocity * .12; // a short glide
    final right = c.dx > screen.width / 2;
    final bottom = c.dy > screen.height / 2;
    return bottom
        ? (right ? MiniCorner.bottomRight : MiniCorner.bottomLeft)
        : (right ? MiniCorner.topRight : MiniCorner.topLeft);
  }

  /// Swiped away: pushed well past a side, or flung sideways outward.
  bool dismisses(Offset topLeft, Offset velocity) {
    final s = size;
    final offLeft = -topLeft.dx;
    final offRight = topLeft.dx + s.width - screen.width;
    if (offLeft > s.width * .35 || offRight > s.width * .35) return true;
    final vx = velocity.dx;
    if (vx.abs() < 1400 || vx.abs() < velocity.dy.abs() * 1.5) return false;
    final atRight = topLeft.dx + s.width / 2 > screen.width / 2;
    return atRight ? vx > 0 : vx < 0;
  }
}

/// The look of the window per design.
@immutable
class MiniPlayerLook {
  const MiniPlayerLook(
      {required this.radius,
      required this.accent,
      required this.frame,
      required this.border});
  final double radius;
  final Color accent;
  final Color frame;
  final Color? border;

  static MiniPlayerLook of(BuildContext context) {
    final sheet = SheetLook.of(context);
    return switch (AppDesign.of(context).kind) {
      DesignKind.netflix => const MiniPlayerLook(
          radius: 4,
          accent: Color(0xFFE50914),
          frame: Color(0xFF141414),
          border: null),
      DesignKind.prime => MiniPlayerLook(
          radius: 8,
          accent: sheet.accent,
          frame: const Color(0xFF1B2530),
          border: null),
      DesignKind.apple => const MiniPlayerLook(
          radius: 14,
          accent: Colors.white,
          frame: Color(0xFF1C1C1E),
          border: Color(0x33FFFFFF)),
      DesignKind.disney => const MiniPlayerLook(
          radius: 10,
          accent: Color(0xFF0072D2),
          frame: Color(0xFF0E1A3A),
          border: Color(0x4D5B8CFF)),
      DesignKind.classic => MiniPlayerLook(
          radius: 12,
          accent: Theme.of(context).colorScheme.primary,
          frame: const Color(0xFF15171B),
          border: null),
    };
  }
}

/// The floating window.
class MiniPlayerWindow extends StatefulWidget {
  const MiniPlayerWindow({super.key, required this.session});
  final MiniPlayerSession session;

  @override
  State<MiniPlayerWindow> createState() => _MiniPlayerWindowState();
}

class _MiniPlayerWindowState extends State<MiniPlayerWindow> {
  MiniCorner corner = MiniCorner.bottomRight;
  Offset? drag;
  bool leaving = false;
  Offset leaveTo = Offset.zero;
  Size? _screen;

  MiniPlayerSession get session => widget.session;

  @override
  void initState() {
    super.initState();
    session.addListener(_changed);
  }

  @override
  void dispose() {
    session.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  MiniPlayerGeometry _geometry(BuildContext context, Size screen) {
    final mq = MediaQuery.of(context);
    final pad = mq.padding;
    return MiniPlayerGeometry(
      screen,
      EdgeInsets.only(
        left: pad.left,
        right: pad.right,
        top: pad.top,
        // Above the app's bottom navigation in portrait.
        bottom: pad.bottom + (screen.width > screen.height ? 0 : 84),
      ),
    );
  }

  void _end(MiniPlayerGeometry g, Offset velocity) {
    final at = drag ?? g.cornerOffset(corner);
    if (g.dismisses(at, velocity)) {
      final right = at.dx + g.size.width / 2 > g.screen.width / 2;
      setState(() {
        leaving = true;
        leaveTo =
            Offset(right ? g.screen.width + 24 : -g.size.width - 24, at.dy);
        drag = null;
      });
      Future<void>.delayed(const Duration(milliseconds: 200), () {
        unawaited(MiniPlayerController.instance.close(session));
      });
      return;
    }
    setState(() {
      corner = g.snap(at, velocity);
      drag = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final inWindow = session.inWindow;
    return LayoutBuilder(builder: (context, box) {
      final g = _geometry(context, box.biggest);
      // 4.7.7: while the window is resized the mini player stays glued to
      // its corner instead of gliding after it.
      final resized = _screen != null && _screen != box.biggest;
      _screen = box.biggest;
      final s = g.size;
      final at = leaving ? leaveTo : (drag ?? g.cornerOffset(corner));
      final look = MiniPlayerLook.of(context);
      final content = inWindow
          ? MiniPlayerScope(
              session: session,
              inWindow: true,
              child:
                  KeyedSubtree(key: session.contentKey, child: session.child),
            )
          : const SizedBox.expand();
      return Stack(children: <Widget>[
        AnimatedPositioned(
          duration: drag != null || resized
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          left: at.dx,
          top: at.dy,
          width: s.width,
          height: s.height,
          child: Visibility(
            visible: !session.hidden,
            maintainState: true,
            maintainAnimation: true,
            maintainSize: true,
            // Swiped away: no tap may bring it back while it slides out.
            child: IgnorePointer(
              ignoring: leaving,
              child: PadGestureDetector(
                key: const ValueKey<String>('mini-player'),
                behavior: HitTestBehavior.opaque,
                onTap: () =>
                    unawaited(MiniPlayerController.instance.expand(session)),
                onPanStart: (_) => setState(() => drag = at),
                onPanUpdate: (d) =>
                    setState(() => drag = (drag ?? at) + d.delta),
                onPanEnd: (d) => _end(g, d.velocity.pixelsPerSecond),
                child: _Frame(
                  look: look,
                  session: session,
                  child: content,
                ),
              ),
            ),
          ),
        ),
      ]);
    });
  }
}

class _Frame extends StatelessWidget {
  const _Frame(
      {required this.look, required this.session, required this.child});
  final MiniPlayerLook look;
  final MiniPlayerSession session;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final hooks = session.hooks;
    final r = BorderRadius.circular(look.radius);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: r,
        boxShadow: const <BoxShadow>[
          BoxShadow(
              color: Color(0x73000000), blurRadius: 18, offset: Offset(0, 6)),
        ],
      ),
      child: Material(
        color: look.frame,
        shape: RoundedRectangleBorder(
          borderRadius: r,
          side: look.border == null
              ? BorderSide.none
              : BorderSide(color: look.border!, width: 1),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(fit: StackFit.expand, children: <Widget>[
          // The video only: the window takes every touch.
          IgnorePointer(child: ColoredBox(color: Colors.black, child: child)),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment(0, -.2),
                colors: <Color>[Color(0x99000000), Color(0x00000000)],
              ),
            ),
          ),
          if (hooks.onPlayPause != null)
            Positioned(
              left: 4,
              top: 4,
              child: _Button(
                key: const ValueKey<String>('mini-player-play'),
                onTap: hooks.onPlayPause!,
                child: hooks.playing == null
                    ? const Icon(Icons.pause_rounded, size: 20)
                    : ValueListenableBuilder<bool>(
                        valueListenable: hooks.playing!,
                        builder: (_, p, __) => Icon(
                            p ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            size: 20),
                      ),
              ),
            ),
          Positioned(
            right: 4,
            top: 4,
            child: _Button(
              key: const ValueKey<String>('mini-player-close'),
              onTap: () =>
                  unawaited(MiniPlayerController.instance.close(session)),
              child: const Icon(Icons.close_rounded, size: 20),
            ),
          ),
          if (hooks.progress != null)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 3,
              child: ValueListenableBuilder<double>(
                valueListenable: hooks.progress!,
                builder: (_, v, __) => Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: v.clamp(0.0, 1.0),
                    heightFactor: 1,
                    child: ColoredBox(color: look.accent),
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

class _Button extends StatelessWidget {
  const _Button({super.key, required this.onTap, required this.child});
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => PadGestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 36,
          height: 36,
          child: Center(
            child: IconTheme(
              data: const IconThemeData(color: Colors.white),
              child: child,
            ),
          ),
        ),
      );
}
