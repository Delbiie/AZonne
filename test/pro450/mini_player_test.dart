// 4.5.0 item 4: the mini player. Swipe down on the full-screen video
// collapses the player (the same State: nothing reloads) into a floating
// window over the app; drag snaps to corners, tap expands, fling sideways
// or X closes (the watch position is saved first).
import 'package:better_player_plus/better_player_plus.dart';
import 'package:better_player_plus/src/controls/better_player_material_controls.dart';
import 'package:flixquest/functions/player_route_handoff.dart';
import 'package:flixquest/sources/ui/mini_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _Log {
  int inits = 0;
  int disposes = 0;
  int collapsed = 0;
  int expanded = 0;
  int saved = 0;
}

/// Stands in for PlayerOne: a stateful player that registers the hooks and
/// collapses on the full-screen swipe.
class _Player extends StatefulWidget {
  const _Player(this.log, {this.name = 'A'});
  final _Log log;
  final String name;
  @override
  State<_Player> createState() => _PlayerState();
}

class _PlayerState extends State<_Player> {
  MiniPlayerSession? session;
  late final int serial;
  static int _serials = 0;
  final progress = ValueNotifier<double>(.4);

  @override
  void initState() {
    super.initState();
    serial = ++_serials;
    widget.log.inits++;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = MiniPlayerScope.maybeOf(context)?.session;
    if (s != session) {
      session = s;
      s?.hooks = MiniPlayerHooks(
        onCollapsed: () => widget.log.collapsed++,
        onExpanded: () => widget.log.expanded++,
        beforeClose: () async => widget.log.saved++,
        progress: progress,
      );
    }
  }

  @override
  void dispose() {
    widget.log.disposes++;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final mini = MiniPlayerScope.isMini(context);
    final video = ColoredBox(
        color: Colors.black,
        child: Center(child: Text('video ${widget.name} #$serial')));
    if (mini) return video;
    return Scaffold(
      body: BetterPlayerSwipeDownArea(
        onSwipeDown: () => MiniPlayerController.instance.collapse(session!),
        child: video,
      ),
    );
  }
}

class _Loader extends StatefulWidget {
  const _Loader(this.log, this.name);
  final _Log log;
  final String name;
  @override
  State<_Loader> createState() => _LoaderState();
}

class _LoaderState extends State<_Loader> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      handoffLoaderToPlayer<void>(
          context, (_) => _Player(widget.log, name: widget.name));
    });
  }

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('loading'));
}

Widget _app(_Log log) => MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Column(children: <Widget>[
            const SizedBox(height: 100),
            const Text('Browse'),
            for (final n in <String>['A', 'B'])
              TextButton(
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => _Loader(log, n))),
                child: Text('play $n'),
              ),
          ]),
        ),
      ),
    );

Future<void> _open(WidgetTester tester, String name) async {
  await tester.tap(find.text('play $name'));
  await tester.pumpAndSettle();
}

Future<void> _swipeDown(WidgetTester tester) async {
  await tester.drag(
      find.byKey(const ValueKey<String>('better-player-swipe-down')),
      const Offset(0, 160));
  await tester.pumpAndSettle();
}

Rect _window(WidgetTester tester) =>
    tester.getRect(find.byKey(const ValueKey<String>('mini-player')));

