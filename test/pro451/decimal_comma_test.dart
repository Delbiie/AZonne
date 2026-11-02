import 'package:flixquest/l10n/number_format.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/stream_quality.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => AppLanguage.current = 'en');
  test('German writes a decimal comma: 9,3 GB, ★ 7,8', () {
    AppLanguage.current = 'de';
    expect(formatBytes((9.3 * 1024 * 1024 * 1024).round()), '9,3 GB');
    expect(7.8.toLocalFixed(1), '7,8');
    expect(12.toLocalFixed(0), '12');
  });
  test('English keeps the point', () {
    AppLanguage.current = 'en';
    expect(formatBytes((9.3 * 1024 * 1024 * 1024).round()), '9.3 GB');
    expect(7.8.toLocalFixed(1), '7.8');
  });
  test('explicit language and locale codes', () {
    expect(1.5.toLocalFixed(1, 'de-DE'), '1,5');
    expect(1.5.toLocalFixed(1, 'en_US'), '1.5');
    expect(usesDecimalComma('fr'), isTrue);
  });
}
