// 4.7.5: ask torrent add-ons for streams in the app language.
//
// Torrentio installed with its default configuration ranks and lists only
// what English trackers carry: German releases from its foreign trackers
// come back only with `language=german` in its configuration path. The
// option keeps every other result and moves the asked language first, so
// adding it never hides an English stream.

/// Torrentio's names for its "priority foreign language" option.
const _torrentioLanguages = <String, String>{
  'de': 'german',
  'fr': 'french',
  'it': 'italian',
  'es': 'spanish',
  'pt': 'portuguese',
  'ru': 'russian',
  'ja': 'japanese',
  'ko': 'korean',
  'zh': 'chinese',
  'hi': 'hindi',
  'pl': 'polish',
  'nl': 'dutch',
  'tr': 'turkish',
  'uk': 'ukrainian',
  'cs': 'czech',
  'hu': 'hungarian',
  'ro': 'romanian',
  'sv': 'swedish',
  'el': 'greek',
  'ar': 'arabic',
  'he': 'hebrew',
  'th': 'thai',
  'vi': 'vietnamese',
};

/// A Torrentio-style host (torrentio.strem.fun and its mirrors).
bool isTorrentioBase(String base) {
  final host = Uri.tryParse(base)?.host.toLowerCase() ?? '';
  return host.contains('torrentio');
}

/// [base] with [language] (ISO 639-1) added to a Torrentio configuration;
/// other add-ons and English unchanged. A language already configured is
/// kept, the new one added after it.
String withPreferredLanguage(String base, String? language) {
  final name = _torrentioLanguages[language?.toLowerCase()];
  if (name == null || !isTorrentioBase(base)) return base;
  final uri = Uri.parse(base);
  final segs = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  // The configuration is the first path segment: "a=b|c=d" (Uri decodes
  // %7C). A bare host has none.
  final hasConfig = segs.isNotEmpty && segs.first.contains('=');
  final parts = hasConfig ? segs.first.split('|') : <String>[];
  final i = parts.indexWhere((p) => p.startsWith('language='));
  if (i >= 0) {
    final langs = parts[i]
        .substring('language='.length)
        .split(',')
        .where((l) => l.isNotEmpty && l != name)
        .toList();
    // The app language goes first so Torrentio ranks German releases from
    // its foreign trackers above the English ones it would list anyway.
    parts[i] = 'language=${[name, ...langs].join(',')}';
  } else {
    parts.add('language=$name');
  }
  final rest = hasConfig ? segs.skip(1) : segs;
  final path = '/${[parts.join('|'), ...rest].join('/')}';
  return '${uri.scheme}://${uri.authority}$path';
}
