// 4.8.0 B3: the AI providers that look at a frame and say which of the
// candidates it is. OpenAI (Responses API; API key or Sign in with
// ChatGPT), xAI (chat completions), Anthropic (Messages API) and anything
// OpenAI-compatible (OmniRoute, a local server). Keys and tokens live in
// the DPAPI secret store, never here; the configuration (order, models,
// base URLs) is plain JSON in userdata.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../recognition_log.dart';
import '../vote_aggregator.dart';

enum AiProviderKind { openai, xai, anthropic, compatible }

enum AiAuthMode { apiKey, oauth }

/// The defaults, verified against the providers' current model lists
/// (November 2026); the user can change every one.
class AiDefaults {
  static const openaiBase = 'https://api.openai.com/v1';
  static const openaiModel = 'gpt-6.1-terra';
  static const xaiBase = 'https://api.x.ai/v1';
  static const xaiModel = 'grok-4.3';
  static const anthropicBase = 'https://api.anthropic.com/v1';
  static const anthropicModel = 'claude-haiku-5-5';
  static const anthropicVersion = '2023-06-01';
  static const compatibleBase = 'http://localhost:20128/v1';
  static const compatibleModel = 'auto';

  static String base(AiProviderKind k) => switch (k) {
        AiProviderKind.openai => openaiBase,
        AiProviderKind.xai => xaiBase,
        AiProviderKind.anthropic => anthropicBase,
        AiProviderKind.compatible => compatibleBase,
      };
  static String model(AiProviderKind k) => switch (k) {
        AiProviderKind.openai => openaiModel,
        AiProviderKind.xai => xaiModel,
        AiProviderKind.anthropic => anthropicModel,
        AiProviderKind.compatible => compatibleModel,
      };
  static String label(AiProviderKind k) => switch (k) {
        AiProviderKind.openai => 'OpenAI',
        AiProviderKind.xai => 'xAI (Grok)',
        AiProviderKind.anthropic => 'Anthropic (Claude)',
        AiProviderKind.compatible => 'Local / OmniRoute / OpenAI-compatible',
      };
}

class AiProviderConfig {
  AiProviderConfig({
    required this.kind,
    this.enabled = false,
    String? baseUrl,
    String? model,
    this.authMode = AiAuthMode.apiKey,
  })  : baseUrl = baseUrl ?? AiDefaults.base(kind),
        model = model ?? AiDefaults.model(kind);

  final AiProviderKind kind;
  bool enabled;
  String baseUrl;
  String model;
  AiAuthMode authMode;

  /// The secret store key of this provider's API key.
  String get keyName => 'ai.key.${kind.name}';

  Map<String, Object?> toJson() => <String, Object?>{
        'kind': kind.name,
        'enabled': enabled,
        'base': baseUrl,
        'model': model,
        'auth': authMode.name,
      };

  static AiProviderConfig? fromJson(Object? j) {
    if (j is! Map) return null;
    final kind =
        AiProviderKind.values.where((k) => k.name == j['kind']).firstOrNull;
    if (kind == null) return null;
    return AiProviderConfig(
      kind: kind,
      enabled: j['enabled'] == true,
      baseUrl: (j['base'] as String?)?.trim().isNotEmpty == true
          ? j['base'] as String
          : null,
      model: (j['model'] as String?)?.trim().isNotEmpty == true
          ? j['model'] as String
          : null,
      authMode: j['auth'] == 'oauth' ? AiAuthMode.oauth : AiAuthMode.apiKey,
    );
  }
}

/// One candidate shown to the model.
class AiCandidate {
  const AiCandidate(this.target, this.title, {this.year, this.episodeName});
  final Target target;
  final String title;
  final int? year;
  final String? episodeName;

