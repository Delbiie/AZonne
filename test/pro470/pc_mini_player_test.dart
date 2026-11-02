// 4.7.0 P: PC picture-in-picture mini player (the app window itself).
import 'package:flixquest/desktop/desktop_window.dart';
import 'package:flixquest/desktop/mini_window.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 1920x1080 with the taskbar at the bottom (40 px) + a second monitor
/// to the right with the taskbar on the left.
const mainArea = Rect.fromLTWH(0, 0, 1920, 1040);
const second = Rect.fromLTWH(1920 + 48, 0, 2560 - 48, 1440);

class FakeOps implements MiniWindowOps {
  Rect bounds = const Rect.fromLTWH(200, 100, 1440, 900);
  bool maxed = false, full = false, top = false, borderless = false;
  double aspect = 0;
  Size min = DesktopWindow.minSize;
  List<Rect> areas = [mainArea, second];
  final log = <String>[];

  @override
  Future<Rect> getBounds() async => full
      ? const Rect.fromLTWH(0, 0, 1920, 1080)
      : maxed
          ? mainArea
          : bounds;
  @override
  Future<void> setBounds(Rect r) async {
    log.add('bounds $r');
    bounds = r;
  }

  @override
  Future<bool> isMaximized() async => maxed;
  @override
  Future<void> maximize() async {
    log.add('maximize');
    maxed = true;
  }

  @override
  Future<void> unmaximize() async => maxed = false;
  @override
  Future<bool> isFullScreen() async => full;
  @override
  Future<void> setFullScreen(bool v) async {
    log.add('full $v');
    full = v;
  }

  @override
  Future<void> setAlwaysOnTop(bool v) async => top = v;
  @override
  Future<void> setAspectRatio(double r) async => aspect = r;
  @override
  Future<void> setMinimumSize(Size s) async => min = s;
  @override
  Future<void> setBorderless() async => borderless = true;
  @override
  Future<List<Rect>> workAreas() async => areas;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('placement', () {
    test('bottom-right of the work area, above the taskbar', () {
      final r = MiniPlacement.place(
          window: const Rect.fromLTWH(0, 0, 1920, 1080),
          areas: [mainArea, second]);
      expect(
          r, const Rect.fromLTWH(1920 - 480 - 16, 1040 - 270 - 16, 480, 270));
    });

    test('on the monitor the app is on', () {
      final r = MiniPlacement.place(
          window: const Rect.fromLTWH(2500, 200, 1400, 900),
          areas: [mainArea, second]);
      expect(r.right, second.right - 16);
      expect(r.bottom, second.bottom - 16);
    });

    test('remembered spot reused; moved inside when it sticks out', () {
      const saved = Rect.fromLTWH(100, 100, 640, 360);
      expect(
          MiniPlacement.place(
              window: mainArea, areas: [mainArea], saved: saved),
          saved);
      final r = MiniPlacement.place(
          window: mainArea,
          areas: [mainArea],
          saved: const Rect.fromLTWH(1700, 900, 640, 360));
      expect(r, const Rect.fromLTWH(1920 - 640, 1040 - 360, 640, 360));
    });

    test('remembered spot on an unplugged monitor: corner of this one', () {
      final r = MiniPlacement.place(
          window: mainArea,
          areas: [mainArea],
          saved: const Rect.fromLTWH(3000, 300, 480, 270));
      expect(r, MiniPlacement.corner(mainArea));
    });

    test('16:9, at least 320x180, at most half the screen', () {
      expect(MiniPlacement.fit(const Size(100, 100), mainArea),
          const Size(320, 180));
      expect(MiniPlacement.fit(const Size(1800, 300), mainArea),
          const Size(960, 540));
      expect(MiniPlacement.fit(const Size(800, 300), mainArea),
          const Size(800, 450));
    });
  });

