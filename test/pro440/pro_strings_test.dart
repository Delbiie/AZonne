// Item 7 (4.4.0): every Pro string has German, placeholders survive, the
// base translation covers every key, and the language switches live.
import 'dart:convert';
import 'dart:io';

import 'package:flixquest/l10n/live_language.dart';
import 'package:flixquest/l10n/pro_strings.g.dart';
import 'package:flixquest/l10n/tx.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Simple single-quoted tx('…') literals in lib/ (the generator handles the
/// rest; this is an independent cross-check).
Set<String> _txLiterals() {
  final re = RegExp(r"\btx\(\s*'((?:[^'\\]|\\.)*)'\s*[,)]");
  final out = <String>{};
  for (final f in Directory('lib').listSync(recursive: true)) {
    if (f is! File || !f.path.endsWith('.dart') || f.path.endsWith('.g.dart')) {
      continue;
    }
    for (final m in re.allMatches(f.readAsStringSync())) {
      final s = m.group(1)!;
      if (s.contains(r'$')) continue;
      out.add(s
          .replaceAll(r"\'", "'")
          .replaceAll(r'\n', '\n')
          .replaceAll(r'\\', '\\'));
    }
  }
  return out;
}

void main() {
  tearDown(() => AppLanguage.current = 'en');

  test('every tx() string in lib has a German entry', () {
    final de = proStrings['de']!;
    final keys = _txLiterals();
    expect(keys.length, greaterThan(300));
    final missing = keys.where((k) => !de.containsKey(k)).toList();
    expect(missing, isEmpty);
  });

  test('German entries keep their {n} placeholders and are non-empty', () {
    final ph = RegExp(r'\{\d+\}');
    proStrings['de']!.forEach((en, de) {
      expect(de.trim(), isNotEmpty, reason: en);
      final a = ph.allMatches(en).map((m) => m[0]).toList()..sort();
      final b = ph.allMatches(de).map((m) => m[0]).toList()..sort();
      expect(b, a, reason: en);
    });
  });

  test('German uses du, not Sie', () {
    // Polite forms mid-sentence ("Sie" opening a sentence can mean "it").
    final sie = RegExp(r'[a-zäöüß,] (Sie|Ihr|Ihre|Ihren|Ihrem|Ihres|Ihnen)\b');
    final all = <String>[
      ...proStrings['de']!.values,
      ...(jsonDecode(File('assets/translations/de.json').readAsStringSync())
              as Map<String, dynamic>)
          .values
          .whereType<String>(),
    ];
    for (final de in all) {
      expect(sie.hasMatch(de), isFalse, reason: de);
    }
  });

  test('de.json covers every en.json key', () {
    final en =
        jsonDecode(File('assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>;
    final de =
        jsonDecode(File('assets/translations/de.json').readAsStringSync())
            as Map<String, dynamic>;
    expect(en.keys.where((k) => !de.containsKey(k)).toList(), isEmpty);
  });

  test('tx falls back to English and fills arguments', () {
    AppLanguage.current = 'en';
    expect(tx('Season {0}', <Object?>[2]), 'Season 2');
    AppLanguage.current = 'de';
    expect(tx('Season {0}', <Object?>[2]), 'Staffel 2');
    expect(tx('Not a known string'), 'Not a known string');
    AppLanguage.current = 'es';
    expect(tx('Cancel'), 'Cancel');
  });

  testWidgets('rebuildAllElements refreshes const widgets after a switch',
      (tester) async {
    AppLanguage.current = 'en';
    await tester.pumpWidget(const MaterialApp(home: _Label()));
    expect(find.text('Cancel'), findsOneWidget);
    AppLanguage.current = 'de';
    rebuildAllElements();
    await tester.pump();
    expect(find.text('Abbrechen'), findsOneWidget);
  });
}

class _Label extends StatelessWidget {
  const _Label();
  @override
  Widget build(BuildContext context) => Text(tx('Cancel'));
}