  String line() {
    final t = target;
    final b = StringBuffer('tmdb_id=${t.tmdbId} type=${t.type}');
    if (t.season != null) b.write(' season=${t.season}');
    if (t.episode != null) b.write(' episode=${t.episode}');
    b.write(' "$title"');
    if (year != null) b.write(' ($year)');
    if (episodeName != null && episodeName!.isNotEmpty) {
      b.write(' episode title "$episodeName"');
    }
    return b.toString();
  }
}

/// What went wrong, as the UI explains it.
enum AiErrorKind {
  /// Not signed in, the key or token was refused.
  auth,

  /// The account may not use this (e.g. the ChatGPT plan is not eligible
  /// for Sign in with ChatGPT in other apps).
  notEligible,

  /// The model id does not exist for this account / provider.
  modelNotFound,

  /// Too many requests: try again in a moment.
  rateLimit,

  /// The plan's usage limit is reached (until it resets).
  usageLimit,

  /// The request asks for something this route / model cannot do.
  unsupported,

  /// The provider is (temporarily) unavailable.
  unavailable,
  network,
  timeout,
  other,
}

class AiError implements Exception {
  AiError(this.message,
      {this.status,
      this.retryable = true,
      this.kind = AiErrorKind.other,
      this.code,
      this.helpUrl});
  final String message;
  final int? status;

  /// Asking again later may work (network, rate limit, server).
  final bool retryable;
  final AiErrorKind kind;

  /// The provider's error code (e.g. usage_limit_exceeded).
  final String? code;

  /// Where the user can fix it (e.g. the ChatGPT usage page).
  final String? helpUrl;

  /// Asking more frames will not help: stop this file (and the run).
  bool get fatal => switch (kind) {
        AiErrorKind.auth ||
        AiErrorKind.notEligible ||
        AiErrorKind.modelNotFound ||
        AiErrorKind.usageLimit ||
        AiErrorKind.unsupported =>
          true,
        _ => false,
      };

  @override
  String toString() => 'AiError($status${code == null ? '' : ' $code'}): '
      '$message';
}

/// An HTTP error of a provider → an [AiError] with the right [AiErrorKind].
/// Covers the Sign in with ChatGPT error codes (subscription_sharing_user_
/// not_eligible, usage_limit_exceeded, usage_unavailable, unsupported_
/// capability, route_not_supported, invalid_user, chatpass_v2_*,
/// user_unavailable; 401/403/503 may carry {"detail": ...}) and the usual
/// OpenAI / xAI / Anthropic shapes.
AiError classifyAiError(int status, String body, {String? model}) {
  String? code;
  String? message;
  String? param;
  try {
    final j = jsonDecode(body);
    if (j is Map) {
      final e = j['error'];
      if (e is Map) {
        code = (e['code'] ?? e['type'])?.toString();
        message = e['message']?.toString();
        param = e['param']?.toString();
      } else if (e is String) {
        message = e;
      }
      final d = j['detail'];
      if (d is String) {
        message ??= d;
      } else if (d is Map) {
        code ??= d['code']?.toString();
        message ??= d['message']?.toString();
      }
      code ??= j['code']?.toString();
      message ??= j['message']?.toString();
    }
  } catch (_) {}
  message ??= body.trim().isEmpty ? 'HTTP $status' : shortBody(body, 200);
  final c = (code ?? '').toLowerCase();
  final m = message.toLowerCase();
  final mdl = model == null ? 'the model' : 'model "$model"';
  AiError e(AiErrorKind k, String text, {bool retry = false, String? help}) =>
      AiError(text,
          status: status, kind: k, code: code, retryable: retry, helpUrl: help);
  if (c == 'subscription_sharing_user_not_eligible' ||
      c.startsWith('chatpass_v2_')) {
    return e(AiErrorKind.notEligible,
        'This ChatGPT account cannot use its plan in other apps ($code).');
  }
  if (c == 'usage_limit_exceeded') {
    return e(AiErrorKind.usageLimit,
        'The ChatGPT plan usage limit is reached; it resets later.',
        help: 'https://chatgpt.com/settings/usage');
  }
  if (c == 'usage_unavailable' || c == 'user_unavailable') {
    return e(AiErrorKind.unavailable,
        'ChatGPT is unavailable for this account right now ($code).',
        retry: true);
  }
  if (c == 'unsupported_capability') {
    return e(AiErrorKind.unsupported,
        'Not supported by this sign-in${param == null ? '' : ': $param'}.');
  }
  if (c == 'route_not_supported') {
    return e(AiErrorKind.unsupported, 'This API route is not supported here.');
  }
  if (c == 'invalid_user' || c == 'invalid_api_key' || status == 401) {
    return e(AiErrorKind.auth,
        'Sign-in or API key was refused ($message). Sign in again or check the key.');
  }
  if (c == 'model_not_found' ||
      status == 404 ||
      (m.contains('model') &&
          (m.contains('not found') ||
              m.contains('does not exist') ||
              m.contains('not supported') ||
              m.contains('unknown') ||
              m.contains('invalid model') ||
              m.contains('not available')))) {
    return e(AiErrorKind.modelNotFound,
        'Model not found: $mdl is not available for this account. Pick one from the list.');
  }
  if (c == 'insufficient_quota' || c == 'billing_hard_limit_reached') {
    return e(
        AiErrorKind.usageLimit, 'No quota left on this account ($message).');
  }
  if (status == 429 || c == 'rate_limit_exceeded') {
    return e(AiErrorKind.rateLimit, 'Rate limit: too many requests ($message).',
        retry: true);
  }
  if (status == 403) {
    return e(AiErrorKind.auth, 'Access denied ($message).');
  }
  if (status == 400 && (m.contains('image') || m.contains('vision'))) {
    return e(
        AiErrorKind.unsupported, '$mdl does not accept images ($message).');
  }
  if (status >= 500) {
    return e(AiErrorKind.unavailable, 'Provider error $status ($message).',
        retry: true);
  }
  return e(AiErrorKind.other, 'HTTP $status: $message');
}

