// 4.8.0 B3/B6: the four providers against mocked HTTP: request shape,
// auth headers, answer parsing, errors, fallback, test connection.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flixquest/local/ai/ai_provider.dart';
import 'package:flixquest/local/vote_aggregator.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final jpeg = Uint8List.fromList(<int>[0xff, 0xd8, 1, 2, 3, 0xff, 0xd9]);
const cands = <AiCandidate>[
  AiCandidate(Target(672, 'movie'), 'Harry Potter and the Chamber of Secrets',
      year: 2002),
  AiCandidate(Target(671, 'movie'), "Harry Potter and the Philosopher's Stone",
      year: 2001),
];
const answer =
    '{"tmdb_id": 672, "type": "movie", "season": null, "episode": null, "confidence": 0.8}';

void main() {
  test('defaults', () {
    expect(AiDefaults.model(AiProviderKind.openai), 'gpt-6.1-terra');
    expect(AiDefaults.model(AiProviderKind.xai), 'grok-4.3');
    expect(AiDefaults.model(AiProviderKind.anthropic), 'claude-haiku-5-5');
    expect(AiDefaults.base(AiProviderKind.compatible),
        'http://localhost:20128/v1');
    final c = AiProviderConfig.fromJson(
        AiProviderConfig(kind: AiProviderKind.xai, model: 'grok-x').toJson())!;
    expect(c.model, 'grok-x');
    expect(c.baseUrl, AiDefaults.xaiBase);
    expect(estimatedCallsPerFile(20), (typical: 3, max: 20));
  });

  test('answer parsing', () {
    var v = parseAiAnswer('Sure!\n```json\n$answer\n```');
    expect(v.target, const Target(672, 'movie'));
    expect(v.confidence, .8);
    v = parseAiAnswer(
        '{"tmdb_id":"1396","type":"tv","season":2,"episode":3,"confidence":85}');
    expect(v.target, const Target(1396, 'tv', season: 2, episode: 3));
    expect(v.confidence, .85);
    v = parseAiAnswer('{"tmdb_id":null,"confidence":0.1}');
    expect(v.target, isNull);
    expect(parseAiAnswer('no idea').confidence, 0);
    expect(aiUserPrompt(cands, fileName: 'hp2.mkv'),
        contains('tmdb_id=672 type=movie "Harry Potter and the Chamber of Secrets" (2002)'));
  });

  test('OpenAI (API key): Responses API', () async {
    late http.Request seen;
    final c = HttpAiClient(AiProviderConfig(kind: AiProviderKind.openai),
        () async => 'sk-test',
        client: MockClient((r) async {
      seen = r;
      return http.Response(
          jsonEncode(<String, Object?>{
            'output': <Object?>[
              <String, Object?>{
                'type': 'message',
                'content': <Object?>[
                  <String, Object?>{'type': 'output_text', 'text': answer}
                ]
              }
            ]
          }),
          200);
    }));
    final v = await c.identify(jpeg, cands);
    expect(v.target!.tmdbId, 672);
    expect(seen.url.toString(), 'https://api.openai.com/v1/responses');
    expect(seen.headers['Authorization'], 'Bearer sk-test');
    final b = jsonDecode(seen.body) as Map;
    expect(b['model'], 'gpt-6.1-terra');
    expect(b['store'], false);
    expect(b.containsKey('stream'), isFalse);
    final content = ((b['input'] as List).first as Map)['content'] as List;
    expect((content[1] as Map)['image_url'],
        startsWith('data:image/jpeg;base64,'));
  });

  test('OpenAI (Sign in with ChatGPT): streaming, completed only', () async {
    String? auth;
    Map? body;
    final sse = <String>[
      'event: response.created',
      'data: {"type":"response.created"}',
      '',
      'data: {"type":"response.output_text.delta","delta":"{\\"tmdb_id\\": 672, "}',
      'data: {"type":"response.output_text.delta","delta":"\\"type\\": \\"movie\\", \\"confidence\\": 0.9}"}',
      'data: {"type":"response.completed","response":{}}',
      '',
    ].join('\n');
    final c = HttpAiClient(
        AiProviderConfig(
            kind: AiProviderKind.openai, authMode: AiAuthMode.oauth),
        () async => 'oauth-access',
        client: MockClient((r) async {
      auth = r.headers['Authorization'];
      body = jsonDecode(r.body) as Map;
      return http.Response(sse, 200,
          headers: {'content-type': 'text/event-stream'});
    }));
    final v = await c.identify(jpeg, cands);
    expect(v.target!.tmdbId, 672);
    expect(v.confidence, .9);
    expect(auth, 'Bearer oauth-access');
    expect(body!['stream'], true);
    expect(body!['store'], false);
    expect(body!.containsKey('temperature'), isFalse);
    expect(body!.containsKey('max_output_tokens'), isFalse);

    // No response.completed: a failure, not an answer.
    final broken = HttpAiClient(
        AiProviderConfig(
            kind: AiProviderKind.openai, authMode: AiAuthMode.oauth),
        () async => 'x',
        client: MockClient((r) async => http.Response(
            'data: {"type":"response.output_text.delta","delta":"{}"}\n', 200)));
    await expectLater(broken.identify(jpeg, cands), throwsA(isA<AiError>()));
    final limited = HttpAiClient(
        AiProviderConfig(
            kind: AiProviderKind.openai, authMode: AiAuthMode.oauth),
        () async => 'x',
        client: MockClient((r) async => http.Response(
            'data: {"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}\n',
            200)));
    await expectLater(
        limited.identify(jpeg, cands),
        throwsA(isA<AiError>().having((e) => e.message, 'message',
            contains('usage_limit'))));
  });

  test('xAI: chat completions with image_url', () async {
    late http.Request seen;
    final c = HttpAiClient(
        AiProviderConfig(kind: AiProviderKind.xai), () async => 'xai-k',
        client: MockClient((r) async {
      seen = r;
      return http.Response(
          jsonEncode(<String, Object?>{
            'choices': <Object?>[
              <String, Object?>{
                'message': <String, Object?>{'content': answer}
              }
            ]
          }),
          200);
    }));
    expect((await c.identify(jpeg, cands)).target!.tmdbId, 672);
    expect(seen.url.toString(), 'https://api.x.ai/v1/chat/completions');
    expect(seen.headers['Authorization'], 'Bearer xai-k');
    final b = jsonDecode(seen.body) as Map;
    expect(b['model'], 'grok-4.3');
    final user = (b['messages'] as List)[1] as Map;
    expect(((user['content'] as List)[1] as Map)['type'], 'image_url');
  });

  test('Anthropic: messages, x-api-key, version, base64 image', () async {
    late http.Request seen;
    final c = HttpAiClient(AiProviderConfig(kind: AiProviderKind.anthropic),
        () async => 'ant-k',
        client: MockClient((r) async {
      seen = r;
      return http.Response(
          jsonEncode(<String, Object?>{
            'content': <Object?>[
              <String, Object?>{'type': 'text', 'text': answer}
            ]
          }),
          200);
    }));
    expect((await c.identify(jpeg, cands)).target!.tmdbId, 672);
    expect(seen.url.toString(), 'https://api.anthropic.com/v1/messages');
    expect(seen.headers['x-api-key'], 'ant-k');
    expect(seen.headers['anthropic-version'], '2023-06-01');
    expect(seen.headers.containsKey('Authorization'), isFalse);
    final b = jsonDecode(seen.body) as Map;
    expect(b['model'], 'claude-haiku-5-5');
    final img = (((b['messages'] as List).first as Map)['content'] as List)
        .first as Map;
    expect((img['source'] as Map)['type'], 'base64');
    expect((img['source'] as Map)['data'], base64Encode(jpeg));
  });

  test('compatible: optional key, own base URL', () async {
    late http.Request seen;
    final c = HttpAiClient(
        AiProviderConfig(
            kind: AiProviderKind.compatible,
            baseUrl: 'http://192.168.1.5:20128/v1/'),
        () async => null,
        client: MockClient((r) async {
      seen = r;
      return http.Response(
          jsonEncode(<String, Object?>{
            'choices': <Object?>[
              <String, Object?>{
                'message': <String, Object?>{'content': answer}
              }
            ]
          }),
          200);
    }));
    expect((await c.identify(jpeg, cands)).target!.tmdbId, 672);
    expect(seen.url.toString(), 'http://192.168.1.5:20128/v1/chat/completions');
    expect(seen.headers.containsKey('Authorization'), isFalse);
    expect((jsonDecode(seen.body) as Map)['model'], 'auto');
  });

  test('fallback in order; test connection', () async {
    final calls = <String>[];
    HttpAiClient mk(AiProviderKind k, int status) => HttpAiClient(
            AiProviderConfig(kind: k), () async => 'k',
            client: MockClient((r) async {
          calls.add('${k.name} ${r.method} ${r.url.path}');
          if (r.method == 'GET') {
            return http.Response(
                jsonEncode(<String, Object?>{
                  'data': <Object?>[
                    <String, Object?>{'id': 'grok-4.3'}
                  ]
                }),
                status);
          }
          return http.Response(
              status == 200
                  ? jsonEncode(<String, Object?>{
                      'choices': <Object?>[
                        <String, Object?>{
                          'message': <String, Object?>{'content': answer}
                        }
                      ]
                    })
                  : '{"error":{"message":"rate limited"}}',
              status);
        }));
    final router = AiRouter(<AiClient>[
      mk(AiProviderKind.compatible, 429),
      mk(AiProviderKind.xai, 200),
    ]);
    final v = await router.identify(jpeg, cands);
    expect(v.target!.tmdbId, 672);
    expect(router.lastUsed, 'xAI (Grok)');
    expect(router.errors.single, contains('rate limited'));
    expect(calls, <String>[
      'compatible POST /v1/chat/completions',
      'xai POST /v1/chat/completions'
    ]);
    final t = await mk(AiProviderKind.xai, 200).test();
    expect(t.ok, isTrue);
    expect(t.models, <String>['grok-4.3']);
    final bad = await mk(AiProviderKind.xai, 401).test();
    expect(bad.ok, isFalse);
    expect(bad.message, contains('401'));
    // No key → not usable, no request made.
    final none = HttpAiClient(
        AiProviderConfig(kind: AiProviderKind.xai), () async => null,
        client: MockClient((r) async => fail('no request without a key')));
    await expectLater(none.identify(jpeg, cands), throwsA(isA<AiError>()));
    await expectLater(AiRouter(const <AiClient>[]).identify(jpeg, cands),
        throwsA(isA<AiError>()));
  });
}
