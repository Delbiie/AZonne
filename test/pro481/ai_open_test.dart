// 4.8.1 S2: "the AI never starts". Open identification (garbage names,
// nothing on TMDB), the episode round, error classification (Sign in with
// ChatGPT codes), the /models list filter, logging without secrets, and
// the queue's live progress / error state.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flixquest/local/ai/ai_provider.dart';
import 'package:flixquest/local/local_library.dart';
import 'package:flixquest/local/local_models.dart';
import 'package:flixquest/local/media_probe.dart';
import 'package:flixquest/local/recognition_log.dart';
import 'package:flixquest/local/recognition_queue.dart';
import 'package:flixquest/local/recognizer.dart';
import 'package:flixquest/local/tmdb_lookup.dart';
import 'package:flixquest/local/vote_aggregator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class Tmdb implements TmdbLookup {
  final searches = <String>[];
  @override
  Future<List<TmdbCandidate>> search(String type, String query,
      {int? year}) async {
    searches.add('$type:$query');
    final q = normTitle(query);
    if (type == 'movie' && q == 'inception') {
      return const [
        TmdbCandidate(id: 27205, type: 'movie', title: 'Inception', year: 2010)
      ];
    }
    if (type == 'tv' && q == 'breaking bad') {
      return const [
        TmdbCandidate(id: 1396, type: 'tv', title: 'Breaking Bad', year: 2008)
      ];
    }
    return const [];
  }

  @override
  Future<int?> movieRuntime(int id) async => 148;
  @override
  Future<List<TmdbEpisode>> season(int seriesId, int season) async => [
        for (var e = 1; e <= 13; e++)
          TmdbEpisode(season, e, 'Episode $e', runtimeMinutes: 47)
      ];
  @override
  Future<int?> seriesEpisodeRuntime(int seriesId) async => 47;
  @override
  Future<int?> seasonCount(int seriesId) async => 5;
  @override
  Future<String?> imdbId(String type, int id) async =>
      {1396: 'tt0903747', 27205: 'tt1375666'}[id];
  @override
  Future<(String, int)?> findByImdb(String imdbId) async => null;
}

class Probe implements MediaProbe {
  Probe(this.d);
  final Duration? d;
  @override
  Future<ProbeInfo?> probe(String path) async =>
      ProbeInfo(duration: d, width: 1280, height: 720);
}

class Frames implements FrameSource {
  final at = <Duration>[];
  @override
  Future<Uint8List?> frameAt(String path, Duration t, {int width = 768}) async {
    at.add(t);
    return Uint8List.fromList(List<int>.filled(500, 1));
  }

  @override
  Future<void> close() async {}
}

/// Open answers in turn; candidate answers from [votes].
class Ai implements AiClient {
  Ai({this.open = const <Object>[], this.votes = const <FrameVote>[]});
  final List<Object> open; // OpenGuess or AiError
  final List<FrameVote> votes;
  int openCalls = 0, identifyCalls = 0;
  List<AiCandidate>? lastCands;
  @override
  String get name => 'fake';
  @override
  Future<FrameVote> identify(Uint8List jpeg, List<AiCandidate> candidates,
      {String? fileName}) async {
    lastCands = candidates;
    if (votes.isEmpty) return const FrameVote(null, 0);
    return votes[identifyCalls++ % votes.length];
  }

  @override
  Future<OpenGuess> identifyOpen(Uint8List jpeg,
      {String? fileName, String? hint}) async {
    final a = open[openCalls++ % open.length];
    if (a is AiError) throw a;
    return a as OpenGuess;
  }

  @override
  Future<List<AiModelInfo>> models() async => const <AiModelInfo>[];
  @override
  Future<AiTestResult> test() async => const AiTestResult(true, 'ok');
}

LocalFile lf(String path) => LocalFile(path: path, size: 1 << 28, mtimeMs: 1);

const inception =
    OpenGuess(type: 'movie', title: 'Inception', year: 2010, confidence: .9);

