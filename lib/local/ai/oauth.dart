// 4.8.0 B3: "Sign in with browser" for the AI providers.
//
// OpenAI: Sign in with ChatGPT for open-source apps (public client, no
// secret): dynamic client registration (client_id=dynamic_agent_client on
// the first sign-in, the issued oaiapp_… id afterwards), PKCE S256, a
// loopback callback on 127.0.0.1, ID-token validation against OpenAI's
// JWKS, refresh with rotating refresh tokens, revocation on sign-out.
// Inference then uses the ChatGPT plan through the Responses API
// (store:false, stream:true).
//
// Anthropic: not possible. Anthropic does not allow third-party apps to
// offer a Claude.ai login; only API keys (see [anthropicOAuthBlocked]).
//
// Tokens are kept in the DPAPI secret store only and never logged.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:pointycastle/export.dart' as pc;

import 'secret_store.dart';

const anthropicOAuthBlocked =
    'Anthropic does not permit third-party apps to offer a Claude.ai login '
    '(Consumer Terms / Claude Code legal notice). Use an API key from '
    'console.anthropic.com instead.';

class SiwcEndpoints {
  static const issuer = 'https://auth.openai.com';
  static const authorize = 'https://auth.openai.com/api/accounts/authorize';
  static const token = 'https://auth.openai.com/api/accounts/oauth/token';
  static const discovery =
      'https://auth.openai.com/.well-known/openid-configuration';
  static const resource = 'https://api.openai.com/v1';
  static const scope =
      'openid profile email offline_access resource.invoke chatgpt.tokens.use.direct';
  static const dynamicClient = 'dynamic_agent_client';
  static const agentName = 'AZonne';
  static const callbackPath = '/auth/callback';
  static const preferredPort = 1455;
  static const usageUrl = 'https://chatgpt.com/settings/usage';
}

String _b64url(List<int> b) => base64Url.encode(b).replaceAll('=', '');

List<int> _b64urlDecode(String s) {
  var t = s.replaceAll('-', '+').replaceAll('_', '/');
  while (t.length % 4 != 0) {
    t += '=';
  }
  return base64.decode(t);
}

/// PKCE (RFC 7636), S256.
class Pkce {
  Pkce._(this.verifier, this.challenge);
  factory Pkce.generate([Random? random]) {
    final r = random ?? Random.secure();
    final v = _b64url(List<int>.generate(48, (_) => r.nextInt(256)));
    return Pkce._(v, challengeFor(v));
  }
  final String verifier;
  final String challenge;
  static String challengeFor(String verifier) =>
      _b64url(sha256.convert(ascii.encode(verifier)).bytes);
}

String randomToken([Random? random, int bytes = 24]) {
  final r = random ?? Random.secure();
  return _b64url(List<int>.generate(bytes, (_) => r.nextInt(256)));
}

class OAuthError implements Exception {
  OAuthError(this.code, [this.detail]);
  final String code;
  final String? detail;
  @override
  String toString() => 'OAuthError($code${detail == null ? '' : ': $detail'})';
}

/// One sign-in attempt.
class PendingAuth {
  PendingAuth(
      {required this.state,
      required this.nonce,
      required this.pkce,
      required this.redirectUri,
      required this.clientId,
      required this.hostId});
  final String state;
  final String nonce;
  final Pkce pkce;
  final String redirectUri;

  /// dynamic_agent_client for the first sign-in, the issued id afterwards.
  final String clientId;
  final String hostId;
  bool get registering => clientId == SiwcEndpoints.dynamicClient;
}

/// The stored credential record (only inside the DPAPI store).
class OAuthSession {
  OAuthSession({
    required this.clientId,
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    required this.scopes,
    this.idToken,
    this.email,
    this.subject,
    this.earliestRefreshAt,
  });
  final String clientId;
  final String accessToken;
  final String? refreshToken;
  final DateTime expiresAt;
  final List<String> scopes;
  final String? idToken;
  final String? email;
  final String? subject;
  final DateTime? earliestRefreshAt;

