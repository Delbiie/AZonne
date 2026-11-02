import '../../models/wellness.dart';

/// Content identity is separate from a stream URL, file path or access token.
class ViewingMetadata {
  const ViewingMetadata({
    required this.contentId,
    required this.type,
    this.source = WellnessPlaybackSource.streaming,
    this.seriesId,
    this.season,
    this.episode,
    this.poster,
    this.backdrop,
    this.episodeStill,
    this.year,
    this.genres = const [],
    this.languages = const [],
    this.countries = const [],
  });
  final String contentId;
  final WellnessMediaType type;
  final WellnessPlaybackSource source;
  final String? seriesId, poster, backdrop, episodeStill;
  final int? season, episode, year;
  final List<String> genres, languages, countries;
}
