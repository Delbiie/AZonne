// 4.5.1 item 4: on the portrait watch page (video on top, seasons and
// recommendations under it) a swipe down on the video shrinks the same
// player into the mini window; a tap brings the portrait page back.
// `--update-goldens` copies the shots to /workspace/screens/v451.
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/addons/addon_runtime.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/addon_widgets.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_host.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flixquest/mobile/app/mobile_shell.dart';
import 'package:flixquest/mobile/app/mobile_tabs.dart';
import 'package:flixquest/mobile/screens/home_screen.dart';
import 'package:flixquest/screens/common/player/player_watch_page.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/ui/mini_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro440/harness.dart';

Future<void> _shot(WidgetTester tester, String name) async {
  await expectLater(
      find.byType(MaterialApp), matchesGoldenFile('goldens/$name.png'));
  final f = File('test/pro451/goldens/$name.png');
  if (autoUpdateGoldenFiles && f.existsSync()) {
    Directory('/workspace/screens/v451').createSync(recursive: true);
    f.copySync('/workspace/screens/v451/$name.png');
  }
}

class _Log {
  int inits = 0;
  int taps = 0;
  int collapsed = 0;
  int expanded = 0;
}

class _Frame extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    canvas.drawRect(
        r,
        Paint()
          ..shader = const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: <Color>[Color(0xFF1D2B64), Color(0xFFF8A55F)],
          ).createShader(r));
    canvas.drawCircle(Offset(size.width * .7, size.height * .55),
        size.height * .16, Paint()..color = const Color(0xFFFFE3A3));
  }

  @override
  bool shouldRepaint(_Frame old) => false;
}

/// Stands in for PlayerOne in portrait: the same watch layout, the video
/// taking taps like Better Player's controls do.
class _Watch extends StatefulWidget {
  const _Watch(this.log);
  final _Log log;
  @override
  State<_Watch> createState() => _WatchState();
}

class _WatchState extends State<_Watch> {
  MiniPlayerSession? session;
  final progress = ValueNotifier<double>(.42);
  final playing = ValueNotifier<bool>(true);

  @override
  void initState() {
    super.initState();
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
        progress: progress,
        playing: playing,
        onPlayPause: () {},
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final video = GestureDetector(
      key: const ValueKey<String>('video'),
      onTap: () => widget.log.taps++,
      child: CustomPaint(painter: _Frame(), child: const SizedBox.expand()),
    );
    if (MiniPlayerScope.isMini(context)) return video;
    return Scaffold(
      body: PlayerWatchLayout(
        onSwipeDown: () => MiniPlayerController.instance.collapse(session!),
        video: video,
        slivers: <Widget>[
          const SliverToBoxAdapter(
            child: WatchHeader(
              title: 'The Long Night',
              kicker: WatchKicker('S1 · E3'),
              subtitle: 'Into the Storm',
              meta: '2026 · Drama',
            ),
          ),
          SliverToBoxAdapter(
            child: WatchSectionHeader(
              title: 'Episodes',
              trailing: WatchSeasonButton(label: 'Season 1', onTap: () {}),
            ),
          ),
          SliverList.list(children: <Widget>[
            for (var i = 1; i <= 6; i++)
              WatchEpisodeTile(
                number: i,
                title: 'Episode $i',
                meta: '48 min',
                current: i == 3,
                upNext: i == 4,
              ),
          ]),
        ],
      ),
    );
  }
}

final _swipe = find.byKey(const ValueKey<String>('watch-video-swipe-down'));
final _mini = find.byKey(const ValueKey<String>('mini-player'));

Widget _app(_Log log) => MaterialApp(
      // The current episode's playing bars loop forever otherwise.
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child!,
      ),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                      builder: (_) => MiniPlayerSlot(child: _Watch(log)))),
              child: const Text('Browse: play'),
            ),
          ),
        ),
      ),
    );

