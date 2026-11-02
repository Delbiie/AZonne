import 'package:flixquest/design/design_cards.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  int cols(BuildContext c, double w) => (DesignCards.gridDelegate(c, width: w)
          as SliverGridDelegateWithFixedCrossAxisCount)
      .crossAxisCount;

  testWidgets('grid columns grow with the PC width, phone/tablet unchanged',
      (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
      ctx = c;
      return const SizedBox();
    })));
    expect(cols(ctx, 393), 3);
    expect(cols(ctx, 800), 5);
    expect(cols(ctx, 1000), 6);
    expect(cols(ctx, 1500), 7);
    expect(cols(ctx, 2140), 10);
    expect(cols(ctx, 3000), 15);
  });
}
