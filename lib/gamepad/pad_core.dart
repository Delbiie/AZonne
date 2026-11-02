import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../desktop/platform.dart';
import 'pad_nav.dart';

/// The buttons of a PlayStation pad (DualSense / DUALSHOCK 4); other pads map
/// onto them by position (A = Cross, B = Circle, X = Square, Y = Triangle).
enum PadButton {
  up,
  down,
  left,
  right,
  cross,
  circle,
  square,
  triangle,
  l1,
  r1,
  l2,
  r2,
  l3,
  r3,
  options,
  create,
  ps,
  touchpad,
}

/// What a button does in the app.
enum PadAction {
  focusUp,
  focusDown,
  focusLeft,
  focusRight,
  select,
  back,
  info,
  search,
  previousTab,
  nextTab,
  seekBack,
  seekForward,
  menu,
  settings,
  home,
  playPause,
  miniPlayer,
  none,
}

/// The app's controller mapping. In the player, Square plays/pauses and R3
/// toggles the PC mini player.
const Map<PadButton, PadAction> padMapping = <PadButton, PadAction>{
  PadButton.up: PadAction.focusUp,
  PadButton.down: PadAction.focusDown,
  PadButton.left: PadAction.focusLeft,
  PadButton.right: PadAction.focusRight,
  PadButton.cross: PadAction.select,
  PadButton.circle: PadAction.back,
  PadButton.triangle: PadAction.info,
  PadButton.square: PadAction.search,
  PadButton.l1: PadAction.previousTab,
  PadButton.r1: PadAction.nextTab,
  PadButton.l2: PadAction.seekBack,
  PadButton.r2: PadAction.seekForward,
  PadButton.options: PadAction.menu,
  PadButton.create: PadAction.settings,
  PadButton.ps: PadAction.home,
  PadButton.touchpad: PadAction.playPause,
  PadButton.r3: PadAction.miniPlayer,
  PadButton.l3: PadAction.none,
};

/// Buttons that repeat while held.
const Set<PadButton> padRepeating = <PadButton>{
  PadButton.up,
  PadButton.down,
  PadButton.left,
  PadButton.right,
  PadButton.l2,
  PadButton.r2,
};

@immutable
class PadEvent {
  const PadEvent(this.button, {this.repeat = false});
  final PadButton button;
  final bool repeat;
  PadAction get action => padMapping[button] ?? PadAction.none;
  @override
  String toString() => 'PadEvent($button${repeat ? ', repeat' : ''})';
}

/// A button and what it does here, for the on-screen legend.
@immutable
class PadHint {
  const PadHint(this.button, this.label);
  final PadButton button;
  final String label;
}

/// Returns true when it handled the event.
typedef PadHandler = bool Function(PadEvent event);

/// A screen's own handling, asked before the app-wide defaults. Only the
/// handlers whose route is on top are asked; the newest first.
class PadRegistration {
  PadRegistration._(this.handler, this.context, this.hints, this.exclusive);
  final PadHandler handler;
  final BuildContext? context;
  final List<PadHint> Function()? hints;

  /// Takes every event, handled or not (the on-screen keyboard).
  final bool exclusive;

  bool get eligible {
    final c = context;
    if (c == null) return true;
    if (!c.mounted) return false;
    return ModalRoute.of(c)?.isCurrent ?? true;
  }
}

/// A controller that connected or went away.
@immutable
class PadNotice {
  const PadNotice(this.name, {required this.connected});
  final String name;
  final bool connected;
}

/// 4.7.9: the left stick as a D-pad. One direction at a time, with a
/// deadzone, hysteresis on the push (press past [press], release under
/// [keep]) and on the axis (a held direction keeps its axis until the
/// other one is clearly stronger), so a stick resting near a threshold or
/// a diagonal does not chatter. Repeat comes from [GamepadInput.press] like
/// the D-pad's, so a held stick and a held D-pad behave the same.
class StickGate {
  static const double press = .6;
  static const double keep = .35;
  static const double axisBias = 1.3;

  PadButton? _dir;
  PadButton? get held => _dir;