Future<void> _portrait(WidgetTester tester) async {
  tester.view.physicalSize = const Size(393 * 2, 852 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
}

Future<void> _open(WidgetTester tester, _Log log) async {
  await tester.pumpWidget(_app(log));
  await tester.tap(find.text('Browse: play'));
  await tester.pumpAndSettle();
}

void main() {
  setUp(() => MiniPlayerController.instance.resetForTest());

  group('behaviour', () {
    testWidgets('swipe down on the portrait video: the mini window',
        (tester) async {
      await _portrait(tester);
      final log = _Log();
      await _open(tester, log);
      expect(find.text('Episodes'), findsOneWidget);
      await tester.drag(_swipe, const Offset(0, 140));
      await tester.pumpAndSettle();
      expect(_mini, findsOneWidget);
      expect(find.text('Browse: play'), findsOneWidget, reason: 'the app');
      expect(find.text('Episodes'), findsNothing, reason: 'the page left');
      expect(log.collapsed, 1);
      expect(log.inits, 1, reason: 'the same player, moved');
    });

    testWidgets('a fling collapses too; a short slow drag springs back',
        (tester) async {
      await _portrait(tester);
      final log = _Log();
      await _open(tester, log);
      await tester.timedDrag(
          _swipe, const Offset(0, 30), const Duration(milliseconds: 600));
      await tester.pumpAndSettle();
      expect(_mini, findsNothing);
      expect(
          tester.getTopLeft(find.byKey(const ValueKey<String>('video'))).dy,
          closeTo(0, .5),
          reason: 'back in place');
      await tester.fling(_swipe, const Offset(0, 50), 1500);
      await tester.pumpAndSettle();
      expect(_mini, findsOneWidget);
    });

    testWidgets('the video follows the finger while dragging',
        (tester) async {
      await _portrait(tester);
      final log = _Log();
      await _open(tester, log);
      final before = tester.getRect(find.byKey(const ValueKey<String>('video')));
      final g = await tester.startGesture(tester.getCenter(_swipe));
      await g.moveBy(const Offset(0, 20));
      await g.moveBy(const Offset(0, 40));
      await tester.pump();
      final during = tester.getRect(find.byKey(const ValueKey<String>('video')));
      expect(during.top, greaterThan(before.top));
      expect(during.width, lessThan(before.width));
      await g.up();
      await tester.pumpAndSettle();
    });

    testWidgets('taps and scrolling the page still work', (tester) async {
      await _portrait(tester);
      final log = _Log();
      await _open(tester, log);
      await tester.tap(find.byKey(const ValueKey<String>('video')));
      await tester.pump(const Duration(milliseconds: 400));
      expect(log.taps, 1, reason: 'the controls still get taps');
      // Dragging the list under the video scrolls, it does not collapse.
      await tester.drag(find.text('Episodes'), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(_mini, findsNothing);
    });

    testWidgets('tap on the window: back to the portrait page',
        (tester) async {
      await _portrait(tester);
      final log = _Log();
      await _open(tester, log);
      await tester.drag(_swipe, const Offset(0, 140));
      await tester.pumpAndSettle();
      await tester.tap(_mini);
      await tester.pumpAndSettle();
      expect(_mini, findsNothing);
      expect(find.text('Episodes'), findsOneWidget);
      expect(log.expanded, 1);
      expect(log.inits, 1);
      // And down again.
      await tester.drag(_swipe, const Offset(0, 140));
      await tester.pumpAndSettle();
      expect(_mini, findsOneWidget);
      expect(log.collapsed, 2);
    });
  });

  group('screens', () {
    setUpAll(() async {
      dotenv.testLoad(
          fileInput: 'TMDB_API_KEY=key\nFLIXQUEST_API_URL=https://x.invalid');
      await loadTestFonts();
      FallbackImage.offline = true;
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      sharedPrefsSingleton = await SharedPreferences.getInstance();
      await EasyLocalization.ensureInitialized();
      await addonStore.load();
      for (final a in List<InstalledAddon>.of(addonStore.all)) {
        await addonStore.remove(a.key);
      }
    });

    tearDown(() {
      DesignHost.apply(AppDesign.classic);
      AppLanguage.current = 'en';
    });

    testWidgets('portrait_mini_swipe', (tester) async {
      final design = AppDesign.presets.first;
      tester.view.physicalSize = const Size(393 * 2, 852 * 2);
      tester.view.devicePixelRatio = 2;
      tester.view.padding = const FakeViewPadding(top: 48, bottom: 32);
      addTearDown(tester.view.reset);
      await addonStore.chooseDesign(
          DesignPresets.addonJson(design), DesignPresets.keys);
      await tester.pumpWidget(testApp(
        design,
        MobileShell(
          preferences: sharedPrefsSingleton,
          tabBuilders: <MobileTab, WidgetBuilder>{
            MobileTab.home: (_) => HomeScreen(
                  source: FakeFeed(),
                  findTint: null,
                  showTitleLogos: false,
                  now: () => DateTime(2026, 10, 17),
                ),
          },
        ),
      ));
      await settle(tester);
      final log = _Log();
      tester.state<NavigatorState>(find.byType(Navigator).first).push(
          PageRouteBuilder<void>(
              transitionDuration: Duration.zero,
              pageBuilder: (_, __, ___) => MiniPlayerSlot(child: _Watch(log))));
      await settle(tester);
      // Mid-swipe: the video sliding down and shrinking.
      final g = await tester.startGesture(tester.getCenter(_swipe));
      await g.moveBy(const Offset(0, 30));
      await g.moveBy(const Offset(0, 60));
      await tester.pump();
      await _shot(tester, 'portrait_mini_swipe_1_drag');
      await g.moveBy(const Offset(0, 30));
      await g.up();
      await tester.pump();
      await tester.pump();
      await settle(tester);
      expect(tester.takeException(), isNull);
      expect(_mini, findsOneWidget);
      await _shot(tester, 'portrait_mini_swipe_2_window');
      await MiniPlayerController.instance.close();
      await tester.pumpWidget(const SizedBox());
    });
  });
}
