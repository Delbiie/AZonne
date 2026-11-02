// 4.8.1 S3: one native start placement, full screen / minimised never
// saved, restore via the runner, big caches out of shared_preferences.
import 'dart:convert';
import 'dart:io';

import 'package:flixquest/controllers/live_tv_database_controller.dart';
import 'package:flixquest/desktop/desktop_window.dart';
import 'package:flixquest/desktop/native_window.dart';
import 'package:flixquest/storage/large_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeNative implements NativeWindowApi {
  final calls = <String>[];
  SavedPlacement? placed;
  LivePlacement? live;
  bool full = false;

  @override
  bool get physicalPixels => true;

  @override
  Future<bool> place(SavedPlacement p) async {
    calls.add('place');
    placed = p;
    return true;
  }

  @override
  Future<LivePlacement?> placement() async {
    calls.add('placement');
    return live;
  }

  @override
  Future<bool> setFullScreen(bool value) async {
    calls.add('full:$value');
    full = value;
    return value;
  }

  @override
  Future<bool> isFullScreen() async => full;

  @override
  Future<void> foreground() async => calls.add('foreground');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SavedPlacement', () {
    test('rejects the minimised rect and garbage', () {
      expect(
          SavedPlacement.usable(const Rect.fromLTWH(-32000, -32000, 160, 28)),
          isFalse);
      expect(SavedPlacement.usable(const Rect.fromLTWH(10, 10, 100, 900)),
          isFalse);
      expect(SavedPlacement.usable(const Rect.fromLTWH(-1900, 10, 1280, 720)),
          isTrue, reason: 'a monitor left of the primary one');
      expect(
          SavedPlacement.fromJson(
              <String, Object?>{'x': -32000, 'y': -32000, 'w': 160, 'h': 28}),
          isNull);
      expect(
          SavedPlacement.fromJson(<String, Object?>{
            'x': -32000,
            'y': -32000,
            'w': 160,
            'h': 28,
            'max': true
          }),
          const SavedPlacement(null, maximized: true));
    });

    test('json round trip', () {
      const s = SavedPlacement(Rect.fromLTWH(100, 50, 1600, 1000),
          maximized: true);
      expect(SavedPlacement.fromJson(jsonDecode(jsonEncode(s.toJson()))), s);
    });
  });

  group('PlacementStore', () {
    test('migrates the 4.8.0 logical bounds to physical pixels', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'flutter.desktop_window_bounds_v1':
            jsonEncode({'x': 100, 'y': 80, 'w': 1280, 'h': 720, 'max': false}),
      });
      final p = await SharedPreferences.getInstance();
      final s = await PlacementStore.load(p, dpr: 1.5, physical: true);
      expect(s, const SavedPlacement(Rect.fromLTWH(150, 120, 1920, 1080)));
      expect(p.getString(PlacementStore.legacyKey), isNull);
      expect(SavedPlacement.fromJson(jsonDecode(p.getString(PlacementStore.key)!)),
          s);
    });

    test('the new key wins; unchanged placements are not rewritten',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'flutter.desktop_window_placement_v2':
            jsonEncode({'x': 10, 'y': 20, 'w': 1000, 'h': 700, 'max': true}),
        'flutter.desktop_window_bounds_v1':
            jsonEncode({'x': 1, 'y': 1, 'w': 900, 'h': 600}),
      });
      final p = await SharedPreferences.getInstance();
      final s = await PlacementStore.load(p, dpr: 2, physical: true);
      expect(s,
          const SavedPlacement(Rect.fromLTWH(10, 20, 1000, 700), maximized: true));
      final before = p.getString(PlacementStore.key);
      await PlacementStore.save(p, s!);
      expect(p.getString(PlacementStore.key), same(before));
    });
  });

  group('WindowStartup', () {
    test('one placement, no full screen even with the old default-on key',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'flutter.desktop_app_start_fullscreen': true,
        'flutter.desktop_window_placement_v2':
            jsonEncode({'x': 10, 'y': 20, 'w': 1000, 'h': 700, 'max': true}),
      });
      final p = await SharedPreferences.getInstance();
      final api = FakeNative();
      final log = <String>[];
      final r = await WindowStartup.run(api, p, dpr: 1, log: log.add);
      expect(api.calls, <String>['place']);
      expect(api.placed,
          const SavedPlacement(Rect.fromLTWH(10, 20, 1000, 700), maximized: true));
      expect(r.fullScreen, isFalse);
      expect(log.first, contains('maximized true'));
    });

    test('nothing saved: the default placement', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final p = await SharedPreferences.getInstance();
      final api = FakeNative();
      await WindowStartup.run(api, p, dpr: 1);
      expect(api.placed, const SavedPlacement(null));
    });

    test('the switch on: full screen once, after the placement', () async {
      SharedPreferences.setMockInitialValues(
          <String, Object>{'flutter.${WindowStartup.startFullScreenKey}': true});
      final p = await SharedPreferences.getInstance();
      final api = FakeNative();
      final r = await WindowStartup.run(api, p, dpr: 1);
      expect(api.calls, <String>['place', 'full:true']);
      expect(r.fullScreen, isTrue);
    });
  });

  group('ChannelNativeWindow', () {
    const ch = MethodChannel('flixquest/window');
    final calls = <MethodCall>[];
    setUp(() {
      calls.clear();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(ch, (c) async {
        calls.add(c);
        switch (c.method) {
          case 'place':
          case 'setFullScreen':
            return true;
          case 'placement':
            return <String, Object?>{
              'x': 100.0,
              'y': 50.0,
              'w': 1600.0,
              'h': 900.0,
              'maximized': false,
              'minimized': true,
              'fullScreen': true,
              'dpi': 144,
            };
        }
        return null;
      });
    });
    tearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(ch, null));

    test('place sends the rect and the maximised flag', () async {
      final api = ChannelNativeWindow();
      await api.place(const SavedPlacement(Rect.fromLTWH(1, 2, 1300, 800),
          maximized: true));
      expect(calls.single.arguments, <String, Object?>{
        'x': 1.0,
        'y': 2.0,
        'w': 1300.0,
        'h': 800.0,
        'maximized': true
      });
      await api.place(const SavedPlacement(null));
      expect(calls.last.arguments, <String, Object?>{'maximized': false});
    });

    test('placement while minimised in full screen is the normal rect',
        () async {
      final live = await ChannelNativeWindow().placement();
      expect(live!.minimized, isTrue);
      expect(live.fullScreen, isTrue);
      expect(live.saved,
          const SavedPlacement(Rect.fromLTWH(100, 50, 1600, 900)));
    });
  });

  group('DesktopWindow', () {
    late NativeWindowApi before;
    late FakeNative fake;
    setUp(() {
      before = DesktopWindow.instance.native;
      fake = FakeNative();
      DesktopWindow.instance.native = fake;
      DesktopWindow.instance.debugReady = true;
    });
    tearDown(() {
      DesktopWindow.instance.native = before;
      DesktopWindow.instance.debugReady = false;
      DesktopWindow.instance.fullScreen.value = false;
    });

    test('saves what the runner reports, never the full-screen rect',
        () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      fake.live = const LivePlacement(
          SavedPlacement(Rect.fromLTWH(200, 100, 1280, 720)),
          fullScreen: true);
      DesktopWindow.instance.onWindowMaximize();
      await pumpEventQueue();
      final p = await SharedPreferences.getInstance();
      expect(
          SavedPlacement.fromJson(jsonDecode(p.getString(PlacementStore.key)!)),
          const SavedPlacement(Rect.fromLTWH(200, 100, 1280, 720)));
    });

    test('full screen through the runner; maximise leaves it', () async {
      await DesktopWindow.instance.setFullScreen(true);
      expect(DesktopWindow.instance.fullScreen.value, isTrue);
      await DesktopWindow.instance.toggleMaximize();
      expect(fake.calls, <String>['full:true', 'full:false']);
      expect(DesktopWindow.instance.fullScreen.value, isFalse);
    });

    test('show from the tray brings the window to the front', () async {
      await DesktopWindow.instance.showAndFocus();
      expect(fake.calls, <String>['foreground']);
    });
  });

  group('LargeStore', () {
    late Directory dir;
    setUp(() {
      dir = Directory.systemTemp.createTempSync('large_store');
      LargeStore.debugDir = dir;
      LargeStore.debugEnabled = true;
      LargeStore.instance.debugReset();
    });
    tearDown(() async {
      await LargeStore.instance.flush();
      LargeStore.debugDir = null;
      LargeStore.debugEnabled = null;
      LargeStore.instance.debugReset();
      dir.deleteSync(recursive: true);
    });

    test('moves an old prefs value into its own file', () async {
      final big = 'x' * 300000;
      SharedPreferences.setMockInitialValues(
          <String, Object>{'flutter.pro.addons.discovery.v1': big});
      final p = await SharedPreferences.getInstance();
      expect(await LargeStore.instance.getString('pro.addons.discovery.v1'),
          big);
      await LargeStore.instance.flush();
      expect(p.containsKey('pro.addons.discovery.v1'), isFalse);
      final f = File('${dir.path}/pro.addons.discovery.v1.json');
      expect(f.readAsStringSync(), big);
      // A fresh start reads the file.
      LargeStore.instance.debugReset();
      LargeStore.debugDir = dir;
      expect(await LargeStore.instance.getString('pro.addons.discovery.v1'),
          big);
    });

    test('writes go to the file (atomic, last wins), not to prefs', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final p = await SharedPreferences.getInstance();
      final s = LargeStore.instance;
      final a = s.setString('k', 'one');
      final b = s.setString('k', 'two');
      await Future.wait(<Future<void>>[a, b]);
      expect(File('${dir.path}/k.json').readAsStringSync(), 'two');
      expect(File('${dir.path}/k.json.tmp').existsSync(), isFalse);
      expect(p.containsKey('k'), isFalse);
      await s.remove('k');
      expect(File('${dir.path}/k.json').existsSync(), isFalse);
      expect(await s.getString('k'), isNull);
    });

    test('Live TV channel lists and EPGs use it', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final c = LiveTVDatabaseController(namespace: 'freetv');
      await c.cacheChannels(const []);
      await LargeStore.instance.flush();
      expect(File('${dir.path}/freetv_channels_v3.json').readAsStringSync(),
          '[]');
      final p = await SharedPreferences.getInstance();
      expect(p.containsKey('freetv_channels_v3'), isFalse);
      expect(p.getInt('freetv_channels_updated_v3'), isNotNull);
      expect(await c.getCachedChannels(), isEmpty);
    });

    test('not on the PC (Android): prefs as before', () async {
      LargeStore.debugEnabled = false;
      SharedPreferences.setMockInitialValues(<String, Object>{});
      await LargeStore.instance.setString('pro.addons.checks.v1', '{}');
      final p = await SharedPreferences.getInstance();
      expect(p.getString('pro.addons.checks.v1'), '{}');
      expect(dir.listSync(), isEmpty);
    });
  });
}
