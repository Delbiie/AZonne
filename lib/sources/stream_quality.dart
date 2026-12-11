/// Reads the quality of a stream from the text add-ons put on it: the name
/// line ("Torrentio\n4k DV | HDR"), the title/description (release name,
/// "👤 293 💾 8.91 GB"), behaviorHints (filename, videoSize, bingeGroup)
/// and the few fields some add-ons send outright (seeders, size, language).
library;

import '../l10n/number_format.dart';

/// Where the video came from, worst to best for picture quality.
enum ReleaseSource {
  cam,
  telesync,
  screener,
  unknown,
  dvd,
  tv,
  webrip,
  webdl,
  bluray,
  remux;

  /// Pirated cinema recordings: CAM, TS, TC.
  bool get isTheatrical => this == cam || this == telesync;

  String get label => switch (this) {
        cam => 'CAM',
        telesync => 'TS',
        screener => 'SCR',
        unknown => '',
        dvd => 'DVD',
        tv => 'HDTV',
        webrip => 'WEBRip',
        webdl => 'WEB-DL',
        bluray => 'BluRay',
        remux => 'REMUX',
      };
}

enum VideoCodec { avc, hevc, av1, vp9, xvid, mpeg2, unknown }

/// Debrid cache state, when a debrid add-on says.
enum DebridCache { none, cached, uncached }

class StreamQuality {
  const StreamQuality({
    this.height,
    this.hdr = false,
    this.hdr10Plus = false,
    this.dolbyVision = false,
    this.tenBit = false,
    this.codec = VideoCodec.unknown,
    this.source = ReleaseSource.unknown,
    this.sizeBytes,
    this.seeders,
    this.debrid = DebridCache.none,
    this.debridService,
    this.languages = const <String>{},
    this.multiAudio = false,
    this.threeD = false,
    this.audio,
    this.isUsenet = false,
    this.isPlaceholder = false,
  });

  /// Vertical resolution: 2160, 1440, 1080, 720, 576, 480, 360, 240.
  final int? height;
  final bool hdr;
  final bool hdr10Plus;
  final bool dolbyVision;
  final bool tenBit;
  final VideoCodec codec;
  final ReleaseSource source;
  final int? sizeBytes;
  final int? seeders;
  final DebridCache debrid;

  /// RD, AD, PM, TB, DL, ED, OC, PKP… as the add-on wrote it.
  final String? debridService;

  /// ISO 639-1 codes found in flags or words.
  final Set<String> languages;
  final bool multiAudio;
  final bool threeD;

  /// Atmos, TrueHD, DTS-HD, DTS, DD+, DD, AAC…
  final String? audio;

  /// True when served via Usenet (TorBox Usenet, Easynews, NzbDav, NZB, etc.).
  final bool isUsenet;

  /// An add-on's "please configure me" or error row, not a stream.
  final bool isPlaceholder;

  bool get anyHdr => hdr || hdr10Plus || dolbyVision;

  StreamQuality copyWith({
    DebridCache? debrid,
    String? debridService,
    bool? isUsenet,
    Set<String>? languages,
    bool? multiAudio,
  }) =>
      StreamQuality(
        height: height,
        hdr: hdr,
        hdr10Plus: hdr10Plus,
        dolbyVision: dolbyVision,
        tenBit: tenBit,
        codec: codec,
        source: source,
        sizeBytes: sizeBytes,
        seeders: seeders,
        debrid: debrid ?? this.debrid,
        debridService: debridService ?? this.debridService,
        languages: languages ?? this.languages,
        multiAudio: multiAudio ?? this.multiAudio,
        threeD: threeD,
        audio: audio,
        isUsenet: isUsenet ?? this.isUsenet,
        isPlaceholder: isPlaceholder,
      );

  String get resolutionLabel => switch (height) {
        null => '',
        >= 2160 => '4K',
        final h => '${h}p',
      };

  /// A short line: "4K · DV · HDR10+ · HEVC · REMUX · 25.2 GB".
  String summary() => <String>[
        if (resolutionLabel.isNotEmpty) resolutionLabel,
        if (dolbyVision) 'DV',
        if (hdr10Plus) 'HDR10+' else if (hdr) 'HDR',
        if (codec != VideoCodec.unknown) codecLabel(codec),
        if (source.label.isNotEmpty) source.label,
        if (sizeBytes != null) formatBytes(sizeBytes!),
        if (seeders != null) '$seeders seeders',
      ].join(' · ');

