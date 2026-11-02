import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/names.dart';
import 'package:flutter_test/flutter_test.dart';

var _n = 0;

SourceCandidate torrent(String title, {String addon = 'Torrentio', String? name}) =>
    SourceCandidate.addon(StremioStream(
      name: name ?? '$addon\n',
      title: title,
      infoHash: (_n++).toRadixString(16).padLeft(40, '0'),
      addonName: addon,
    ))
      ..order = _n;

SourceCandidate direct(String title, {String addon = 'Debrid', String? name}) =>
    SourceCandidate.addon(StremioStream(
      name: name ?? addon,
      title: title,
      url: 'https://cdn.example/${_n++}.mkv',
      addonName: addon,
    ))
      ..order = _n;

SourceCandidate builtIn(String code, List<String> qualities, {bool hls = false}) =>
    SourceCandidate.builtIn(
      VideoProvider(codeName: code, fullName: code.toUpperCase(), content: 'all'),
      ProviderLoadResult(
        success: true,
        videoLinks: <RegularVideoLinks>[
          for (final q in qualities)
            RegularVideoLinks(url: 'https://$code/$q.m3u8', quality: q, isM3U8: hls),
        ],
      ),
      order: _n++,
    );

List<String> ids(List<RankedCandidate> r) =>
    r.map((x) => x.candidate.detail.isEmpty ? x.candidate.label : x.candidate.detail.split('\n').first).toList();

