import 'dart:convert';
import 'package:crypto/crypto.dart';
import '../../models/wellness.dart';
import 'viewing_metadata.dart';
import '../../local/local_library.dart';
// The PC side of AZonne's players. PlayerOne, AddonPlayerScreen,
// LivePlayer and OfflinePlayerScreen keep their constructors (every call
// site, the smart host, the queue and the legacy paths stay as they are);
// on a PC their createState returns one of these, which play the same
// sources on the media_kit (libmpv) DesktopPlayerView.

import 'dart:async';

import 'package:better_player_plus/better_player_plus.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../provider/settings_provider.dart';

import '../../addons/addon_runtime.dart';
import '../../addons/addon_resume.dart';
import '../../addons/ui/addon_player_screen.dart';
import '../../constants/api_constants.dart';
import '../../functions/language_names.dart';
import '../../l10n/tx.dart';
import '../../models/movie_stream_metadata.dart';
import '../../models/tv_stream_metadata.dart';
import '../../screens/common/live_player.dart';
import '../../screens/common/offline_player_screen.dart';
import '../../screens/common/player.dart';
import '../../screens/common/player/player_data_management.dart';
import '../../screens/tv/tv_video_loader.dart';
import '../../models/external_subtitles.dart';
import '../../services/external_subtitle_service.dart';
import '../../sources/audio_choice.dart';
import '../../sources/language_policy.dart';
import '../../sources/stream_quality.dart';
import '../../mobile/widgets/page_kit.dart';
import '../desktop_downloads.dart';
import 'desktop_language.dart';
import '../../skip/skip_segments.dart';
import 'desktop_player.dart';

/// "2160p" → 2160, "4K" → 2160, "auto"/unknown → 0.
int qualityHeight(String label) {
  final l = label.toLowerCase();
  if (l.contains('4k') || l.contains('uhd')) return 2160;
  if (l.contains('2k')) return 1440;
  final m = RegExp(r'(\d{3,4})\s*p').firstMatch(l) ??
      RegExp(r'(\d{3,4})').firstMatch(l);
  return m == null ? 0 : int.parse(m.group(1)!);
}

/// Labelled urls with the highest resolution first (the default pick);
/// "auto" and unlabelled entries after the numbered ones.
List<DesktopQuality> desktopQualities(
  Map<String, String> sources, {
  Map<String, Map<String, String>> headers = const {},
  Map<String, String> fallbackHeaders = const {},
}) {
  final list = <DesktopQuality>[
    for (final e in sources.entries)
      if (e.value.isNotEmpty)
        DesktopQuality(
          e.key,
          e.value,
          headers: headers[e.key] ?? headers[e.value] ?? fallbackHeaders,
        ),
  ];
  // Several labels for one url (e.g. "auto" and "1080p"): keep one.
  final seen = <String>{};
  list.retainWhere((q) => seen.add(q.url));
  final indexed = list.asMap().entries.toList()
    ..sort((a, b) {
      final h = qualityHeight(b.value.label) - qualityHeight(a.value.label);
      return h != 0 ? h : a.key - b.key;
    });
  return [for (final e in indexed) e.value];
}

DesktopSubtitle desktopSubtitleFrom(
  BetterPlayerSubtitlesSource s, {
  SubtitleOrigin origin = SubtitleOrigin.provider,
}) {
  final name = s.name ?? tx('Subtitles');
  final lower = name.toLowerCase();
  return DesktopSubtitle(
    name: name,
    uri: (s.urls ?? const <String?>[]).whereType<String>().firstOrNull,
    content: s.content,
    language: normalizeLanguage(name),
    origin:
        lower.contains('opensubtitles') ? SubtitleOrigin.openSubtitles : origin,
    headers: s.headers ?? const <String, String>{},
  );
}

String? _image(String? path, [String size = 'w780']) =>
    path == null || path.isEmpty
        ? null
        : path.startsWith('http')
            ? path
            : '$TMDB_BASE_IMAGE_URL$size$path';

// ---- PlayerOne (movies and episodes from the providers / smart host) ---------

/// [PlayerOne.createState] on a PC.
State<PlayerOne> desktopPlayerOneState() => _DesktopPlayerOneState();

class _DesktopPlayerOneState extends State<PlayerOne> {
  final PlayerDataManagement _data = PlayerDataManagement();
  late final DesktopPlaybackSpec _spec;