  /// The direction held for the stick at ([x], [y]) (-1..1, y down).
  PadButton? feed(double x, double y) {
    final ax = x.abs(), ay = y.abs();
    final bool horiz;
    final d = _dir;
    if (d == PadButton.left || d == PadButton.right) {
      horiz = !(ay > ax * axisBias);
    } else if (d == PadButton.up || d == PadButton.down) {
      horiz = ax > ay * axisBias;
    } else {
      horiz = ax >= ay;
    }
    final v = horiz ? x : y;
    final b = horiz
        ? (v > 0 ? PadButton.right : PadButton.left)
        : (v > 0 ? PadButton.down : PadButton.up);
    final threshold = b == d ? keep : press;
    if (v.abs() > threshold) {
      _dir = b;
    } else if (b == d || v.abs() <= keep) {
      _dir = null;
    }
    // Switching axis below the press threshold keeps the old direction
    // only while it is still past [keep] on its own axis.
    if (_dir != null && _dir != b) {
      final own = (_dir == PadButton.left || _dir == PadButton.right) ? x : y;
      final sign = (_dir == PadButton.right || _dir == PadButton.down) ? 1 : -1;
      if (own * sign <= keep) _dir = null;
    }
    return _dir;
  }

  void reset() => _dir = null;
}

/// Whether [b] is one of the four directions.
bool padIsDirection(PadButton b) =>
    b == PadButton.up ||
    b == PadButton.down ||
    b == PadButton.left ||
    b == PadButton.right;

/// The one controller layer for Windows (polled), Android (key events) and
/// tests: every source calls [press] / [release] / [stick].
class GamepadInput {
  GamepadInput._();
  static final GamepadInput instance = GamepadInput._();

  /// True while the controller was the last thing used: focus rings and the
  /// button legend show. A mouse or touch turns it off again.
  final ValueNotifier<bool> active = ValueNotifier<bool>(false);

  /// Names of the connected controllers.
  final ValueNotifier<List<String>> controllers =
      ValueNotifier<List<String>>(const <String>[]);

  /// New hardware connections only; startup inventory does not emit.
  final ValueNotifier<int> connections = ValueNotifier<int>(0);
  void connectedAfterStartup() => connections.value++;

  /// The last connect / disconnect, for the toast.
  final ValueNotifier<PadNotice?> notice = ValueNotifier<PadNotice?>(null);

  /// Bumped on every press; the legend uses it to wake up.
  final ValueNotifier<int> presses = ValueNotifier<int>(0);

  final List<PadRegistration> _handlers = <PadRegistration>[];

  /// The app-wide behaviour; replaced in tests.
  PadDefaults defaults = PadDefaults();

  /// Whether input is taken at all (Windows: only while the window has focus).
  ValueListenable<bool>? acceptInput;

  bool get present => controllers.value.isNotEmpty;

  PadRegistration register(PadHandler handler,
      {BuildContext? context,
      List<PadHint> Function()? hints,
      bool exclusive = false}) {
    final r = PadRegistration._(handler, context, hints, exclusive);
    _handlers.add(r);
    return r;
  }

  void unregister(PadRegistration? r) {
    if (r != null) _handlers.remove(r);
  }

  /// The hints of the handler that would get the next press.
  List<PadHint>? get currentHints {
    for (final r in _handlers.reversed) {
      if (r.eligible) return r.hints?.call();
    }
    return null;
  }

  bool get keyboardOpen => _handlers.any((r) => r.exclusive && r.eligible);

  // ---- presses ---------------------------------------------------------------

  final Map<PadButton, Timer> _repeat = <PadButton, Timer>{};

  /// 4.7.8: a held D-pad / stick / L2 / R2 repeats after [repeatDelay], first
  /// every [repeatEvery], then a little faster each time down to
  /// [repeatFastest], so long rows scroll by quickly without overshooting a
  /// short hold.
  static const Duration repeatDelay = Duration(milliseconds: 400);
  static const Duration repeatEvery = Duration(milliseconds: 120);
  static const Duration repeatFastest = Duration(milliseconds: 50);
  static const Duration repeatStep = Duration(milliseconds: 8);