void main() {
  setUp(() {
    MiniPlayerController.instance.resetForTest();
  });

  Future<void> landscape(WidgetTester tester) async {
    tester.view.physicalSize = const Size(844 * 2, 390 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
  }

  testWidgets('swipe down: the same player in a window over the app',
      (tester) async {
    await landscape(tester);
    final log = _Log();
    await tester.pumpWidget(_app(log));
    await _open(tester, 'A');
    expect(find.text('Browse'), findsNothing);
    final label = (tester.widget(find.textContaining('video A')) as Text).data;

    await _swipeDown(tester);
    expect(find.byKey(const ValueKey<String>('mini-player')), findsOneWidget);
    expect(find.text('Browse'), findsOneWidget, reason: 'the app shows');
    expect(find.text(label!), findsOneWidget);
    expect(log.inits, 1, reason: 'moved, not rebuilt');
    expect(log.disposes, 0);
    expect(log.collapsed, 1);
    expect(MiniPlayerController.instance.active, isNotNull);
    // Bottom right, the app around it still takes taps.
    final r = _window(tester);
    expect(r.right, closeTo(844 - 12, 1));
    expect(r.bottom, closeTo(390 - 12, 1));
    expect(r.width / r.height, closeTo(16 / 9, .01));
    expect(find.text('play B').hitTestable(), findsOneWidget);
  });

  testWidgets('a short drag does not collapse', (tester) async {
    await landscape(tester);
    final log = _Log();
    await tester.pumpWidget(_app(log));
    await _open(tester, 'A');
    await tester.timedDrag(
        find.byKey(const ValueKey<String>('better-player-swipe-down')),
        const Offset(0, 40),
        const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('mini-player')), findsNothing);
  });

  testWidgets('drag snaps to the nearest corner', (tester) async {
    await landscape(tester);
    final log = _Log();
    await tester.pumpWidget(_app(log));
    await _open(tester, 'A');
    await _swipeDown(tester);
    final start = _window(tester);
    // Up and left, let go slowly: top left.
    await tester.timedDrag(
        find.byKey(const ValueKey<String>('mini-player')),
        Offset(-(844 - start.width) + 60, -(390 - start.height) + 60),
        const Duration(milliseconds: 900));
    await tester.pumpAndSettle();
    var r = _window(tester);
    expect(r.left, closeTo(12, 1));
    expect(r.top, closeTo(12, 1));
    // A short drag right with a fling: top right.
    await tester.fling(find.byKey(const ValueKey<String>('mini-player')),
        const Offset(260, 0), 900);
    await tester.pumpAndSettle();
    r = _window(tester);
    expect(r.right, closeTo(844 - 12, 1));
    expect(r.top, closeTo(12, 1));
    expect(log.inits, 1);
    expect(MiniPlayerController.instance.active, isNotNull);
  });

  testWidgets('tap expands into a route again, then back to the window',
      (tester) async {
    await landscape(tester);
    final log = _Log();
    await tester.pumpWidget(_app(log));
    await _open(tester, 'A');
    await _swipeDown(tester);
    await tester.tap(find.byKey(const ValueKey<String>('mini-player')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('mini-player')), findsNothing);
    expect(find.text('Browse'), findsNothing);
    expect(find.textContaining('video A'), findsOneWidget);
    expect(log.expanded, 1);
    expect(log.inits, 1, reason: 'the same player, nothing restarted');
    expect(MiniPlayerController.instance.active, isNull);
    // And down again.
    await _swipeDown(tester);
    expect(find.byKey(const ValueKey<String>('mini-player')), findsOneWidget);
    expect(log.collapsed, 2);
    expect(log.inits, 1);
    // Back from the expanded player: a normal exit.
    await tester.tap(find.byKey(const ValueKey<String>('mini-player')));
    await tester.pumpAndSettle();
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.pop();
    await tester.pumpAndSettle();
    expect(find.text('Browse'), findsOneWidget);
    expect(log.disposes, 1);
  });

  testWidgets('swipe away sideways closes it, saving the position first',
      (tester) async {
    await landscape(tester);
    final log = _Log();
    await tester.pumpWidget(_app(log));
    await _open(tester, 'A');
    await _swipeDown(tester);
    await tester.fling(find.byKey(const ValueKey<String>('mini-player')),
        const Offset(200, 0), 2500);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('mini-player')), findsNothing);
    expect(log.saved, 1);
    expect(log.disposes, 1);
    expect(MiniPlayerController.instance.active, isNull);
  });

  testWidgets('a double tap on the window opens one route only',
      (tester) async {
    await landscape(tester);
    final log = _Log();
    await tester.pumpWidget(_app(log));
    await _open(tester, 'A');
    await _swipeDown(tester);
    final w = find.byKey(const ValueKey<String>('mini-player'));
    await tester.tap(w);
    await tester.tap(w, warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(log.expanded, 1);
    expect(find.textContaining('video A'), findsOneWidget);
    // One back: the app, not a black leftover route.
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    expect(find.text('Browse'), findsOneWidget);
    expect(log.disposes, 1);
  });

  testWidgets('a tap while it slides away does not bring it back',
      (tester) async {
    await landscape(tester);
    final log = _Log();
    await tester.pumpWidget(_app(log));
    await _open(tester, 'A');
    await _swipeDown(tester);
    await tester.fling(find.byKey(const ValueKey<String>('mini-player')),
        const Offset(200, 0), 2500);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(find.byKey(const ValueKey<String>('mini-player')),
        warnIfMissed: false);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(log.expanded, 0);
    expect(log.disposes, 1);
    expect(find.text('Browse'), findsOneWidget);
    expect(MiniPlayerController.instance.active, isNull);
  });

  testWidgets('X closes it', (tester) async {
    await landscape(tester);
    final log = _Log();
    await tester.pumpWidget(_app(log));
    await _open(tester, 'A');
    await _swipeDown(tester);
    await tester.tap(find.byKey(const ValueKey<String>('mini-player-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('mini-player')), findsNothing);
    expect(log.saved, 1);
    expect(log.disposes, 1);
    expect(find.text('Browse'), findsOneWidget);
  });

  testWidgets('starting another title closes the mini player', (tester) async {
    await landscape(tester);
    final log = _Log();
    await tester.pumpWidget(_app(log));
    await _open(tester, 'A');
    await _swipeDown(tester);
    await _open(tester, 'B');
    expect(find.byKey(const ValueKey<String>('mini-player')), findsNothing);
    expect(find.textContaining('video B'), findsOneWidget);
    expect(find.textContaining('video A'), findsNothing);
    expect(log.saved, 1);
    expect(log.disposes, 1);
  });

  testWidgets('portrait phone: above the app navigation bar', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 844 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final log = _Log();
    await tester.pumpWidget(_app(log));
    await _open(tester, 'A');
    await _swipeDown(tester);
    final r = _window(tester);
    expect(r.width, closeTo(390 * .56, 1));
    expect(r.bottom, closeTo(844 - 12 - 84, 1));
  });

  testWidgets('a real Better Player keeps its controller through the moves',
      (tester) async {
    await landscape(tester);
    final controller = BetterPlayerController(const BetterPlayerConfiguration(
        autoDispose: true,
        controlsConfiguration:
            BetterPlayerControlsConfiguration(showControls: false)));
    MiniPlayerSession? session;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () => Navigator.of(context).push(PageRouteBuilder<void>(
            pageBuilder: (_, __, ___) => MiniPlayerSlot(
              child: Builder(builder: (context) {
                session = MiniPlayerScope.maybeOf(context)!.session;
                return BetterPlayer(controller: controller);
              }),
            ),
          )),
          child: const Text('go'),
        ),
      ),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    final state = tester.state(find.byType(BetterPlayer));
    MiniPlayerController.instance.collapse(session!).ignore();
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey<String>('mini-player')), findsOneWidget);
    expect(tester.state(find.byType(BetterPlayer)), same(state));
    await tester.tap(find.byKey(const ValueKey<String>('mini-player')));
    await tester.pumpAndSettle();
    expect(tester.state(find.byType(BetterPlayer)), same(state));
    expect(find.byKey(const ValueKey<String>('mini-player')), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  group('geometry', () {
    const g = MiniPlayerGeometry(Size(844, 390), EdgeInsets.zero);
    test('snap: nearest corner, with a glide', () {
      expect(
          g.snap(const Offset(500, 250), Offset.zero), MiniCorner.bottomRight);
      expect(g.snap(const Offset(10, 10), Offset.zero), MiniCorner.topLeft);
      expect(g.snap(const Offset(300, 10), const Offset(3000, 0)),
          MiniCorner.topRight);
    });
    test('dismiss: past a side, or flung outward', () {
      final w = g.size.width;
      expect(g.dismisses(Offset(844 - w * .5, 250), Offset.zero), isTrue);
      expect(g.dismisses(Offset(844 - w - 12, 250), Offset.zero), isFalse);
      expect(g.dismisses(Offset(844 - w - 12, 250), const Offset(2000, 0)),
          isTrue);
      // Flung inward is a move, not a dismissal.
      expect(g.dismisses(Offset(844 - w - 12, 250), const Offset(-2000, 0)),
          isFalse);
      // Mostly vertical: a move.
      expect(g.dismisses(Offset(844 - w - 12, 250), const Offset(1500, 1400)),
          isFalse);
    });
  });
}