const aiSystemPrompt =
    'You identify which movie or TV episode a single video frame comes from. '
    'You get one frame and a list of candidates. Use what is visible: actors, '
    'sets, on-screen text, era, style. Answer with ONLY a JSON object: '
    '{"tmdb_id": <number or null>, "type": "movie" or "tv", "season": <number '
    'or null>, "episode": <number or null>, "confidence": <0..1>}. Pick from '
    'the list when you can; use null and a low confidence when the frame '
    'does not tell (black, credits, a logo, a generic shot). Never guess '
    'with a high confidence.';

String aiUserPrompt(List<AiCandidate> cands, {String? fileName}) {
  final b = StringBuffer('Candidates:\n');
  for (final c in cands) {
    b.writeln('- ${c.line()}');
  }
  if (fileName != null) b.writeln('File name (may be wrong): $fileName');
  b.write('Which one is this frame from? JSON only.');
  return b.toString();
}

/// 4.8.1: no candidates (garbage file name, nothing on TMDB): the model
/// says what it sees, the app looks it up on TMDB.
const aiOpenSystemPrompt =
    'You identify which movie or TV series (and which season and episode) a '
    'single video frame comes from. There is no candidate list: name it '
    'yourself. Use what is visible: actors you recognise, characters, sets, '
    'on-screen text (titles, captions, signs, channel logos), era and '
    'style. Answer with ONLY a JSON object: {"type": "movie" or "tv" or '
    'null, "title": <original or English title or null>, "year": <release '
    'or first-air year or null>, "season": <number or null>, "episode": '
    '<number or null>, "episode_title": <string or null>, "on_screen_text": '
    '<text you can read or null>, "actors": [<names you recognise>], '
    '"confidence": <0..1>}. Use null and a low confidence when the frame '
    'does not tell (black, credits, a logo, a generic shot). Never guess '
    'with a high confidence.';

