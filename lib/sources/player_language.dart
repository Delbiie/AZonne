import 'dart:async';

import 'package:better_player_plus/better_player_plus.dart';
import 'package:flutter/foundation.dart';

import 'audio_choice.dart';
import 'audio_evidence.dart';
import 'language_policy.dart';

/// The language a subtitle source is in, from its name ("English",
/// "German · OpenSubtitles v3", "Deutsch 2", "eng (HI)").
String? subtitleSourceLanguage(BetterPlayerSubtitlesSource s) {
  final name = (s.name ?? '').split(' · ').first.split(' - ').first;
  final cleaned = name
      .replaceAll(RegExp(r'\(.*?\)|\[.*?\]|#\d+'), ' ')
      .replaceAll(RegExp(r'\s\d+$'), '')
      .trim();
  return normalizeLanguage(cleaned) ??
      normalizeLanguage(cleaned.split(RegExp(r'\s+')).first);
}

/// Where a subtitle source came from.
SubtitleOrigin subtitleSourceOrigin(BetterPlayerSubtitlesSource s) {
  final name = (s.name ?? '').toLowerCase();
  final url = (s.urls?.isNotEmpty ?? false) ? (s.urls!.first ?? '') : '';
  if (s.asmsIsSegmented != null) return SubtitleOrigin.embedded;
  if (name.contains('opensubtitles') || url.contains('opensubtitles')) {
    return SubtitleOrigin.openSubtitles;
  }
  if (s.type == BetterPlayerSubtitlesSourceType.memory) {
    return SubtitleOrigin.openSubtitles;
  }
  if (name.contains(' · ')) return SubtitleOrigin.addon;
  if (s.type == BetterPlayerSubtitlesSourceType.file) {
    return SubtitleOrigin.other;
  }
  return SubtitleOrigin.provider;
}

bool _forced(BetterPlayerSubtitlesSource s) =>
    RegExp(r'forced|erzwungen', caseSensitive: false).hasMatch(s.name ?? '');
bool _hi(BetterPlayerSubtitlesSource s) =>
    RegExp(r'\(HI\)|\bSDH\b|hearing', caseSensitive: false)
        .hasMatch(s.name ?? '');

/// Offers for [sources], each keeping its index as [SubtitleOffer.id].
List<SubtitleOffer> offersFor(List<BetterPlayerSubtitlesSource> sources) =>
    <SubtitleOffer>[
      for (var i = 0; i < sources.length; i++)
        if (sources[i].type != BetterPlayerSubtitlesSourceType.none)
          SubtitleOffer(
            language: subtitleSourceLanguage(sources[i]),
            origin: subtitleSourceOrigin(sources[i]),
            id: i,
            forced: _forced(sources[i]),
            hearingImpaired: _hi(sources[i]),
          ),
    ];

/// Applies the language rules to a playing [controller]:
///  - audio: the viewer's own pick for this title ([AudioChoiceStore]),
///    else the app language, else English, else the stream's default. The
///    order goes to the native track selector before the stream opens, and
///    the track is then picked from the native list by its language tags,
///    so the choice no longer depends on the order or timing of tracks;
///  - subtitles: off unless the audio is neither English nor German (see
///    [decideSubtitles]). When the stream and its add-ons have none in the
///    wanted language, [fetchOnline] (OpenSubtitles) is asked.
/// [attach] wires it to the controller's events; a manual audio pick in
/// the overlay is remembered for [titleKey] and re-runs the subtitle rule
/// for the new language.
class PlayerLanguagePolicy {
  PlayerLanguagePolicy({
    required this.appLanguage,
    this.hints = const StreamLanguageHints(),
    this.fetchOnline,
    this.titleKey,
    AudioChoiceStore? choices,
  }) : choices = choices ?? AudioChoiceStore.instance;

  final String appLanguage;
  final StreamLanguageHints hints;
  final Future<List<BetterPlayerSubtitlesSource>> Function(List<String> langs)?
      fetchOnline;

  /// Where a manual audio pick is remembered (see [AudioChoiceStore]).
  final String? titleKey;
  final AudioChoiceStore choices;

  /// The user chose a subtitle themselves; leave subtitles alone.
  bool userChose = false;

  /// The user picked an audio track in this session; leave audio alone.
  bool userChoseAudio = false;

  BetterPlayerSubtitlesSource? _applied;
  SubtitleDecision? lastDecision;
  String? lastAudioLanguage;
  BetterPlayerController? _attached;
  bool _applying = false;
  bool _again = false;

  /// The language order handed to the player (remembered, app, English).
  List<String> get audioOrder =>
      audioLanguageOrder(appLanguage, remembered: choices.remembered(titleKey));

  /// Sends the audio order to the native selector and follows the
  /// controller: initialized and new track lists re-apply the rules; a
  /// manual audio pick is remembered.
  Future<void> attach(BetterPlayerController controller) async {
    _attached = controller;
    controller.addEventsListener(_onEvent);
    await choices.ensureLoaded();
    try {
      await controller.setPreferredAudioLanguages(audioOrder);
    } catch (e) {
      debugPrint('[Language] preferred audio: $e');
    }
  }

  void detach() {
    _attached?.removeEventsListener(_onEvent);
    _attached = null;
  }