  /// The gap before repeat number [n] (0 = the first one after the delay).
  static Duration repeatGap(int n) {
    final ms = repeatEvery.inMilliseconds - repeatStep.inMilliseconds * n;
    return Duration(
        milliseconds: ms < repeatFastest.inMilliseconds
            ? repeatFastest.inMilliseconds
            : ms);
  }

  /// A button went down. Held buttons in [padRepeating] repeat.
  bool press(PadButton button) {
    // In the background nothing starts (and nothing repeats later on).
    final accept = acceptInput;
    if (accept != null && !accept.value) return false;
    final handled = dispatch(PadEvent(button));
    if (padRepeating.contains(button)) {
      _repeat.remove(button)?.cancel();
      void next(Duration wait, int n) {
        _repeat[button] = Timer(wait, () {
          next(repeatGap(n), n + 1);
          dispatch(PadEvent(button, repeat: true));
        });
      }

      next(repeatDelay, 0);
    }
    return handled;
  }

  void release(PadButton button) => _repeat.remove(button)?.cancel();

  void releaseAll() {
    for (final t in _repeat.values) {
      t.cancel();
    }
    _repeat.clear();
    _stickTimer?.cancel();
    _stickTimer = null;
    _stickFrames = false;
    _stickLast = null;
    _stick = Offset.zero;
  }

  /// Sends one event through the handlers, then the defaults.
  bool dispatch(PadEvent event) {
    final accept = acceptInput;
    if (accept != null && !accept.value) return false;
    active.value = true;
    presses.value++;
    for (final r in List<PadRegistration>.of(_handlers).reversed) {
      if (!r.eligible) continue;
      if (r.handler(event) || r.exclusive) return true;
    }
    try {
      return defaults.handle(event);
    } catch (e) {
      debugPrint('[pad] $event: $e');
      return false;
    }
  }

  // ---- right stick -----------------------------------------------------------

  Offset _stick = Offset.zero;
  Timer? _stickTimer; // kept for reset(); the scroll runs on frames
  bool _stickFrames = false;
  Duration? _stickLast;
  static const double deadZone = 0.22;

  /// Scroll speed at full push, px/s.
  static const double stickSpeed = 1500;

  /// The right stick, -1..1 on each axis (y down). Scrolls while pushed,
  /// 4.7.9: once per frame by the time since the last frame, so the scroll
  /// is smooth at any frame rate.
  void stick(Offset value) {
    final accept = acceptInput;
    if (accept != null && !accept.value) value = Offset.zero;
    _stick = value.distance < deadZone ? Offset.zero : value;
    if (_stick == Offset.zero) {
      _stickFrames = false;
      _stickLast = null;
      return;
    }
    active.value = true;
    if (_stickFrames) return;
    _stickFrames = true;
    _stickLast = null;
    SchedulerBinding.instance.scheduleFrameCallback(_stickFrame);
    SchedulerBinding.instance.scheduleFrame();
  }

  void _stickFrame(Duration now) {
    if (!_stickFrames || _stick == Offset.zero) {
      _stickFrames = false;
      return;
    }
    final last = _stickLast;
    _stickLast = now;
    if (last != null) {
      final dt = ((now - last).inMicroseconds / 1e6).clamp(0.0, .05);
      final v =
          Offset(_curve(_stick.dx), _curve(_stick.dy)) * (stickSpeed * dt);
      var blocked = false;
      for (final r in List<PadRegistration>.of(_handlers).reversed) {
        if (r.eligible && r.exclusive) {
          blocked = true;
          break;
        }
      }
      if (!blocked && v != Offset.zero) defaults.scroll(v);
    }
    SchedulerBinding.instance.scheduleFrameCallback(_stickFrame);
    SchedulerBinding.instance.scheduleFrame();
  }

  static double _curve(double v) {
    final a = v.abs();
    if (a < deadZone) return 0;
    final t = (a - deadZone) / (1 - deadZone);
    return (t * t) * v.sign;
  }

  /// A mouse moved or a finger touched: rings and legend hide.
  void pointerUsed() {
    if (active.value) active.value = false;
  }

  // ---- hot-plug --------------------------------------------------------------

