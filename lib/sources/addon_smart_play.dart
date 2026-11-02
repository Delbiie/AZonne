import 'dart:async';
import '../l10n/tx.dart';

import 'package:flutter/material.dart';

import '../addons/addon_aggregate.dart';
import '../addons/addon_resume.dart';
import '../addons/addon_runtime.dart';
import '../addons/stremio_models.dart';
import '../addons/ui/addon_player_screen.dart';
import 'playback_prefs.dart';
import 'smart_play.dart';
import 'smart_playback_host.dart';
import 'source_candidate.dart';
import 'source_ranking.dart';
import 'ui/source_chooser.dart';
import '../design/toast.dart';

String _resumeKeyOf(StremioStream s, String type, List<String> ids) =>
    AddonResume.keyFor(type, ids,
        s.infoHash != null ? 'bt:${s.infoHash}:${s.fileIdx ?? -1}' : s.url!);

/// 4.7.5 G: the saved spot of [c], so a torrent prebuffers from there.
Duration? _savedStart(SourceCandidate? c, String type, List<String> ids) {
  final s = c?.stream;
  if (s == null || (s.infoHash == null && s.url == null)) return null;
  return addonResume.startAt(_resumeKeyOf(s, type, ids));
}

Widget _addonPlayer(
  PlayerLaunch launch, {
  required String type,
  required List<String> ids,
  required String title,
  String? subtitle,
  List<StremioSubtitle> subtitles = const <StremioSubtitle>[],
}) {
  final s = launch.candidate.stream!;
  return AddonPlayerScreen(
    stream: s,
    urlOverride: launch.url,
    startAt: launch.resumeAt,
    title: title,
    subtitle: subtitle,
    subtitles: pickSubtitles(<StremioSubtitle>[...s.subtitles, ...subtitles]),
    resumeKey: _resumeKeyOf(s, type, ids),
  );
}

/// Plays one stream the user picked from an add-on list. Torrents go
/// through the on-device engine (buffering screen, then the player).
Future<void> playAddonStream(
  BuildContext context,
  StremioStream stream, {
  required String type,
  required List<String> ids,
  required String title,
  String? subtitle,
  List<StremioSubtitle> subtitles = const <StremioSubtitle>[],
  List<StremioStream> others = const <StremioStream>[],
}) async {
  final prefs = PlaybackPrefs.instance;
  await prefs.ensureLoaded();
  final ranking = await currentRankingPrefs(prefs);
  final chosen = SourceCandidate.addon(stream);
  // The rest of the list (ranked) is only used if the pick fails and the
  // user asks for another.
  final rest = rankCandidates(<SourceCandidate>[
    for (final o in others)
      if (o != stream) SourceCandidate.addon(o)
  ], ranking);
  final choice = SourceChoice(
    RankedCandidate(chosen, Demotion.none, effectiveHeight(chosen)),
    <RankedCandidate>[
      RankedCandidate(chosen, Demotion.none, effectiveHeight(chosen)),
      ...rest.map((r) =>
          RankedCandidate(r.candidate, Demotion.unplayable, r.effectiveHeight)),
    ],
    prefs: ranking,
  );
  if (!context.mounted) return;
  await Navigator.of(context).push<void>(MaterialPageRoute<void>(
    builder: (_) => SmartPlaybackHost(
      choice: choice,
      title: title,
      prefs: prefs,
      startAt: _savedStart(chosen, type, ids),
      builder: (context, launch) => _addonPlayer(launch,
          type: type,
          ids: ids,
          title: title,
          subtitle: subtitle,
          subtitles: subtitles),
    ),
  ));
}

/// "Play" on an add-on title page: every stream add-on asked at once,
/// ranked, auto-played after the countdown, with fallback.
Future<void> smartPlayAddonTitle(
  BuildContext context, {
  required String type,
  required List<String> ids,
  required String title,
  String? subtitle,
  VoidCallback? onNoStream,
}) async {
  // With no add-ons a file on this PC still plays (4.8.0): smartPick
  // finds it first.
  if (addonStore.enabledStremio.isEmpty) {
    final local = await localCandidateFor(type: type, knownIds: ids);
    if (!context.mounted) return;
    if (local == null) {
      if (onNoStream != null) return onNoStream();
      showToast(context,
          tx('No add-ons installed. Add some in Add-ons.'));
      return;
    }
  }
  final outcome = await smartPick(
    context,
    title: title,
    stremioType: type,
    ids: Future<List<String>>.value(ids),
    knownIds: ids,
    tmdbId: null,
    providers: const [],
    loadProvider: (_) => throw UnsupportedError(tx('no built-in providers')),
    store: addonStore,
    openImmediately: true,
  );
  if (!context.mounted || outcome == null) return;
  if (outcome.choice.chosen == null) {
    if (onNoStream != null) return onNoStream();
    showToast(
        context, tx('None of your add-ons has a playable stream for this.'));
    return;
  }
  final subs = await outcome.subtitles.timeout(const Duration(seconds: 4),
      onTimeout: () => const <StremioSubtitle>[]);
  if (!context.mounted) return;
  await Navigator.of(context).push<void>(MaterialPageRoute<void>(
    builder: (_) => SmartPlaybackHost(
      choice: outcome.choice,
      title: title,
      startAt: _savedStart(outcome.choice.chosen?.candidate, type, ids),
      builder: (context, launch) => _addonPlayer(launch,
          type: type,
          ids: ids,
          title: title,
          subtitle: subtitle,
          subtitles: subs),
    ),
  ));
}
