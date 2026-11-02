// 4.7.9: the Windows resize-hang diagnostics (DiagLog) and the hidden
// FQ_NO_RAWHID=1 safe mode of the controller reader.
import 'package:flixquest/desktop/diag_log.dart';
import 'package:flixquest/gamepad/pad_core.dart';
import 'package:flixquest/gamepad/pad_windows.dart';
import 'package:flutter_test/flutter_test.dart';

import '../pro478/hid_pad_test.dart' show FakeHid;

final pad = GamepadInput.instance;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('FQ_NO_RAWHID', () {
    tearDown(() {
      WindowsPadSource.debugEnvironment = null;
      pad.reset();
    });

    test('is off unless set to 1', () {
      WindowsPadSource.debugEnvironment = const {};
      expect(WindowsPadSource.rawHidDisabled, isFalse);
      WindowsPadSource.debugEnvironment = const {'FQ_NO_RAWHID': '0'};
      expect(WindowsPadSource.rawHidDisabled, isFalse);
      WindowsPadSource.debugEnvironment = const {'FQ_NO_RAWHID': '1'};
      expect(WindowsPadSource.rawHidDisabled, isTrue);
    });

    testWidgets('=1: the raw HID reader is never started', (t) async {
      WindowsPadSource.debugEnvironment = const {'FQ_NO_RAWHID': '1'};
      final hid = FakeHid();
      final src = WindowsPadSource(pad, hid: hid);
      await t.runAsync(src.start);
      expect(hid.started, isFalse);
      expect(src.hidActive, isFalse);
      src.stop();
      expect(hid.stopped, isFalse);
    });

    testWidgets('unset: the raw HID reader starts', (t) async {
      WindowsPadSource.debugEnvironment = const {};
      final hid = FakeHid();
      final src = WindowsPadSource(pad, hid: hid);
      await t.runAsync(src.start);
      expect(hid.started, isTrue);
      expect(src.hidActive, isTrue);
      src.stop();
      expect(hid.stopped, isTrue);
    });
  });

  group('DiagLog', () {
    final log = DiagLog.instance;
    setUp(() {
      DiagLog.debugEnabledOverride = true;
      log.debugLines = <String>[];
    });
    tearDown(() {
      log.debugReset();
      log.debugLines = null;
      DiagLog.debugEnabledOverride = null;
    });

    test('timestamped lines, session header and metrics', () {
      log.start(version: '4.7.9');
      log.window('resize started');
      log.log('pad: stop');
      final lines = log.debugLines!;
      final stamp = RegExp(r'^\d{4}-\d\d-\d\d \d\d:\d\d:\d\d\.\d{3} ');
      expect(lines.every(stamp.hasMatch), isTrue, reason: '$lines');
      expect(lines.first, contains('session start 4.7.9'));
      expect(lines.any((l) => l.contains('metrics: ')), isTrue);
      expect(lines.any((l) => l.endsWith('window: resize started')), isTrue);
      expect(lines.last, endsWith('pad: stop'));
    });

    test('a session stops at the line cap', () {
      for (var i = 0; i < DiagLog.sessionCap + 50; i++) {
        log.log('x');
      }
      expect(log.debugLines!.length, DiagLog.sessionCap + 1);
      expect(log.debugLines!.last, contains('log cap reached'));
    });

    test('off: nothing is written', () {
      DiagLog.debugEnabledOverride = false;
      log.log('x');
      log.window('resized');
      expect(log.debugLines, isEmpty);
    });
  });
}