  void setControllers(List<String> names) {
    final before = controllers.value;
    if (listEquals(before, names)) return;
    for (final n in names) {
      if (!before.contains(n)) notice.value = PadNotice(n, connected: true);
    }
    for (final n in before) {
      if (!names.contains(n)) notice.value = PadNotice(n, connected: false);
    }
    controllers.value = List<String>.unmodifiable(names);
    if (names.isEmpty) {
      releaseAll();
      active.value = false;
    }
  }

  @visibleForTesting
  void reset() {
    releaseAll();
    _handlers.clear();
    active.value = false;
    controllers.value = const <String>[];
    notice.value = null;
    connections.value = 0;
    defaults = PadDefaults();
    acceptInput = null;
  }
}

/// Asks the focused item for its menu (Options) — cards answer with their
/// title sheet, like a long press.
class PadMenuIntent extends Intent {
  const PadMenuIntent();
}

/// Asks the focused item for its info (Triangle).
class PadInfoIntent extends Intent {
  const PadInfoIntent();
}

/// L1 / R1 on a page with its own tabs.
class PadTabIntent extends Intent {
  const PadTabIntent(this.delta);
  final int delta;
}

/// The app-wide behaviour of the buttons, around Flutter's focus system:
/// D-pad moves focus, Cross activates, Circle goes back.
class PadDefaults {
  PadDefaults({
    this.navigator,
    this.onSearch,
    this.onHome,
    this.onSettings,
    this.onMenu,
    this.onMainTab,
    this.onTextField,
  });

  /// The app's root navigator (Back, Home).
  final GlobalKey<NavigatorState>? navigator;
  final VoidCallback? onSearch;
  final VoidCallback? onHome;
  final VoidCallback? onSettings;

  /// Options with nothing focused that has a menu.
  final VoidCallback? onMenu;

  /// L1 / R1 on the app's first page: previous / next main tab. Returns
  /// false when there are no main tabs here.
  final bool Function(int delta)? onMainTab;

  /// Cross on a text field: the on-screen keyboard.
  final void Function(EditableTextState field)? onTextField;

  FocusNode? get _focus => FocusManager.instance.primaryFocus;

  bool handle(PadEvent e) {
    switch (e.action) {
      case PadAction.focusUp:
        return move(TraversalDirection.up);
      case PadAction.focusDown:
        return move(TraversalDirection.down);
      case PadAction.focusLeft:
        return move(TraversalDirection.left);
      case PadAction.focusRight:
        return move(TraversalDirection.right);
      case PadAction.select:
        if (e.repeat) return true;
        return activate();
      case PadAction.back:
        if (e.repeat) return true;
        return back();
      case PadAction.info:
        return _invoke(const PadInfoIntent()) || _invoke(const PadMenuIntent());
      case PadAction.menu:
        if (_invoke(const PadMenuIntent())) return true;
        if (onMenu == null || !_atRoot) return false;
        onMenu!();
        return true;
      case PadAction.search:
        if (onSearch == null) return false;
        _popToRoot();
        onSearch!();
        return true;
      case PadAction.home:
        if (onHome == null) return false;
        _popToRoot();
        onHome!();
        return true;
      case PadAction.settings:
        if (onSettings == null) return false;
        onSettings!();
        return true;
      case PadAction.previousTab:
      case PadAction.nextTab:
        return tab(e.action == PadAction.nextTab ? 1 : -1);
      case PadAction.seekBack:
      case PadAction.seekForward:
        return page(e.action == PadAction.seekForward ? 1 : -1);
      case PadAction.playPause:
      case PadAction.miniPlayer:
      case PadAction.none:
        return false;
    }
  }

  bool get _atRoot {
    final nav = navigator?.currentState;
    if (nav == null) return true;
    var root = true;
    nav.popUntil((r) {
      root = r.isFirst;
      return true;
    });
    return root;
  }

  void _popToRoot() => navigator?.currentState?.popUntil((r) => r.isFirst);

  bool _invoke(Intent intent) {
    final ctx = _focus?.context;
    if (ctx == null || _focus is FocusScopeNode) return false;
    final action = Actions.maybeFind<Intent>(ctx, intent: intent);
    if (action == null || !action.isEnabled(intent)) return false;
    Actions.invoke(ctx, intent);
    return true;
  }

