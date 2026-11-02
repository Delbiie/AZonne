// 4.5.0 item 7, live check (needs the internet; not part of the offline
// suite): the built-in VixSrc provider through the real gatherer and the
// 4.5.0 decision, and kept-alive vs fresh connections to one host.
@Tags(<String>['live'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/smart_play.dart';
import 'package:flixquest/sources/source_gatherer.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/source_search.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flixquest/video_providers/vixsrc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

void main() {
  final lines = <String>[];
  tearDownAll(() {
    File('/workspace/450-search-live.md').writeAsStringSync(
        '# 4.5.0 live search check (${DateTime.now()})\n\n${lines.join('\n')}\n');
  });

  for (final id in <int>[603, 27205]) {
    test('VixSrc movie $id: decision time', () async {
      AppLanguage.current = 'en';
      final prefetched = <String, Future<ProviderLoadResult>>{};
      final jobs = builtInJobs(<VideoProvider>[VideoProvider.directVixSrc],
          (_) => VixSrc.loadMovie(id), prefetched);
      final g = SourceGatherer(jobs,
          timeout: const Duration(seconds: 8),
          softTimeout: const Duration(seconds: 4));
      final prefs = RankingPrefs(
          preferredLanguages: preferredAudioLanguages('en'),
          originalLanguage: 'en',
          allowTorrents: true);
      final sw = Stopwatch()..start();
      final decided = Completer<String>();
      final sub = g.updates.listen((s) {
        final best = bestCandidate(rankCandidates(s.candidates, prefs));
        final r = decideSearch(s, best, prefs, upgradeLater: true);
        if (r != SearchReason.wait && !decided.isCompleted) {
          decided.complete('${r.name} ${best?.candidate.label ?? '-'}');
        }
      });
      unawaited(g.run());
      final what = await decided.future;
      final ms = sw.elapsedMilliseconds;
      await sub.cancel();
      lines.add('- VixSrc movie $id: decided in $ms ms ($what)');
      // ignore: avoid_print
      print(lines.last);
      expect(ms, lessThan(8000));
    }, timeout: const Timeout(Duration(seconds: 30)));
  }

  test('kept-alive vs fresh connections (5 requests, one host)', () async {
    final url = Uri.parse('https://vixsrc.to/api/movie/603');
    Future<int> timed(http.Client Function() make, {bool reuse = false}) async {
      final shared = make();
      final sw = Stopwatch()..start();
      for (var i = 0; i < 5; i++) {
        final c = reuse ? shared : make();
        await c.get(url);
        if (!reuse) c.close();
      }
      shared.close();
      return sw.elapsedMilliseconds;
    }

    final fresh = await timed(http.Client.new);
    final kept = await timed(
        () => IOClient(HttpClient()..idleTimeout = const Duration(seconds: 30)),
        reuse: true);
    lines.add('- 5 sequential requests: fresh client each $fresh ms, '
        'kept-alive $kept ms');
    // ignore: avoid_print
    print(lines.last);
  }, timeout: const Timeout(Duration(seconds: 60)));
}