  @override
  String toString() => 'StreamQuality(${summary()}, debrid: $debrid, '
      'langs: $languages)';
}

String codecLabel(VideoCodec c) => switch (c) {
      VideoCodec.avc => 'H.264',
      VideoCodec.hevc => 'HEVC',
      VideoCodec.av1 => 'AV1',
      VideoCodec.vp9 => 'VP9',
      VideoCodec.xvid => 'XviD',
      VideoCodec.mpeg2 => 'MPEG-2',
      VideoCodec.unknown => '',
    };

String formatBytes(int bytes) {
  const units = <String>['B', 'KB', 'MB', 'GB', 'TB'];
  var v = bytes.toDouble();
  var i = 0;
  while (v >= 1000 && i < units.length - 1) {
    v /= 1024;
    i++;
  }
  return i >= 3
      ? '${v.toLocalFixed(1)} ${units[i]}'
      : '${v.round()} ${units[i]}';
}

// Release names separate words with dots, dashes, underscores, brackets.
// \b treats "." as a boundary already, but not "_".
const _b = r'(?<![a-z0-9])';
const _e = r'(?![a-z0-9])';
RegExp _w(String body) => RegExp('$_b(?:$body)$_e', caseSensitive: false);

final _res = <(RegExp, int)>[
  (_w(r'2160[pi]?|4k|uhd|uhd ?bd|3840x2160|4k ?uhd'), 2160),
  (_w(r'1440p|2k|2560x1440'), 1440),
  (_w(r'1080[pi]|fhd|full ?hd|1920x10[78]0|1080'), 1080),
  (_w(r'720p|hd ?720|1280x720|720'), 720),
  (_w(r'576p|576i|pal'), 576),
  (_w(r'480p|480i|sd|ntsc|848x480|854x480|640x480|dvdrip|dvd ?rip'), 480),
  (_w(r'360p'), 360),
  (_w(r'240p'), 240),
];

final _dv = _w(r'dv|dovi|dolby ?vision|dolbyvision|dv ?hdr|hdr ?dv');
final _hdr10p = RegExp(r'hdr ?10 ?(?:\+|plus)', caseSensitive: false);
final _hdr = _w(r'hdr|hdr10|hdr ?10|hlg|uhd ?hdr|pq10');
final _tenBit = _w(r'10 ?-?bit|10bits|hi10p?');

final _codecs = <(RegExp, VideoCodec)>[
  (_w(r'av1|av01'), VideoCodec.av1),
  (_w(r'[xh]\.? ?265|hevc|h265'), VideoCodec.hevc),
  (_w(r'[xh]\.? ?264|avc|h264'), VideoCodec.avc),
  (_w(r'vp9'), VideoCodec.vp9),
  (_w(r'xvid|divx'), VideoCodec.xvid),
  (_w(r'mpeg-?2'), VideoCodec.mpeg2),
];

final _sources = <(RegExp, ReleaseSource)>[
  (_w(r'remux|bd ?remux|bdremux|uhd ?remux'), ReleaseSource.remux),
  (
    _w(r'cam|cam-?rip|hd-?cam|hdcam|camrip|cam ?hd|newcam|hqcam'),
    ReleaseSource.cam
  ),
  (
    _w(r'ts|tsrip|hd-?ts|hdts|telesync|pdvd|predvd(?:rip)?|tc|telecine|hdtc|hd-?tc'),
    ReleaseSource.telesync
  ),
  (_w(r'scr|screener|dvdscr|dvd-?scr|bdscr|r5|webscr'), ReleaseSource.screener),
  (
    _w(r'blu-?ray|bluray|bdrip|bd-?rip|brrip|br-?rip|bd25|bd50|bd|uhd ?bd|uhdbd|bdmv'),
    ReleaseSource.bluray
  ),
  (
    _w(r'web-?dl|webdl|web|amzn|dsnp|hmax|atvp|itunes|pcok|pmtp'),
    ReleaseSource.webdl
  ),
  (_w(r'web-?rip|webrip|web ?cap'), ReleaseSource.webrip),
  (_w(r'hdtv|pdtv|sdtv|dsr|dvb|tvrip|hdtvrip|satrip'), ReleaseSource.tv),
  (_w(r'dvd|dvdrip|dvd-?rip|dvd5|dvd9|dvd-?r'), ReleaseSource.dvd),
];