String aiOpenUserPrompt({String? fileName, String? hint}) {
  final b = StringBuffer();
  if (fileName != null) b.writeln('File name (may be meaningless): $fileName');
  if (hint != null && hint.isNotEmpty) b.writeln(hint);
  b.write('What is this frame from? JSON only.');
  return b.toString();
}

/// One frame's open answer.
class OpenGuess {
  const OpenGuess({
    this.type,
    this.title,
    this.year,
    this.season,
    this.episode,
    this.episodeTitle,
    this.onScreenText,
    this.actors = const <String>[],
    this.confidence = 0,
  });
  final String? type;
  final String? title;
  final int? year;
  final int? season;
  final int? episode;
  final String? episodeTitle;
  final String? onScreenText;
  final List<String> actors;
  final double confidence;

  bool get hasTitle => (title ?? '').trim().isNotEmpty && confidence > 0;

  String get label {
    final b = StringBuffer(title ?? '?');
    if (year != null) b.write(' ($year)');
    if (type == 'tv' && season != null) {
      b.write(' S${season.toString().padLeft(2, '0')}');
      if (episode != null) b.write('E${episode.toString().padLeft(2, '0')}');
    }
    return b.toString();
  }
}

Object? _jsonIn(String text) {
  final s = text.indexOf('{');
  final e = text.lastIndexOf('}');
  if (s < 0 || e <= s) return null;
  try {
    return jsonDecode(text.substring(s, e + 1));
  } catch (_) {
    return null;
  }
}

int? _asInt(Object? v) => v is num
    ? v.toInt()
    : (v is String
        ? int.tryParse(v.trim().replaceAll(RegExp(r'[^0-9]'), ''))
        : null);

double _asConf(Object? c) {
  var conf = c is num ? c.toDouble() : double.tryParse('$c') ?? 0;
  if (conf > 1 && conf <= 100) conf /= 100; // "85" meaning 85 %
  return conf.clamp(0.0, 1.0);
}

OpenGuess parseOpenGuess(String text) {
  final j = _jsonIn(text);
  if (j is! Map) return const OpenGuess();
  String? str(Object? v) {
    if (v == null) return null;
    final t = '$v'.trim();
    return t.isEmpty || t == 'null' ? null : t;
  }

  final rawType = str(j['type'])?.toLowerCase();
  final type = switch (rawType) {
    'tv' || 'series' || 'episode' || 'show' || 'tv series' => 'tv',
    'movie' || 'film' => 'movie',
    _ => null,
  };
  final actors = <String>[
    for (final a in (j['actors'] is List ? j['actors'] as List : const []))
      if (str(a) != null) str(a)!,
  ];
  final y = _asInt(j['year']);
  return OpenGuess(
    type: type,
    title: str(j['title']),
    year: y != null && y > 1870 && y < 2100 ? y : null,
    season: type == 'movie' ? null : _asInt(j['season']),
    episode: type == 'movie' ? null : _asInt(j['episode']),
    episodeTitle: str(j['episode_title']),
    onScreenText: str(j['on_screen_text']),
    actors: actors,
    confidence: _asConf(j['confidence']),
  );
}

/// One model the account may use.
class AiModelInfo {
  const AiModelInfo(this.id, [String? label]) : label = label ?? id;
  final String id;
  final String label;
}

/// A /models answer: OpenAI / xAI / compatible ({data: [{id}]}),
/// Anthropic ({data: [{id, display_name}]}) and Sign in with ChatGPT
/// ({models: [{slug, display_name, visibility}]}, only visibility "list").
List<AiModelInfo> parseModelList(Object? j) {
  final out = <AiModelInfo>[];
  if (j is! Map) return out;
  for (final m in (j['data'] as List?) ?? const <Object?>[]) {
    if (m is Map && m['id'] != null) {
      out.add(AiModelInfo('${m['id']}', m['display_name'] as String?));
    }
  }
  for (final m in (j['models'] as List?) ?? const <Object?>[]) {
    if (m is Map && m['slug'] != null && m['visibility'] == 'list') {
      out.add(AiModelInfo('${m['slug']}', m['display_name'] as String?));
    }
  }
  return out;
}

