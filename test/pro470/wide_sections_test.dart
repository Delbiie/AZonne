// 4.7.0 A5: wide settings pages (category list + balanced columns).
import 'package:flixquest/mobile/widgets/page_kit.dart';
import 'package:flixquest/mobile/widgets/settings_kit.dart';
import 'package:flixquest/mobile/widgets/wide_sections.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('splitInto keeps reading order and balances heights', () {
    expect(WideSections.splitInto(<int>[4], 2), <int>[0]);
    expect(WideSections.splitInto(<int>[4, 4], 2), <int>[0, 1]);
    expect(WideSections.splitInto(<int>[4, 9, 2, 3, 2, 4], 2), <int>[0, 2]);
    expect(WideSections.splitInto(<int>[3, 3, 3, 3, 3, 3], 3), <int>[0, 2, 4]);
    expect(WideSections.splitInto(<int>[1, 1], 3), <int>[0, 1]);
  });

  testWidgets('nav lists every group; tapping scrolls it into view',
      (tester) async {
    tester.view.physicalSize = const Size(1600, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final groups = <SettingsGroup>[
      for (var g = 0; g < 8; g++)
        SettingsGroup(title: 'Group $g', children: <Widget>[
          for (var r = 0; r < 4; r++)
            ListRow(label: 'Row $g.$r', icon: Icons.circle),
        ]),
    ];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: WideSections(sections: <WideSection>[
          for (final g in groups) WideSection.group(g)
        ]),
      ),
    ));
    for (var g = 0; g < 8; g++) {
      expect(find.byKey(ValueKey<String>('wide-nav-$g')), findsOneWidget);
    }
    // Two columns: Group 0 and Group 4 side by side.
    final a = tester.getRect(find.text('Row 0.0'));
    final b = tester.getRect(find.text('Row 4.0'));
    expect(b.left, greaterThan(a.right));
    await tester.tap(find.byKey(const ValueKey<String>('wide-nav-3')));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Row 3.0')).top, lessThan(700));
  });
}
