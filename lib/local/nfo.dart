// 4.8.1 S4: Kodi / Jellyfin .nfo files next to recognised videos, and
// reading existing ones during a scan (ids in an .nfo → 100 %, no AI).
//
// Movies get <movie> with <uniqueid type="tmdb|imdb">, Jellyfin's
// <tmdbid>/<imdbid>, title, year and the plot. Episodes get
// <episodedetails> with the episode title, <showtitle>, season, episode
// and plot; Kodi's episode <uniqueid> is the EPISODE's id, which we do not
// know, so the series ids go into our own <flixquest> block (Kodi and
// Jellyfin ignore unknown elements), with confidence and method.
import 'package:xml/xml.dart';

class NfoData {
  const NfoData({
    required this.isEpisode,
    this.tmdbId,
    this.imdbId,
    this.title,
    this.showTitle,
    this.year,
    this.season,
    this.episode,
    this.plot,
    this.confidence,
    this.method,
    this.ours = false,
  });

  final bool isEpisode;

  /// The movie's or (episodes) the series' TMDB id.
  final int? tmdbId;

  /// The movie's or the series' IMDb id.
  final String? imdbId;

  /// Movie title, or the episode's title.
  final String? title;
  final String? showTitle;
  final int? year;
  final int? season;
  final int? episode;
  final String? plot;
  final double? confidence;
  final String? method;

  /// Written by AZonne (has the `<flixquest>` block).
  final bool ours;

  bool get hasIds => tmdbId != null || (imdbId != null && imdbId!.isNotEmpty);

  NfoData withSeriesIds(int? tmdb, String? imdb) => NfoData(
        isEpisode: isEpisode,
        tmdbId: tmdbId ?? tmdb,
        imdbId: imdbId ?? imdb,
        title: title,
        showTitle: showTitle,
        year: year,
        season: season,
        episode: episode,
        plot: plot,
        confidence: confidence,
        method: method,
        ours: ours,
      );

  String toXml() {
    final b = XmlBuilder()
      ..processing('xml', 'version="1.0" encoding="UTF-8" standalone="yes"');
    void el(String n, Object? v, [Map<String, String> attrs = const {}]) {
      if (v == null || (v is String && v.isEmpty)) return;
      b.element(n, attributes: attrs, nest: '$v');
    }

    b.element(isEpisode ? 'episodedetails' : 'movie', nest: () {
      el('title', title);
      if (isEpisode) {
        el('showtitle', showTitle);
        el('season', season);
        el('episode', episode);
      } else {
        el('year', year);
        el('uniqueid', tmdbId, const {'type': 'tmdb', 'default': 'true'});
        el('uniqueid', imdbId, const {'type': 'imdb'});
        el('tmdbid', tmdbId);
        el('imdbid', imdbId);
      }
      el('plot', plot);
      b.element('flixquest', nest: () {
        el('type', isEpisode ? 'tv' : 'movie');
        el(isEpisode ? 'series_tmdb' : 'tmdb', tmdbId);
        el(isEpisode ? 'series_imdb' : 'imdb', imdbId);
        if (isEpisode) el('series_year', year);
        el('confidence', confidence?.toStringAsFixed(2));
        el('method', method);
      });
    });
    return '${b.buildDocument().toXmlString(pretty: true, indent: '  ')}\n';
  }

  static int? _int(String? s) => s == null ? null : int.tryParse(s.trim());

  /// Reads an .nfo (ours, Kodi's, Jellyfin's, tinyMediaManager's; also a
  /// bare TMDB / IMDb link). Null when it has nothing usable.
  static NfoData? parse(String text) {
    XmlElement? root;
    try {
      root = XmlDocument.parse(text.trim()).rootElement;
    } catch (_) {
      root = null;
    }
    if (root == null) return _fromLinks(text);
    final name = root.name.local.toLowerCase();
    final episode = name == 'episodedetails';
    if (name != 'movie' && !episode && name != 'tvshow') {
      return _fromLinks(text);
    }
    String? child(XmlElement e, String n) {
      for (final c in e.childElements) {
        if (c.name.local.toLowerCase() == n) {
          final t = c.innerText.trim();
          if (t.isNotEmpty) return t;
        }
      }
      return null;
    }

    int? tmdb;
    String? imdb;
    final fq = root.childElements
        .where((c) => c.name.local.toLowerCase() == 'flixquest')
        .firstOrNull;
    if (fq != null) {
      tmdb = _int(child(fq, episode ? 'series_tmdb' : 'tmdb'));
      imdb = child(fq, episode ? 'series_imdb' : 'imdb');
    }
    // Kodi's/Jellyfin's ids describe the root item; for an episode that is
    // the episode itself, so they only count for movies and tvshow.nfo.
    if (!episode) {
      for (final u in root.childElements
          .where((c) => c.name.local.toLowerCase() == 'uniqueid')) {
        final type = (u.getAttribute('type') ?? '').toLowerCase();
        final v = u.innerText.trim();
        if (type == 'tmdb') tmdb ??= _int(v);
        if (type == 'imdb' && v.startsWith('tt')) imdb ??= v;
      }
      tmdb ??= _int(child(root, 'tmdbid'));
      final i = child(root, 'imdbid') ?? child(root, 'imdb_id');
      if (i != null && i.startsWith('tt')) imdb ??= i;
      final id = child(root, 'id');
      if (id != null && RegExp(r'^tt\d+$').hasMatch(id)) imdb ??= id;
      final links = _fromLinks(text);
      tmdb ??= links?.tmdbId;
      imdb ??= links?.imdbId;
    }
    if (imdb != null && !RegExp(r'^tt\d+$').hasMatch(imdb)) imdb = null;
    final conf = double.tryParse(fq == null ? '' : child(fq, 'confidence') ?? '');
    return NfoData(
      isEpisode: episode || name == 'tvshow',
      tmdbId: tmdb,
      imdbId: imdb,
      title: child(root, 'title'),
      showTitle: episode ? child(root, 'showtitle') : null,
      year: episode
          ? _int(fq == null ? null : child(fq, 'series_year'))
          : _int(child(root, 'year')) ??
              _int(child(root, 'premiered')?.split('-').first),
      season: _int(child(root, 'season')),
      episode: _int(child(root, 'episode')),
      plot: child(root, 'plot'),
      confidence: conf,
      method: fq == null ? null : child(fq, 'method'),
      ours: fq != null,
    );
  }

  /// A plain-text .nfo with a TMDB or IMDb link (Kodi's "URL nfo").
  static NfoData? _fromLinks(String text) {
    final t = RegExp(r'themoviedb\.org/(movie|tv)/(\d+)').firstMatch(text);
    final i = RegExp(r'imdb\.com/title/(tt\d+)').firstMatch(text);
    if (t == null && i == null) return null;
    return NfoData(
        isEpisode: t?.group(1) == 'tv',
        tmdbId: t == null ? null : int.parse(t.group(2)!),
        imdbId: i?.group(1));
  }
}