/// The model's JSON (also inside prose or a code fence) → a vote.
FrameVote parseAiAnswer(String text) {
  final j = _jsonIn(text);
  if (j is! Map) return const FrameVote(null, 0);
  final id = _asInt(j['tmdb_id']);
  final conf = _asConf(j['confidence']);
  if (id == null) return FrameVote(null, conf);
  final type = '${j['type']}'.toLowerCase();
  final tv = type == 'tv' || type == 'series' || type == 'episode';
  return FrameVote(
      Target(id, tv ? 'tv' : 'movie',
          season: tv ? _asInt(j['season']) : null,
          episode: tv ? _asInt(j['episode']) : null),
      conf);
}

/// Where a provider gets its credential from (the secret store, or the
/// OAuth session that refreshes itself).
typedef CredentialSource = Future<String?> Function();

class AiTestResult {
  const AiTestResult(this.ok, this.message, {this.models = const <String>[]});
  final bool ok;
  final String message;
  final List<String> models;
}

abstract class AiClient {
  String get name;
  Future<FrameVote> identify(Uint8List jpeg, List<AiCandidate> candidates,
      {String? fileName});

  /// 4.8.1: what the frame is from, without a candidate list.
  Future<OpenGuess> identifyOpen(Uint8List jpeg,
      {String? fileName, String? hint});

  /// The models the account may use (for the picker).
  Future<List<AiModelInfo>> models();
  Future<AiTestResult> test();
}

class HttpAiClient implements AiClient {
  HttpAiClient(this.config, this.credential,
      {http.Client? client,
      this.timeout = const Duration(seconds: 60),
      void Function(String line)? log})
      : _http = client ?? http.Client(),
        _log = log ?? RecognitionLog.instance.log;

  final AiProviderConfig config;
  final CredentialSource credential;
  final http.Client _http;
  final Duration timeout;
  final void Function(String line) _log;

  @override
  String get name => AiDefaults.label(config.kind);

  String get _base => config.baseUrl.endsWith('/')
      ? config.baseUrl.substring(0, config.baseUrl.length - 1)
      : config.baseUrl;

  bool get _oauth =>
      config.kind == AiProviderKind.openai &&
      config.authMode == AiAuthMode.oauth;

  String get _who =>
      '$name${_oauth ? ' (ChatGPT sign-in)' : ''} model=${config.model}';

  Future<Map<String, String>> _headers({bool json = true}) async {
    String? key;
    try {
      key = await credential();
    } on AiError {
      rethrow;
    } catch (e) {
      throw AiError('sign-in could not be refreshed ($e); sign in again',
          kind: AiErrorKind.auth);
    }
    final h = <String, String>{if (json) 'Content-Type': 'application/json'};
    if (config.kind == AiProviderKind.anthropic) {
      if (key == null || key.isEmpty) {
        throw AiError('No API key', kind: AiErrorKind.auth);
      }
      h['x-api-key'] = key;
      h['anthropic-version'] = AiDefaults.anthropicVersion;
    } else if (key != null && key.isNotEmpty) {
      h['Authorization'] = 'Bearer $key';
    } else if (config.kind != AiProviderKind.compatible) {
      throw AiError(
          _oauth ? 'Not signed in (sign in with ChatGPT again)' : 'No API key',
          kind: AiErrorKind.auth);
    }
    return h;
  }

  static String _dataUrl(Uint8List jpeg) =>
      'data:image/jpeg;base64,${base64Encode(jpeg)}';