  bool get planUsage => scopes.contains('chatgpt.tokens.use.direct');

  Map<String, Object?> toJson() => <String, Object?>{
        'client_id': clientId,
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'expires_at': expiresAt.toUtc().toIso8601String(),
        'scopes': scopes,
        'id_token': idToken,
        'email': email,
        'subject': subject,
        if (earliestRefreshAt != null)
          'earliest_refresh_at': earliestRefreshAt!.toUtc().toIso8601String(),
      };

  static OAuthSession? fromJson(Object? j) {
    if (j is! Map || j['access_token'] is! String) return null;
    return OAuthSession(
      clientId: '${j['client_id']}',
      accessToken: j['access_token'] as String,
      refreshToken: j['refresh_token'] as String?,
      expiresAt: DateTime.tryParse('${j['expires_at']}') ?? DateTime(2000),
      scopes: <String>[
        for (final s in (j['scopes'] as List?) ?? const <Object?>[]) '$s'
      ],
      idToken: j['id_token'] as String?,
      email: j['email'] as String?,
      subject: j['subject'] as String?,
      earliestRefreshAt: DateTime.tryParse('${j['earliest_refresh_at']}'),
    );
  }
}

/// Decodes a JWT payload (no checks).
Map<String, Object?> jwtClaims(String jwt) {
  final parts = jwt.split('.');
  if (parts.length != 3) throw OAuthError('bad_id_token');
  final j = jsonDecode(utf8.decode(_b64urlDecode(parts[1])));
  if (j is! Map) throw OAuthError('bad_id_token');
  return j.cast<String, Object?>();
}

/// RS256 signature check against a JWKS document.
bool verifyRs256(String jwt, Map<String, Object?> jwks) {
  final parts = jwt.split('.');
  if (parts.length != 3) return false;
  final header = jsonDecode(utf8.decode(_b64urlDecode(parts[0])));
  if (header is! Map || header['alg'] != 'RS256') return false;
  final kid = header['kid'];
  for (final k in (jwks['keys'] as List?) ?? const <Object?>[]) {
    if (k is! Map || k['kty'] != 'RSA') continue;
    if (kid != null && k['kid'] != kid) continue;
    final n = _bigInt(_b64urlDecode('${k['n']}'));
    final e = _bigInt(_b64urlDecode('${k['e']}'));
    final signer = pc.RSASigner(pc.SHA256Digest(), '0609608648016503040201')
      ..init(
          false, pc.PublicKeyParameter<pc.RSAPublicKey>(pc.RSAPublicKey(n, e)));
    try {
      if (signer.verifySignature(
          Uint8List.fromList(ascii.encode('${parts[0]}.${parts[1]}')),
          pc.RSASignature(Uint8List.fromList(_b64urlDecode(parts[2]))))) {
        return true;
      }
    } catch (_) {}
  }
  return false;
}

BigInt _bigInt(List<int> bytes) {
  var r = BigInt.zero;
  for (final b in bytes) {
    r = (r << 8) | BigInt.from(b);
  }
  return r;
}

class AccountStatus {
  const AccountStatus(
      {required this.signedIn, this.email, this.planUsage = false, this.note});
  final bool signedIn;
  final String? email;
  final bool planUsage;
  final String? note;
}

/// Sign in with ChatGPT.
class OpenAiSignIn {
  OpenAiSignIn({
    required this.store,
    http.Client? client,
    Future<bool> Function(Uri)? openBrowser,
    Random? random,
    DateTime Function()? now,
  })  : _http = client ?? http.Client(),
        _open = openBrowser,
        _random = random ?? Random.secure(),
        _now = now ?? DateTime.now;

  static OpenAiSignIn? instance;

  final SecretStore store;
  final http.Client _http;
  final Future<bool> Function(Uri)? _open;
  final Random _random;
  final DateTime Function() _now;

  static const _kSession = 'oauth.openai.session';
  static const _kClient = 'oauth.openai.client_id';
  static const _kHost = 'oauth.openai.host_id';
  static const _kEmail = 'oauth.openai.email';

  OAuthSession? _session;
  bool _loaded = false;

