import 'package:flixquest/mobile/screens/new_and_hot_screen.dart';
import 'package:flixquest/mobile/screens/search_screen.dart';
import 'package:flixquest/mobile/widgets/episodes_section.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('New & Hot cards fill wide windows with more columns', () {
    expect(hotColumnsFor(390), 1);
    expect(hotColumnsFor(800), 1);
    expect(hotColumnsFor(1280), 2);
    expect(hotColumnsFor(1920), 3);
    expect(hotColumnsFor(2560), 4);
    expect(hotColumnsFor(3440), 4);
  });

  test('search list flows into columns on wide windows', () {
    expect(searchColumnsFor(390), 1);
    expect(searchColumnsFor(999), 1);
    expect(searchColumnsFor(1280), 2);
    expect(searchColumnsFor(1920), 3);
    expect(searchColumnsFor(3440), 4);
  });

  test('episodes split into columns only on very wide sections', () {
    expect(episodeColumnsFor(double.infinity), 1);
    expect(episodeColumnsFor(900), 1);
    expect(episodeColumnsFor(1399), 1);
    expect(episodeColumnsFor(1500), 2);
    expect(episodeColumnsFor(2400), 3);
  });
}