  /// Moves focus; with nothing focused yet, focuses the first item.
  ///
  /// 4.7.8: when there is nothing to move to in [dir] (the next item is not
  /// built yet, or a tall block without anything focusable lies in between),
  /// the nearest list that can still scroll that way moves on by 60 % of its
  /// height and the move is tried once more. So the D-pad never hits a dead
  /// end while there is more page, and text past the last item can be read.
  bool move(TraversalDirection dir) {
    // 4.7.9: desktop (Windows) uses the row-aware PadNav; Android keeps the
    // path below unchanged.
    if (isDesktop) return PadNav.instance.move(dir);
    final before = _focus ?? FocusManager.instance.rootScope;
    final moved = _moveOnce(before, dir);
    // Focus changes are applied in a microtask; look after that.
    scheduleMicrotask(() {
      if (_focus != before) return;
      final pos = _scrollTowards(before, dir);
      if (pos == null) return;
      final forward =
          dir == TraversalDirection.down || dir == TraversalDirection.right;
      final to = (pos.pixels +
              (forward ? 1 : -1) * pos.viewportDimension * deadEndScroll)
          .clamp(pos.minScrollExtent, pos.maxScrollExtent);
      unawaited(pos
          .animateTo(to,
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut)
          .then((_) {
        if (_focus != before) return;
        // Scrolled out of sight: let go of it, so nothing hidden is focused;
        // the retry then starts from what is on screen.
        if (before is! FocusScopeNode && !_visible(before)) {
          final start = _firstVisible(
              before.nearestScope ?? FocusManager.instance.rootScope, dir);
          if (start != null) {
            start.requestFocus();
            _reveal(start);
          } else {
            before.unfocus(disposition: UnfocusDisposition.scope);
          }
          return;
        }
        _moveOnce(before, dir);
      }));
    });
    return moved || _scrollTowards(before, dir) != null;
  }

  /// How far a dead end scrolls, as a share of the list's height.
  static const double deadEndScroll = .6;

  bool _moveOnce(FocusNode node, TraversalDirection dir) {
    // Focus lost (the focused card was scrolled away or a resize removed
    // it), or the focused item is off screen: start from what is visible.
    final lost = node is FocusScopeNode && node.focusedChild == null;
    if (lost || node.context == null || !_visible(node)) {
      final scope = node is FocusScopeNode
          ? node
          : (node.nearestScope ?? FocusManager.instance.rootScope);
      final start = _firstVisible(scope, dir);
      if (start != null) {
        start.requestFocus();
        _reveal(start);
        return true;
      }
      if (lost || node.context == null) return false;
    }
    if (node.context != null && node is! FocusScopeNode) {
      final intent = DirectionalFocusIntent(dir, ignoreTextFields: false);
      final action = Actions.maybeFind<DirectionalFocusIntent>(node.context!,
          intent: intent);
      if (action != null && action.isEnabled(intent)) {
        Actions.invoke(node.context!, intent);
        return true;
      }
    }
    return node.focusInDirection(dir);
  }

  /// Scrolls a partly visible [node] fully into view.
  static void _reveal(FocusNode node) {
    final ctx = node.context;
    if (ctx == null) return;
    final s = Scrollable.maybeOf(ctx);
    final box = s?.context.findRenderObject();
    var cutAtStart = false;
    if (box is RenderBox && box.hasSize) {
      final vp = box.localToGlobal(Offset.zero) & box.size;
      final r = node.rect;
      cutAtStart =
          s!.position.axis == Axis.vertical ? r.top < vp.top : r.left < vp.left;
    }
    unawaited(Scrollable.ensureVisible(ctx,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        alignmentPolicy: cutAtStart
            ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
            : ScrollPositionAlignmentPolicy.keepVisibleAtEnd));
  }

