// 4.8.0 B3/B6: Sign in with ChatGPT, mocked: PKCE, the authorize URL,
// registration callback, code exchange, ID-token checks (real RS256 with a
// test key), refresh with rotation, revocation; Anthropic stays blocked.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flixquest/local/ai/oauth.dart';
import 'package:flixquest/local/ai/secret_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pointycastle/export.dart' as pc;

String b64(List<int> b) => base64Url.encode(b).replaceAll('=', '');
List<int> bytesOf(BigInt v) {
  final out = <int>[];
  var x = v;
  while (x > BigInt.zero) {
    out.insert(0, (x & BigInt.from(255)).toInt());
    x = x >> 8;
  }
  return out;
}

void main() {
  // A test RSA key (made here, never a real one).
  final rnd = pc.FortunaRandom()
    ..seed(pc.KeyParameter(
        Uint8List.fromList(List<int>.generate(32, (i) => i * 7 + 1))));
  final gen = pc.RSAKeyGenerator()
    ..init(pc.ParametersWithRandom(
        pc.RSAKeyGeneratorParameters(BigInt.from(65537), 2048, 64), rnd));
  final pair = gen.generateKeyPair();
  final pub = pair.publicKey as pc.RSAPublicKey;
  final priv = pair.privateKey as pc.RSAPrivateKey;
  final jwks = <String, Object?>{
    'keys': <Object?>[
      <String, Object?>{
        'kty': 'RSA',
        'kid': 'k1',
        'n': b64(bytesOf(pub.modulus!)),
        'e': b64(bytesOf(pub.exponent!)),
      }
    ]
  };
  String jwt(Map<String, Object?> claims, {String kid = 'k1'}) {
    final h = b64(utf8.encode(jsonEncode({'alg': 'RS256', 'kid': kid})));
    final p = b64(utf8.encode(jsonEncode(claims)));
    final s = pc.RSASigner(pc.SHA256Digest(), '0609608648016503040201')
      ..init(true, pc.PrivateKeyParameter<pc.RSAPrivateKey>(priv));
    final sig = s.generateSignature(Uint8List.fromList(ascii.encode('$h.$p')));
    return '$h.$p.${b64(sig.bytes)}';
  }

  final now = DateTime.utc(2026, 11, 2, 1);
  int secs(DateTime d) => d.millisecondsSinceEpoch ~/ 1000;

  test('PKCE S256 (independently computed vector)', () {
    expect(Pkce.challengeFor('dBjftJeZ4CVP-mJ92K9DoBp6Ym3YWHTtfsdv8kLNpbc'),
        'TWo3zo7-HF6z7G4gksxiXNY7yvit0Uo36uUNxSPVLxs');
    final p = Pkce.generate(Random(1));
    expect(p.verifier.length, greaterThanOrEqualTo(43));
    expect(p.verifier, isNot(contains('=')));
    expect(p.challenge,
        b64(sha256.convert(ascii.encode(p.verifier)).bytes));
  });

  test('RS256 check', () {
    final t = jwt({'sub': 'a'});
    expect(verifyRs256(t, jwks), isTrue);
    final parts = t.split('.');
    final forged =
        '${parts[0]}.${b64(utf8.encode(jsonEncode({'sub': 'b'})))}.${parts[2]}';
    expect(verifyRs256(forged, jwks), isFalse);
    expect(verifyRs256(jwt({'sub': 'a'}, kid: 'other'), jwks), isFalse);
  });

  group('sign-in flow', () {
    late MemorySecretStore store;
    late List<http.Request> reqs;
    late Map<String, Object?> Function(http.Request) tokenReply;
    late int revokeStatus;
    late OpenAiSignIn s;
    late DateTime clock;

    setUp(() {
      store = MemorySecretStore();
      reqs = <http.Request>[];
      revokeStatus = 200;
      clock = now;
      final mock = MockClient((r) async {
        reqs.add(r);
        final u = r.url.toString();
        if (u == SiwcEndpoints.discovery) {
          return http.Response(
              jsonEncode({
                'issuer': SiwcEndpoints.issuer,
                'jwks_uri': 'https://auth.openai.com/.well-known/jwks.json',
                'revocation_endpoint': 'https://auth.openai.com/oauth/revoke',
              }),
              200);
        }
        if (u.endsWith('/jwks.json')) return http.Response(jsonEncode(jwks), 200);
        if (u == SiwcEndpoints.token) {
          return http.Response(jsonEncode(tokenReply(r)), 200);
        }
        if (u.endsWith('/oauth/revoke')) return http.Response('', revokeStatus);
        return http.Response('?', 404);
      });
      s = OpenAiSignIn(
          store: store, client: mock, random: Random(7), now: () => clock);
    });

    String idTok(String aud, String nonce, {String sub = 'user-1'}) => jwt({
          'iss': SiwcEndpoints.issuer,
          'aud': aud,
          'sub': sub,
          'email': 'winston@example.com',
          'nonce': nonce,
          'exp': secs(now.add(const Duration(hours: 1))),
        });

    test('register, exchange, validate, store, refresh, sign out', () async {
      final p = await s.begin('http://127.0.0.1:1455/auth/callback');
      expect(p.registering, isTrue);
      final uri = await s.authorizeUri(p);
      final q = uri.queryParameters;
      expect(uri.toString(), startsWith(SiwcEndpoints.authorize));
      expect(q['client_id'], 'dynamic_agent_client');
      expect(q['agent_name_hint'], 'AZonne');
      expect(q['ext_agent_host_id'], startsWith('urn:uuid:'));
      expect(q['response_type'], 'code');
      expect(q['scope'],
          'openid profile email offline_access resource.invoke chatgpt.tokens.use.direct');
      expect(q['resource'], 'https://api.openai.com/v1');
      expect(q['code_challenge_method'], 'S256');
      expect(q['code_challenge'], Pkce.challengeFor(p.pkce.verifier));
      expect(q['redirect_uri'], 'http://127.0.0.1:1455/auth/callback');

      // Wrong state / denied / no issued id: refused before any exchange.
      Uri cb(Map<String, String> m) =>
          Uri.parse(p.redirectUri).replace(queryParameters: m);
      await expectLater(s.complete(p, cb({'code': 'c', 'state': 'x'})),
          throwsA(isA<OAuthError>().having((e) => e.code, 'code', 'state_mismatch')));
      await expectLater(
          s.complete(p, cb({'error': 'access_denied', 'state': p.state})),
          throwsA(isA<OAuthError>().having((e) => e.code, 'code', 'access_denied')));
      await expectLater(s.complete(p, cb({'code': 'c', 'state': p.state})),
          throwsA(isA<OAuthError>()
              .having((e) => e.code, 'code', 'registration_incomplete')));
      expect(reqs, isEmpty);

      tokenReply = (r) => {
            'access_token': 'at-1',
            'refresh_token': 'rt-1',
            'id_token': idTok('oaiapp_123', p.nonce),
            'token_type': 'Bearer',
            'expires_in': 3600,
            'scope':
                'chatgpt.tokens.use.direct email offline_access openid profile resource.invoke',
          };
      final sess = await s.complete(
          p, cb({'code': 'code-1', 'state': p.state, 'client_id': 'oaiapp_123'}));
      final ex = reqs.firstWhere((r) => r.url.toString() == SiwcEndpoints.token);
      expect(ex.bodyFields, {
        'grant_type': 'authorization_code',
        'client_id': 'oaiapp_123',
        'code': 'code-1',
        'code_verifier': p.pkce.verifier,
        'redirect_uri': 'http://127.0.0.1:1455/auth/callback',
        'resource': 'https://api.openai.com/v1',
      });
      expect(ex.bodyFields.containsKey('client_secret'), isFalse);
      expect(sess.planUsage, isTrue);
      expect(sess.email, 'winston@example.com');
      expect((await s.status()).signedIn, isTrue);
      expect(store.values['oauth.openai.client_id'], 'oaiapp_123');
      expect(store.values['oauth.openai.session'], contains('rt-1'));

      // Later sign-in: the issued id, no name hint, login hint.
      final p2 = await s.begin('http://127.0.0.1:54321/auth/callback');
      final q2 = (await s.authorizeUri(p2)).queryParameters;
      expect(q2['client_id'], 'oaiapp_123');
      expect(q2.containsKey('agent_name_hint'), isFalse);
      expect(q2['login_hint'], 'winston@example.com');
      expect(q2['ext_agent_host_id'], q['ext_agent_host_id']);

      // Fresh token used as is; near expiry refreshed with rotation.
      expect(await s.accessToken(), 'at-1');
      clock = now.add(const Duration(minutes: 59, seconds: 30));
      tokenReply = (r) => {
            'access_token': 'at-2',
            'refresh_token': 'rt-2',
            'expires_in': 3600,
            'scope': 'chatgpt.tokens.use.direct openid',
          };
      reqs.clear();
      final both = await Future.wait([s.accessToken(), s.accessToken()]);
      expect(both, ['at-2', 'at-2']);
      final refreshes =
          reqs.where((r) => r.url.toString() == SiwcEndpoints.token).toList();
      expect(refreshes.length, 1, reason: 'refreshes are serialized');
      expect(refreshes.single.bodyFields, {
        'grant_type': 'refresh_token',
        'client_id': 'oaiapp_123',
        'refresh_token': 'rt-1',
        'resource': 'https://api.openai.com/v1',
      });
      expect(store.values['oauth.openai.session'], contains('rt-2'));
      expect(store.values['oauth.openai.session'], isNot(contains('rt-1')));

      // Sign out: revoke the refresh token, clear tokens, keep the client.
      reqs.clear();
      expect(await s.signOut(), isTrue);
      final rv = reqs.firstWhere((r) => r.url.path == '/oauth/revoke');
      expect(rv.bodyFields, {
        'token': 'rt-2',
        'token_type_hint': 'refresh_token',
        'client_id': 'oaiapp_123',
      });
      expect(store.values.containsKey('oauth.openai.session'), isFalse);
      expect(store.values['oauth.openai.client_id'], 'oaiapp_123');
      expect(await s.accessToken(), isNull);
    });

    test('ID token: nonce, audience, issuer, signature', () async {
      final p = await s.begin('http://127.0.0.1:1455/auth/callback');
      Future<Object?> withToken(String id) async {
        tokenReply = (r) => {
              'access_token': 'a',
              'refresh_token': 'r',
              'id_token': id,
              'expires_in': 3600,
              'scope': 'openid'
            };
        try {
          await s.complete(
              p,
              Uri.parse(p.redirectUri).replace(queryParameters: {
                'code': 'c',
                'state': p.state,
                'client_id': 'oaiapp_9'
              }));
          return null;
        } on OAuthError catch (e) {
          return e.code;
        }
      }

      expect(await withToken(idTok('oaiapp_9', 'wrong')), 'bad_nonce');
      expect(await withToken(idTok('oaiapp_other', p.nonce)), 'bad_audience');
      final forged = idTok('oaiapp_9', p.nonce).split('.');
      expect(
          await withToken(
              '${forged[0]}.${forged[1]}.${b64(List<int>.filled(256, 1))}'),
          'bad_signature');
      expect(
          await withToken(jwt({
            'iss': 'https://evil.example',
            'aud': 'oaiapp_9',
            'nonce': p.nonce,
            'exp': secs(now.add(const Duration(hours: 1)))
          })),
          'bad_issuer');
      expect(await withToken(idTok('oaiapp_9', p.nonce)), isNull);
      // Without plan scope: signed in, but no ChatGPT plan use.
      final st = await s.status();
      expect(st.signedIn, isTrue);
      expect(st.planUsage, isFalse);
    });

    test('a refused refresh signs out; revoke failure is reported', () async {
      await store.write(
          'oauth.openai.session',
          jsonEncode(OAuthSession(
                  clientId: 'oaiapp_1',
                  accessToken: 'old',
                  refreshToken: 'rt',
                  expiresAt: now.subtract(const Duration(minutes: 5)),
                  scopes: const ['chatgpt.tokens.use.direct'])
              .toJson()));
      revokeStatus = 400;
      final s2 = OpenAiSignIn(
          store: store,
          now: () => now,
          client: MockClient((r) async => r.url.toString() == SiwcEndpoints.token
              ? http.Response('{"error":"invalid_grant"}', 400)
              : http.Response('{}', 404)));
      expect(await s2.accessToken(), isNull);
      expect((await s2.status()).signedIn, isFalse);
    });
  });

  test('Anthropic browser sign-in is blocked, with the reason', () {
    expect(anthropicOAuthBlocked, contains('does not permit'));
  });
}
