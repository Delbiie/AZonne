// 4.7.5 T2: the buffering screen shows % of the required prebuffer, the
// wait, peers and speed, in English and German.
import 'package:flixquest/sources/language_policy.dart' show AppLanguage;
import 'package:flixquest/sources/ui/torrent_buffering_view.dart';
import 'package:flixquest/torrent/prebuffer.dart';
import 'package:flixquest/torrent/torrent_engine.dart';
import 'package:flixquest/torrent/torrent_session.dart';
import 'package:flixquest/torrent/warmup.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const mb = 1024 * 1024;

TorrentProgress buffering({double rate = 2.0 * mb, int have = 25 * mb}) =>
    TorrentProgress(
      TorrentPhase.buffering,
      const TorrentStatus(
        id: 'h1',
        hasInfo: true,
        peers: 14,
        seeds: 6,
        downSpeed: 2.0 * mb,
        fileSize: 2048 * mb,
        file: 'Sintel.2010.1080p.mkv',
      ),
      plan: const PrebufferPlan(
          requiredBytes: 100 * mb,
          requiredSeconds: 300,
          bitrate: .34 * mb,
          rate: 2.0 * mb,
          fileSize: 2048 * mb),
      have: have,
      rate: rate,
    );

Widget view(TorrentProgress p) => MaterialApp(
    home: TorrentBufferingView(progress: p, title: 'Sintel', onCancel: () {}));

void main() {
  tearDown(() => AppLanguage.current = 'en');

  test('formatWait', () {
    expect(formatWait(12.2), 'about 13 s');
    expect(formatWait(200), 'about 4 min');
    expect(formatWait(double.infinity), 'waiting for data');
    expect(waitSecondsOf(buffering()), closeTo(37.5, .01));
    expect(waitSecondsOf(buffering(rate: 0)), closeTo(37.5, .01),
        reason: 'no live median yet: the plan rate');
  });

  for (final (lang, pct, eta, peers)
      in const <(String, String, String, String)>[
    (
      'en',
      'Buffering 25% of 100 MB needed',
      'about 38 s',
      '14 peers · 6 seeds'
    ),
    (
      'de',
      'Puffert 25 % von benötigten 100 MB',
      'noch etwa 38 s',
      '14 Peers · 6 Seeds'
    ),
  ]) {
    testWidgets('% of the required buffer, wait, peers, speed ($lang)',
        (tester) async {
      AppLanguage.current = lang;
      await tester.pumpWidget(view(buffering()));
      expect(find.text(pct), findsOneWidget);
      expect(find.text(eta), findsOneWidget);
      expect(find.text(peers), findsOneWidget);
      expect(find.textContaining('2'), findsWidgets);
      final bar = tester.widget<LinearProgressIndicator>(
          find.byKey(const ValueKey<String>('torrent-buffer-bar')));
      expect(bar.value, closeTo(.25, .001));
      expect(bar.semanticsLabel, lang == 'en' ? 'Buffer' : 'Puffer');
    });
  }

  testWidgets('no plan yet: the engine percentage, no wait', (tester) async {
    await tester.pumpWidget(view(const TorrentProgress(TorrentPhase.checking,
        TorrentStatus(id: 'h1', hasInfo: true, peers: 3, downSpeed: 1024))));
    expect(find.byKey(const ValueKey<String>('torrent-eta')), findsNothing);
    expect(find.textContaining('Checking source… 3 peers'), findsOneWidget);
  });

  // 4.7.5 W: while warming up the screen says so, never "too slow".
  for (final (lang, finding, gaining) in const <(String, String, String)>[
    ('en', 'Finding peers… 0 peers, 12 s', 'Gaining speed… 7 peers, '),
    ('de', 'Suche Peers… 0 Peers, 12 s', 'Geschwindigkeit steigt… 7 Peers, '),
  ]) {
    testWidgets('warm-up: finding peers, gaining speed ($lang)',
        (tester) async {
      AppLanguage.current = lang;
      await tester.pumpWidget(view(const TorrentProgress(
          TorrentPhase.checking, TorrentStatus(id: 'h1', hasInfo: true),
          warmup: WarmupStage.findingPeers, waited: Duration(seconds: 12))));
      expect(find.text(finding), findsOneWidget);
      await tester.pumpWidget(view(const TorrentProgress(TorrentPhase.checking,
          TorrentStatus(id: 'h1', hasInfo: true, peers: 7, downSpeed: 300000),
          warmup: WarmupStage.gainingSpeed, waited: Duration(seconds: 33))));
      expect(find.textContaining(gaining), findsOneWidget);
      expect(find.textContaining('33 s'), findsOneWidget);
      expect(
          find.textContaining(lang == 'en' ? 'slow' : 'langsam'), findsNothing);
    });
  }
}
