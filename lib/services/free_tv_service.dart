import 'dart:async';
import 'dart:convert';
import 'dart:io' show GZipCodec, SocketException, HandshakeException;
import 'dart:isolate';

import 'package:http/http.dart' as http;

import '../controllers/live_tv_database_controller.dart';
import '../models/live_tv.dart';
import '../sources/language_policy.dart' show AppLanguage;
import 'live_tv_service.dart';

/// One free-to-air channel from an official public broadcaster stream.
class FreeTvChannel {
  const FreeTvChannel({
    required this.id,
    required this.name,
    required this.language,
    required this.group,
    required this.urls,
    this.epgId,
  });

  final String id;
  final String name;

  /// ISO 639-1 language of the channel's audio.
  final String language;
  final FreeTvGroup group;

  /// Official HLS master playlists, the German one first; later ones are
  /// fall-backs (international feeds, a second CDN).
  final List<String> urls;

  /// Channel id in the public XMLTV guide, when it carries the channel.
  final String? epgId;
}

enum FreeTvGroup { national, regional, news, kids, english }

String freeTvGroupLabel(FreeTvGroup group, String language) {
  final de = language == 'de';
  return switch (group) {
    FreeTvGroup.national => de ? 'Öffentlich-rechtlich' : 'Public broadcasters',
    FreeTvGroup.regional => de ? 'Regional' : 'Regional',
    FreeTvGroup.news => de ? 'Nachrichten' : 'News',
    FreeTvGroup.kids => de ? 'Kinder' : 'Kids',
    FreeTvGroup.english => de ? 'Englisch' : 'English',
  };
}

