// The 4.4.1 overlap helpers catch what they claim and nothing more.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'word_breaks.dart';

Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  testWidgets('labels pushed into each other are reported', (tester) async {
    await tester.pumpWidget(_wrap(Column(children: <Widget>[
      const Text('Alpha'),
      Transform.translate(
          offset: const Offset(0, -10), child: const Text('Beta')),
    ])));
    expect(() => expectNoOverlappingText(tester, 'x'), throwsA(anything));
  });

  testWidgets('stacked, offstage and hidden labels are not', (tester) async {
    await tester.pumpWidget(_wrap(Column(children: <Widget>[
      const Stack(children: <Widget>[Text('Alpha'), Text('Beta')]),
      const Offstage(child: Text('Gamma')),
      const Opacity(opacity: 0, child: Text('Delta')),
      Transform.translate(
          offset: const Offset(0, -60),
          child: const Offstage(child: Text('Epsilon'))),
    ])));
    expectNoOverlappingText(tester, 'x');
  });

  testWidgets('a word split over two lines is reported', (tester) async {
    await tester.pumpWidget(_wrap(const Center(
        child: SizedBox(width: 60, child: Text('Erscheinungsdatum')))));
    expect(brokenWords(tester), isNotEmpty);
    await tester.pumpWidget(_wrap(
        const Center(child: SizedBox(width: 60, child: Text('Ein Tag')))));
    expect(brokenWords(tester), isEmpty);
  });

  // Wholly under the bar counts as scrolled away; half under is caught.
  testWidgets('text under the page bar is reported', (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(title: const Text('Bar')),
      body: const Padding(
          padding: EdgeInsets.only(top: 46), child: Text('Half hidden')),
    )));
    expect(() => expectClearOfBar(tester, 'x'), throwsA(anything));
  });
}