  MovieStreamMetadata? get _movie => widget.movieMetadata;
  TVStreamMetadata? get _tv => widget.tvMetadata;

  @override
  void initState() {
    super.initState();
    _spec = _buildSpec();
  }

  DesktopPlaybackSpec _buildSpec() {
    final settings = widget.settings;
    final hints = widget.languageHints ?? const StreamLanguageHints();
    final languages = _movie?.languages ?? _tv?.languages;
    final original = _movie?.originalLanguage ??
        _tv?.originalLanguage ??
        (languages == null || languages.isEmpty ? null : languages.first);
    final movie = _movie, tv = _tv;
    final title =
        movie != null ? (movie.movieName ?? '') : (tv?.seriesName ?? '');
    final subtitle = movie != null
        ? (movie.releaseYear?.toString())
        : tv == null
            ? null
            : 'S${tv.seasonNumber ?? 0} · E${tv.episodeNumber ?? 0}'
                '${tv.episodeName == null ? '' : ' · ${tv.episodeName}'}';
    return DesktopPlaybackSpec(
      title: title,
      subtitle: subtitle,
      sourceLabel: widget.sourceLabel,
      artworkUrl: _image(movie?.backdropPath ?? tv?.backdropPath) ??
          _image(movie?.posterPath ?? tv?.posterPath, 'w500'),
      qualities: desktopQualities(widget.sources, headers: widget.videoHeaders),
      subtitles: [for (final s in widget.subs) desktopSubtitleFrom(s)],
      appLanguage: settings.appLanguage,
      hints: StreamLanguageHints(
        titleLanguages: hints.titleLanguages,
        multiAudio: hints.multiAudio,
        hintLanguage: hints.hintLanguage,
        evidenceKey: hints.evidenceKey,
        originalLanguage: hints.originalLanguage ?? original,
        isAnime: hints.isAnime ||
            isAnimeTitle(
              genres: movie?.genres ?? tv?.genres ?? const <String>[],
              countries: movie?.countries ?? tv?.countries ?? const <String>[],
            ),
      ),
      titleKey: movie?.movieId != null
          ? AudioChoiceStore.keyForMovie(movie!.movieId!)
          : tv?.tvId != null
              ? AudioChoiceStore.keyForSeries(tv!.tvId!)
              : null,
      fetchOnline: widget.scraperApiUrl.isEmpty ? null : _fetchOnline,
      startAt: widget.initialPlaybackPosition ??
          (movie?.elapsed != null && movie!.elapsed! > 0
              ? Duration(seconds: movie.elapsed!)
              : tv?.elapsed != null && tv!.elapsed! > 0
                  ? Duration(seconds: tv.elapsed!)
                  : null),
      handle: widget.handle,
      onSourceFailure: widget.onSourceFailure,
      startupTimeout: widget.startupTimeout,
      onSave: _saveRecents,
      viewing: ViewingMetadata(
        source: widget.sources.values.isNotEmpty &&
                widget.sources.values.every(isLocalMediaUrl)
            ? WellnessPlaybackSource.offline
            : WellnessPlaybackSource.streaming,
        contentId: movie != null
            ? '${movie.movieId}'
            : '${tv?.episodeId ?? '${tv?.tvId}:${tv?.seasonNumber}:${tv?.episodeNumber}'}',
        type:
            movie != null ? WellnessMediaType.movie : WellnessMediaType.episode,
        seriesId: tv?.tvId?.toString(),
        season: tv?.seasonNumber,
        episode: tv?.episodeNumber,
        poster: movie?.posterPath ?? tv?.posterPath,
        backdrop: movie?.backdropPath ?? tv?.backdropPath,
        episodeStill: tv?.seasonEpisodes
            ?.where(
              (e) =>
                  e.seasonNumber == tv.seasonNumber &&
                  e.episodeNumber == tv.episodeNumber,
            )
            .firstOrNull
            ?.stillPath,
        year: movie?.releaseYear ?? DateTime.tryParse(tv?.airDate ?? '')?.year,
        genres: movie?.genres ?? tv?.genres ?? const [],
        languages: movie?.languages ?? tv?.languages ?? const [],
        countries: movie?.countries ?? tv?.countries ?? const [],
      ),
      nextEpisode: _nextEpisode(),
      claimQueue: true,
      tmdbId: movie?.movieId ?? tv?.tvId,
      skipKey: movie?.movieId != null
          ? SkipKey.movie(movie!.movieId!)
          : tv?.tvId != null &&
                  tv?.seasonNumber != null &&
                  tv?.episodeNumber != null
              ? SkipKey.episode(
                  tv!.tvId!,
                  tv.seasonNumber!,
                  tv.episodeNumber!,
                  isAnime: hints.isAnime ||
                      isAnimeTitle(genres: tv.genres, countries: tv.countries),
                )
              : null,
    );
  }

