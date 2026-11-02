import 'package:better_player_plus/better_player_plus.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/addons/ui/addon_player_screen.dart';
import 'package:flixquest/desktop/platform.dart';
import 'package:flixquest/desktop/player/desktop_adapters.dart';
import 'package:flixquest/models/offline_download.dart';
import 'package:flixquest/screens/common/offline_player_screen.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => debugIsDesktopOverride = null);

  test('quality heights', () {
    expect(qualityHeight('1080p'), 1080);
    expect(qualityHeight('4K HDR'), 2160);
    expect(qualityHeight('720'), 720);
    expect(qualityHeight('auto'), 0);
  });

  test('qualities: highest first, auto after, duplicate urls once', () {
    final q = desktopQualities({
      'auto': 'u0',
      '720p': 'u1',
      '1080p': 'u2',
      '480p': 'u3',
      '1080p (copy)': 'u2',
    }, headers: {
      '1080p': {'Referer': 'x'}
    });
    expect(q.map((e) => e.label), ['1080p', '720p', '480p', 'auto']);
    expect(q.first.headers, {'Referer': 'x'});
  });

  test('subtitle conversion keeps url, headers and the origin', () {
    final s = desktopSubtitleFrom(BetterPlayerSubtitlesSource(
      type: BetterPlayerSubtitlesSourceType.network,
      urls: const ['https://e/de.vtt'],
      name: 'German · OpenSubtitles',
      headers: const {'A': 'b'},
    ));
    expect(s.uri, 'https://e/de.vtt');
    expect(s.headers, {'A': 'b'});
    expect(s.origin, SubtitleOrigin.openSubtitles);
    expect(s.language, 'de');
  });

  test('players swap to the PC state only on a PC', () {
    const stream = StremioStream(url: 'https://e/v.mp4', addonName: 'A');
    const addon = AddonPlayerScreen(stream: stream, title: 't');
    debugIsDesktopOverride = false;
    expect('${addon.createState().runtimeType}', isNot(contains('Desktop')));
    debugIsDesktopOverride = true;
    expect('${addon.createState().runtimeType}', contains('Desktop'));
    final off = OfflinePlayerScreen(
        download: OfflineDownload.fromMap(const {
      'id': 'x',
      'title': 't',
      'mediaType': 'movie',
      'quality': '1080p',
      'state': 'completed',
    }));
    expect('${off.createState().runtimeType}', contains('Desktop'));
  });
}
