import '../torrent_health.dart';
import '../../desktop/platform.dart';
import '../../desktop/experience/desktop_experience.dart';
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../../design/design_sheets.dart';
import '../../l10n/tx.dart';

import '../../design/app_design.dart';
import '../../design/app_tokens.dart';
import '../../ratings/rating_strip.dart' show RatingLook;
import '../audio_evidence.dart';
import '../bitrate.dart';
import '../source_candidate.dart';
import '../source_list.dart'
    show languageFlagAsset, languageLabel, neutralFlagAsset;
import '../source_ranking.dart';
import '../stream_quality.dart';

/// Badge colours by meaning.
enum BadgeTone { plain, accent, gold, torrent, debrid, usenet, muted }

/// One small label on a source row, drawn in the active design's style
/// (the same looks as the rating strip).
class SourceBadge extends StatelessWidget {
  const SourceBadge(this.text,
      {this.tone = BadgeTone.plain, this.big = false, super.key});
  final String text;
  final BadgeTone tone;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final look = RatingLook.of(AppDesign.of(context));
    final scheme = Theme.of(context).colorScheme;
    final accent = switch (look) {
      RatingLook.netflix => const Color(0xFFE50914),
      RatingLook.prime => const Color(0xFF1A98FF),
      RatingLook.apple => const Color(0xFFF2F2F7),
      RatingLook.disney => const Color(0xFF3D7BFF),
      RatingLook.classic => scheme.primary,
    };
    final fg = switch (tone) {
      BadgeTone.accent => look == RatingLook.apple
          ? const Color(0xFF000000)
          : const Color(0xFFFFFFFF),
      BadgeTone.gold => const Color(0xFF1A1300),
      BadgeTone.muted => const Color(0xB3FFFFFF),
      _ => const Color(0xFFFFFFFF),
    };
    final bg = switch (tone) {
      BadgeTone.accent => accent,
      BadgeTone.gold => const Color(0xFFE8C252),
      BadgeTone.torrent => const Color(0xFF2E7D57),
      BadgeTone.debrid => const Color(0xFF8A5CF6),
      BadgeTone.usenet => const Color(0xFF0EA5E9),
      BadgeTone.muted => const Color(0x1FFFFFFF),
      BadgeTone.plain => switch (look) {
          RatingLook.prime => const Color(0xFF232F3E),
          RatingLook.disney => const Color(0xFF16204A),
          RatingLook.apple => const Color(0x33FFFFFF),
          RatingLook.netflix => const Color(0xFF2B2B2B),
          RatingLook.classic => const Color(0x29FFFFFF),
        },
    };
    final radius = switch (look) {
      RatingLook.apple => 999.0,
      RatingLook.netflix => 2.0,
      RatingLook.prime => 3.0,
      RatingLook.disney => 5.0,
      RatingLook.classic => 6.0,
    };
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    final size = tv ? (big ? 19.0 : 16.0) : (big ? 13.0 : 10.5);
    return Container(
      padding: EdgeInsets.symmetric(
          horizontal: big ? 8 : 6, vertical: big ? 5 : 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(radius),
        border: look == RatingLook.disney && tone == BadgeTone.plain
            ? Border.all(color: const Color(0x55E6EAF5), width: .7)
            : null,
      ),
      child: Text(
        text,
        maxLines: 1,
        style: TextStyle(
          fontFamily: AppType.bold,
          fontSize: size,
          height: 1.15,
          letterSpacing: look == RatingLook.apple ? .3 : .2,
          color: fg,
        ),
      ),
    );
  }
}

bool _isTorBox(String? service) {
  final s = service?.trim().toLowerCase();
  return s == 'tb' || s == 'torbox';
}