  /// The request body. Sign in with ChatGPT takes only what its Responses
  /// route supports: instructions + input, store:false, stream:true (no
  /// temperature, max_output_tokens, metadata or user).
  Map<String, Object?> _body(Uint8List jpeg, String system, String prompt,
      {int maxTokens = 200, String detail = 'low'}) {
    switch (config.kind) {
      case AiProviderKind.openai:
        return <String, Object?>{
          'model': config.model,
          'instructions': system,
          'input': <Object?>[
            <String, Object?>{
              'role': 'user',
              'content': <Object?>[
                <String, Object?>{'type': 'input_text', 'text': prompt},
                <String, Object?>{
                  'type': 'input_image',
                  'image_url': _dataUrl(jpeg),
                  'detail': detail,
                },
              ],
            },
          ],
          'store': false,
          // Sign in with ChatGPT requires streaming.
          if (_oauth) 'stream': true,
        };
      case AiProviderKind.anthropic:
        return <String, Object?>{
          'model': config.model,
          'max_tokens': maxTokens,
          'system': system,
          'messages': <Object?>[
            <String, Object?>{
              'role': 'user',
              'content': <Object?>[
                <String, Object?>{
                  'type': 'image',
                  'source': <String, Object?>{
                    'type': 'base64',
                    'media_type': 'image/jpeg',
                    'data': base64Encode(jpeg),
                  },
                },
                <String, Object?>{'type': 'text', 'text': prompt},
              ],
            },
          ],
        };
      case AiProviderKind.xai:
      case AiProviderKind.compatible:
        return <String, Object?>{
          'model': config.model,
          'temperature': 0,
          'max_tokens': maxTokens,
          'messages': <Object?>[
            <String, Object?>{'role': 'system', 'content': system},
            <String, Object?>{
              'role': 'user',
              'content': <Object?>[
                <String, Object?>{'type': 'text', 'text': prompt},
                <String, Object?>{
                  'type': 'image_url',
                  'image_url': <String, Object?>{'url': _dataUrl(jpeg)},
                },
              ],
            },
          ],
        };
    }
  }

  String get _endpoint => switch (config.kind) {
        AiProviderKind.openai => '$_base/responses',
        AiProviderKind.anthropic => '$_base/messages',
        _ => '$_base/chat/completions',
      };

  /// One call; the answer's text. Logged (status, time, a shortened error
  /// body; never the key, the token or the image).
  Future<String> _ask(Uint8List jpeg, String system, String prompt,
      {required String purpose,
      int maxTokens = 200,
      String detail = 'low'}) async {
    final sw = Stopwatch()..start();
    final Map<String, String> headers;
    try {
      headers = await _headers();
    } on AiError catch (e) {
      _log('AI $_who $purpose -> not sent: ${e.message}');
      rethrow;
    }
    final req = http.Request('POST', Uri.parse(_endpoint))
      ..headers.addAll(headers)
      ..body = jsonEncode(
          _body(jpeg, system, prompt, maxTokens: maxTokens, detail: detail));
    final http.StreamedResponse res;
    try {
      res = await _http.send(req).timeout(timeout);
    } on TimeoutException {
      _log('AI $_who $purpose -> timeout after ${sw.elapsedMilliseconds} ms');
      throw AiError('timeout', kind: AiErrorKind.timeout);
    } catch (e) {
      _log('AI $_who $purpose -> network error: ${shortBody('$e', 200)}');
      throw AiError('network: $e', kind: AiErrorKind.network);
    }
    if (res.statusCode != 200) {
      final body = await res.stream.bytesToString().catchError((_) => '');
      final err = classifyAiError(res.statusCode, body, model: config.model);
      _log('AI $_who $purpose -> HTTP ${res.statusCode} '
          '${err.code ?? err.kind.name} in ${sw.elapsedMilliseconds} ms: '
          '${shortBody(body)}');
      throw err;
    }
    final String text;
    try {
      if (_oauth) {
        text = await _readResponsesStream(res.stream, model: config.model)
            .timeout(timeout);
      } else {
        text = _textOf(jsonDecode(await res.stream.bytesToString()));
      }
    } on AiError catch (e) {
      _log('AI $_who $purpose -> 200 but failed: ${e.code ?? ''} ${e.message}');
      rethrow;
    } on TimeoutException {
      _log('AI $_who $purpose -> stream timeout');
      throw AiError('timeout', kind: AiErrorKind.timeout);
    } catch (e) {
      _log('AI $_who $purpose -> unreadable answer: ${shortBody('$e', 200)}');
      throw AiError('unreadable answer: $e');
    }
    _log('AI $_who $purpose -> 200 in ${sw.elapsedMilliseconds} ms: '
        '${shortBody(text, 240)}');
    return text;
  }