final _size = RegExp(
    r'(\d+(?:[.,]\d+)?)\s*(tib|tb|gib|gb|gigs?|mib|mb|kib|kb)(?![a-z])',
    caseSensitive: false);

// "👤 293", "👥 118", "🌱 12", "Seeders: 12", "S: 12", "seeds 12",
// "118 seeders", "⬆️ 12", "🔼 12"
final _seeders = <RegExp>[
  RegExp(r'(?:👤|👥|🌱|🌿|⬆️|⬆|🔼|🫂)\s*(\d[\d,.]*\s*[kK]?)'),
  RegExp(r'(?:seeders?|seeds?|seed)\s*[:=]?\s*(\d[\d,]*)',
      caseSensitive: false),
  RegExp(r'(\d[\d,]*)\s*(?:seeders?|seeds)', caseSensitive: false),
  RegExp(r'(?<![a-z])S\s*:\s*(\d+)'),
];

// Debrid services and how add-ons mark cached links.
final _debridTag = RegExp(
    r'\[\s*(RD|AD|PM|TB|DL|ED|OC|PKP|DLS|EN|EZ|ST|TRB|RD\+|AD\+|PM\+|TB\+|DL\+|ED\+|OC\+|PKP\+)\s*(\+|⚡|download|⏳|☁️?|Instant|Cached)?\s*\]',
    caseSensitive: false);
final _cachedWords = RegExp(
    r'⚡|\binstant\b|\bcached\b|\[\w+\+\]|\+\s*\]|☁️ *cached|✅ *cached',
    caseSensitive: false);
final _uncachedWords = RegExp(
    r'⏳|\buncached\b|not cached|\bdownload\]|\[\w+ download\]|⬇️ *download',
    caseSensitive: false);
final _debridNames = RegExp(
    r'real-?debrid|alldebrid|premiumize|torbox|debrid-?link|easydebrid|offcloud|pikpak',
    caseSensitive: false);
final _torboxCached = RegExp(
    r'\[\s*TB(?:\s*(?:\+|⚡|Instant|Cached|✅)|\s+(?:⚡|\+|Instant|Cached)\s+Usenet)\s*\]|'
    r'\b(?:TB\s+(?:Instant|Cached)|TorBox\s+(?:Instant|Cached|\(Cached\)))\b|'
    r'(?:⚡|📦|✅)\s*(?:TB|TorBox)\b|'
    r'\bYour\s+Media\b',
    caseSensitive: false);
final _torboxMention = RegExp(r'\[\s*TB\b|\bTorBox\b', caseSensitive: false);
final _usenetSignal = RegExp(
    r'\[\s*(?:TB\s*(?:⚡|\+|Pro)?\s*Usenet|Usenet|NZB|EN\+|EN\s*⚡)\s*\]|'
    r'\b(?:TorBox\s+Usenet|TB\s+Pro\s+Usenet|Easynews|NzbDav|UsenetStreamer|SABnzbd|Newznab)\b|'
    r'(?:⚡|📰)\s*Usenet|Your\s+Media\s*\(\s*Usenet\s*\)',
    caseSensitive: false);
final _usenetEnTag = RegExp(r'\[\s*EN\s*\]');
final _nzbUrlPattern = RegExp(r'\.nzb(?:$|[?#])', caseSensitive: false);

final _placeholder = RegExp(
    r'configure|configuration|set ?up|setup required|not configured|'
    r'invalid (?:api|key|token)|error|failed|no (?:streams|results)|'
    r'add (?:a|your) (?:debrid|key)|missing (?:api|key)|update (?:your|the) addon',
    caseSensitive: false);

// "DL" (dual language) and "ML" (multi language) in German scene names;
// not the "DL" of "WEB-DL" or a "[DL]" debrid tag.
final _germanDl = RegExp(
    r'(?<![A-Za-z0-9\[]|WEB-|WEB\.|WEB )(?:DL|DUAL|ML)(?![A-Za-z0-9\]])');
final _germanMl =
    RegExp(r'(?<![A-Za-z0-9\[]|WEB-|WEB\.|WEB )ML(?![A-Za-z0-9\]])');
// "Dual.Audio.Ger.Eng" style: title-case short codes between separators.
final _titleCaseCodes =
    RegExp(r'(?<=[._\s\-\[(/])(Ger|Deu|Eng)(?=[._\s\-\])/]|$)');