  Future<void> _saveRecents(Duration position, Duration duration) async {
    if (!mounted) return;
    final movie = _movie, tv = _tv;
    if (movie != null && movie.movieId != null) {
      await _data.insertRecentMovieAt(
        context: context,
        elapsed: position.inSeconds,
        duration: duration.inSeconds,
        movieMetadata: movie,
      );
    } else if (tv != null && tv.episodeId != null) {
      await _data.insertRecentEpisodeAt(
        context: context,
        elapsed: position.inSeconds,
        duration: duration.inSeconds,
        tvMetadata: tv,
      );
    }
  }

  Future<List<DesktopSubtitle>> _fetchOnline(List<String> langs) async {
    if (widget.scraperApiUrl.isEmpty || langs.isEmpty) return const [];
    final service = ExternalSubtitleService(widget.scraperApiUrl);
    final movie = _movie, tv = _tv;
    final found = movie?.movieId != null
        ? await service.fetchMovieSubtitles(movie!.movieId!)
        : (tv?.tvId != null &&
                tv?.seasonNumber != null &&
                tv?.episodeNumber != null)
            ? await service.fetchTVSubtitles(
                tv!.tvId!,
                tv.seasonNumber!,
                tv.episodeNumber!,
              )
            : const <ExternalSubtitle>[];
    for (final lang in langs) {
      final hit = found.where(
        (s) => normalizeLanguage(s.language) == lang && !s.isHearingImpaired,
      );
      final any = hit.isNotEmpty
          ? hit.first
          : found
              .where((s) => normalizeLanguage(s.language) == lang)
              .firstOrNull;
      if (any == null) continue;
      try {
        final src = await ExternalSubtitleService.convertToBetterPlayerSource(
          any,
        );
        return [
          DesktopSubtitle(
            name: '${src.name ?? languageDisplayName(lang)} · OpenSubtitles',
            content: src.content,
            uri: src.content == null ? any.url : null,
            language: lang,
            origin: SubtitleOrigin.openSubtitles,
          ),
        ];
      } catch (_) {}
    }
    return const [];
  }

  DesktopUpNext? _nextEpisode() {
    final tv = _tv;
    final episodes = tv?.seasonEpisodes;
    if (tv == null || episodes == null || episodes.isEmpty) return null;
    final i = episodes.indexWhere(
      (e) =>
          e.episodeNumber == tv.episodeNumber &&
          e.seasonNumber == tv.seasonNumber,
    );
    if (i < 0 || i >= episodes.length - 1) return null;
    final episode = episodes[i + 1];
    final metadata = TVStreamMetadata(
      elapsed: null,
      episodeId: episode.episodeId,
      episodeName: episode.episodeName,
      episodeNumber: episode.episodeNumber,
      posterPath: tv.posterPath,
      backdropPath: episode.stillPath ?? tv.backdropPath,
      seasonNumber: episode.seasonNumber,
      seriesName: tv.seriesName,
      tvId: tv.tvId,
      airDate: episode.airDate,
      genres: tv.genres,
      languages: tv.languages,
      countries: tv.countries,
      seasonEpisodes: tv.seasonEpisodes,
      allSeasons: tv.allSeasons,
    );
    return DesktopUpNext(
      title: tv.seriesName ?? '',
      subtitle:
          'S${episode.seasonNumber} · E${episode.episodeNumber} · ${episode.episodeName}',
      play: (navigator, replace) async {
        final route = MaterialPageRoute<void>(
          builder: (_) => TVVideoLoader(download: false, metadata: metadata),
        );
        replace
            ? await navigator.pushReplacement(route)
            : await navigator.push(route);
      },
    );
  }

  @override
  Widget build(BuildContext context) => DesktopPlayerView(spec: _spec);
}