  /// Why the last token refresh failed (an OAuth error code such as
  /// invalid_grant; never a token).
  String? lastRefreshError;
  Future<String?>? _refreshing;
  Map<String, Object?>? _discovery;

  Future<OAuthSession?> session() async {
    if (!_loaded) {
      _loaded = true;
      final raw = await store.read(_kSession);
      if (raw != null) {
        try {
          _session = OAuthSession.fromJson(jsonDecode(raw));
        } catch (_) {}
      }
    }
    return _session;
  }

  Future<AccountStatus> status() async {
    final s = await session();
    if (s == null) return const AccountStatus(signedIn: false);
    return AccountStatus(
        signedIn: true,
        email: s.email,
        planUsage: s.planUsage,
        note: s.planUsage ? null : 'ChatGPT plan use not granted');
  }

  /// The stable id of this PC for the registration (not a secret).
  Future<String> hostId() async {
    final have = await store.read(_kHost);
    if (have != null && have.isNotEmpty) return have;
    final b = List<int>.generate(16, (_) => _random.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    final id = 'urn:uuid:${h.substring(0, 8)}-${h.substring(8, 12)}-'
        '${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
    await store.write(_kHost, id);
    return id;
  }

  Future<PendingAuth> begin(String redirectUri) async => PendingAuth(
        state: randomToken(_random),
        nonce: randomToken(_random),
        pkce: Pkce.generate(_random),
        redirectUri: redirectUri,
        clientId: await store.read(_kClient) ?? SiwcEndpoints.dynamicClient,
        hostId: await hostId(),
      );

  Future<Uri> authorizeUri(PendingAuth p) async {
    final q = <String, String>{
      'client_id': p.clientId,
      if (p.registering) 'agent_name_hint': SiwcEndpoints.agentName,
      'ext_agent_host_id': p.hostId,
      'response_type': 'code',
      'redirect_uri': p.redirectUri,
      'scope': SiwcEndpoints.scope,
      'resource': SiwcEndpoints.resource,
      'state': p.state,
      'nonce': p.nonce,
      'code_challenge_method': 'S256',
      'code_challenge': p.pkce.challenge,
    };
    if (!p.registering) {
      final email = await store.read(_kEmail);
      if (email != null) q['login_hint'] = email;
    }
    return Uri.parse(SiwcEndpoints.authorize).replace(queryParameters: q);
  }

  /// The browser flow: a loopback listener, the system browser, the
  /// callback, the code exchange. [timeout]: the user gave up.
  Future<OAuthSession> signIn(
      {Duration timeout = const Duration(minutes: 5)}) async {
    HttpServer server;
    try {
      server = await HttpServer.bind(
          InternetAddress.loopbackIPv4, SiwcEndpoints.preferredPort);
    } catch (_) {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    }
    try {
      final redirect =
          'http://127.0.0.1:${server.port}${SiwcEndpoints.callbackPath}';
      final p = await begin(redirect);
      final cb = Completer<Uri>();
      final sub = server.listen((req) async {
        if (req.uri.path != SiwcEndpoints.callbackPath) {
          req.response.statusCode = 404;
          await req.response.close();
          return;
        }
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.html
          ..write(
              '<!doctype html><meta charset="utf-8"><title>AZonne</title>'
              '<body style="font-family:sans-serif;background:#111;color:#eee;'
              'text-align:center;padding-top:15vh"><h2>AZonne</h2>'
              '<p>Anmeldung abgeschlossen. Du kannst dieses Fenster schließen.</p>'
              '<p>Signed in. You can close this window.</p></body>');
        await req.response.close();
        if (!cb.isCompleted) cb.complete(req.uri);
      });
      final open = _open;
      final uri = await authorizeUri(p);
      if (open == null || !await open(uri)) {
        throw OAuthError('browser_unavailable');
      }
      final back = await cb.future
          .timeout(timeout, onTimeout: () => throw OAuthError('timeout'));
      await sub.cancel();
      return await complete(p, back);
    } finally {
      await server.close(force: true);
    }
  }

  /// The callback → tokens → validated and stored.
  Future<OAuthSession> complete(PendingAuth p, Uri callback) async {
    final q = callback.queryParameters;
    if (q['state'] != p.state) throw OAuthError('state_mismatch');
    if (q['error'] != null) {
      throw OAuthError(q['error']!, q['error_description']);
    }
    final code = q['code'];
    if (code == null || code.isEmpty) throw OAuthError('no_code');
    String clientId = p.clientId;
    final issued = q['client_id'];
    if (p.registering) {
      if (issued == null ||
          issued.isEmpty ||
          issued == SiwcEndpoints.dynamicClient) {
        throw OAuthError('registration_incomplete');
      }
      clientId = issued;
    } else if (issued != null && issued != p.clientId) {
      throw OAuthError('client_mismatch');
    }
    final res = await _http.post(Uri.parse(SiwcEndpoints.token), body: {
      'grant_type': 'authorization_code',
      'client_id': clientId,
      'code': code,
      'code_verifier': p.pkce.verifier,
      'redirect_uri': p.redirectUri,
      'resource': SiwcEndpoints.resource,
    });
    final tok = _tokenBody(res);
    final idToken = tok['id_token'] as String?;
    if (idToken == null) throw OAuthError('no_id_token');
    final claims = await validateIdToken(idToken, clientId, p.nonce);
    final prev = await session();
    if (prev?.subject != null &&
        prev!.clientId == clientId &&
        prev.subject != claims['sub']) {
      throw OAuthError('account_mismatch');
    }
    final s = _sessionFrom(tok, clientId,
        idToken: idToken,
        email: claims['email'] as String?,
        subject: claims['sub'] as String?);
    await store.write(_kClient, clientId);
    if (s.email != null) await store.write(_kEmail, s.email);
    await _save(s);
    return s;
  }

  Future<Map<String, Object?>> _disco() async {
    if (_discovery != null) return _discovery!;
    final r = await _http.get(Uri.parse(SiwcEndpoints.discovery));
    if (r.statusCode != 200) throw OAuthError('discovery_failed');
    return _discovery = (jsonDecode(r.body) as Map).cast<String, Object?>();
  }

  /// Issuer, audience, expiry, nonce and the RS256 signature (JWKS).
  Future<Map<String, Object?>> validateIdToken(
      String idToken, String clientId, String nonce) async {
    final c = jwtClaims(idToken);
    if (c['iss'] != SiwcEndpoints.issuer) throw OAuthError('bad_issuer');
    final aud = c['aud'];
    final okAud = aud == clientId || (aud is List && aud.contains(clientId));
    if (!okAud) throw OAuthError('bad_audience');
    final exp = c['exp'];
    if (exp is! num ||
        DateTime.fromMillisecondsSinceEpoch(exp.toInt() * 1000)
            .isBefore(_now().subtract(const Duration(minutes: 2)))) {
      throw OAuthError('id_token_expired');
    }
    if (c['nonce'] != nonce) throw OAuthError('bad_nonce');
    final d = await _disco();
    final jwksUri = d['jwks_uri'];
    if (jwksUri is! String) throw OAuthError('no_jwks');
    final jr = await _http.get(Uri.parse(jwksUri));
    if (jr.statusCode != 200) throw OAuthError('jwks_failed');
    final jwks = (jsonDecode(jr.body) as Map).cast<String, Object?>();
    if (!verifyRs256(idToken, jwks)) throw OAuthError('bad_signature');
    return c;
  }

  Map<String, Object?> _tokenBody(http.Response res) {
    Object? j;
    try {
      j = jsonDecode(res.body);
    } catch (_) {}
    if (res.statusCode != 200 || j is! Map || j['access_token'] == null) {
      final err = j is Map ? '${j['error'] ?? 'token_error'}' : 'token_error';
      throw OAuthError(err, 'HTTP ${res.statusCode}');
    }
    return j.cast<String, Object?>();
  }

  OAuthSession _sessionFrom(Map<String, Object?> tok, String clientId,
      {String? idToken, String? email, String? subject, String? oldRefresh}) {
    final exp = tok['expires_in'];
    final era = tok['earliest_refresh_at'];
    return OAuthSession(
      clientId: clientId,
      accessToken: tok['access_token'] as String,
      refreshToken: tok['refresh_token'] as String? ?? oldRefresh,
      expiresAt: _now().add(Duration(seconds: exp is num ? exp.toInt() : 3600)),
      scopes: '${tok['scope'] ?? ''}'
          .split(' ')
          .where((s) => s.isNotEmpty)
          .toList(),
      idToken: idToken,
      email: email,
      subject: subject,
      earliestRefreshAt: era is num
          ? DateTime.fromMillisecondsSinceEpoch(era.toInt() * 1000)
          : (era is String ? DateTime.tryParse(era) : null),
    );
  }

  Future<void> _save(OAuthSession? s) async {
    _session = s;
    _loaded = true;
    await store.write(_kSession, s == null ? null : jsonEncode(s.toJson()));
  }

  /// A valid access token (refreshed when it ends within a minute); null
  /// when signed out or the refresh token is no longer valid.
  Future<String?> accessToken() async {
    final s = await session();
    if (s == null) return null;
    if (s.expiresAt.isAfter(_now().add(const Duration(minutes: 1)))) {
      return s.accessToken;
    }
    return _refreshing ??= _refresh(s).whenComplete(() => _refreshing = null);
  }

  Future<String?> _refresh(OAuthSession s) async {
    final rt = s.refreshToken;
    if (rt == null) return null;
    final http.Response res;
    try {
      res = await _http.post(Uri.parse(SiwcEndpoints.token), body: {
        'grant_type': 'refresh_token',
        'client_id': s.clientId,
        'refresh_token': rt,
        'resource': SiwcEndpoints.resource,
      });
    } catch (_) {
      // Offline: the old token until it really ends.
      return s.expiresAt.isAfter(_now()) ? s.accessToken : null;
    }
    if (res.statusCode == 400 || res.statusCode == 401) {
      var err = '';
      try {
        final j = jsonDecode(res.body);
        if (j is Map) err = '${j['error'] ?? ''}';
      } catch (_) {}
      lastRefreshError = err.isEmpty ? 'HTTP ${res.statusCode}' : err;
      // invalid_grant (or a refused client): the session ended; sign in
      // again. Anything else keeps the session for the next try.
      if (err == 'invalid_grant' ||
          err == 'invalid_client' ||
          err == 'unauthorized_client' ||
          res.statusCode == 401) {
        await _save(null);
      }
      return null;
    }
    if (res.statusCode != 200) {
      lastRefreshError = 'HTTP ${res.statusCode}';
      return s.expiresAt.isAfter(_now()) ? s.accessToken : null;
    }
    lastRefreshError = null;
    final tok = _tokenBody(res);
    final n = _sessionFrom(tok, s.clientId,
        idToken: tok['id_token'] as String? ?? s.idToken,
        email: s.email,
        subject: s.subject,
        oldRefresh: rt);
    await _save(n);
    return n.accessToken;
  }

  /// Revokes the refresh token, then clears the tokens (the registration
  /// and the host id stay). Returns whether the revocation was confirmed.
  Future<bool> signOut() async {
    final s = await session();
    var confirmed = s?.refreshToken == null;
    if (s?.refreshToken != null) {
      for (var i = 0; i < 3 && !confirmed; i++) {
        try {
          final d = await _disco();
          final ep = d['revocation_endpoint'];
          if (ep is! String) break;
          final r = await _http.post(Uri.parse(ep), body: {
            'token': s!.refreshToken!,
            'token_type_hint': 'refresh_token',
            'client_id': s.clientId,
          });
          if (r.statusCode == 200) {
            confirmed = true;
          } else if (r.statusCode < 500) {
            break;
          }
        } catch (_) {}
        if (!confirmed) {
          await Future<void>.delayed(Duration(milliseconds: 300 * (i + 1)));
        }
      }
    }
    await _save(null);
    return confirmed;
  }
}