final _germanDub = RegExp(
    r'(?<![A-Za-z0-9])(?:AC3D|DTSD|DD51D|DD5\.1D|EAC3D|ATMOSD|TRUEHDD|GERMAN|'
    r'GER ?DUB|GERMAN ?DUB|DE ?DUB|D ?DUB|German ?Dubbed|Ger(?:man)? ?AC3|'
    r'LINE ?DUBBED)(?![A-Za-z0-9])',
    caseSensitive: false);

/// Subtitle-only markers (GerSub, EngSub, OmU, ...): the audio is the
/// original, not a dub.
final _subtitledOnly = RegExp(
    r'(?<![a-z0-9])(?:ger|de|deu|eng|multi)[ ._-]?subs?(?:bed|title)?s?(?![a-z0-9])|'
    r'(?<![a-z0-9])omu(?![a-z0-9])',
    caseSensitive: false);
final _threeD = _w(r'3d|sbs|h-?sbs|half-?sbs|hou|h-?ou|3d-?sbs');
final _multi = _w(
    r'multi(?![ .-]?subs?)|multi ?audio|dual|dual ?audio|dual-?language|multi-?lang|multi-?language');

final _audio = <(RegExp, String)>[
  (_w(r'atmos'), 'Atmos'),
  (_w(r'truehd|true-?hd'), 'TrueHD'),
  (_w(r'dts-?hd(?: ?ma)?|dts-?x|dts ?lossless'), 'DTS-HD'),
  (_w(r'dts'), 'DTS'),
  (_w(r'ddp|dd\+|e-?ac-?3|eac3|ddp5|ddp7|dd ?plus'), 'DD+'),
  (_w(r'ac-?3|dd|dd5|dolby digital'), 'DD'),
  (_w(r'aac'), 'AAC'),
  (_w(r'opus'), 'Opus'),
  (_w(r'flac'), 'FLAC'),
  (_w(r'mp3'), 'MP3'),
];

/// More flags than this on one stream are a subtitle list.
const _maxAudioFlags = 6;

/// Flag emoji to ISO 639-1. 🇬🇧/🇺🇸 count as English.
const _flags = <String, String>{
  '🇬🇧': 'en',
  '🇺🇸': 'en',
  '🇦🇺': 'en',
  '🇨🇦': 'en',
  '🇮🇪': 'en',
  '🇮🇹': 'it',
  '🇪🇸': 'es',
  '🇲🇽': 'es',
  '🇦🇷': 'es',
  '🇫🇷': 'fr',
  '🇩🇪': 'de',
  '🇦🇹': 'de',
  '🇵🇹': 'pt',
  '🇧🇷': 'pt',
  '🇷🇺': 'ru',
  '🇺🇦': 'uk',
  '🇯🇵': 'ja',
  '🇰🇷': 'ko',
  '🇨🇳': 'zh',
  '🇹🇼': 'zh',
  '🇭🇰': 'zh',
  '🇮🇳': 'hi',
  '🇳🇱': 'nl',
  '🇵🇱': 'pl',
  '🇹🇷': 'tr',
  '🇸🇪': 'sv',
  '🇳🇴': 'no',
  '🇩🇰': 'da',
  '🇫🇮': 'fi',
  '🇨🇿': 'cs',
  '🇸🇰': 'sk',
  '🇭🇺': 'hu',
  '🇷🇴': 'ro',
  '🇧🇬': 'bg',
  '🇬🇷': 'el',
  '🇮🇱': 'he',
  '🇸🇦': 'ar',
  '🇦🇪': 'ar',
  '🇪🇬': 'ar',
  '🇮🇷': 'fa',
  '🇹🇭': 'th',
  '🇻🇳': 'vi',
  '🇮🇩': 'id',
  '🇲🇾': 'ms',
  '🇵🇭': 'tl',
  '🇭🇷': 'hr',
  '🇷🇸': 'sr',
  '🇸🇮': 'sl',
  '🇱🇹': 'lt',
  '🇱🇻': 'lv',
  '🇪🇪': 'et',
  '🇧🇩': 'bn',
  '🇵🇰': 'ur',
  '🇱🇰': 'ta',
  '🇬🇪': 'ka',
};