  /// Whether [node] can be seen: inside the window and inside every list
  /// around it.
  static bool _visible(FocusNode node) {
    final ctx = node.context;
    if (ctx == null || !ctx.mounted) return false;
    final Rect r;
    try {
      r = node.rect;
    } catch (_) {
      return false;
    }
    if (r.isEmpty) return false;
    final view = View.maybeOf(ctx);
    if (view != null) {
      final screen = Offset.zero & (view.physicalSize / view.devicePixelRatio);
      if (!screen.overlaps(r)) return false;
    }
    var s = Scrollable.maybeOf(ctx);
    while (s != null) {
      final box = s.context.findRenderObject();
      if (box is RenderBox && box.hasSize && box.attached) {
        final vp = box.localToGlobal(Offset.zero) & box.size;
        if (!vp.overlaps(r)) return false;
      }
      s = Scrollable.maybeOf(s.context);
    }
    return true;
  }

  /// The visible item where a move in [dir] starts: the top one going down,
  /// the bottom one going up, and so on.
  static FocusNode? _firstVisible(
      FocusScopeNode scope, TraversalDirection dir) {
    final all = scope.traversalDescendants
        .where((n) => n is! FocusScopeNode && n.canRequestFocus && _visible(n))
        .toList();
    if (all.isEmpty) return null;
    double key(FocusNode n) {
      final r = n.rect;
      switch (dir) {
        case TraversalDirection.down:
          return r.top * 4096 + r.left;
        case TraversalDirection.up:
          return -r.bottom * 4096 + r.left;
        case TraversalDirection.right:
          return r.left * 4096 + r.top;
        case TraversalDirection.left:
          return -r.right * 4096 + r.top;
      }
    }

    all.sort((a, b) => key(a).compareTo(key(b)));
    return all.first;
  }

  /// The nearest list around [node] that can still scroll towards [dir].
  ScrollPosition? _scrollTowards(FocusNode node, TraversalDirection dir) {
    final axis = dir == TraversalDirection.up || dir == TraversalDirection.down
        ? Axis.vertical
        : Axis.horizontal;
    final forward =
        dir == TraversalDirection.down || dir == TraversalDirection.right;
    final ctx = node.context;
    ScrollableState? s;
    if (ctx != null && node is! FocusScopeNode) {
      s = Scrollable.maybeOf(ctx, axis: axis);
    }
    s ??= _scrollable(axis);
    while (s != null) {
      final pos = s.position;
      if (pos.hasContentDimensions && pos.hasPixels) {
        final room = forward
            ? pos.maxScrollExtent - pos.pixels
            : pos.pixels - pos.minScrollExtent;
        // Reversed lists (chat-like) are left alone.
        if (!axisDirectionIsReversed(s.axisDirection) && room > .5) {
          return pos;
        }
      }
      s = Scrollable.maybeOf(s.context, axis: axis);
    }
    return null;
  }

  bool activate() {
    final node = _focus;
    if (node == null) return false;
    if (node is FocusScopeNode) return move(TraversalDirection.down);
    final ctx = node.context;
    if (ctx == null) return false;
    final field = editableFor(node);
    if (field != null) {
      final open = onTextField;
      if (open == null) return false;
      open(field);
      return true;
    }
    return _invoke(const ActivateIntent()) ||
        _invoke(const ButtonActivateIntent());
  }

  /// The text field [node] belongs to, if it is one.
  static EditableTextState? editableFor(FocusNode node) {
    final ctx = node.context;
    if (ctx == null) return null;
    final s = ctx.findAncestorStateOfType<EditableTextState>();
    if (s == null || s.widget.focusNode != node) return null;
    return s;
  }

  bool back() {
    // A popup menu, dialog or sheet is a route too.
    final nav = navigator?.currentState;
    if (nav != null) {
      unawaited(nav.maybePop());
      return true;
    }
    final ctx = _focus?.context;
    if (ctx == null) return false;
    unawaited(Navigator.maybeOf(ctx)?.maybePop());
    return true;
  }

  /// L1 / R1: the page's own tabs, else the main tabs on the first page,
  /// else a row up / down.
  bool tab(int delta) {
    if (_invoke(PadTabIntent(delta))) return true;
    final ctx = _focus?.context;
    final tabs = ctx == null ? null : DefaultTabController.maybeOf(ctx);
    if (tabs != null && tabs.length > 1) {
      tabs.animateTo((tabs.index + delta).clamp(0, tabs.length - 1));
      return true;
    }
    if (_atRoot && (onMainTab?.call(delta) ?? false)) return true;
    return move(delta > 0 ? TraversalDirection.down : TraversalDirection.up);
  }

