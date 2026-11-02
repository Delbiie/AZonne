// 4.5.0 item 4: the mini player over Home in each design (English 393 dp,
// German 360 dp). `--update-goldens` copies the shots to
// /workspace/screens/v450/mini.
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
  final f = File('test/pro450/goldens/$name.png');
  if (autoUpdateGoldenFiles && f.existsSync()) {
    Directory('/workspace/screens/v450/mini').createSync(recursive: true);
    f.copySync('/workspace/screens/v450/mini/$name.png');
  }
}

/// A frame of "video": a dusk landscape.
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
    final hills = Path()
      ..moveTo(0, size.height * .75)
      ..quadraticBezierTo(size.width * .3, size.height * .55, size.width * .6,
          size.height * .78)
      ..quadraticBezierTo(
          size.width * .8, size.height * .9, size.width, size.height * .7)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(hills, Paint()..color = const Color(0xFF14213D));
  }

  @override
  bool shouldRepaint(_Frame old) => false;
}

class _Video extends StatefulWidget {
  const _Video();
  @override
  State<_Video> createState() => _VideoState();
}

class _VideoState extends State<_Video> {
  final progress = ValueNotifier<double>(.37);
  final playing = ValueNotifier<bool>(true);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MiniPlayerScope.maybeOf(context)?.session.hooks = MiniPlayerHooks(
        progress: progress, playing: playing, onPlayPause: () {});
  }

  @override
  Widget build(BuildContext context) =>
      CustomPaint(painter: _Frame(), child: const SizedBox.expand());
}

void main() {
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
    MiniPlayerController.instance.resetForTest();
  });

  tearDown(() {
    DesignHost.apply(AppDesign.classic);
    AppLanguage.current = 'en';
  });

  for (final design in AppDesign.presets) {
    for (final lang in <String>['en', 'de']) {
      final id = 'mini_${design.id}_$lang';
      testWidgets(id, (tester) async {
        final width = lang == 'de' ? 360.0 : 393.0;
        tester.view.physicalSize = Size(width * 2, 800 * 2);
        tester.view.devicePixelRatio = 2;
        tester.view.padding = const FakeViewPadding(top: 48, bottom: 32);
        addTearDown(tester.view.reset);
        AppLanguage.current = lang;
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
          locale: Locale(lang),
        ));
        await settle(tester);
        final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
        nav.push(PageRouteBuilder<void>(
          transitionDuration: Duration.zero,
          pageBuilder: (_, __, ___) => const MiniPlayerSlot(child: _Video()),
        ));
        await tester.pump();
        final session =
            MiniPlayerScope.maybeOf(tester.element(find.byType(_Video)))!
                .session;
        MiniPlayerController.instance.collapse(session).ignore();
        await tester.pump();
        await tester.pump();
        await settle(tester);
        expect(tester.takeException(), isNull, reason: 'no overflow');
        expect(
            find.byKey(const ValueKey<String>('mini-player')), findsOneWidget);
        final r =
            tester.getRect(find.byKey(const ValueKey<String>('mini-player')));
        expect(r.right, closeTo(width - 12, 1));
        await _shot(tester, id);
        await MiniPlayerController.instance.close();
        await tester.pumpWidget(const SizedBox());
      });
    }
  }
}
