// Decimal numbers as the app language writes them (4.5.1): "9,3 GB",
// "★ 7,8" in German, "9.3 GB" in English.
import '../sources/language_policy.dart';

/// Languages that write a decimal comma.
const _commaLanguages = <String>{
  'de', 'fr', 'es', 'it', 'pt', 'ru', 'uk', 'nl', 'pl', 'tr', 'cs', 'sk', //
  'sv', 'no', 'nb', 'da', 'fi', 'hu', 'ro', 'bg', 'el', 'hr', 'sr', 'sl',
  'id', 'vi', 'lt', 'lv', 'et',
};

/// Whether [language] (default: the app language) writes "9,3".
bool usesDecimalComma([String? language]) {
  final l = normalizeLanguage(language ?? AppLanguage.current) ?? 'en';
  return _commaLanguages.contains(l);
}

/// [s] (a number written with a decimal point) in the app language.
String localDecimal(String s, [String? language]) =>
    usesDecimalComma(language) ? s.replaceAll('.', ',') : s;

extension LocalFixed on num {
  /// [toStringAsFixed] with the app language's decimal separator.
  String toLocalFixed(int fractionDigits, [String? language]) =>
      localDecimal(toStringAsFixed(fractionDigits), language);
}