  group('enter / leave', () {
    test('windowed: borderless on top 16:9, back to the exact bounds',
        () async {
      final ops = FakeOps();
      final c = MiniWindowController(ops);
      final r = await c.enter(normalMin: DesktopWindow.minSize);
      expect(ops.top, isTrue);
      expect(ops.borderless, isTrue);
      expect(ops.aspect, 16 / 9);
      expect(ops.min, const Size(320, 180));
      expect(ops.bounds, r);
      expect(r.size, const Size(480, 270));
      await c.leave(normalMin: DesktopWindow.minSize);
      expect(ops.top, isFalse);
      expect(ops.aspect, 0);
      expect(ops.min, DesktopWindow.minSize);
      expect(ops.bounds, const Rect.fromLTWH(200, 100, 1440, 900));
    });

    test('remembers the last mini size and position', () async {
      final ops = FakeOps();
      final c = MiniWindowController(ops);
      await c.enter(normalMin: DesktopWindow.minSize);
      ops.bounds = const Rect.fromLTWH(60, 60, 640, 360); // dragged/resized
      await c.leave(normalMin: DesktopWindow.minSize);
      expect(
          await MiniBoundsStore.load(), const Rect.fromLTWH(60, 60, 640, 360));
      final again = await c.enter(normalMin: DesktopWindow.minSize);
      expect(again, const Rect.fromLTWH(60, 60, 640, 360));
    });

    test('borderless full screen comes back as full screen', () async {
      final ops = FakeOps()..full = true;
      final c = MiniWindowController(ops);
      await c.enter(normalMin: DesktopWindow.minSize);
      expect(ops.full, isFalse);
      expect(c.before!.fullScreen, isTrue);
      await c.leave(normalMin: DesktopWindow.minSize);
      expect(ops.full, isTrue);
      expect(ops.log.last, 'full true');
    });

    test('maximised comes back maximised over the normal bounds', () async {
      final ops = FakeOps()..maxed = true;
      final c = MiniWindowController(ops);
      await c.enter(normalMin: DesktopWindow.minSize);
      expect(c.before!.maximized, isTrue);
      expect(c.before!.bounds, const Rect.fromLTWH(200, 100, 1440, 900));
      await c.leave(normalMin: DesktopWindow.minSize);
      expect(ops.maxed, isTrue);
      expect(ops.log.sublist(ops.log.length - 2),
          ['bounds Rect.fromLTRB(200.0, 100.0, 1640.0, 1000.0)', 'maximize']);
    });

    test('monitor gone: the mini window comes back into view', () async {
      final ops = FakeOps();
      final c = MiniWindowController(ops);
      await c.enter(normalMin: DesktopWindow.minSize);
      ops.bounds = const Rect.fromLTWH(4000, 900, 480, 270);
      ops.areas = [mainArea];
      await c.keepOnScreen();
      expect(ops.bounds, MiniPlacement.corner(mainArea));
      // Still visible: left alone (the user put it there).
      ops.bounds = const Rect.fromLTWH(1800, 900, 480, 270);
      await c.keepOnScreen();
      expect(ops.bounds, const Rect.fromLTWH(1800, 900, 480, 270));
    });

    test('no monitor info: still a sane corner of the window', () async {
      final ops = FakeOps()..areas = [];
      final r = await MiniWindowController(ops)
          .enter(normalMin: DesktopWindow.minSize);
      expect(r.size, const Size(480, 270));
      expect(r.right, lessThanOrEqualTo(1640));
    });
  });

  test('DesktopWindow.setCompact drives the controller and the notifier',
      () async {
    final w = DesktopWindow.instance;
    final ops = FakeOps();
    w.miniOps = ops;
    w.debugReady = true;
    addTearDown(() => w.debugReady = false);
    TestWidgetsFlutterBinding.ensureInitialized();
    await w.setCompact(true);
    expect(w.compact.value, isTrue);
    expect(ops.top, isTrue);
    await w.setCompact(false);
    expect(w.compact.value, isFalse);
    expect(ops.top, isFalse);
    expect(ops.bounds, const Rect.fromLTWH(200, 100, 1440, 900));
  });
}
