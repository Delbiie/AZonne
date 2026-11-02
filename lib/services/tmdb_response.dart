import 'dart:convert';
import 'package:http/http.dart' as http;
import '../desktop/diag_log.dart';
import '../sources/language_policy.dart' show AppLanguage;

enum TmdbFailureKind { access, rateLimit, unavailable, invalidResponse }

/// Contains no key, request URL, response body or personal data.
class TmdbRequestException implements Exception {
  const TmdbRequestException(this.kind, {this.statusCode});
  final TmdbFailureKind kind;
  final int? statusCode;
  @override
  String toString() => 'TMDB ${kind.name} (HTTP ${statusCode ?? 0})';
}

Map<String, dynamic> decodeTmdbResponse(http.Response response) {
  final status = response.statusCode;
  Never fail(TmdbFailureKind kind) {
    DiagLog.instance.log('metadata: ${kind.name}, HTTP $status, '
        'path=${response.request?.url.path ?? "unknown"}');
    throw TmdbRequestException(kind, statusCode: status);
  }

  if (status == 401 || status == 403) fail(TmdbFailureKind.access);
  if (status == 429) fail(TmdbFailureKind.rateLimit);
  if (status < 200 || status >= 300) fail(TmdbFailureKind.unavailable);
  Object? decoded;
  try {
    decoded = jsonDecode(response.body);
  } on FormatException {
    fail(TmdbFailureKind.invalidResponse);
  }
  if (decoded is! Map<String, dynamic>) fail(TmdbFailureKind.invalidResponse);
  if (decoded['success'] == false) {
    if ({7, 10, 14, 16, 17, 30, 31, 32, 33, 35}
        .contains(decoded['status_code'])) {
      fail(TmdbFailureKind.access);
    }
    fail(TmdbFailureKind.unavailable);
  }
  return decoded;
}

String metadataFailureMessage(Object? error, {required String fallback}) {
  if (error is! TmdbRequestException) return fallback;
  final de = AppLanguage.current == 'de';
  return switch (error.kind) {
    TmdbFailureKind.access => de
        ? 'Der Filmdaten-Zugang wurde abgelehnt. Prüfe Einstellungen → Filmdaten & Kataloge.'
        : 'The movie database rejected the configured access key. Check Settings → Movie data & catalogues.',
    TmdbFailureKind.rateLimit => de
        ? 'Die Filmdatenbank erhält gerade zu viele Anfragen. Bitte versuche es gleich erneut.'
        : 'The movie database is receiving too many requests. Please try again shortly.',
    TmdbFailureKind.unavailable => de
        ? 'Die Filmdatenbank ist vorübergehend nicht erreichbar. Bitte erneut versuchen.'
        : 'The movie database is temporarily unavailable. Please try again.',
    TmdbFailureKind.invalidResponse => de
        ? 'Die Filmdatenbank hat eine ungültige Antwort geliefert. Bitte erneut versuchen.'
        : 'The movie database returned an invalid response. Please try again.',
  };
}
