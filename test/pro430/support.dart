import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Real fonts so goldens read like the app.
Future<void> loadTestFonts() async {
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final f in files) {
      if (!File(f).existsSync()) continue;
      loader.addFont(Future<ByteData>.value(
          ByteData.view(File(f).readAsBytesSync().buffer)));
    }
    await loader.load();
  }

  await load('Roboto', <String>['assets/fonts/Figtree/Figtree-Medium.ttf']);
  await load('FigtreeBold', <String>['assets/fonts/Figtree/Figtree-Bold.ttf']);
  await load('FigtreeSB', <String>['assets/fonts/Figtree/Figtree-SemiBold.ttf']);
  await load('Figtree', <String>['assets/fonts/Figtree/Figtree-Regular.ttf']);
  final root = Platform.environment['FLUTTER_ROOT'] ??
      File(Platform.resolvedExecutable)
          .parent
          .parent
          .parent
          .parent
          .parent
          .parent
          .path;
  final icons = File(
      '$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
  if (icons.existsSync()) await load('MaterialIcons', <String>[icons.path]);
}

void phoneView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
}

Widget testApp(Widget home) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        brightness: Brightness.dark,
        colorSchemeSeed: const Color(0xFFF57C00),
        fontFamily: 'Roboto',
      ),
      home: home,
    );

/// Golden under test/pro430/goldens, copied to /workspace/screens/v430.
Future<void> shot430(String name, [Finder? finder]) async {
  await expectLater(finder ?? find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'));
  final f = File('test/pro430/goldens/$name.png');
  final out = Directory('/workspace/screens/v430');
  if (f.existsSync() && out.existsSync()) {
    f.copySync('${out.path}/$name.png');
  }
}
