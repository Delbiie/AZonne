import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:flixquest/services/tmdb_response.dart';
import 'package:flixquest/desktop/diag_log.dart';

void main() {
  setUp(() => DiagLog.debugEnabledOverride = false);
  test('authorization error cannot masquerade as an empty movie list', () {
    expect(
        () => decodeTmdbResponse(
            http.Response('{"success":false,"status_code":7}', 401)),
        throwsA(isA<TmdbRequestException>()
            .having((e) => e.kind, 'kind', TmdbFailureKind.access)));
  });
  test('valid empty catalogue stays valid', () {
    expect(
        decodeTmdbResponse(
            http.Response('{"page":1,"results":[]}', 200))['results'],
        isEmpty);
  });
  test('rate limiting, server failure and HTML do not create empty catalogues',
      () {
    for (final sample in [
      (429, '{}', TmdbFailureKind.rateLimit),
      (503, '<html>unavailable</html>', TmdbFailureKind.unavailable),
      (200, '<html>portal</html>', TmdbFailureKind.invalidResponse)
    ]) {
      expect(
          () => decodeTmdbResponse(http.Response(sample.$2, sample.$1)),
          throwsA(isA<TmdbRequestException>()
              .having((e) => e.kind, 'kind', sample.$3)));
    }
  });
  test('exception strings never disclose request keys or response bodies', () {
    try {
      decodeTmdbResponse(http.Response('private-response-value', 401,
          request: http.Request(
              'GET',
              Uri.parse(
                  'https://api.themoviedb.org/3/movie/popular?api_key=private-key'))));
      fail('Expected access failure');
    } on TmdbRequestException catch (e) {
      expect(e.toString(), isNot(contains('private')));
      expect(e.toString(), contains('401'));
    }
  });
}