/// Only official free-to-air streams from the broadcasters' own CDNs (the
/// URLs the ARD/ZDF/arte/… players and apps use). No pay TV, no restreams.
/// Several German channels are geo-blocked to Germany by the broadcaster.
const List<FreeTvChannel> freeTvChannels = <FreeTvChannel>[
  FreeTvChannel(
      id: 'daserste',
      name: 'Das Erste',
      language: 'de',
      group: FreeTvGroup.national,
      epgId: 'Das.Erste.de',
      urls: [
        'https://daserste-live.ard-mcdn.de/daserste/live/hls/de/master.m3u8',
        'https://daserste-live.ard-mcdn.de/daserste/live/hls/int/master.m3u8',
      ]),
  FreeTvChannel(
      id: 'zdf',
      name: 'ZDF',
      language: 'de',
      group: FreeTvGroup.national,
      epgId: 'ZDF.de',
      urls: [
        'https://zdf-hls-15.akamaized.net/hls/live/2016498/de/high/master.m3u8'
      ]),
  FreeTvChannel(
      id: '3sat',
      name: '3sat',
      language: 'de',
      group: FreeTvGroup.national,
      epgId: '3sat.de',
      urls: [
        'https://zdf-hls-18.akamaized.net/hls/live/2016501/dach/high/master.m3u8'
      ]),
  FreeTvChannel(
      id: 'arte',
      name: 'arte',
      language: 'de',
      group: FreeTvGroup.national,
      epgId: 'ARTE.de',
      urls: [
        'https://artesimulcast.akamaized.net/hls/live/2030993/artelive_de/index.m3u8'
      ]),
  FreeTvChannel(
      id: 'phoenix',
      name: 'phoenix',
      language: 'de',
      group: FreeTvGroup.news,
      epgId: 'PHOENIX.de',
      urls: [
        'https://zdf-hls-19.akamaized.net/hls/live/2016502/de/high/master.m3u8'
      ]),
  FreeTvChannel(
      id: 'tagesschau24',
      name: 'tagesschau24',
      language: 'de',
      group: FreeTvGroup.news,
      epgId: 'tagesschau24.de',
      urls: [
        'https://tagesschau.akamaized.net/hls/live/2020115/tagesschau/tagesschau_1/master.m3u8'
      ]),
  FreeTvChannel(
      id: 'zdfneo',
      name: 'ZDFneo',
      language: 'de',
      group: FreeTvGroup.national,
      epgId: 'ZDFneo.de',
      urls: [
        'https://zdf-hls-16.akamaized.net/hls/live/2016499/de/high/master.m3u8'
      ]),
  FreeTvChannel(
      id: 'zdfinfo',
      name: 'ZDFinfo',
      language: 'de',
      group: FreeTvGroup.news,
      epgId: 'ZDFinfo.de',
      urls: [
        'https://zdf-hls-17.akamaized.net/hls/live/2016500/de/high/master.m3u8'
      ]),
  FreeTvChannel(
      id: 'kika',
      name: 'KiKA',
      language: 'de',
      group: FreeTvGroup.kids,
      epgId: 'KIKA.de',
      urls: [
        'https://kika-live.ard-mcdn.de/kika/live/hls/de/master.m3u8',
        'https://kikahls.akamaized.net/hls/live/2022690/livetvkika_ww/master.m3u8',
      ]),
  FreeTvChannel(
      id: 'ardalpha',
      name: 'ARD alpha',
      language: 'de',
      group: FreeTvGroup.national,
      epgId: 'ARD.alpha.de',
      urls: ['https://mcdn.br.de/br/fs/ard_alpha/hls/de/master.m3u8']),
  FreeTvChannel(
      id: 'br',
      name: 'BR Fernsehen',
      language: 'de',
      group: FreeTvGroup.regional,
      epgId: 'BR.de',
      urls: [
        'https://mcdn.br.de/br/fs/bfs_sued/hls/de/master.m3u8',
        'https://mcdn.br.de/br/fs/bfs_nord/hls/de/master.m3u8',
      ]),
  FreeTvChannel(
      id: 'hr',
      name: 'hr-fernsehen',
      language: 'de',
      group: FreeTvGroup.regional,
      epgId: 'HR.de',
      urls: [
        'https://hr-live.ard-mcdn.de/hr/live/hls/de/master.m3u8',
        'https://hrhls.akamaized.net/hls/live/2024525/hrhls/index.m3u8',
      ]),
  FreeTvChannel(
      id: 'mdr',
      name: 'MDR',
      language: 'de',
      group: FreeTvGroup.regional,
      epgId: 'MDR.de',
      urls: [
        'https://mdr-live.ard-mcdn.de/mdr/live/hls/de/master.m3u8',
        'https://mdrtvsnhls.akamaized.net/hls/live/2016928/mdrtvsn/index.m3u8',
      ]),
  FreeTvChannel(
      id: 'ndr',
      name: 'NDR',
      language: 'de',
      group: FreeTvGroup.regional,
      epgId: 'NDR.de',
      urls: [
        'https://mcdn.ndr.de/ndr/hls/ndr_fs/ndr_hh/master.m3u8',
        'https://mcdn.ndr.de/ndr/hls/ndr_fs/ndr_nds/master.m3u8',
      ]),
  FreeTvChannel(
      id: 'rbb',
      name: 'rbb',
      language: 'de',
      group: FreeTvGroup.regional,
      epgId: 'RBB.de',
      urls: [
        'https://rbb-live.ard-mcdn.de/rbb/live/hls/de/master.m3u8',
        'https://rbb-hls-berlin.akamaized.net/hls/live/2017824/rbb_berlin/index.m3u8',
      ]),
  FreeTvChannel(
      id: 'sr',
      name: 'SR Fernsehen',
      language: 'de',
      group: FreeTvGroup.regional,
      epgId: 'SWR/SR.de',
      urls: [
        'https://sr-live.ard-mcdn.de/sr/live/hls/de/master.m3u8',
        'https://srfs.akamaized.net/hls/live/689649/srfsgeo/index.m3u8',
      ]),
  FreeTvChannel(
      id: 'swr',
      name: 'SWR',
      language: 'de',
      group: FreeTvGroup.regional,
      epgId: 'SWR/SR.de',
      urls: [
        'https://swr-live.ard-mcdn.de/swr/live/hls/de/master.m3u8',
        'https://swrbwd-hls.akamaized.net/hls/live/2018672/swrbwd/master.m3u8',
      ]),
  FreeTvChannel(
      id: 'wdr',
      name: 'WDR',
      language: 'de',
      group: FreeTvGroup.regional,
      epgId: 'WDR.de',
      urls: ['https://wdr-live.ard-mcdn.de/wdr/live/hls/de/master.m3u8']),
  FreeTvChannel(
      id: 'dw-en',
      name: 'DW English',
      language: 'en',
      group: FreeTvGroup.english,
      urls: [
        'https://dwamdstream102.akamaized.net/hls/live/2015525/dwstream102/master.m3u8'
      ]),
  FreeTvChannel(
      id: 'france24-en',
      name: 'France 24 English',
      language: 'en',
      group: FreeTvGroup.english,
      epgId: 'France.24.(engl.).de',
      urls: [
        'https://live.france24.com/hls/live/2037218-b/F24_EN_HI_HLS/master_5000.m3u8'
      ]),
  FreeTvChannel(
      id: 'aljazeera-en',
      name: 'Al Jazeera English',
      language: 'en',
      group: FreeTvGroup.english,
      epgId: 'Al.Jazeera.de',
      urls: ['https://live-hls-apps-aje-fa.getaj.net/AJE/index.m3u8']),
  FreeTvChannel(
      id: 'nhkworld',
      name: 'NHK World-Japan',
      language: 'en',
      group: FreeTvGroup.english,
      epgId: 'NHK.World.TV.de',
      urls: ['https://masterpl.hls.nhkworld.jp/hls/w/live/smarttv.m3u8']),
  FreeTvChannel(
      id: 'bloomberg-eu',
      name: 'Bloomberg TV Europe',
      language: 'en',
      group: FreeTvGroup.english,
      epgId: 'Bloomberg.Europe.TV.de',
      urls: ['https://www.bloomberg.com/media-manifest/streams/eu.m3u8']),
];

