// 4.7.1: English words the German UI still showed (F audit).
import 'package:flixquest/addons/ui/addon_kit.dart';
import 'package:flixquest/functions/tmdb_localize.dart';
import 'package:flixquest/l10n/tx.dart';
import 'package:flixquest/models/movie.dart' as m;
import 'package:flixquest/models/tv.dart' as t;
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_list.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => AppLanguage.current = 'en');

  test('source sort and type labels follow the app language', () {
    AppLanguage.current = 'en';
    expect(SourceSort.best.label, 'Best match');
    expect(SourceType.direct.label, 'Direct');
    AppLanguage.current = 'de';
    expect(SourceSort.values.map((s) => s.label), [
      'Beste Übereinstimmung',
      'Qualität',
      'Größe',
      'Bitrate',
      'Seeder',
      'Add-on',
    ]);
    expect(SourceType.direct.label, 'Direkt');
    expect(SourceType.torrent.label, 'Torrent');
  });

  test('TMDB status is shown in the app language', () {
    AppLanguage.current = 'de';
    expect(tmdbStatusLabel('Released'), 'Veröffentlicht');
    expect(tmdbStatusLabel('Returning Series'), 'Wird fortgesetzt');
    expect(tmdbStatusLabel('Ended'), 'Beendet');
    expect(tmdbStatusLabel('Canceled'), 'Abgesetzt');
    expect(tmdbStatusLabel('Something new'), 'Something new');
    expect(tmdbStatusLabel(null), isNull);
    AppLanguage.current = 'en';
    expect(tmdbStatusLabel('Released'), 'Released');
  });

  test('spoken languages use the app-language name when known', () {
    AppLanguage.current = 'de';
    final a = m.SpokenLanguages.fromJson(
        {'english_name': 'German', 'iso_639_1': 'de'});
    final b = t.SpokenLanguages.fromJson(
        {'english_name': 'English', 'iso_639_1': 'en'});
    final c = m.SpokenLanguages.fromJson({'english_name': 'Klingon'});
    expect(a.displayName, 'Deutsch');
    expect(b.displayName, 'Englisch');
    expect(c.displayName, 'Klingon');
    expect(a.toJson()['iso_639_1'], 'de');
  });

  test('bundled design add-on names are translated, others are not', () {
    AppLanguage.current = 'de';
    expect(addonDisplayName('Netflix-style'), 'Netflix-Stil');
    expect(addonDisplayName('Disney+-style'), 'Disney+-Stil');
    expect(addonDisplayName('Cinema Lists'), 'Cinema Lists');
  });

  test('playlist count is translated', () {
    AppLanguage.current = 'de';
    expect(tx('{0} playlists', [4]), '4 Playlists');
    expect(tx('1 playlist'), '1 Playlist');
  });
}
