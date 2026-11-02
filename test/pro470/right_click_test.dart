import 'package:flixquest/mobile/widgets/poster_card.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('right-click on a card opens its context action (PC)',
      (tester) async {
    var taps = 0;
    var context = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: Pressable(
            onTap: () => taps++,
            onLongPress: () => context++,
            child: const SizedBox(width: 120, height: 180),
          ),
        ),
      ),
    ));
    await tester.tap(find.byType(Pressable), buttons: kSecondaryButton);
    await tester.pump();
    expect(context, 1);
    expect(taps, 0);
    await tester.tap(find.byType(Pressable));
    await tester.pump();
    expect(taps, 1);
    expect(context, 1);
  });
}