/// [channels] with the app language first, then English, then the rest;
/// the curated order is kept inside each language.
List<FreeTvChannel> orderFreeTvChannels(
    List<FreeTvChannel> channels, String appLanguage) {
  int rank(FreeTvChannel c) => c.language == appLanguage
      ? 0
      : c.language == 'en'
          ? 1
          : 2;
  final indexed = channels.indexed.toList()
    ..sort((a, b) {
      final r = rank(a.$2).compareTo(rank(b.$2));
      return r != 0 ? r : a.$1.compareTo(b.$1);
    });
  return [for (final e in indexed) e.$2];
}

/// One programme from the XMLTV guide.
class XmltvProgramme {
  const XmltvProgramme({
    required this.channel,
    required this.start,
    required this.stop,
    required this.title,
    this.subTitle,
  });

  final String channel;
  final DateTime start;
  final DateTime stop;
  final String title;
  final String? subTitle;

  String get displayTitle =>
      subTitle == null || subTitle!.isEmpty ? title : '$title – $subTitle';
}

/// XMLTV time: `20261024030000 +0000` (offset optional, UTC when missing).
DateTime? parseXmltvTime(String raw) {
  final m =
      RegExp(r'^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})?\s*([+-]\d{4})?')
          .firstMatch(raw.trim());
  if (m == null) return null;
  int g(int i) => int.parse(m.group(i) ?? '0');
  var t = DateTime.utc(g(1), g(2), g(3), g(4), g(5), g(6));
  final off = m.group(7);
  if (off != null) {
    final sign = off.startsWith('-') ? -1 : 1;
    final minutes =
        int.parse(off.substring(1, 3)) * 60 + int.parse(off.substring(3, 5));
    t = t.subtract(Duration(minutes: sign * minutes));
  }
  return t;
}

String _unescape(String s) => s
    .replaceAllMapped(RegExp(r'&#(x?)([0-9a-fA-F]+);'), (m) {
      final code =
          int.tryParse(m.group(2)!, radix: m.group(1)!.isEmpty ? 10 : 16);
      return code == null ? m.group(0)! : String.fromCharCode(code);
    })
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&amp;', '&')
    .trim();

final RegExp _programmeRe =
    RegExp(r'<programme\b([^>]*)>(.*?)</programme>', dotAll: true);
final RegExp _titleRe = RegExp(r'<title\b[^>]*>(.*?)</title>', dotAll: true);
final RegExp _subTitleRe =
    RegExp(r'<sub-title\b[^>]*>(.*?)</sub-title>', dotAll: true);

String? _attr(String attrs, String name) =>
    RegExp('$name="([^"]*)"').firstMatch(attrs)?.group(1);