void main() {
  test('highest resolution first', () {
    final r = rankCandidates(<SourceCandidate>[
      torrent('A 720p WEB-DL\n👤 50'),
      torrent('B 2160p WEB-DL\n👤 50'),
      torrent('C 1080p WEB-DL\n👤 50'),
    ], const RankingPrefs());
    expect(ids(r), <String>['B 2160p WEB-DL', 'C 1080p WEB-DL', 'A 720p WEB-DL']);
  });

  test('CAM and TS never auto-play, whatever the resolution', () {
    final r = rankCandidates(<SourceCandidate>[
      torrent('New Film 2160p HDCAM\n👤 900'),
      torrent('New Film 1080p HDTS\n👤 900'),
      torrent('New Film 720p WEBRip\n👤 20'),
    ], const RankingPrefs());
    expect(ids(r).first, 'New Film 720p WEBRip');
    expect(r[1].demotion, Demotion.theatrical);
    expect(bestCandidate(r)!.candidate.detail, startsWith('New Film 720p'));
  });

  test('CAM allowed when the setting is off, still below real releases', () {
    final r = rankCandidates(<SourceCandidate>[
      torrent('F 1080p HDCAM\n👤 900'),
      torrent('F 1080p WEB-DL\n👤 10'),
    ], const RankingPrefs(excludeTheatrical: false));
    expect(ids(r), <String>['F 1080p WEB-DL', 'F 1080p HDCAM']);
    expect(r[1].autoPlayable, isTrue);
  });

  test('direct http/debrid before torrent at equal quality', () {
    final r = rankCandidates(<SourceCandidate>[
      torrent('T 1080p BluRay\n👤 500'),
      direct('D 1080p BluRay'),
    ], const RankingPrefs());
    expect(ids(r), <String>['D 1080p BluRay', 'T 1080p BluRay']);
  });

  test('but a better torrent beats a worse direct link', () {
    final r = rankCandidates(<SourceCandidate>[
      direct('D 720p'),
      torrent('T 1080p BluRay\n👤 500'),
    ], const RankingPrefs());
    expect(ids(r).first, 'T 1080p BluRay');
  });

  test('seeders threshold: too few seeders are not auto-picked', () {
    final r = rankCandidates(<SourceCandidate>[
      torrent('X 2160p REMUX\n👤 1'),
      torrent('Y 1080p WEB-DL\n👤 40'),
    ], const RankingPrefs(minSeeders: 3));
    expect(ids(r).first, 'Y 1080p WEB-DL');
    expect(r.last.demotion, Demotion.fewSeeders);
  });

  test('unknown seeders (Comet) are allowed', () {
    final r = rankCandidates(<SourceCandidate>[
      torrent('Z 1080p WEB-DL', addon: 'Comet'),
    ], const RankingPrefs(minSeeders: 3));
    expect(r.single.autoPlayable, isTrue);
  });

  test('more seeders first among equal torrents', () {
    final r = rankCandidates(<SourceCandidate>[
      torrent('A 1080p WEB-DL\n👤 5'),
      torrent('B 1080p WEB-DL\n👤 300'),
      torrent('C 1080p WEB-DL\n👤 50'),
    ], const RankingPrefs());
    expect(ids(r), <String>['B 1080p WEB-DL', 'C 1080p WEB-DL', 'A 1080p WEB-DL']);
  });

  test('release source breaks ties: REMUX > BluRay > WEB-DL > WEBRip > HDTV', () {
    final r = rankCandidates(<SourceCandidate>[
      direct('a 1080p HDTV'),
      direct('b 1080p WEBRip'),
      direct('c 1080p BluRay REMUX'),
      direct('d 1080p WEB-DL'),
      direct('e 1080p BluRay'),
    ], const RankingPrefs());
    expect(ids(r), <String>['c 1080p BluRay REMUX', 'e 1080p BluRay', 'd 1080p WEB-DL', 'b 1080p WEBRip', 'a 1080p HDTV']);
  });

  test('cached debrid before plain direct, uncached debrid last', () {
    final r = rankCandidates(<SourceCandidate>[
      direct('p 1080p WEB-DL', name: 'Plain'),
      direct('u 2160p WEB-DL', name: '[RD download] Torrentio'),
      direct('c 1080p WEB-DL', name: '[RD+] Torrentio'),
    ], const RankingPrefs());
    expect(ids(r), <String>['c 1080p WEB-DL', 'p 1080p WEB-DL', 'u 2160p WEB-DL']);
    expect(r.last.demotion, Demotion.uncachedDebrid);
  });

  test('quality cap (mobile data): above the cap goes after', () {
    final r = rankCandidates(<SourceCandidate>[
      direct('4k 2160p WEB-DL'),
      direct('fhd 1080p WEB-DL'),
      direct('hd 720p WEB-DL'),
    ], const RankingPrefs(maxHeight: 1080));
    expect(ids(r), <String>['fhd 1080p WEB-DL', 'hd 720p WEB-DL', '4k 2160p WEB-DL']);
    expect(r.last.demotion, Demotion.aboveCap);
  });

  test('only streams above the cap: the best of them still plays', () {
    final r = rankCandidates(<SourceCandidate>[direct('4k 2160p WEB-DL')],
        const RankingPrefs(maxHeight: 720));
    expect(bestCandidate(r)?.candidate.detail, '4k 2160p WEB-DL');
  });

  test('preferred languages come first', () {
    final r = rankCandidates(<SourceCandidate>[
      direct('en 2160p WEB-DL\n🇬🇧'),
      direct('es 1080p WEB-DL\n🇪🇸'),
      direct('none 1080p WEB-DL'),
    ], const RankingPrefs(preferredLanguages: <String>['es']));
    expect(ids(r).first, 'es 1080p WEB-DL\n🇪🇸'.split('\n').first);
    // No language info ranks before a known other language.
    expect(ids(r)[1], 'none 1080p WEB-DL');
  });

  test('device capability: HEVC without a decoder is not auto-picked', () {
    final r = rankCandidates(<SourceCandidate>[
      direct('h 2160p HEVC WEB-DL'),
      direct('a 1080p x264 WEB-DL'),
    ], const RankingPrefs(capabilities: DeviceCapabilities(hevc: false)));
    expect(ids(r).first, 'a 1080p x264 WEB-DL');
    expect(r.last.demotion, Demotion.cannotDecode);
  });

  test('device capability: 4K over the decoder limit is not auto-picked', () {
    final r = rankCandidates(<SourceCandidate>[
      direct('k 2160p WEB-DL'),
      direct('f 1080p WEB-DL'),
    ], const RankingPrefs(capabilities: DeviceCapabilities(maxHeight: 1080)));
    expect(ids(r).first, 'f 1080p WEB-DL');
  });

  test('DV-only (profile 5) needs a DV decoder; hybrid DV+HDR10 plays', () {
    const caps = DeviceCapabilities(dolbyVision: false, hdr10: true);
    expect(caps.decodes(direct('x 2160p DV WEB-DL').quality), isFalse);
    expect(caps.decodes(direct('x 2160p DV HDR10 WEB-DL').quality), isTrue);
  });

  test('HDR the screen shows wins ties; SDR screen does not demote below others', () {
    final r = rankCandidates(<SourceCandidate>[
      direct('sdr 2160p WEB-DL'),
      direct('hdr 2160p HDR WEB-DL'),
    ], const RankingPrefs(capabilities: DeviceCapabilities(hdr10: true)));
    expect(ids(r).first, 'hdr 2160p HDR WEB-DL');
    final r2 = rankCandidates(<SourceCandidate>[
      direct('hdr 2160p HDR WEB-DL'),
      direct('sdr 1080p WEB-DL'),
    ], const RankingPrefs(capabilities: DeviceCapabilities(hdr10: false)));
    expect(ids(r2).first, 'hdr 2160p HDR WEB-DL');
    expect(r2.first.demotion, Demotion.hdrNotShown);
    expect(r2.first.autoPlayable, isTrue);
  });

  test('torrents off (Wi-Fi only on mobile data)', () {
    final r = rankCandidates(<SourceCandidate>[
      torrent('t 2160p WEB-DL\n👤 500'),
      direct('d 720p WEB-DL'),
    ], const RankingPrefs(allowTorrents: false));
    expect(ids(r).first, 'd 720p WEB-DL');
    expect(r.last.demotion, Demotion.torrentsOff);
  });

  test('built-in providers rank with add-ons by resolution', () {
    final r = rankCandidates(<SourceCandidate>[
      builtIn('vix', <String>['1080p', '720p']),
      direct('d 2160p WEB-DL'),
      torrent('t 720p WEB-DL\n👤 99'),
    ], const RankingPrefs());
    expect(r.map((x) => x.candidate.originName).toList(), <String>['VIX', 'Debrid', 'Torrentio']);
  });

  test('built-in below 1080p: the best torrent/debrid stream wins', () {
    final r = rankCandidates(<SourceCandidate>[
      builtIn('vix', <String>['720p']),
      torrent('t 2160p WEB-DL\n👤 99'),
    ], const RankingPrefs());
    expect(r.map((x) => x.candidate.originName).toList(), <String>['Torrentio', 'VIX']);
  });

  test('built-in 720p beats a torrent short of seeders for its bitrate', () {
    final r = rankCandidates(<SourceCandidate>[
      torrent('t 2160p WEB-DL\n👤 12 💾 30 GB'),
      builtIn('vix', <String>['720p']),
    ], const RankingPrefs(minSeeders: 3));
    expect(r.first.candidate.originName, 'VIX');
    expect(seedersNeeded(r.last.candidate, 3), 30);
  });

  test('app language first, then English; language beats quality (4.5.0)', () {
    const prefs = RankingPrefs(preferredLanguages: <String>['de', 'en']);
    final r = rankCandidates(<SourceCandidate>[
      direct('en 2160p WEB-DL'),
      direct('German 1080p WEB-DL'),
      direct('English 1080p WEB-DL'),
    ], prefs);
    expect(r.map((x) => x.candidate.detail).toList(),
        <String>['German 1080p WEB-DL', 'English 1080p WEB-DL', 'en 2160p WEB-DL']);
    final sd = rankCandidates(<SourceCandidate>[
      direct('German 480p WEB-DL'),
      direct('English 1080p WEB-DL'),
    ], prefs);
    expect(sd.first.candidate.detail, 'German 480p WEB-DL');
    final close = rankCandidates(<SourceCandidate>[
      direct('English 2160p WEB-DL'),
      direct('German 720p WEB-DL'),
    ], prefs);
    expect(close.first.candidate.detail, 'German 720p WEB-DL');
  });

  test('adaptive built-in HLS sits between 1080p and 720p', () {
    final r = rankCandidates(<SourceCandidate>[
      direct('h 720p WEB-DL'),
      builtIn('auto', <String>['auto'], hls: true),
      direct('f 1080p WEB-DL'),
    ], const RankingPrefs());
    expect(r.map((x) => x.candidate.originName).toList(), <String>['AUTO', 'Debrid', 'Debrid']);
    expect(r[0].effectiveHeight, 1000);
  });

  test('placeholders, YouTube and external links are unplayable', () {
    final r = rankCandidates(<SourceCandidate>[
      SourceCandidate.addon(const StremioStream(
          name: 'Jackettio', title: 'ℹ Kindly configure this addon', url: 'https://x/y', addonName: 'J')),
      SourceCandidate.addon(const StremioStream(ytId: 'abc', addonName: 'Y')),
      SourceCandidate.addon(const StremioStream(externalUrl: 'https://imdb.com', addonName: 'E')),
      direct('ok 480p'),
    ], const RankingPrefs());
    expect(r.first.candidate.detail, 'ok 480p');
    expect(r.skip(1).every((x) => x.demotion == Demotion.unplayable), isTrue);
  });

  test('fallback order: fit ones, then above the cap; never CAM or uncached', () {
    final a = direct('a 2160p WEB-DL');
    final b = direct('b 1080p WEB-DL');
    final c = direct('c 1080p HDCAM');
    final d = direct('d 720p WEB-DL', name: '[RD download] X');
    final e = direct('e 720p WEB-DL');
    final r = rankCandidates(<SourceCandidate>[a, b, c, d, e], const RankingPrefs(maxHeight: 1080));
    final order = fallbackOrder(r, failed: <String>{b.id}).map((x) => x.candidate).toList();
    expect(order, <SourceCandidate>[e, a]);
  });

  test('arrival order is the last tie-breaker', () {
    final x = direct('same 1080p WEB-DL');
    final y = direct('same 1080p WEB-DL');
    final r = rankCandidates(<SourceCandidate>[y, x], const RankingPrefs());
    expect(r.first.candidate, x);
  });
}