/// The badges for a candidate, best-first.
List<SourceBadge> badgesFor(SourceCandidate c) {
  final q = c.quality;
  return <SourceBadge>[
    if (q.dolbyVision) SourceBadge(tx('DV'), tone: BadgeTone.gold),
    if (q.hdr10Plus)
      SourceBadge(tx('HDR10+'), tone: BadgeTone.gold)
    else if (q.hdr)
      SourceBadge(tx('HDR'), tone: BadgeTone.gold),
    if (q.codec != VideoCodec.unknown) SourceBadge(codecLabel(q.codec)),
    if (q.tenBit && !q.anyHdr) const SourceBadge('10-bit'),
    if (q.audio != null) SourceBadge(q.audio!),
    if (q.multiAudio) SourceBadge(tx('Multi')),
    if (q.source.label.isNotEmpty)
      SourceBadge(q.source.label,
          tone: q.source.isTheatrical ? BadgeTone.muted : BadgeTone.plain),
    if (q.threeD) const SourceBadge('3D'),
    switch (c.sourceType) {
      SourceType.usenet => SourceBadge(
          _isTorBox(q.debridService) || c.nativeDebridProvider == 'torbox'
              ? 'TB Usenet'
              : 'Usenet',
          tone: BadgeTone.usenet),
      SourceType.torrent => SourceBadge(tx('Torrent'), tone: BadgeTone.torrent),
      SourceType.debrid => SourceBadge(
          q.debrid == DebridCache.cached
              ? (_isTorBox(q.debridService)
                  ? 'TorBox ⚡'
                  : '⚡ ${q.debridService ?? 'Cached'}')
              : (q.debridService ?? tx('Debrid')),
          tone: BadgeTone.debrid),
      SourceType.direct => SourceBadge(
          c.origin == CandidateOrigin.builtIn ? tx('Server') : tx('Direct'),
          tone: BadgeTone.muted),
    },
  ];
}

/// A row in the source list.
class SourceTile extends StatelessWidget {
  const SourceTile({
    required this.ranked,
    required this.onTap,
    this.highlight = false,
    this.runtime,
    this.fits,
    super.key,
  });

  final RankedCandidate ranked;
  final VoidCallback onTap;
  final bool highlight;
  final Duration? runtime;

  /// Whether it should play without buffering (null: unknown).
  final bool? fits;