  @override
  Future<FrameVote> identify(Uint8List jpeg, List<AiCandidate> candidates,
      {String? fileName}) async {
    final text = await _ask(
        jpeg, aiSystemPrompt, aiUserPrompt(candidates, fileName: fileName),
        purpose: 'pick (${candidates.length} candidates)');
    return parseAiAnswer(text);
  }

  @override
  Future<OpenGuess> identifyOpen(Uint8List jpeg,
      {String? fileName, String? hint}) async {
    final text = await _ask(jpeg, aiOpenSystemPrompt,
        aiOpenUserPrompt(fileName: fileName, hint: hint),
        purpose: 'open', maxTokens: 400, detail: 'auto');
    return parseOpenGuess(text);
  }

  String _textOf(Object? j) {
    if (j is! Map) return '';
    switch (config.kind) {
      case AiProviderKind.openai:
        if (j['output_text'] is String) return j['output_text'] as String;
        final b = StringBuffer();
        for (final o in (j['output'] as List?) ?? const <Object?>[]) {
          if (o is! Map) continue;
          for (final c in (o['content'] as List?) ?? const <Object?>[]) {
            if (c is Map && c['type'] == 'output_text') b.write(c['text']);
          }
        }
        return b.toString();
      case AiProviderKind.anthropic:
        final b = StringBuffer();
        for (final c in (j['content'] as List?) ?? const <Object?>[]) {
          if (c is Map && c['type'] == 'text') b.write(c['text']);
        }
        return b.toString();
      default:
        final ch = (j['choices'] as List?)?.firstOrNull;
        final m = ch is Map ? ch['message'] : null;
        final c = m is Map ? m['content'] : null;
        if (c is String) return c;
        if (c is List) {
          return c.whereType<Map>().map((x) => '${x['text'] ?? ''}').join();
        }
        return '';
    }
  }

  /// Server-sent events of the Responses API; success only on
  /// response.completed. An error event carries the same codes as an HTTP
  /// error (usage_limit_exceeded, ...).
  static Future<String> _readResponsesStream(Stream<List<int>> s,
      {String? model}) async {
    final b = StringBuffer();
    var done = false;
    await for (final line
        in s.transform(utf8.decoder).transform(const LineSplitter())) {
      if (!line.startsWith('data:')) continue;
      final data = line.substring(5).trim();
      if (data.isEmpty || data == '[DONE]') continue;
      Object? ev;
      try {
        ev = jsonDecode(data);
      } catch (_) {
        continue;
      }
      if (ev is! Map) continue;
      switch (ev['type']) {
        case 'response.output_text.delta':
          b.write(ev['delta'] ?? '');
        case 'response.completed':
          done = true;
        case 'response.failed':
        case 'error':
          final r = ev['response'];
          final err = r is Map ? r['error'] : ev['error'] ?? ev;
          final code = err is Map ? err['code']?.toString() : null;
          final status = switch (code) {
            'usage_limit_exceeded' || 'rate_limit_exceeded' => 429,
            'usage_unavailable' || 'user_unavailable' => 503,
            'model_not_found' => 404,
            _ => 400,
          };
          throw classifyAiError(
              status, jsonEncode(<String, Object?>{'error': err}),
              model: model);
        case 'response.incomplete':
          throw AiError('response incomplete');
      }
    }
    if (!done) throw AiError('stream ended without response.completed');
    return b.toString();
  }

