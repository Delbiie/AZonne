// 4.7.5 L1: once a torrent file has played, its real audio tracks are the
// language evidence (ranking, upgrade rule, picker flags), not the name.
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/desktop/player/desktop_language.dart';
import 'package:flixquest/sources/audio_choice.dart';
import 'package:flixquest/sources/audio_evidence.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/torrent_upgrade.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pro450/language_preference_test.dart' show torrent, direct;

const caps = DeviceCapabilities(maxHeight: 2160, hevc: true);
const de = RankingPrefs(
    capabilities: caps,
    preferredLanguages: ['de', 'en'],
    originalLanguage: 'en');

void main() {
  setUp(() => AudioEvidence.instance = AudioEvidence.memory());

  test('kept per torrent file, and per stable link for direct/debrid', () {
    final t = torrent('Film.2023.1080p.WEB');
    expect(audioEvidenceKey(t), startsWith('bt:'));
    expect(audioEvidenceKey(t), endsWith(':-1'));
    // 5.1.0: a link (a resolved TorBox/Usenet stream keeps its magnet or NZB
    // URL) also remembers the tracks it really had, keyed by the URL so a
    // different link does not inherit them.
    final d = direct('Film 1080p');
    final key = audioEvidenceKey(d);
    expect(key, startsWith('stream:'));
    expect(audioEvidenceKey(d), key);
    expect(audioEvidenceKey(direct('Film 1080p')), isNot(key));
    expect(
        audioEvidenceKey(SourceCandidate.addon(StremioStream(
            name: 'Y', ytId: 'abc', addonName: 'Y'))),
        isNull);
  });

  test('what the tracks prove: named, playable tracks only', () {
    expect(
        languagesOfTracks(const [
          AudioTrackInfo(language: 'ger'),
          AudioTrackInfo(language: 'eng'),
          AudioTrackInfo(language: 'fre', supported: false),
          AudioTrackInfo(language: 'und'),
        ]),
        {'de', 'en'});
    expect(languagesOfTracks(const [AudioTrackInfo(language: 'und')]), isNull);
    expect(languagesOfTracks(const [AudioTrackInfo()]), isNull);
    expect(languagesOfTracks(const []), isNull);
    expect(languagesOfTracks(const [AudioTrackInfo(label: 'Deutsch')]), {'de'});
  });

  test('the real tracks win over the name in the ranking', () {
    // Named GERMAN but English only inside; an unnamed file with German.
    final fake = torrent('Film.2023.GERMAN.1080p.WEB');
    final plain = torrent('Film.2023.1080p.WEB');
    expect(rankCandidates([plain, fake], de).first.candidate, fake);
    final ev = AudioEvidence.instance;
    expect(
        ev.record(
            audioEvidenceKey(fake), const [AudioTrackInfo(language: 'eng')]),
        isTrue);
    expect(
        ev.record(audioEvidenceKey(plain), const [
          AudioTrackInfo(language: 'ger'),
          AudioTrackInfo(language: 'eng')
        ]),
        isTrue);
    expect(candidateLanguages(fake, 'en'), {'en'});
    expect(candidateLanguages(plain, 'en'), {'de', 'en'});
    expect(rankCandidates([fake, plain], de).first.candidate, plain);
    // The same tracks again change nothing.
    expect(
        ev.record(
            audioEvidenceKey(fake), const [AudioTrackInfo(language: 'eng')]),
        isFalse);
  });

  test('the upgrade language rule uses the real tracks', () {
    final playing = torrent('Film.2023.GERMAN.720p.WEB');
    final up = torrent('Film.2023.1080p.WEB');
    expect(upgradeLanguageAllowed(playing, up, de), isFalse, reason: 'de->?');
    AudioEvidence.instance
        .record(audioEvidenceKey(up), const [AudioTrackInfo(language: 'ger')]);
    expect(upgradeLanguageAllowed(playing, up, de), isTrue);
  });

  test('the desktop player records the file tracks', () {
    final t = torrent('Film.2023.1080p.WEB');
    final key = audioEvidenceKey(t);
    final p = DesktopLanguagePolicy(
        appLanguage: 'de',
        hints: StreamLanguageHints(evidenceKey: key),
        choices: AudioChoiceStore.memory());
    final tracks = Tracks(audio: [
      AudioTrack.auto(),
      AudioTrack.no(),
      const AudioTrack('1', null, 'eng'),
      const AudioTrack('2', 'Deutsch', 'ger'),
    ]);
    p.plan(tracks, Track(audio: tracks.audio[2]), const []);
    expect(AudioEvidence.instance.of(key), {'en', 'de'});
  });

  test('survives a restart; capped', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final a = AudioEvidence.fresh();
    await a.ensureLoaded();
    a.record('bt:x:0', const [AudioTrackInfo(language: 'ger')]);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    final b = AudioEvidence.fresh();
    await b.ensureLoaded();
    expect(b.of('bt:x:0'), {'de'});
    for (var i = 0; i < AudioEvidence.maxFiles + 5; i++) {
      b.record('bt:$i:0', const [AudioTrackInfo(language: 'eng')]);
    }
    expect(b.of('bt:x:0'), isNull, reason: 'oldest dropped');
    expect(b.of('bt:${AudioEvidence.maxFiles + 4}:0'), {'en'});
  });
}