  @override
  Widget build(BuildContext context) {
    final c = ranked.candidate;
    final q = c.quality;
    final theme = Theme.of(context);
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    final bodyStyle =
        theme.textTheme.bodySmall?.copyWith(fontSize: tv ? 18 : null);
    final muted = theme.textTheme.bodySmall?.color ?? const Color(0xB3FFFFFF);
    final res = q.resolutionLabel.isNotEmpty
        ? q.resolutionLabel
        : c.adaptive
            ? tx('Auto')
            : tx('SD');
    final rate = estimateBitrate(c, runtime: runtime);
    final facts = <String>[
      if (q.sizeBytes != null) formatBytes(q.sizeBytes!),
      rate.label,
      if (c.isTorrent && q.seeders != null)
        tx('{0} seed{1}', [q.seeders, q.seeders == 1 ? '' : 's']),
    ].join('  ·  ');
    final why = demotionText(ranked.demotion);
    final health = c.isTorrent ? TorrentHealthBook.instance.of(c.id) : null;
    final detail = c.detail.split('\n').first;
    final look = SheetLook.of(context);
    // The pick: a tick before it (Netflix, Prime Video, Disney+), a
    // checkmark after it (iOS), a tint in the classic look.
    final tick = SizedBox(
      width: tv ? 30 : 22,
      child: highlight
          ? Icon(Icons.check_rounded,
              key: const ValueKey<String>('cand-tick'),
              size: tv ? 28 : 20,
              color: look.accent)
          : null,
    );
    final showTick = look.kind != DesignKind.classic;
    return Material(
      key: ValueKey<String>('cand-${c.id}'),
      color: highlight ? look.selectedFill : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
              showTick && look.tickLeading ? 10 : 16,
              tv ? 18 : 10,
              16,
              tv ? 18 : 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (showTick && look.tickLeading) ...<Widget>[
                tick,
                const SizedBox(width: 6)
              ],
              SizedBox(
                width: tv ? 88 : 58,
                child: Column(children: <Widget>[
                  SourceBadge(res,
                      big: true,
                      tone: (q.height ?? 0) >= 2160
                          ? BadgeTone.accent
                          : BadgeTone.plain),
                  if (fits == false)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Icon(Icons.speed_rounded,
                          size: 16,
                          color: muted,
                          semanticLabel: tx('May buffer on this connection')),
                    ),
                ]),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Wrap(spacing: 4, runSpacing: 4, children: badgesFor(c)),
                    const SizedBox(height: 6),
                    Row(children: <Widget>[
                      AudioLanguageFlags(
                          // 4.7.5 L1: the real tracks once it has played.
                          languages: (AudioEvidence.instance.ofCandidate(c) ??
                                  q.languages)
                              .toList(),
                          multiAudio: q.multiAudio,
                          size: tv ? 22 : 14,
                          key: ValueKey<String>('audio-flags-${c.id}')),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          facts,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: bodyStyle?.copyWith(
                              color: theme.colorScheme.onSurface),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 2),
                    Text(
                      <String>[
                        c.originName,
                        if (detail.isNotEmpty && detail != c.originName) detail,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: bodyStyle,
                    ),
                    if (health != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: TorrentHealthBadge(health),
                      ),
                    if (why.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(why,
                            style: bodyStyle?.copyWith(
                                color: theme.colorScheme.tertiary)),
                      ),
                  ],
                ),
              ),
              if (showTick && !look.tickLeading) ...<Widget>[
                const SizedBox(width: 8),
                tick
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Why a candidate is not auto-picked, in words.
String demotionText(Demotion d) => switch (d) {
      Demotion.none => '',
      Demotion.hdrNotShown => tx('HDR shown as SDR on this screen'),
      Demotion.aboveCap => tx('Above your quality limit'),
      Demotion.fewSeeders => tx('Too few seeders'),
      Demotion.uncachedDebrid => tx('Not cached by the debrid service'),
      Demotion.theatrical => tx('Cinema recording (CAM/TS)'),
      Demotion.cannotDecode => tx('This device cannot decode it'),
      Demotion.torrentsOff => tx('Torrents are off on this network'),
      Demotion.typeOff => tx('This kind of link is off in Settings'),
      Demotion.manualOnly => tx('Not used for auto-play (your choice)'),
      Demotion.wrongEpisode => tx('Wrong episode or season'),
      Demotion.unplayable => tx('Cannot play in the app'),
    };

/// 4.7.0 item T: the pre-flight result on a torrent's row ("Fast · 4.2
/// MB/s · 31 peers" / "Slow").
class TorrentHealthBadge extends StatelessWidget {
  const TorrentHealthBadge(this.health, {super.key});
  final TorrentHealth health;

  @override
  Widget build(BuildContext context) {
    final ok = health.healthy;
    final color = ok ? const Color(0xFF2E9E5B) : const Color(0xFFD08A1E);
    final label = tx(ok ? 'Fast · {0} · {1} peers' : 'Slow · {0} · {1} peers', [
      health.bytesPerSecond >= double.maxFinite / 2
          ? tx('cached')
          : health.speedLabel,
      health.peers
    ]);
    return Row(
      key: ValueKey<String>(ok ? 'health-fast' : 'health-slow'),
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(ok ? Icons.bolt_rounded : Icons.speed_rounded,
            size: 14, color: color),
        const SizedBox(width: 4),
        Flexible(
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: color, fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }
}

/// 4.7.5: a source's audio languages as round flags (bundled SVGs, so
/// Windows, which draws flag emoji as two letters, shows them too). A
/// language with no flag, or a stream with no language named, gets the
/// neutral marker. Each flag has the language's name as its tooltip, and
/// the row reads as "Audio: German, English" to screen readers.
class AudioLanguageFlags extends StatelessWidget {
  const AudioLanguageFlags({
    required this.languages,
    this.multiAudio = false,
    this.size = 16,
    this.max = 4,
    super.key,
  });

  final List<String> languages;
  final bool multiAudio;
  final double size;
  final int max;

  @override
  Widget build(BuildContext context) {
    final shown = languages.take(max).toList();
    final names = shown.map(languageLabel).toList();
    final String label;
    if (shown.isEmpty) {
      label = multiAudio
          ? tx('Several audio languages, not named')
          : tx('Audio language unknown');
    } else {
      label = tx('Audio: {0}', [names.join(', ')]);
    }
    Widget flag(String? asset, String tip, String key) => Tooltip(
          message: tip,
          child: Padding(
            padding: const EdgeInsetsDirectional.only(end: 3),
            child: SvgPicture.asset(asset ?? neutralFlagAsset,
                key: ValueKey<String>(key),
                width: size,
                height: size,
                excludeFromSemantics: true),
          ),
        );
    return Semantics(
      label: label,
      container: true,
      child: ExcludeSemantics(
        child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
          if (shown.isEmpty) flag(null, label, 'flag-und'),
          for (var i = 0; i < shown.length; i++)
            flag(
                languageFlagAsset(shown[i]),
                names[i],
                languageFlagAsset(shown[i]) == null
                    ? 'flag-und-${shown[i]}'
                    : 'flag-${shown[i]}'),
          if (languages.length > max)
            Text('+${languages.length - max}',
                style: Theme.of(context).textTheme.labelSmall),
        ]),
      ),
    );
  }
}