/// Programmes of [channelIds] that end after [from] and start before [until],
/// ordered by channel then start time. Unknown channels are skipped without
/// parsing their bodies, so a 25 MB country guide stays quick.
List<XmltvProgramme> parseXmltv(
  String xml, {
  required Set<String> channelIds,
  required DateTime from,
  required DateTime until,
}) {
  final out = <XmltvProgramme>[];
  for (final m in _programmeRe.allMatches(xml)) {
    final attrs = m.group(1)!;
    final channel = _attr(attrs, 'channel');
    if (channel == null) continue;
    final id = _unescape(channel);
    if (!channelIds.contains(id)) continue;
    final start = parseXmltvTime(_attr(attrs, 'start') ?? '');
    final stop = parseXmltvTime(_attr(attrs, 'stop') ?? '');
    if (start == null) continue;
    final end = stop ?? start.add(const Duration(minutes: 30));
    if (!end.isAfter(from) || !start.isBefore(until)) continue;
    final body = m.group(2)!;
    final title = _titleRe.firstMatch(body)?.group(1);
    if (title == null) continue;
    final sub = _subTitleRe.firstMatch(body)?.group(1);
    out.add(XmltvProgramme(
      channel: id,
      start: start,
      stop: end,
      title: _unescape(title),
      subTitle: sub == null ? null : _unescape(sub),
    ));
  }
  out.sort((a, b) {
    final c = a.channel.compareTo(b.channel);
    return c != 0 ? c : a.start.compareTo(b.start);
  });
  return out;
}

String _two(int n) => n.toString().padLeft(2, '0');
String _dayKey(DateTime local) =>
    '${local.year}-${_two(local.month)}-${_two(local.day)}';

/// Channels with now/next from [programmes], and a guide with one day per
/// local date and one section per channel (in channel order).
({List<Channel> channels, DaddyLiveEpg epg}) buildFreeTvCatalog(
  List<FreeTvChannel> ordered,
  List<XmltvProgramme> programmes,
  DateTime now,
  String language,
) {
  final byEpg = <String, List<XmltvProgramme>>{};
  for (final p in programmes) {
    (byEpg[p.channel] ??= <XmltvProgramme>[]).add(p);
  }
  final channels = <Channel>[];
  final days = <String, Map<String, List<DaddyLiveEpgEvent>>>{};
  for (final c in ordered) {
    final list = byEpg[c.epgId] ?? const <XmltvProgramme>[];
    XmltvProgramme? current;
    XmltvProgramme? next;
    for (final p in list) {
      if (!p.start.isAfter(now) && p.stop.isAfter(now)) {
        current = p;
      } else if (p.start.isAfter(now)) {
        next ??= p;
      }
    }
    final channel = Channel(
      id: c.id,
      name: c.name,
      letter: c.name.characters1,
      categories: <String>[freeTvGroupLabel(c.group, language)],
      eventTitles: <String>[for (final p in list) p.title],
      nowPlaying: current?.displayTitle,
      nextUp: next?.displayTitle,
      startsAt: current?.start,
      endsAt: current?.stop,
    );
    channels.add(channel);
    final ref = Channel(id: c.id, name: c.name);
    for (final p in list) {
      // Today's guide shows from the programme on air now.
      if (!p.stop.isAfter(now)) continue;
      final day = _dayKey(p.start.toLocal());
      final sections = days[day] ??= <String, List<DaddyLiveEpgEvent>>{};
      (sections[c.name] ??= <DaddyLiveEpgEvent>[]).add(DaddyLiveEpgEvent(
        time:
            '${_two(p.start.toLocal().hour)}:${_two(p.start.toLocal().minute)}',
        title: p.displayTitle,
        startsAt: p.start,
        channels: <Channel>[ref],
      ));
    }
  }
  final keys = days.keys.toList()..sort();
  final epg = DaddyLiveEpg(
    timezone: now.toLocal().timeZoneName,
    days: <DaddyLiveEpgDay>[
      for (final k in keys)
        DaddyLiveEpgDay(label: k, categories: <DaddyLiveEpgCategory>[
          for (final e in days[k]!.entries)
            DaddyLiveEpgCategory(name: e.key, events: e.value),
        ]),
    ],
  );
  return (channels: channels, epg: epg);
}

extension on String {
  String get characters1 => isEmpty ? '' : substring(0, 1).toUpperCase();
}