// ---- add-on streams ------------------------------------------------------------

State<AddonPlayerScreen> desktopAddonPlayerState() =>
    _DesktopAddonPlayerState();

class _DesktopAddonPlayerState extends State<AddonPlayerScreen> {
  late final DesktopPlaybackSpec _spec;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_ready) return;
    _ready = true;
    final st = widget.stream;
    final q = parseStreamQuality(
      name: st.name,
      title: st.title,
      description: st.description,
      fileName: st.fileName,
      language: st.language,
      addonName: st.addonName,
    );
    final key = widget.resumeKey;
    final url = widget.urlOverride ?? st.url!;
    _spec = DesktopPlaybackSpec(
      title: widget.title,
      subtitle: widget.subtitle,
      viewing: _addonViewing(key, widget.title, url),
      sourceLabel: st.addonName,
      qualities: [
        DesktopQuality(
          q.summary().isEmpty ? tx('Auto') : q.summary(),
          url,
          headers: widget.urlOverride != null
              ? const <String, String>{}
              : st.headers,
        ),
      ],
      subtitles: [
        for (final s in widget.subtitles)
          DesktopSubtitle(
            name: '${languageDisplayName(s.lang)} · ${s.addonName}',
            uri: s.url,
            language: normalizeLanguage(s.lang),
            origin: SubtitleOrigin.addon,
          ),
      ],
      appLanguage: context.read<SettingsProvider>().appLanguage,
      hints: StreamLanguageHints(
        titleLanguages: q.languages,
        multiAudio: q.multiAudio,
        hintLanguage: st.language,
        isAnime: isAnimeTitle(ids: <String>[(key ?? '').split('|').last]),
      ),
      titleKey: key == null
          ? null
          : 'addon:${key.replaceFirst(RegExp(r':\d+:\d+$'), '')}',
      resumeAt: key == null
          ? null
          : (total) {
              final at = widget.startAt ?? addonResume.startAt(key);
              if (at == null) return null;
              if (total > Duration.zero &&
                  total - at <=
                      const Duration(seconds: AddonResume.endSeconds)) {
                return null;
              }
              return at;
            },
      onSave:
          key == null ? null : (pos, dur) => addonResume.save(key, pos, dur),
      claimQueue: true,
    );
  }

  bool _ready = false;

  @override
  Widget build(BuildContext context) => DesktopPlayerView(spec: _spec);
}

// ---- live TV --------------------------------------------------------------------

State<LivePlayer> desktopLivePlayerState() => _DesktopLivePlayerState();

class _DesktopLivePlayerState extends State<LivePlayer> {
  // In-player channel switching stays on Android; on a PC the channel list
  // is one Esc away.
  List<DesktopQuality> _qualities() => [
        DesktopQuality(tx('Live'), widget.videoUrl, headers: widget.headers),
        for (final (i, v) in widget.variants.indexed)
          if (v.url.isNotEmpty && v.url != widget.videoUrl)
            DesktopQuality(
              v.title ?? '${tx('Source')} ${i + 2}',
              v.url,
              headers: v.headers,
            ),
      ];

  @override
  Widget build(BuildContext context) => DesktopPlayerView(
        spec: DesktopPlaybackSpec(
          title: widget.channelName,
          subtitle: tx('Live TV'),
          artworkUrl: widget.streamIcon,
          qualities: _qualities(),
          appLanguage: context.read<SettingsProvider>().appLanguage,
          live: true,
          viewing: ViewingMetadata(
            contentId:
                'live:${sha256.convert(utf8.encode(widget.channelName))}',
            type: WellnessMediaType.live,
            source: WellnessPlaybackSource.live,
            poster: widget.streamIcon,
          ),
        ),
      );
}

// ---- downloads ------------------------------------------------------------------

State<OfflinePlayerScreen> desktopOfflinePlayerState() =>
    _DesktopOfflinePlayerState();