/// Words release names use for languages: full names in any case, short
/// codes ("ITA", "iTA", "GER") only in capitals so names like "Ben" or
/// "Per" in a title do not count.
final _langWords = <(RegExp, String)>[
  for (final (long, short, code) in <(String, String, String)>[
    ('english|englisch', 'ENG', 'en'),
    ('italian|italiano|italienisch', 'ITA', 'it'),
    ('spanish|spanisch|español|espanol|castellano|latino', 'ESP|SPA|LAT', 'es'),
    (
      'french|französisch|français|francais|truefrench',
      'FRE|FRA|VFF|VFQ|VF2?|VFI',
      'fr'
    ),
    ('german|deutsch', 'GER|DEU', 'de'),
    ('portuguese|português|portugues|dublado', 'POR|PT-?BR', 'pt'),
    ('russian|русский', 'RUS', 'ru'),
    ('ukrainian', 'UKR', 'uk'),
    ('japanese|japanisch', 'JAP|JPN', 'ja'),
    ('korean', 'KOR', 'ko'),
    ('chinese|mandarin|cantonese', 'CHI|CHS|CHT', 'zh'),
    ('hindi', 'HIN', 'hi'),
    ('tamil', 'TAM', 'ta'),
    ('telugu', 'TEL', 'te'),
    ('malayalam', 'MAL', 'ml'),
    ('kannada', 'KAN', 'kn'),
    ('bengali', 'BEN', 'bn'),
    ('dutch|nederlands', 'NLD|DUT', 'nl'),
    ('polish|polski', 'POL|PLDUB', 'pl'),
    ('turkish|türkçe', 'TUR', 'tr'),
    ('arabic', 'ARA', 'ar'),
    ('hebrew', 'HEB', 'he'),
    ('swedish', 'SWE', 'sv'),
    ('czech', 'CZE|CES', 'cs'),
    ('hungarian', 'HUN', 'hu'),
    ('greek', 'GRE', 'el'),
    ('thai', 'THA', 'th'),
    ('vietnamese', 'VIE', 'vi'),
    ('indonesian', 'IND', 'id'),
    ('persian|farsi', 'FAS', 'fa'),
    ('romanian', 'RUM|RON', 'ro'),
  ]) ...<(RegExp, String)>[
    (_w(long), code),
    (
      RegExp(
          '(?<![A-Za-z0-9])(?:$short|${short.split('|').map((x) => x.length > 1 ? 'i${x.substring(1)}' : x).join('|')})(?![A-Za-z0-9])'),
      code
    ),
  ],
];

/// 4.7.5: language codes in any case, read only as a list of two or more
/// ("[ger eng]", "(ger,eng)", ".ger-eng.", "🗣️ de, en"), so a lone "it"
/// or "de" in a title never counts.
const _listCodes = <String, String>{
  'eng': 'en', 'en': 'en', 'ger': 'de', 'deu': 'de', 'de': 'de', //
  'ita': 'it', 'it': 'it', 'spa': 'es', 'esp': 'es', 'es': 'es',
  'fre': 'fr', 'fra': 'fr', 'fr': 'fr', 'rus': 'ru', 'ru': 'ru',
  'jpn': 'ja', 'jap': 'ja', 'ja': 'ja', 'kor': 'ko', 'ko': 'ko',
  'chi': 'zh', 'zh': 'zh', 'hin': 'hi', 'pol': 'pl', 'pl': 'pl',
  'tur': 'tr', 'tr': 'tr', 'por': 'pt', 'pt': 'pt', 'nld': 'nl',
  'dut': 'nl', 'nl': 'nl', 'ukr': 'uk', 'ara': 'ar', 'swe': 'sv',
  'cze': 'cs', 'hun': 'hu',
};
final _listTok = (_listCodes.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length)))
    .join('|');
final _codeList = RegExp(
    '(?<![A-Za-z0-9])(?:$_listTok)(?:[ ]?[ .,+/&|_-][ ]?(?:$_listTok))+(?![A-Za-z0-9])',
    caseSensitive: false);
final _codeTok = RegExp('[A-Za-z]+');
// "german.dl" in lower case (the DL regex is case-sensitive on its own).
final _germanDlLower = RegExp(
    r'(?<![A-Za-z0-9])german[ ._-]+(?:dl|ml)(?![A-Za-z0-9])',
    caseSensitive: false);