/// Recomputes now/next on [channels] from [epg] at [now], for a catalog
/// read back from the cache hours later.
List<Channel> refreshNowNext(
    List<Channel> channels, DaddyLiveEpg epg, DateTime now) {
  final events = <String, List<DaddyLiveEpgEvent>>{};
  for (final day in epg.days) {
    for (final cat in day.categories) {
      for (final e in cat.events) {
        for (final c in e.channels) {
          (events[c.id] ??= <DaddyLiveEpgEvent>[]).add(e);
        }
      }
    }
  }
  if (events.isEmpty) return channels;
  return <Channel>[
    for (final c in channels)
      () {
        final list = (events[c.id] ?? const <DaddyLiveEpgEvent>[])
            .where((e) => e.startsAt != null)
            .toList()
          ..sort((a, b) => a.startsAt!.compareTo(b.startsAt!));
        if (list.isEmpty) return c;
        DaddyLiveEpgEvent? current;
        DaddyLiveEpgEvent? next;
        for (final e in list) {
          if (!e.startsAt!.isAfter(now)) {
            current = e;
          } else {
            next ??= e;
          }
        }
        return Channel(
          id: c.id,
          name: c.name,
          letter: c.letter,
          categories: c.categories,
          eventTitles: c.eventTitles,
          nowPlaying: current?.title,
          nextUp: next?.title,
          logo: c.logo,
          startsAt: current?.startsAt,
        );
      }(),
  ];
}

/// Live TV from official free-to-air broadcaster streams, with the guide from
/// a public XMLTV file. Replaces the old third-party scraper backend.
class FreeTvService implements LiveTvService {
  FreeTvService({
    http.Client? client,
    String? language,
    List<FreeTvChannel>? channels,
    this.epgUrl = defaultEpgUrl,
    DateTime Function()? clock,
    this.probeTimeout = const Duration(seconds: 8),
    this.epgTimeout = const Duration(seconds: 40),
  })  : _client = client ?? http.Client(),
        _language = language ?? AppLanguage.current,
        _channels = channels ?? freeTvChannels,
        _clock = clock ?? DateTime.now;

  static const String defaultEpgUrl =
      'https://epgshare01.online/epgshare01/epg_ripper_DE1.xml.gz';
  static const Map<String, String> _headers = <String, String>{
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/136.0 Safari/537.36',
  };

  final http.Client _client;
  final String _language;
  final List<FreeTvChannel> _channels;
  final DateTime Function() _clock;
  final String epgUrl;
  final Duration probeTimeout;
  final Duration epgTimeout;

  List<FreeTvChannel> get orderedChannels =>
      orderFreeTvChannels(_channels, _language);

  @override
  Future<DaddyLiveCatalog> getCatalog({bool refresh = false}) async {
    final ordered = orderedChannels;
    final now = _clock().toUtc();
    var programmes = const <XmltvProgramme>[];
    try {
      programmes = await _fetchGuide(ordered, now);
    } catch (_) {
      // The channels play without a guide; the guide tab shows its own
      // empty state with retry.
    }
    final built = buildFreeTvCatalog(ordered, programmes, now, _language);
    return DaddyLiveCatalog(
        channels: built.channels, epg: built.epg, categories: _categories);
  }

  Future<List<XmltvProgramme>> _fetchGuide(
      List<FreeTvChannel> ordered, DateTime now) async {
    final ids = <String>{
      for (final c in ordered)
        if (c.epgId != null) c.epgId!,
    };
    if (ids.isEmpty) return const <XmltvProgramme>[];
    final res = await _client
        .get(Uri.parse(epgUrl), headers: _headers)
        .timeout(epgTimeout);
    if (res.statusCode != 200) {
      throw DaddyLiveException(
          'guide HTTP ${res.statusCode}', LiveTvFailure.unavailable);
    }
    final bytes = res.bodyBytes;
    final from = now;
    final until = now.add(const Duration(hours: 36));
    return Isolate.run(() {
      final raw = bytes.length > 2 && bytes[0] == 0x1f && bytes[1] == 0x8b
          ? GZipCodec().decode(bytes)
          : bytes;
      final xml = utf8.decode(raw, allowMalformed: true);
      return parseXmltv(xml, channelIds: ids, from: from, until: until);
    });
  }

  List<String> get _categories => <String>[
        for (final g in FreeTvGroup.values)
          if (_channels.any((c) => c.group == g))
            freeTvGroupLabel(g, _language),
      ];

