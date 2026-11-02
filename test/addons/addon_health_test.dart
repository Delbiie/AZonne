import 'package:flixquest/addons/addon_health.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('dead add-ons from the audit are hidden with a reason', () {
    expect(addonHiddenCount, greaterThan(100));
    const dead =
        'https://263f84288ddb-iptv-stremio-addon.baby-beamup.club/manifest.json';
    expect(addonHiddenReason(dead, 'IPTV'), isNotNull);
    expect(addonHiddenReason(dead.replaceFirst('https://', 'stremio://'), 'x'),
        isNotNull);
  });

  test('piracy hoster scrapers are never offered', () {
    for (final n in ['Moflix', 'Kinoger Streams', 'KinoKing', 'S.to']) {
      expect(addonHiddenReason('https://example.org/manifest.json', n),
          'piracy hoster scraper',
          reason: n);
    }
    expect(addonHiddenReason('https://moflix.example/manifest.json', 'X'),
        'piracy hoster scraper');
  });

  test('working add-ons are untouched', () {
    expect(
        addonHiddenReason(
            'https://v3-cinemeta.strem.io/manifest.json', 'Cinemeta'),
        isNull);
    expect(
        addonHiddenReason('https://opensubtitles-v3.strem.io/manifest.json',
            'OpenSubtitles v3'),
        isNull);
    expect(addonHiddenReason(null, 'Local'), isNull);
  });

  test('meta behaviorHints.defaultVideoId is the play id', () {
    final m = StremioMeta.fromJson(<String, Object?>{
      'id': 'yt_id:UC1',
      'type': 'channel',
      'name': 'Ch',
      'behaviorHints': {'defaultVideoId': 'yt_id:UC1:v1'},
    });
    expect(m.defaultVideoId, 'yt_id:UC1:v1');
    expect(m.playId, 'yt_id:UC1:v1');
    final n = StremioMeta.fromJson(
        <String, Object?>{'id': 'tt1', 'type': 'movie', 'name': 'M'});
    expect(n.playId, 'tt1');
  });
}