  /// L2 / R2 outside the player: a page up / down.
  bool page(int delta) {
    final pos = _scrollable(Axis.vertical)?.position;
    if (pos == null) return false;
    final to = (pos.pixels + delta * pos.viewportDimension * .8)
        .clamp(pos.minScrollExtent, pos.maxScrollExtent);
    unawaited(pos.animateTo(to,
        duration: const Duration(milliseconds: 260), curve: Curves.easeOut));
    return true;
  }

  /// The right stick.
  void scroll(Offset delta) {
    if (delta.dy != 0) _nudge(_scrollable(Axis.vertical), delta.dy);
    if (delta.dx != 0) _nudge(_scrollable(Axis.horizontal), delta.dx);
  }

  void _nudge(ScrollableState? s, double by) {
    final pos = s?.position;
    if (pos == null || !pos.hasContentDimensions) return;
    final to =
        (pos.pixels + by).clamp(pos.minScrollExtent, pos.maxScrollExtent);
    if (to != pos.pixels) pos.jumpTo(to);
  }

  ScrollableState? _scrollable(Axis axis) {
    final node = _focus;
    final ctx = node?.context;
    if (ctx != null && node is! FocusScopeNode) {
      final s = Scrollable.maybeOf(ctx, axis: axis);
      if (s != null) return s;
    }
    // Nothing focused: the first scrollable on the top page.
    BuildContext? root = ctx;
    final nav = navigator?.currentState;
    if (root == null || node is FocusScopeNode) {
      root = node?.context ?? nav?.context;
    }
    if (root == null) return null;
    return _firstScrollable(root, axis);
  }

  static ScrollableState? _firstScrollable(BuildContext root, Axis axis) {
    ScrollableState? found;
    void visit(Element e) {
      if (found != null) return;
      if (e is StatefulElement &&
          e.state is ScrollableState &&
          (e.state as ScrollableState).position.axis == axis) {
        found = e.state as ScrollableState;
        return;
      }
      e.visitChildElements(visit);
    }

    (root as Element).visitChildElements(visit);
    return found;
  }
}

/// Maps a key event from a game controller (Android: KEYCODE_BUTTON_*) onto
/// the pad. D-pad presses arrive as arrow keys and stay with Flutter's own
/// focus traversal, except where a pad handler wants them.
PadButton? padButtonForKey(LogicalKeyboardKey key) {
  if (key == LogicalKeyboardKey.gameButtonA) return PadButton.cross;
  if (key == LogicalKeyboardKey.gameButtonB) return PadButton.circle;
  if (key == LogicalKeyboardKey.gameButtonX) return PadButton.square;
  if (key == LogicalKeyboardKey.gameButtonY) return PadButton.triangle;
  if (key == LogicalKeyboardKey.gameButtonLeft1) return PadButton.l1;
  if (key == LogicalKeyboardKey.gameButtonRight1) return PadButton.r1;
  if (key == LogicalKeyboardKey.gameButtonLeft2) return PadButton.l2;
  if (key == LogicalKeyboardKey.gameButtonRight2) return PadButton.r2;
  if (key == LogicalKeyboardKey.gameButtonThumbLeft) return PadButton.l3;
  if (key == LogicalKeyboardKey.gameButtonThumbRight) return PadButton.r3;
  if (key == LogicalKeyboardKey.gameButtonStart) return PadButton.options;
  if (key == LogicalKeyboardKey.gameButtonSelect) return PadButton.create;
  if (key == LogicalKeyboardKey.gameButtonMode) return PadButton.ps;
  return null;
}

PadButton? padArrowForKey(LogicalKeyboardKey key) {
  if (key == LogicalKeyboardKey.arrowUp) return PadButton.up;
  if (key == LogicalKeyboardKey.arrowDown) return PadButton.down;
  if (key == LogicalKeyboardKey.arrowLeft) return PadButton.left;
  if (key == LogicalKeyboardKey.arrowRight) return PadButton.right;
  return null;
}