/// Two-letter codes some add-ons write, upper case, as "EN/ITA/FR".
final _isoCaps = RegExp(
    r'(?<![A-Za-z])(EN|IT|ES|FR|DE|PT|RU|JA|KO|ZH|HI|NL|PL|TR|AR|UA)(?![A-Za-z])');
const _capsMap = <String, String>{
  'EN': 'en',
  'IT': 'it',
  'ES': 'es',
  'FR': 'fr',
  'DE': 'de',
  'PT': 'pt',
  'RU': 'ru',
  'JA': 'ja',
  'KO': 'ko',
  'ZH': 'zh',
  'HI': 'hi',
  'NL': 'nl',
  'PL': 'pl',
  'TR': 'tr',
  'AR': 'ar',
  'UA': 'uk',
};

int? _parseSize(String text) {
  int? best;
  for (final m in _size.allMatches(text)) {
    final n = double.tryParse(m.group(1)!.replaceAll(',', '.'));
    if (n == null) continue;
    final unit = m.group(2)!.toLowerCase();
    final mult = switch (unit) {
      'tb' || 'tib' => 1024.0 * 1024 * 1024 * 1024,
      'gb' || 'gib' || 'gig' || 'gigs' => 1024.0 * 1024 * 1024,
      'mb' || 'mib' => 1024.0 * 1024,
      _ => 1024.0,
    };
    final bytes = (n * mult).round();
    // Season packs list several sizes; the first is the file's in most
    // add-ons, so keep the first plausible one.
    if (bytes > 1 << 20) return bytes;
    best ??= bytes;
  }
  return best;
}

int? _parseSeeders(String text) {
  for (final r in _seeders) {
    final m = r.firstMatch(text);
    if (m == null) continue;
    var raw = m.group(1)!.trim().replaceAll(',', '');
    var mult = 1;
    if (raw.toLowerCase().endsWith('k')) {
      mult = 1000;
      raw = raw.substring(0, raw.length - 1).trim();
    }
    final n = double.tryParse(raw);
    if (n != null) return (n * mult).round();
  }
  return null;
}

