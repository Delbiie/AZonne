// Shared HTTP plumbing for the desktop Firebase REST layer.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../desktop/platform.dart';

import 'package:http/http.dart' as http;

/// A Google API error: HTTP status, the API's error message
/// ("INVALID_LOGIN_CREDENTIALS") and status ("PERMISSION_DENIED").
class RestApiError implements Exception {
  RestApiError(this.httpStatus, this.message, [this.status]);
  final int httpStatus;
  final String message;
  final String? status;
  @override
  String toString() => 'RestApiError($httpStatus, $status, $message)';
}

class RestClient {
  RestClient({http.Client? client, this.timeout = const Duration(seconds: 20)})
      : _client = client ?? http.Client();

  final http.Client _client;
  final Duration timeout;

  Future<dynamic> postJson(
    Uri url,
    Object? body, {
    Map<String, String> headers = const {},
  }) =>
      _send(
        'POST',
        url,
        body: jsonEncode(body ?? const {}),
        headers: {'Content-Type': 'application/json', ...headers},
      );

  Future<dynamic> postForm(Uri url, Map<String, String> fields) => _send(
        'POST',
        url,
        body: fields.entries
            .map(
              (e) =>
                  '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
            )
            .join('&'),
        headers: {'Content-Type': 'application/x-www-form-urlencoded'},
      );

  Future<dynamic> getJson(Uri url, {Map<String, String> headers = const {}}) =>
      _send('GET', url, headers: headers);

  Future<dynamic> patchJson(
    Uri url,
    Object? body, {
    Map<String, String> headers = const {},
  }) =>
      _send(
        'PATCH',
        url,
        body: jsonEncode(body ?? const {}),
        headers: {'Content-Type': 'application/json', ...headers},
      );

  Future<dynamic> delete(Uri url, {Map<String, String> headers = const {}}) =>
      _send('DELETE', url, headers: headers);

  Future<dynamic> _send(
    String method,
    Uri url, {
    String? body,
    Map<String, String> headers = const {},
  }) async {
    if (isDesktop &&
        (url.host == 'identitytoolkit.googleapis.com' ||
            url.host == 'securetoken.googleapis.com' ||
            url.host == 'firestore.googleapis.com' ||
            url.host == 'firebaseremoteconfig.googleapis.com')) {
      throw RestApiError(
        403,
        'This desktop app uses the AZonne account service.',
        'PERMISSION_DENIED',
      );
    }
    final req = http.Request(method, url)..headers.addAll(headers);
    if (body != null) req.body = body;
    late http.Response res;
    try {
      res = await http.Response.fromStream(
        await _client.send(req).timeout(timeout),
      );
    } on TimeoutException {
      throw RestApiError(0, 'NETWORK_TIMEOUT', 'UNAVAILABLE');
    } on SocketException catch (e) {
      throw RestApiError(0, 'NETWORK_ERROR: ${e.message}', 'UNAVAILABLE');
    } on http.ClientException catch (e) {
      throw RestApiError(0, 'NETWORK_ERROR: ${e.message}', 'UNAVAILABLE');
    }
    final text = utf8.decode(res.bodyBytes, allowMalformed: true);
    dynamic decoded;
    if (text.isNotEmpty) {
      try {
        decoded = jsonDecode(text);
      } catch (_) {
        decoded = text;
      }
    }
    if (res.statusCode >= 200 && res.statusCode < 300) return decoded;
    var message = 'HTTP_${res.statusCode}';
    String? status;
    // Google APIs answer {"error": {...}}, but runQuery wraps it in a list.
    final err = decoded is Map
        ? decoded['error']
        : decoded is List && decoded.isNotEmpty && decoded.first is Map
            ? (decoded.first as Map)['error']
            : null;
    if (err is Map) {
      message = (err['message'] ?? message).toString();
      status = err['status']?.toString();
    } else if (err is String) {
      message = err;
    }
    throw RestApiError(res.statusCode, message, status);
  }

  void close() => _client.close();
}