  /// The catalog from an already loaded (cached) [epg], without network.
  DaddyLiveCatalog catalogFromGuide(DaddyLiveEpg epg, DateTime now) {
    final base = buildFreeTvCatalog(
        orderedChannels, const <XmltvProgramme>[], now.toUtc(), _language);
    return DaddyLiveCatalog(
      channels: refreshNowNext(base.channels, epg, now.toUtc()),
      epg: epg,
      categories: _categories,
    );
  }

  @override
  Future<DaddyLiveStream> getStream(String channelId) async {
    final channel = _channels.where((c) => c.id == channelId).firstOrNull;
    if (channel == null) {
      throw const DaddyLiveException(
          'unknown channel', LiveTvFailure.unavailable);
    }
    final good = <String>[];
    var geo = 0;
    var network = 0;
    var timeout = 0;
    for (final url in channel.urls) {
      switch (await probe(url)) {
        case StreamProbe.ok:
          good.add(url);
          // One verified stream is enough to start; the rest stay as
          // failover variants untested.
          for (final rest in channel.urls.skip(channel.urls.indexOf(url) + 1)) {
            good.add(rest);
          }
        case StreamProbe.geoBlocked:
          geo++;
        case StreamProbe.network:
          network++;
        case StreamProbe.timeout:
          timeout++;
        case StreamProbe.invalid:
          break;
      }
      if (good.isNotEmpty) break;
    }
    if (good.isEmpty) {
      final kind = geo > 0
          ? LiveTvFailure.geoBlocked
          : network > 0
              ? LiveTvFailure.network
              : timeout > 0
                  ? LiveTvFailure.timeout
                  : LiveTvFailure.invalid;
      throw DaddyLiveException('no stream for $channelId', kind);
    }
    return DaddyLiveStream(
      url: good.first,
      headers: const <String, String>{},
      embedUrl: '',
      mediaType: 'hls',
      title: channel.name,
      variants: <LiveStreamVariant>[
        for (final u in good)
          LiveStreamVariant(
            url: u,
            headers: const <String, String>{},
            mediaType: 'hls',
            title: channel.name,
          ),
      ],
    );
  }

  /// Checks that [url] answers 200 with an HLS playlist.
  Future<StreamProbe> probe(String url) async {
    try {
      final res = await _client
          .get(Uri.parse(url), headers: _headers)
          .timeout(probeTimeout);
      if (res.statusCode == 403 || res.statusCode == 451) {
        return StreamProbe.geoBlocked;
      }
      if (res.statusCode != 200) return StreamProbe.invalid;
      return res.body.trimLeft().startsWith('#EXTM3U')
          ? StreamProbe.ok
          : StreamProbe.invalid;
    } on TimeoutException {
      return StreamProbe.timeout;
    } on SocketException {
      return StreamProbe.network;
    } on HandshakeException {
      return StreamProbe.network;
    } on http.ClientException {
      return StreamProbe.network;
    }
  }

  @override
  void close() => _client.close();
}

enum StreamProbe { ok, geoBlocked, network, timeout, invalid }

/// The catalog for the Live TV screens. The channel list always comes from
/// the curated list (so the order and labels follow the current app
/// language); only the guide is cached, for up to 6 hours, and an empty
/// cached guide is fetched again. Throws when the guide fails and there is
/// nothing cached — the channels themselves never need the network.
Future<DaddyLiveCatalog> loadFreeTvCatalog(
  FreeTvService service,
  LiveTVDatabaseController database, {
  bool refresh = false,
  DateTime Function() clock = DateTime.now,
}) async {
  if (!refresh && await database.isCacheValid()) {
    final epg = await database.getCachedEpg();
    if (epg != null && epg.days.isNotEmpty) {
      return service.catalogFromGuide(epg, clock());
    }
  }
  final catalog = await service.getCatalog(refresh: refresh);
  if (catalog.epg.days.isNotEmpty) {
    await database.cacheChannels(catalog.channels);
    await database.cacheEpg(catalog.epg);
    return catalog;
  }
  // Guide unavailable now: keep an older cached guide if there is one.
  final cached = await database.getCachedEpg();
  if (cached != null && cached.days.isNotEmpty) {
    return service.catalogFromGuide(cached, clock());
  }
  return catalog;
}