/// Parses everything the add-on wrote about a stream. [name] is the short
/// line (often the add-on's name and a resolution), [title] and
/// [description] the long text, [fileName], [bingeGroup], [videoSize],
/// [seeders] and [language] what behaviorHints/fields carry.
StreamQuality parseStreamQuality({
  String? name,
  String? title,
  String? description,
  String? fileName,
  String? bingeGroup,
  int? videoSize,
  int? seeders,
  String? language,
  String? addonName,
  String? url,
}) {
  // The add-on's own name in the name line ("Torrentio", "Comet 2160p")
  // can contain words that look like tags; strip it.
  var n = name ?? '';
  if (addonName != null && addonName.isNotEmpty) {
    n = n.replaceAll(addonName, ' ');
  }
  final body = <String>[
    if (title != null) title,
    if (description != null) description,
  ].join('\n');
  // A ".ts" extension is a container, not a telesync tag.
  final file = (fileName ?? '').replaceFirst(
      RegExp(r'\.(mkv|mp4|avi|ts|m2ts|mov|webm|wmv|m4v|iso)$',
          caseSensitive: false),
      '');
  // bingeGroup is "addon|1080p|BluRay|hevc|DV" style; read it as tags.
  final binge = (bingeGroup ?? '').replaceAll('|', ' ');
  final all = '$n\n$body\n$file\n$binge';

  int? height;
  // The name line is the add-on's own verdict; then the release name in
  // the text, then the filename, then the binge tags.
  for (final text in <String>[n, body, file, binge]) {
    for (final (re, h) in _res) {
      if (re.hasMatch(text)) {
        height = h;
        break;
      }
    }
    if (height != null) break;
  }

  final dv = _dv.hasMatch(all);
  final hdr10p = _hdr10p.hasMatch(all);
  final hdr = hdr10p || _hdr.hasMatch(all);

  var codec = VideoCodec.unknown;
  for (final (re, c) in _codecs) {
    if (re.hasMatch(all)) {
      codec = c;
      break;
    }
  }

  // Source: the strongest marker wins, except that a theatrical tag
  // anywhere marks the release as theatrical (names like "HDCAM x264").
  var source = ReleaseSource.unknown;
  final textForSource = '$n\n$body\n$file';
  for (final (re, s) in _sources) {
    if (re.hasMatch(textForSource) || re.hasMatch(binge)) {
      source = s;
      break;
    }
  }
  if (source == ReleaseSource.webdl &&
      _w(r'web-?rip|webrip').hasMatch(textForSource)) {
    source = ReleaseSource.webrip;
  }

  // Usenet detection across TorBox Usenet, Easynews, NzbDav, UsenetStreamer & NZBs.
  final rawUrl = (url ?? '').trim();
  final lowerUrl = rawUrl.toLowerCase();
  final urlUri = rawUrl.isEmpty ? null : Uri.tryParse(rawUrl);
  final urlHost = urlUri?.host.toLowerCase() ?? '';
  final urlIsUsenet = lowerUrl.startsWith('nzb://') ||
      _nzbUrlPattern.hasMatch(lowerUrl) ||
      lowerUrl.contains('/usenet/') ||
      urlHost.contains('easynews') ||
      urlHost.contains('nzbdav') ||
      urlHost.contains('usenetstreamer') ||
      lowerUrl.contains('torbox.app/v1/api/usenet');
  final urlIsTorbox =
      urlHost == 'torbox.app' || urlHost.endsWith('.torbox.app');
  final addonAndRaw = '${addonName ?? ''}\n$n\n$body';
  final isUsenet = urlIsUsenet ||
      _usenetSignal.hasMatch(addonAndRaw) ||
      _usenetSignal.hasMatch(binge) ||
      (_usenetEnTag.hasMatch(addonAndRaw) &&
          RegExp(r'easynews|usenet|nzb', caseSensitive: false)
              .hasMatch(addonAndRaw));

  // Debrid cache markers.
  var debrid = DebridCache.none;
  String? service;
  final tag = _debridTag.firstMatch(n) ?? _debridTag.firstMatch(all);
  if (_uncachedWords.hasMatch(n) || _uncachedWords.hasMatch(body)) {
    debrid = DebridCache.uncached;
    if (tag != null) {
      service = tag.group(1)!.replaceAll('+', '').toUpperCase();
    }
  } else if (tag != null) {
    service = tag.group(1)!.replaceAll('+', '').toUpperCase();
    final mark = (tag.group(2) ?? '').toLowerCase();
    final plusInside = tag.group(1)!.endsWith('+');
    if (plusInside ||
        mark == '+' ||
        mark == '⚡' ||
        mark == 'instant' ||
        mark == 'cached') {
      debrid = DebridCache.cached;
    } else if (mark == 'download' || mark == '⏳') {
      debrid = DebridCache.uncached;
    } else {
      debrid = DebridCache.uncached;
    }
  } else if (_torboxCached.hasMatch(addonAndRaw) || _torboxCached.hasMatch(all)) {
    debrid = DebridCache.cached;
    service = _torboxMention.hasMatch(addonAndRaw) ? 'TB' : 'TorBox';
  } else if (urlIsTorbox) {
    debrid = DebridCache.cached;
    service = 'TorBox';
  } else if (_cachedWords.hasMatch(n) ||
      (_debridNames.hasMatch(all) && _cachedWords.hasMatch(all))) {
    debrid = DebridCache.cached;
  }
  if (service == null) {
    final dn = _debridNames.firstMatch(all);
    if (dn != null && debrid != DebridCache.none) {
      service = dn.group(0);
    } else if (_torboxMention.hasMatch(addonAndRaw) &&
        debrid != DebridCache.none) {
      service = 'TB';
    }
  }

  final langs = <String>{};
  // Subtitle-only text never speaks for the audio track: "GerSub" / "OmU"
  // releases carry the original audio with German subtitles, and a
  // "Subtitles: German" line says nothing about the dub. Strip those lines
  // and tags before any audio language is read.
  final subtitleLine = RegExp(
      r'^[ \t]*(?:subtitles?|subs?|untertitel|cc|closed captions?)[ \t]*:[^\n]*',
      caseSensitive: false,
      multiLine: true);
  final audioBody =
      body.replaceAll(subtitleLine, ' ').replaceAll(_subtitledOnly, ' ');
  final audioFile = file.replaceAll(_subtitledOnly, ' ');
  final langText = '$audioBody\n$audioFile';
  final langTextWithName = '$n\n$langText';
  final flagLangs = <String>{
    for (final e in _flags.entries)
      if (langTextWithName.contains(e.key)) e.value,
  };
  // 4.5.1: Torrentio puts a long flag row ("🇬🇧 / 🇯🇵 / 🇷🇺 / ... 24
  // flags") on YTS/PSA releases with one English track: that row lists
  // subtitles, not audio, and made English-only files rank as German.
  // A short row is the audio (dubs, "Multi Audio / 🇩🇪 / 🇬🇧").
  if (flagLangs.length <= _maxAudioFlags) langs.addAll(flagLangs);
  for (final (re, code) in _langWords) {
    if (re.hasMatch(langText)) langs.add(code);
  }
  for (final m in _isoCaps.allMatches(langText)) {
    // Only in lists like "EN/ITA/FR" or "[ES-EN]".
    final ctx = langText;
    final before = m.start > 0 ? ctx[m.start - 1] : ' ';
    final after = m.end < ctx.length ? ctx[m.end] : ' ';
    if ('/-[,+|'.contains(before) || '/-],+|'.contains(after)) {
      langs.add(_capsMap[m.group(1)]!);
    }
  }
  if (language != null && language.isNotEmpty) {
    langs.add(language.toLowerCase().split(RegExp('[-_]')).first);
  }
  for (final m in _codeList.allMatches(langText)) {
    for (final t in _codeTok.allMatches(m.group(0)!)) {
      final c = _listCodes[t.group(0)!.toLowerCase()];
      if (c != null) langs.add(c);
    }
  }
  for (final m in _titleCaseCodes.allMatches(langText)) {
    langs.add(m.group(1) == 'Eng' ? 'en' : 'de');
  }
  // A "GerSub"/"OmU"-only release plays the original audio: no dub.
  if (_subtitledOnly.hasMatch(langTextWithName) &&
      !_germanDub.hasMatch(langTextWithName) &&
      !_germanDl.hasMatch(langTextWithName)) {
    langs.remove('de');
  }
  // A bare ".DL."/".ML." with no language named is a German scene
  // release (German + original audio).
  if (langs.isEmpty) {
    if (_germanDl.hasMatch(langText) &&
        !RegExp(r'(?<![A-Za-z0-9])DUAL(?![A-Za-z0-9])', caseSensitive: false)
            .hasMatch(langText)) {
      langs.add('de');
    }
  }

  // German scene names: "German.DL" is a dual-language (German + English)
  // release, "German.AC3D"/"DTSD"/"DD51D" a German dub track.
  var germanDual = false;
  if (langs.contains('de') || _germanDub.hasMatch(langText)) {
    langs.add('de');
    if (_germanDl.hasMatch(langTextWithName) ||
        _germanDlLower.hasMatch(langText)) {
      // ML: German plus several others; DL: German plus the original
      // (English for most titles). Either way more than one track.
      if (!(_germanMl.hasMatch(langTextWithName) ||
              RegExp(r'german[ ._-]+ml(?![A-Za-z0-9])', caseSensitive: false)
                  .hasMatch(langText)) ||
          langs.length == 1) {
        langs.add('en');
      }
      germanDual = true;
    }
  }

  String? audio;
  for (final (re, a) in _audio) {
    if (re.hasMatch(all)) {
      audio = a;
      break;
    }
  }

  final hasStreamSignals = height != null ||
      codec != VideoCodec.unknown ||
      source != ReleaseSource.unknown ||
      videoSize != null ||
      _parseSize(all) != null;
  final placeholder = !hasStreamSignals && _placeholder.hasMatch(all);

  return StreamQuality(
    height: height,
    hdr: hdr,
    hdr10Plus: hdr10p,
    dolbyVision: dv,
    tenBit: _tenBit.hasMatch(all) || dv || hdr,
    codec: codec,
    source: source,
    sizeBytes: videoSize ?? _parseSize('$body\n$n'),
    seeders: seeders ?? _parseSeeders('$body\n$n'),
    debrid: debrid,
    debridService: service,
    languages: langs,
    multiAudio:
        germanDual || langs.length > 1 || _multi.hasMatch('$n\n$body\n$file'),
    threeD: _threeD.hasMatch('$n\n$body\n$file'),
    audio: audio,
    isUsenet: isUsenet,
    isPlaceholder: placeholder,
  );
}

/// The quality label a built-in provider gives a link: "1080p", "720",
/// "auto", "4K", "FHD".
int? heightFromLabel(String? label) {
  if (label == null) return null;
  for (final (re, h) in _res) {
    if (re.hasMatch(label)) return h;
  }
  return null;
}