  void _onEvent(BetterPlayerEvent e) {
    final c = _attached;
    if (c == null) return;
    switch (e.betterPlayerEventType) {
      case BetterPlayerEventType.audioTracksChanged:
        unawaited(applySoon(c));
      case BetterPlayerEventType.changedAudioTrack:
        if (e.parameters?['byUser'] == true) {
          userChoseAudio = true;
          final label = e.parameters?['label'] as String?;
          final lang =
              normalizeLanguage(e.parameters?['language'] as String?) ??
                  normalizeLanguage(label);
          unawaited(choices.remember(titleKey, lang, label: label));
          // Keep the language through a source change (upgrade, fallback),
          // without undoing the pick itself: until 4.5.1 this call cleared
          // the track override, so the selector went back to the
          // language order and the chosen track never stuck.
          if (lang != null) {
            unawaited(c
                .setPreferredAudioLanguages(
                    audioLanguageOrder(appLanguage, remembered: lang),
                    keepOverride: true)
                .catchError((Object _) {}));
          }
          // Subtitles follow the new audio language unless chosen by hand.
          if (!userChose) unawaited(applySoon(c));
        }
      default:
        break;
    }
  }

  /// [apply], coalesced: track events can come in bursts.
  Future<void> applySoon(BetterPlayerController controller) async {
    if (_applying) {
      _again = true;
      return;
    }
    _applying = true;
    try {
      do {
        _again = false;
        await apply(controller);
      } while (_again);
    } finally {
      _applying = false;
    }
  }

  List<AudioTrackInfo> _tracksOf(BetterPlayerController controller) =>
      <AudioTrackInfo>[
        for (final t in controller.betterPlayerAsmsAudioTracks ??
            const <BetterPlayerAsmsAudioTrack>[])
          AudioTrackInfo(
              language: t.language,
              label: t.label,
              isDefault: t.isDefault,
              supported: t.supported),
      ];

  Future<SubtitleDecision> apply(BetterPlayerController controller) async {
    await choices.ensureLoaded();
    final asms = controller.betterPlayerAsmsAudioTracks ??
        const <BetterPlayerAsmsAudioTrack>[];
    final tracks = _tracksOf(controller);
    AudioEvidence.instance.record(hints.evidenceKey, tracks);
    int? selected;
    final current = controller.betterPlayerAsmsAudioTrack;
    if (current != null) {
      final i = asms.indexOf(current);
      if (i >= 0) selected = i;
    }
    if (!userChoseAudio) {
      final pick = pickAudioTrack(tracks, appLanguage,
          remembered: choices.remembered(titleKey),
          rememberedLabel: choices.rememberedLabel(titleKey));
      if (pick != null && pick != selected) {
        try {
          controller.setAudioTrack(asms[pick]);
          selected = pick;
        } catch (e) {
          debugPrint('[Language] audio track: $e');
        }
      }
    }
    final audio = detectAudioLanguage(
      tracks: tracks,
      selectedTrack: selected,
      hints: hints,
      appLanguage: appLanguage,
    );
    lastAudioLanguage = audio;
    if (userChose) return lastDecision ?? SubtitleDecision.off;
    var sources = controller.betterPlayerSubtitlesSourceList;
    var decision = decideSubtitles(
      audioLanguage: audio,
      appLanguage: appLanguage,
      offers: offersFor(sources),
    );
    if (decision.needed && decision.pick == null && fetchOnline != null) {
      try {
        final more = await fetchOnline!(wantedSubtitleLanguages(
                audioLanguage: audio, appLanguage: appLanguage))
            .timeout(const Duration(seconds: 12));
        if (more.isNotEmpty && !userChose) {
          sources = controller.betterPlayerSubtitlesSourceList;
          for (final s in more) {
            if (!sources.contains(s)) sources.add(s);
          }
          decision = decideSubtitles(
            audioLanguage: audio,
            appLanguage: appLanguage,
            offers: offersFor(sources),
          );
        }
      } catch (e) {
        debugPrint('[Language] online subtitles: $e');
      }
    }
    lastDecision = decision;
    if (userChose) return decision;
    debugPrint('[Language] app=$appLanguage audio=$audio -> $decision');
    final target = decision.pick == null
        ? sources.firstWhere(
            (s) => s.type == BetterPlayerSubtitlesSourceType.none,
            orElse: () {
              final none = BetterPlayerSubtitlesSource(
                  type: BetterPlayerSubtitlesSourceType.none);
              sources.add(none);
              return none;
            },
          )
        : sources[decision.pick!.id! as int];
    final shown = controller.betterPlayerSubtitlesSource;
    if (identical(shown, target) ||
        (target.type == BetterPlayerSubtitlesSourceType.none &&
            (shown == null ||
                shown.type == BetterPlayerSubtitlesSourceType.none))) {
      _applied = target;
      return decision;
    }
    try {
      _applied = target.type == BetterPlayerSubtitlesSourceType.none
          ? target
          : await controller.selectSubtitlesSource(target);
      if (target.type == BetterPlayerSubtitlesSourceType.none) {
        await controller.setupSubtitleSource(target, sourceInitialize: true);
      }
    } catch (e) {
      debugPrint('[Language] subtitles: $e');
    }
    return decision;
  }

  /// Re-applies if the player switched subtitles on its own (late HLS
  /// track discovery) and the user hasn't chosen.
  Future<void> recheck(BetterPlayerController controller) async {
    if (userChose) return;
    if (_applied != null &&
        identical(controller.betterPlayerSubtitlesSource, _applied)) {
      return;
    }
    await applySoon(controller);
  }
}
