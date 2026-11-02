import 'package:flixquest/desktop/player/desktop_language.dart';
import 'package:flixquest/sources/audio_choice.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';

AudioTrack a(String id, String? lang, {String? title, bool def = false}) =>
    AudioTrack(id, title, lang, isDefault: def);

void main() {
  final multi = Tracks(audio: [
    AudioTrack.auto(),
    AudioTrack.no(),
    a('1', 'jpn', def: true),
    a('2', 'eng'),
    a('3', 'ger', title: 'Deutsch'),
  ]);
  Track cur(String id) =>
      Track(audio: multi.audio.firstWhere((t) => t.id == id));

  test('every real track of the file is listed', () {
    expect(realAudio(multi).map((t) => t.id), ['1', '2', '3']);
  });

  test('app language first, then English, then the file default', () {
    final de = DesktopLanguagePolicy(
        appLanguage: 'de', choices: AudioChoiceStore.memory());
    expect(de.plan(multi, cur('1'), const []).audio?.id, '3');
    final fr = DesktopLanguagePolicy(
        appLanguage: 'fr', choices: AudioChoiceStore.memory());
    expect(fr.plan(multi, cur('1'), const []).audio?.id, '2');
    final noEn = Tracks(audio: [a('1', 'jpn', def: true), a('2', 'kor')]);
    final p = fr.plan(noEn, Track(audio: noEn.audio.first), const []);
    expect(p.audio, isNull); // the file's default stays
  });

  test('a manual pick is kept', () async {
    final de = DesktopLanguagePolicy(
        appLanguage: 'de', choices: AudioChoiceStore.memory());
    await de.userPickedAudio(multi.audio[2]);
    expect(de.plan(multi, cur('1'), const []).audio, isNull);
  });
}