class _DesktopOfflinePlayerState extends State<OfflinePlayerScreen> {
  @override
  Widget build(BuildContext context) {
    final d = widget.download;
    final file = DesktopDownloadService.instance.fileFor(d.id);
    if (file == null) {
      return Scaffold(
        appBar: AppBar(title: Text(d.title)),
        body: EmptyState(
          icon: PhosphorIcons.fileX(),
          title: tx('The downloaded file is missing.'),
          message: tx('Download it again from the title page.'),
          actionLabel: tx('Back'),
          onAction: () => Navigator.of(context).maybePop(),
        ),
      );
    }
    final sub = d.offlineSubtitlePath;
    final key = 'offline:${d.id}';
    return DesktopPlayerView(
      spec: DesktopPlaybackSpec(
        title: d.title,
        subtitle: d.subtitle,
        viewing: ViewingMetadata(
          contentId: d.mediaType == 'tv'
              ? '${d.contentId}:${d.seasonNumber}:${d.episodeNumber}'
              : '${d.contentId ?? d.id}',
          type: d.mediaType == 'tv'
              ? WellnessMediaType.episode
              : WellnessMediaType.movie,
          source: WellnessPlaybackSource.offline,
          seriesId: d.mediaType == 'tv' ? d.contentId?.toString() : null,
          season: d.seasonNumber,
          episode: d.episodeNumber,
          poster: d.posterUrl,
        ),
        artworkUrl: d.posterUrl,
        qualities: [
          DesktopQuality(
            d.quality.trim().isEmpty ? tx('Auto') : d.quality,
            Uri.file(file).toString(),
          ),
        ],
        audioFile: DesktopDownloadService.instance.audioFileFor(d.id),
        subtitles: [
          if (sub != null && sub.isNotEmpty)
            DesktopSubtitle(
              name: d.offlineSubtitleName ?? tx('Downloaded subtitle'),
              uri: Uri.file(sub).toString(),
              language: normalizeLanguage(d.offlineSubtitleName ?? ''),
            ),
        ],
        appLanguage: context.read<SettingsProvider>().appLanguage,
        titleKey: d.contentId == null
            ? null
            : d.mediaType == 'tv'
                ? AudioChoiceStore.keyForSeries(d.contentId!)
                : AudioChoiceStore.keyForMovie(d.contentId!),
        resumeAt: (total) {
          final at = addonResume.startAt(key);
          if (at == null) return null;
          return total > Duration.zero &&
                  total - at <= const Duration(seconds: AddonResume.endSeconds)
              ? null
              : at;
        },
        onSave: (pos, dur) => addonResume.save(key, pos, dur),
      ),
    );
  }
}

ViewingMetadata _addonViewing(String? key, String title, String url) {
  if (isLocalMediaUrl(url)) {
    final path = localMediaTarget(url);
    final file = LocalLibrary.instance.file(path);
    final match = file?.assigned == true ? file?.match : null;
    final fingerprint = file?.fingerprint?.split('-');
    final identity = fingerprint != null && fingerprint.length >= 3
        ? '${fingerprint.first}-${fingerprint.last}'
        : path;
    return ViewingMetadata(
      contentId: match == null
          ? 'local:${sha256.convert(utf8.encode(identity))}'
          : match.isEpisode
              ? '${match.tmdbId}:${match.season}:${match.episode}'
              : '${match.tmdbId}',
      type: match?.isEpisode == true
          ? WellnessMediaType.episode
          : WellnessMediaType.movie,
      source: WellnessPlaybackSource.offline,
      seriesId: match?.isEpisode == true ? '${match!.tmdbId}' : null,
      season: match?.season,
      episode: match?.episode,
      poster: match?.posterPath,
      year: match?.year,
      languages: file?.audioLanguages ?? const [],
    );
  }
  final raw =
      (key ?? title).split('|').last.replaceFirst(RegExp(r'^tmdb:'), '');
  final episode = RegExp(r'^(tt\d+|\d+):(\d+):(\d+)$').firstMatch(raw);
  final series = episode != null || (key?.contains('series|') ?? false);
  // Unknown IDs may be signed URLs: hash instead of uploading credentials.
  final id = RegExp(r'^(tt\d+|\d+)(:\d+:\d+)?$').hasMatch(raw)
      ? 'addon:$raw'
      : 'addon:${sha256.convert(utf8.encode(raw))}';
  return ViewingMetadata(
    contentId: id,
    type: series ? WellnessMediaType.episode : WellnessMediaType.movie,
    seriesId: series ? (episode == null ? id : 'addon:${episode[1]}') : null,
    season: int.tryParse(episode?[2] ?? ''),
    episode: int.tryParse(episode?[3] ?? ''),
  );
}
