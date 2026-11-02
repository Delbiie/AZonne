// 4.7.7: the PC window sizes and states a user drags / snaps through.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class SweepSize {
  const SweepSize(this.id, this.width, this.height, this.dpr,
      {this.fullScreen = false});
  final String id;

  /// Logical (DIP) size of the window's client area.
  final double width, height, dpr;
  final bool fullScreen;

  Size get logical => Size(width, height);

  void apply(WidgetTester tester) {
    tester.view.physicalSize = Size(width * dpr, height * dpr);
    tester.view.devicePixelRatio = dpr;
    tester.view.padding = FakeViewPadding.zero;
    tester.view.viewPadding = FakeViewPadding.zero;
  }
}

/// Windowed (title bar) and full screen, small to huge and back, the way a
/// window edge drag and the snap layouts move through them.
const sweepSizes = <SweepSize>[
  SweepSize('1920x1080_full', 1920, 1080, 1, fullScreen: true),
  SweepSize('1366x768', 1366, 768, 1),
  SweepSize('1280x720', 1280, 720, 1),
  SweepSize('1024x640', 1024, 640, 1),
  SweepSize('960x540_quarter', 960, 540, 1),
  SweepSize('800x500_min', 800, 500, 1),
  SweepSize('960x1040_half', 960, 1040, 1),
  SweepSize('1280x1400_half4k150', 1280, 1400, 1.5),
  SweepSize('1440x900', 1440, 900, 1),
  SweepSize('1599x900', 1599, 900, 1),
  SweepSize('1601x900', 1601, 900, 1),
  SweepSize('1920x1050_max', 1920, 1050, 1),
  SweepSize('2560x1080_uw', 2560, 1080, 1, fullScreen: true),
  SweepSize('3440x1440_uw', 3440, 1440, 1),
  SweepSize('3840x2160_4k100', 3840, 2160, 1, fullScreen: true),
  SweepSize('2560x1440_4k150', 2560, 1440, 1.5, fullScreen: true),
  SweepSize('1920x1080_4k200', 1920, 1080, 2, fullScreen: true),
  SweepSize('1280x720_125', 1280, 720, 1.25),
  SweepSize('800x500_min_200', 800, 500, 2),
  SweepSize('1920x1080_back', 1920, 1080, 1, fullScreen: true),
];
