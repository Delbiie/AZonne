import 'package:flixquest/sources/source_list.dart';
import 'package:flixquest/sources/ui/source_chooser.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('stream languages read as names, not flag emoji', () {
    expect(languageLabel('de'), 'German');
    expect(languageLabel('EN'), 'English');
    expect(languageLabel('xx'), 'XX');
    expect(languageLabel('de').runes.any((r) => r >= 0x1F1E6), isFalse);
  });

  test('the source summary drops "0 of 0 sources" and counts one stream', () {
    expect(streamsSummary(6, 0, 0), '6 streams');
    expect(streamsSummary(1, 0, 0), '1 stream');
    expect(streamsSummary(1, 1, 3), '1 stream from 1 of 3 sources');
    expect(streamsSummary(12, 3, 4), '12 streams from 3 of 4 sources');
  });
}