void main() {
  final logs = <String>[];
  Recognizer rec(Ai ai, {Duration? d = const Duration(seconds: 634)}) =>
      Recognizer(tmdb: Tmdb(), probe: Probe(d), frames: Frames(), ai: ai)
        ..log = logs.add;
  setUp(logs.clear);

  group('open identification', () {
    test('garbage name, nothing on TMDB: the AI names it, auto with 2 frames',
        () async {
      final ai = Ai(open: [inception]);
      final progress = <RecognitionProgress>[];
      final r = await (rec(ai)..onProgress = progress.add)
          .recognize(lf(r'C:\Users\x\Desktop\ddqwdwq.webm'));
      expect(r.match, isNotNull);
      expect(r.match!.tmdbId, 27205);
      expect(r.match!.method, MatchMethod.ai);
      expect(r.match!.confidence, greaterThanOrEqualTo(.9));
      expect(r.match!.imdbId, 'tt1375666');
      expect(ai.openCalls, greaterThanOrEqualTo(2));
      expect(ai.openCalls, lessThanOrEqualTo(20));
      expect(progress.any((p) => p.stage == RecognitionStage.frames), isTrue);
      expect(progress.where((p) => p.frame > 0).first.maxFrames, 20);
      expect(progress.any((p) => p.guess == 'Inception (2010)'), isTrue);
      expect(logs.any((l) => l.contains('Inception')), isTrue);
    });

    test('one agreeing frame never auto-assigns', () async {
      final ai = Ai(open: [
        inception,
        const OpenGuess(confidence: .1), // black frame
      ]);
      final r = await (Recognizer(
              tmdb: Tmdb(),
              probe: Probe(const Duration(minutes: 10)),
              frames: Frames(),
              ai: ai,
              settings: const RecognizerSettings(maxFrames: 2))
            ..log = logs.add)
          .recognize(lf('/v/xx.mkv'));
      expect(r.match?.tmdbId, 27205);
      expect(r.match!.confidence, lessThan(.9));
    });

    test('unknown duration: frames at fixed seconds, AI still runs', () async {
      final frames = Frames();
      final ai = Ai(open: [inception]);
      final r = await Recognizer(
              tmdb: Tmdb(), probe: Probe(null), frames: frames, ai: ai)
          .recognize(lf('/v/qq.webm'));
      expect(ai.openCalls, greaterThanOrEqualTo(2));
      expect(frames.at, isNotEmpty);
      expect(r.match?.tmdbId, 27205);
    });

    test('series: open round finds the show, the episode round the episode',
        () async {
      final ai = Ai(open: [
        const OpenGuess(
            type: 'tv',
            title: 'Breaking Bad',
            season: 2,
            episode: 3,
            confidence: .85),
      ], votes: [
        const FrameVote(Target(1396, 'tv', season: 2, episode: 3), .92),
      ]);
      final r = await rec(ai, d: const Duration(minutes: 47))
          .recognize(lf('/v/a8f3k.mkv'));
      expect(r.match, isNotNull);
      expect(r.match!.tmdbId, 1396);
      expect(r.match!.season, 2);
      expect(r.match!.episode, 3);
      expect(ai.identifyCalls, greaterThanOrEqualTo(1));
      expect(ai.lastCands!.every((c) => c.target.season == 2), isTrue);
      expect(ai.openCalls + ai.identifyCalls, lessThanOrEqualTo(20));
    });

    test('fatal error (model not found) stops at once and is reported',
        () async {
      final err = classifyAiError(
          404, '{"error":{"code":"model_not_found","message":"nope"}}',
          model: 'gpt-x');
      final ai = Ai(open: [err]);
      final r = await rec(ai).recognize(lf('/v/zz.mkv'));
      expect(ai.openCalls, 1);
      expect(r.match, isNull);
      expect(r.aiError?.kind, AiErrorKind.modelNotFound);
      expect(r.note, contains('AI error'));
    });

    test('AI off: the note says why', () async {
      final r = await (Recognizer(
              tmdb: Tmdb(), probe: Probe(const Duration(minutes: 10)))
            ..aiOffReason = 'not signed in')
          .recognize(lf('/v/zz.mkv'));
      expect(r.match, isNull);
      expect(r.note, contains('AI off: not signed in'));
    });
  });

  group('parsing', () {
    test('parseOpenGuess', () {
      final g = parseOpenGuess(
          'Sure: ```json\n{"type":"tv","title":"Dark","year":"2017","season":1,'
          '"episode":"4","episode_title":"Double Lives","on_screen_text":"WINDEN",'
          '"actors":["Louis Hofmann"],"confidence":"0.8"}```');
      expect(g.type, 'tv');
      expect(g.title, 'Dark');
      expect(g.year, 2017);
      expect(g.season, 1);
      expect(g.episode, 4);
      expect(g.episodeTitle, 'Double Lives');
      expect(g.actors, ['Louis Hofmann']);
      expect(g.confidence, closeTo(.8, 1e-9));
      expect(g.hasTitle, isTrue);
      expect(parseOpenGuess('no idea').hasTitle, isFalse);
      expect(
          parseOpenGuess('{"title":null,"confidence":0.1}').hasTitle, isFalse);
    });

    test('parseModelList: data[] and models[] (visibility "list" only)', () {
      expect(
          parseModelList({
            'data': [
              {'id': 'grok-4.3'},
              {'id': 'grok-vision'}
            ]
          }).map((m) => m.id),
          ['grok-4.3', 'grok-vision']);
      final l = parseModelList({
        'models': [
          {
            'slug': 'gpt-6.1-terra',
            'display_name': 'GPT-6.1 Terra',
            'visibility': 'list'
          },
          {'slug': 'gpt-internal', 'visibility': 'hide'},
          {'slug': 'gpt-old', 'visibility': 'deprecated'},
          {'slug': 'gpt-none'},
        ]
      });
      expect(l.map((m) => m.id), ['gpt-6.1-terra']);
      expect(l.single.label, 'GPT-6.1 Terra');
    });
  });

  group('classifyAiError', () {
    AiErrorKind k(int s, String code) => classifyAiError(
        s,
        jsonEncode({
          'error': {'code': code, 'message': 'm'}
        })).kind;
    test('Sign in with ChatGPT codes', () {
      expect(k(403, 'subscription_sharing_user_not_eligible'),
          AiErrorKind.notEligible);
      expect(k(403, 'chatpass_v2_not_allowed'), AiErrorKind.notEligible);
      expect(k(429, 'usage_limit_exceeded'), AiErrorKind.usageLimit);
      expect(
          classifyAiError(429, '{"error":{"code":"usage_limit_exceeded"}}')
              .helpUrl,
          'https://chatgpt.com/settings/usage');
      expect(k(503, 'usage_unavailable'), AiErrorKind.unavailable);
      expect(k(503, 'user_unavailable'), AiErrorKind.unavailable);
      expect(k(400, 'unsupported_capability'), AiErrorKind.unsupported);
      expect(k(403, 'route_not_supported'), AiErrorKind.unsupported);
      expect(k(401, 'invalid_user'), AiErrorKind.auth);
      expect(
          classifyAiError(403,
                  '{"detail":{"code":"subscription_sharing_user_not_eligible"}}')
              .kind,
          AiErrorKind.notEligible);
      expect(classifyAiError(401, '{"detail":"Unauthorized"}').kind,
          AiErrorKind.auth);
    });
    test('the usual shapes', () {
      expect(k(404, 'model_not_found'), AiErrorKind.modelNotFound);
      expect(
          classifyAiError(400,
                  '{"error":{"message":"The model `gpt-x` does not exist"}}')
              .kind,
          AiErrorKind.modelNotFound);
      expect(k(429, 'insufficient_quota'), AiErrorKind.usageLimit);
      expect(k(429, 'rate_limit_exceeded'), AiErrorKind.rateLimit);
      expect(classifyAiError(429, 'slow down').retryable, isTrue);
      expect(classifyAiError(500, '').kind, AiErrorKind.unavailable);
      expect(
          classifyAiError(
                  400, '{"error":{"message":"image input not allowed"}}')
              .kind,
          AiErrorKind.unsupported);
      for (final fatal in [
        AiErrorKind.auth,
        AiErrorKind.notEligible,
        AiErrorKind.modelNotFound,
        AiErrorKind.usageLimit,
        AiErrorKind.unsupported
      ]) {
        expect(AiError('x', kind: fatal).fatal, isTrue, reason: '$fatal');
      }
      expect(AiError('x', kind: AiErrorKind.rateLimit).fatal, isFalse);
    });
  });

  group('logging', () {
    test('redactSecrets', () {
      final s = redactSecrets(
          'Authorization: Bearer abc.def.ghi key=sk-1234567890abcdef '
          'xai-ABCDEFGH12345678 "refresh_token":"rt_secret" '
          'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.sig');
      expect(s, isNot(contains('abc.def.ghi')));
      expect(s, isNot(contains('sk-1234567890abcdef')));
      expect(s, isNot(contains('xai-ABCDEFGH12345678')));
      expect(s, isNot(contains('rt_secret')));
      expect(s, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
      expect(shortBody('a' * 400).length, 301);
    });

    test('HttpAiClient logs status and a short body, never the key', () async {
      final lines = <String>[];
      final c = HttpAiClient(
          AiProviderConfig(kind: AiProviderKind.xai, model: 'grok-4.3'),
          () async => 'xai-SECRETSECRET1234',
          log: (l) => lines.add(redactSecrets(l)),
          client: MockClient((r) async => http.Response(
              '{"error":{"code":"invalid_api_key","message":"bad key xai-SECRETSECRET1234"}}',
              401)));
      await expectLater(
          c.identifyOpen(Uint8List(10), fileName: 'x.mkv'),
          throwsA(isA<AiError>()
              .having((e) => e.kind, 'kind', AiErrorKind.auth)
              .having((e) => e.status, 'status', 401)));
      expect(lines, isNotEmpty);
      expect(lines.join('\n'), contains('401'));
      expect(lines.join('\n'), contains('grok-4.3'));
      expect(lines.join('\n'), isNot(contains('SECRETSECRET')));
    });

    test('HttpAiClient: missing credentials is an auth error', () async {
      final c = HttpAiClient(
          AiProviderConfig(kind: AiProviderKind.xai), () async => null,
          log: (_) {}, client: MockClient((r) async => http.Response('', 200)));
      await expectLater(
          c.identifyOpen(Uint8List(10)),
          throwsA(
              isA<AiError>().having((e) => e.kind, 'kind', AiErrorKind.auth)));
      final t = await c.test();
      expect(t.ok, isFalse);
    });
  });

  group('queue', () {
    late Directory tmp;
    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('fq481q');
    });
    tearDown(() async {
      await Future<void>.delayed(const Duration(milliseconds: 800));
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('live progress, and a fatal AI error stops AI for the rest of the run',
        () async {
      final lib = LocalLibrary(storePath: '${tmp.path}/lib.json', minBytes: 1);
      await lib.ensureLoaded();
      final paths = <String>[];
      for (final n in ['a1.mkv', 'b2.mkv', 'c3.mkv']) {
        final f = File('${tmp.path}/$n')..writeAsBytesSync(List.filled(10, 1));
        paths.add(f.path);
      }
      await lib.addFiles(paths);
      final err = classifyAiError(401, '{"error":{"code":"invalid_user"}}');
      final ai = Ai(open: [err]);
      final seen = <RecognitionProgress>[];
      late RecognitionQueue q;
      q = RecognitionQueue(
          lib,
          () async => Recognizer(
              tmdb: Tmdb(),
              probe: Probe(const Duration(minutes: 10)),
              frames: Frames(),
              ai: ai)
            ..log = (_) {},
          aiMinInterval: Duration.zero);
      q.addListener(() {
        if (q.live != null) seen.add(q.live!);
      });
      q.enqueue(paths);
      await q.idle();
      expect(ai.openCalls, 1, reason: 'no AI after the fatal error');
      expect(q.aiError?.kind, AiErrorKind.auth);
      expect(seen.any((p) => p.stage == RecognitionStage.frames), isTrue);
      expect(lib.file(paths[1])!.note, contains('AI'));
      q.clearAiError();
      expect(q.aiError, isNull);
      lib.dispose();
    });
  });
}
