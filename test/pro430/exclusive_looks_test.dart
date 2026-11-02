import 'dart:convert';

import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/ui/active_look.dart';
import 'package:flixquest/addons/ui/design_picker.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _design(String id, String accent) => <String, dynamic>{
      'flixquest': 1,
      'id': id,
      'name': 'Design $id',
      'theme': <String, dynamic>{'accent': accent},
    };

Map<String, dynamic> _sounds(String id) => <String, dynamic>{
      'flixquest': 1,
      'id': id,
      'name': 'Sounds $id',
      'sounds': <String, dynamic>{'tap': 'https://example.com/$id.wav'},
    };

Map<String, dynamic> _layout(String id, List<String> home) => <String, dynamic>{
      'flixquest': 1,
      'id': id,
      'name': 'Layout $id',
      'layout': <String, dynamic>{'home': home},
    };

Map<String, dynamic> _record(Map<String, dynamic> json,
        {bool enabled = true}) =>
    <String, dynamic>{'kind': 'flixquest', 'json': json, 'enabled': enabled};

void main() {
  test('migration: several active designs/sounds/layouts become one each',
      () async {
    final storage = MemoryAddonStorage(jsonEncode(<Object>[
      _record(_design('a', '#FF0000')),
      _record(_design('b', '#00FF00')),
      _record(_sounds('s1')),
      _record(_sounds('s2')),
      _record(_layout('l1', <String>['my_list'])),
      _record(_layout('l2', <String>['trending'])),
    ]));
    final store = AddonStore(storage);
    await store.load();
    expect(store.activeFor(LookSlot.design)!.id, 'a');
    expect(store.activeFor(LookSlot.sounds)!.id, 's1');
    expect(store.activeFor(LookSlot.layout)!.id, 'l1');
    expect(store.enabled.map((a) => a.id), <String>['a', 's1', 'l1']);
    // The runners-up are still installed and offered for Revert.
    expect(store.all, hasLength(6));
    expect(store.previousFor(LookSlot.design)!.id, 'b');
    expect(store.sounds.tap, 'https://example.com/s1.wav');
    expect(store.layout.order, <String>['my_list']);
    // And it was saved, so the next launch doesn't redo it.
    final saved = jsonDecode(storage.value!) as List;
    expect(saved.where((r) => (r as Map)['enabled'] == true), hasLength(3));
  });

  test('turning one on turns the other off; revert switches back', () async {
    final store = AddonStore(MemoryAddonStorage());
    await store.load();
    await store.installJson(_sounds('s1'));
    await store.installJson(_sounds('s2'));
    // Installing a second sound pack makes it the active one.
    expect(store.activeFor(LookSlot.sounds)!.id, 's2');
    expect(store.all.firstWhere((a) => a.id == 's1').enabled, isFalse);

    final replaced = await store.setEnabled('flixquest:s1', true);
    expect(replaced.single.id, 's2');
    expect(store.activeFor(LookSlot.sounds)!.id, 's1');
    expect(store.previousFor(LookSlot.sounds)!.id, 's2');

    final back = await store.revert(LookSlot.sounds);
    expect(back!.id, 's2');
    expect(store.activeFor(LookSlot.sounds)!.id, 's2');
    expect(store.previousFor(LookSlot.sounds)!.id, 's1');

    // Slots don't interfere: a layout leaves the sound pack alone.
    await store.installJson(_layout('l', <String>['hero']));
    expect(store.activeFor(LookSlot.sounds)!.id, 's2');
    expect(store.activeFor(LookSlot.layout)!.id, 'l');

    await store.deactivateSlot(LookSlot.sounds);
    expect(store.activeFor(LookSlot.sounds), isNull);
    expect(store.sounds.isEmpty, isTrue);
  });

  test('choosing a preset turns off a non-preset design; revert restores it',
      () async {
    final store = AddonStore(MemoryAddonStorage());
    await store.load();
    await store.installJson(_design('mine', '#123456'));
    expect(store.theme.accent, isNotNull);
    final netflix = AppDesign.presets.firstWhere((d) => d.id == 'netflix');
    await chooseDesign(netflix, store: store);
    expect(store.design.id, 'netflix');
    expect(store.enabled.where((a) => a.lookSlot == LookSlot.design),
        hasLength(1));
    expect(store.previousFor(LookSlot.design)!.id, 'mine');

    final prime = AppDesign.presets.firstWhere((d) => d.id == 'prime');
    await chooseDesign(prime, store: store);
    expect(store.design.id, 'prime');
    expect(store.previousFor(LookSlot.design)!.key,
        DesignPresets.keys.firstWhere((k) => k.contains('netflix')));

    await store.revert(LookSlot.design);
    expect(store.design.id, 'netflix');
    // A design's bundled layout applies while no layout add-on is on.
    expect(store.layout.isEmpty, isFalse);
  });

  testWidgets('the panel shows each slot, reverts and switches',
      (tester) async {
    final store = AddonStore(MemoryAddonStorage());
    await tester.runAsync(() async {
      await store.load();
      await store.installJson(_sounds('s1'));
      await store.installJson(_sounds('s2'));
    });
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ListenableBuilder(
          listenable: store,
          builder: (context, _) => ActiveLookPanel(store: store),
        ),
      ),
    ));
    expect(find.text('Sounds s2'), findsOneWidget);
    expect(find.byKey(const ValueKey('look-design')), findsNothing);
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('look-revert-sounds')));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpAndSettle();
    expect(find.text('Sounds s1'), findsOneWidget);
    expect(find.text('Revert to Sounds s2'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('look-switch-sounds')));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byKey(const ValueKey('look-option-builtin')));
      await Future<void>.delayed(const Duration(milliseconds: 20));
    });
    await tester.pumpAndSettle();
    expect(store.activeFor(LookSlot.sounds), isNull);
    expect(find.text('Built-in'), findsOneWidget);
  });
}
