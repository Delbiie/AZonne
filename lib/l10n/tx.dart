import '../sources/language_policy.dart' show AppLanguage;
import 'pro_strings.g.dart';

/// Pro UI text in the app language. [en] is the English text and the
/// lookup key (generated from l10n_src/pro_strings.json); `{0}`, `{1}`, …
/// are filled from [args]. Read at build time, so a language switch shows
/// at once (the switch rebuilds the app).
String tx(String en, [List<Object?> args = const <Object?>[]]) {
  final table = proStrings[AppLanguage.current];
  var s = table?[en] ?? en;
  for (var i = 0; i < args.length; i++) {
    s = s.replaceAll('{$i}', '${args[i]}');
  }
  return s;
}
