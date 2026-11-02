import 'dart:async';

import 'package:flixquest/perf/settled_future.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Widget host(Future<int> f, List<ConnectionState> seen) => Directionality(
        textDirection: TextDirection.ltr,
        child: SettledFutureBuilder<int>(
          future: f,
          builder: (_, s) {
            seen.add(s.connectionState);
            return Text('${s.data}');
          },
        ),
      );

  testWidgets('a settled future builds done on the first frame',
      (tester) async {
    final f = Future<int>.value(7);
    final first = <ConnectionState>[];
    await tester.pumpWidget(host(f, first));
    await tester.pump();
    expect(first.first, ConnectionState.waiting, reason: 'unseen future');
    expect(find.text('7'), findsOneWidget);

    // A row recreated after scrolling back: no waiting frame.
    await tester.pumpWidget(const SizedBox());
    final again = <ConnectionState>[];
    await tester.pumpWidget(host(f, again));
    expect(again, [ConnectionState.done]);
    expect(find.text('7'), findsOneWidget);
  });

  testWidgets('errors are remembered too', (tester) async {
    final f = track(Future<int>.error(StateError('x')));
    await tester.pump();
    expect(settledSnapshot<int>(f)?.hasError, isTrue);
  });

  test('unsettled futures have no snapshot', () {
    expect(settledSnapshot<int>(track(Completer<int>().future)), isNull);
  });
}