  @override
  Future<List<AiModelInfo>> models() async {
    final http.Response res;
    try {
      res = await _http
          .get(Uri.parse('$_base/models'), headers: await _headers(json: false))
          .timeout(const Duration(seconds: 20));
    } on AiError {
      rethrow;
    } on TimeoutException {
      throw AiError('timeout', kind: AiErrorKind.timeout);
    } catch (e) {
      throw AiError('network: $e', kind: AiErrorKind.network);
    }
    if (res.statusCode != 200) {
      final err =
          classifyAiError(res.statusCode, res.body, model: config.model);
      _log('AI $_who models -> HTTP ${res.statusCode} '
          '${err.code ?? err.kind.name}: ${shortBody(res.body)}');
      throw err;
    }
    final list = parseModelList(jsonDecode(res.body));
    _log('AI $_who models -> 200, ${list.length} models');
    return list;
  }

  @override
  Future<AiTestResult> test() async {
    try {
      final list = await models();
      final ids = [for (final m in list) m.id];
      final has = ids.isEmpty || ids.contains(config.model);
      return AiTestResult(
          true,
          has
              ? 'OK (${ids.length} models)'
              : 'OK, but model "${config.model}" is not in the list',
          models: ids);
    } on AiError catch (e) {
      return AiTestResult(false,
          e.status == null ? e.message : 'HTTP ${e.status}: ${e.message}');
    } catch (e) {
      return AiTestResult(false, '$e');
    }
  }
}

/// The providers in the user's order: the first one that answers wins;
/// a failing one hands the frame to the next.
class AiRouter implements AiClient {
  AiRouter(this.clients);
  final List<AiClient> clients;
  String? lastUsed;
  final List<String> errors = <String>[];

  bool get available => clients.isNotEmpty;

  @override
  String get name => clients.map((c) => c.name).join(' → ');

  Future<T> _each<T>(Future<T> Function(AiClient c) f) async {
    final failed = <AiError>[];
    for (final c in clients) {
      try {
        final v = await f(c);
        lastUsed = c.name;
        return v;
      } on AiError catch (e) {
        errors.add('${c.name}: ${e.message}');
        failed.add(e);
      }
    }
    if (failed.isEmpty) {
      throw AiError('no AI provider configured',
          retryable: false, kind: AiErrorKind.auth);
    }
    if (failed.length == 1) throw failed.single;
    // Every provider failed: the first one's kind, everyone's message.
    final first = failed.first;
    throw AiError(
        [
          for (var i = 0; i < failed.length; i++)
            '${clients[i].name}: ${failed[i].message}'
        ].join(' | '),
        status: first.status,
        kind: failed.every((e) => e.fatal)
            ? first.kind
            : failed.firstWhere((e) => !e.fatal).kind,
        code: first.code,
        helpUrl: failed.map((e) => e.helpUrl).whereType<String>().firstOrNull,
        retryable: failed.any((e) => e.retryable));
  }

  @override
  Future<FrameVote> identify(Uint8List jpeg, List<AiCandidate> candidates,
          {String? fileName}) =>
      _each((c) => c.identify(jpeg, candidates, fileName: fileName));

  @override
  Future<OpenGuess> identifyOpen(Uint8List jpeg,
          {String? fileName, String? hint}) =>
      _each((c) => c.identifyOpen(jpeg, fileName: fileName, hint: hint));

  @override
  Future<List<AiModelInfo>> models() => clients.isEmpty
      ? Future.value(const <AiModelInfo>[])
      : clients.first.models();

  @override
  Future<AiTestResult> test() {
    if (clients.isEmpty) {
      return Future<AiTestResult>.value(
          const AiTestResult(false, 'no provider'));
    }
    return clients.first.test();
  }
}

/// The AI calls one file costs: none when the file name is already sure,
/// typically 2-4 (two agreeing frames end it), at most [maxFrames].
({int typical, int max}) estimatedCallsPerFile(int maxFrames) =>
    (typical: maxFrames < 3 ? maxFrames : 3, max: maxFrames);
