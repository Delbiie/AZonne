import 'package:better_player_plus/better_player_plus.dart';

import '../addons/addon_aggregate.dart';
import '../addons/stremio_models.dart';
import '../addons/ui/addon_player_screen.dart' show videoFormatFor;
import '../functions/language_names.dart';
import '../functions/video_utils.dart';
import '../models/provider_load_state.dart';
import '../video_providers/common.dart';
import 'audio_evidence.dart';
import 'language_policy.dart';
import 'smart_playback_host.dart';
import 'source_candidate.dart';
import 'source_gatherer.dart';

/// The loading screen's source rows, from the gatherer's jobs.
List<ProviderLoadState> providerStatesFrom(GatherSnapshot s) =>
    <ProviderLoadState>[
      for (final j in s.jobs)
        ProviderLoadState(
          codeName: j.job.key,
          fullName: j.job.isAddon ? '${j.job.name} (add-on)' : j.job.name,
          status: switch (j.state) {
            JobState.pending => ProviderStatus.pending,
            JobState.loading => ProviderStatus.loading,
            JobState.done =>
              j.count > 0 ? ProviderStatus.success : ProviderStatus.failed,
            JobState.failed || JobState.timedOut => ProviderStatus.failed,
          },
          errorMessage:
              j.state == JobState.done && j.count == 0 ? 'No streams' : j.error,
        ),
    ];

int firstLoadingIndex(List<ProviderLoadState> states, int fallback) {
  for (var i = 0; i < states.length; i++) {
    if (states[i].status == ProviderStatus.loading) return i;
  }
  return fallback;
}

/// What PlayerOne takes for one source.
class PlayerSources {
  const PlayerSources({
    required this.sources,
    required this.formats,
    required this.headers,
    required this.sizeTokens,
    required this.subtitles,
    required this.initialLinks,
    this.providerCode,
    this.label,
    this.hints = const StreamLanguageHints(),
  });

  /// What the source says about its audio language, for the subtitle and
  /// audio-track rules (see language_policy.dart).
  final StreamLanguageHints hints;

  final Map<String, String> sources;
  final Map<String, BetterPlayerVideoFormat?> formats;
  final Map<String, Map<String, String>> headers;
  final Map<String, String> sizeTokens;
  final List<BetterPlayerSubtitlesSource> subtitles;
  final List<RegularVideoLinks> initialLinks;
  final String? providerCode;
  final String? label;

  /// A built-in provider's links, as the loaders always built them.
  factory PlayerSources.builtIn(SourceCandidate c, String preferredSubtitle) {
    final result = c.providerResult!;
    final links = result.videoLinks ?? const <RegularVideoLinks>[];
    final subs = <BetterPlayerSubtitlesSource>[
      for (final s in result.subtitleLinks ?? const <RegularSubtitleLinks>[])
        BetterPlayerSubtitlesSource(
          type: BetterPlayerSubtitlesSourceType.network,
          urls: <String>[s.url ?? ''],
          name: s.language ?? 'Unknown',
          // Off by default; the player turns one on by the language rule.
          selectedByDefault: false,
          headers: s.headers,
        ),
    ];
    return PlayerSources(
      sources: VideoUtils.reverseVideoQualityMap(
          VideoUtils.convertVideoLinksToMap(links)),
      formats: VideoUtils.reverseVideoQualityMap(
          VideoUtils.convertVideoFormatsToMap(links)),
      headers: VideoUtils.reverseVideoQualityMap(
          VideoUtils.convertVideoHeadersToMap(links)),
      sizeTokens: VideoUtils.reverseVideoQualityMap(
          VideoUtils.convertVideoSizeTokensToMap(links)),
      subtitles: subs,
      initialLinks: links,
      providerCode: c.provider!.codeName,
      hints: StreamLanguageHints(
        titleLanguages: c.quality.languages,
        multiAudio: c.quality.multiAudio,
      ),
    );
  }

  /// An add-on stream (direct, debrid or torrent via the engine).
  factory PlayerSources.addon(
    PlayerLaunch launch,
    List<StremioSubtitle> addonSubtitles,
    String preferredSubtitle,
  ) {
    final c = launch.candidate;
    final s = c.stream!;
    final url = launch.url!;
    final key =
        c.quality.resolutionLabel.isEmpty ? 'Auto' : c.quality.resolutionLabel;
    final all =
        pickSubtitles(<StremioSubtitle>[...s.subtitles, ...addonSubtitles]);
    final subs = <BetterPlayerSubtitlesSource>[
      for (final t in all)
        BetterPlayerSubtitlesSource(
          type: BetterPlayerSubtitlesSourceType.network,
          urls: <String>[t.url],
          name: '${languageDisplayName(t.lang)} · ${t.addonName}',
          selectedByDefault: false,
        ),
    ];
    return PlayerSources(
      sources: <String, String>{key: url},
      formats: <String, BetterPlayerVideoFormat?>{
        key: c.isTorrent ? BetterPlayerVideoFormat.other : videoFormatFor(url),
      },
      headers: <String, Map<String, String>>{
        if (!c.isTorrent && s.headers.isNotEmpty) key: s.headers,
      },
      sizeTokens: const <String, String>{},
      subtitles: subs,
      initialLinks: const <RegularVideoLinks>[],
      label: c.isTorrent ? '${c.originName} · torrent' : c.originName,
      hints: StreamLanguageHints(
        titleLanguages: c.quality.languages,
        multiAudio: c.quality.multiAudio,
        evidenceKey: audioEvidenceKey(c),
      ),
    );
  }

  factory PlayerSources.forLaunch(
    PlayerLaunch launch,
    List<StremioSubtitle> addonSubtitles,
    String preferredSubtitle,
  ) =>
      launch.candidate.origin == CandidateOrigin.builtIn
          ? PlayerSources.builtIn(launch.candidate, preferredSubtitle)
          : PlayerSources.addon(launch, addonSubtitles, preferredSubtitle);
}
