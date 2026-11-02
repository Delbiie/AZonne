// 4.7.8: Android DualSense over Bluetooth — hat axes, analog triggers, keys
// and axes acting once, release when a controller goes away.
import 'package:fake_async/fake_async.dart';
import 'package:flixquest/gamepad/pad_android.dart';
import 'package:flixquest/gamepad/pad_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

GamepadInput get pad => GamepadInput.instance;

KeyEvent down(LogicalKeyboardKey k) => KeyDownEvent(
    physicalKey: PhysicalKeyboardKey.gameButtonA,
    logicalKey: k,
    timeStamp: Duration.zero);
KeyEvent up(LogicalKeyboardKey k) => KeyUpEvent(
    physicalKey: PhysicalKeyboardKey.gameButtonA,
    logicalKey: k,
    timeStamp: Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AndroidPadSource src;
  late List<String> got;

  setUp(() {
    pad.reset();
    src = AndroidPadSource(pad);
    got = <String>[];
    pad.register((e) {
      got.add('${e.button.name}${e.repeat ? '*' : ''}');
      return true;
    });
  });
  tearDown(() => pad.reset());

  Future<void> call(String method, Object? args) =>
      src.onCall(MethodCall(method, args));

  const ds = 'DualSense Wireless Controller';

  test('hat axes move like the D-pad; a diagonal keeps its vertical part',
      () async {
    await call('devices', <String>[ds]);
    await call('hat', <int>[0, 1]);
    await call('hat', <int>[0, 0]);
    await call('hat', <int>[-1, 0]);
    await call('hat', <int>[-1, -1]);
    await call('hat', <int>[0, 0]);
    await call('hat', <int>[1, 0]);
    await call('hat', <int>[0, 0]);
    expect(got, <String>['down', 'left', 'up', 'right']);
  });

  test('hat plus the synthesized arrow key acts once, releases once', () {
    fakeAsync((fa) {
      call('devices', <String>[ds]);
      call('hat', <int>[0, 1]);
      expect(src.handleKey(down(LogicalKeyboardKey.arrowDown)), isTrue);
      fa.elapse(const Duration(milliseconds: 450));
      // The hat goes back first: the key still holds it.
      call('hat', <int>[0, 0]);
      fa.elapse(const Duration(milliseconds: 130));
      expect(src.handleKey(up(LogicalKeyboardKey.arrowDown)), isTrue);
      fa.elapse(const Duration(seconds: 2));
      expect(got, <String>['down', 'down*', 'down*']);
    });
  });

  test('L2 / R2 as trigger axes and as keys act once', () async {
    await call('devices', <String>[ds]);
    await call('trigger', <Object>[0, true]);
    expect(src.handleKey(down(LogicalKeyboardKey.gameButtonLeft2)), isTrue);
    expect(src.handleKey(up(LogicalKeyboardKey.gameButtonLeft2)), isTrue);
    await call('trigger', <Object>[0, false]);
    await call('trigger', <Object>[1, true]);
    await call('trigger', <Object>[1, false]);
    // Only the key (a phone without trigger axes).
    expect(src.handleKey(down(LogicalKeyboardKey.gameButtonRight2)), isTrue);
    expect(src.handleKey(up(LogicalKeyboardKey.gameButtonRight2)), isTrue);
    expect(got, <String>['l2', 'r2', 'r2']);
  });

  test('a controller going away releases everything held', () {
    fakeAsync((fa) {
      call('devices', <String>[ds]);
      call('hat', <int>[0, 1]);
      src.handleKey(down(LogicalKeyboardKey.arrowRight));
      fa.elapse(const Duration(milliseconds: 100));
      call('devices', const <String>[]);
      fa.elapse(const Duration(seconds: 3));
      expect(got, <String>['down', 'right'],
          reason: 'no repeats after removal');
      // Reconnected: the hat starts fresh.
      call('devices', <String>[ds]);
      call('hat', <int>[0, 1]);
      call('hat', <int>[0, 0]);
      expect(got.last, 'down');
      expect(got.length, 3);
    });
  });

  test('a second pad going away also releases (any removal)', () {
    fakeAsync((fa) {
      call('devices', <String>[ds, 'Xbox Wireless Controller']);
      call('trigger', <Object>[1, true]);
      fa.elapse(const Duration(milliseconds: 100));
      call('devices', <String>[ds]);
      call('trigger', <Object>[1, false]);
      call('trigger', <Object>[1, true]);
      expect(got, <String>['r2', 'r2']);
      expect(pad.present, isTrue);
    });
  });

  test('right stick scrolls through the layer', () async {
    await call('devices', <String>[ds]);
    await call('stick', <double>[0, 0.9]);
    await call('stick', <double>[0, 0]);
    expect(got, isEmpty, reason: 'the stick is not a button');
  });
}
