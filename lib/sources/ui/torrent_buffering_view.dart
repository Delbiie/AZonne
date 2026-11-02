import 'package:flutter/material.dart';
import '../../l10n/tx.dart';

import '../../torrent/torrent_session.dart';
import '../../torrent/warmup.dart';
import '../stream_quality.dart';

import '../../l10n/number_format.dart';

String formatSpeed(double bytesPerSecond) {
  if (bytesPerSecond < 1024) return '${bytesPerSecond.round()} B/s';
  if (bytesPerSecond < 1024 * 1024) {
    return tx('{0} KB/s', [(bytesPerSecond / 1024).toLocalFixed(0)]);
  }
  return tx('{0} MB/s', [(bytesPerSecond / 1024 / 1024).toLocalFixed(1)]);
}

/// 4.7.5: "about 25 s" / "about 3 min" (null: no estimate yet).
String formatWait(double? seconds) {
  if (seconds == null || seconds.isNaN) return '';
  if (seconds.isInfinite) return tx('waiting for data');
  final s = seconds.ceil();
  if (s < 90) return tx('about {0} s', [s]);
  return tx('about {0} min', [(s / 60).ceil()]);
}

/// Seconds left to the required prebuffer at the live median rate.
double? waitSecondsOf(TorrentProgress p) {
  final plan = p.plan;
  if (plan == null) return null;
  final left = (plan.requiredBytes - p.shown).clamp(0, plan.requiredBytes);
  if (left == 0) return 0;
  final rate = p.rate > 0 ? p.rate : plan.rate;
  return rate > 0 ? left / rate : double.infinity;
}

/// Full-screen wait while a torrent connects and buffers: peers, speed
/// and how much of the start is in.
class TorrentBufferingView extends StatelessWidget {
  const TorrentBufferingView({
    required this.progress,
    required this.title,
    this.sourceLabel,
    this.onCancel,
    this.onSkip,
    this.notice,
    super.key,
  });

  /// 4.7.0: e.g. "Source too slow – checking the next one".
  final String? notice;

  final TorrentProgress progress;
  final String title;
  final String? sourceLabel;
  final VoidCallback? onCancel;

  /// "Try another source".
  final VoidCallback? onSkip;

  @override
  Widget build(BuildContext context) {
    final st = progress.status;
    // 4.7.5: % of the prebuffer the formula needs (else the engine's own).
    final plan = progress.plan;
    final pct = (progress.fraction ?? (st?.bufferPercent ?? 0) / 100.0)
        .clamp(0.0, 1.0)
        .toDouble();
    final wait = waitSecondsOf(progress);
    final speed = (st?.downSpeed ?? 0) > 0 ? st!.downSpeed : progress.rate;
    final phase = switch (progress.phase) {
      TorrentPhase.connecting => tx('Starting the torrent engine…'),
      TorrentPhase.metadata => tx('Finding peers and the torrent\'s details…'),
      // 4.7.5 W: still warming up, never "too slow" while waiting.
      TorrentPhase.checking => switch (progress.warmup) {
          WarmupStage.findingPeers => tx('Finding peers… {0} peers, {1} s',
              [st?.peers ?? 0, progress.waited.inSeconds]),
          WarmupStage.gainingSpeed => tx('Gaining speed… {0} peers, {1}, {2} s',
              [st?.peers ?? 0, formatSpeed(speed), progress.waited.inSeconds]),
          null => tx('Checking source… {0} peers, {1}',
              [st?.peers ?? 0, formatSpeed(speed)]),
        },
      TorrentPhase.buffering => plan == null
          ? tx('Buffering {0}%', [(pct * 100).toLocalFixed(0)])
          : tx('Buffering {0}% of {1} needed',
              [(pct * 100).toLocalFixed(0), formatBytes(plan.requiredBytes)]),
      TorrentPhase.ready => tx('Starting playback…'),
      TorrentPhase.stalled => progress.message ?? tx('Stalled.'),
      TorrentPhase.failed => progress.message ?? tx('Failed.'),
      TorrentPhase.stopped => tx('Stopped.'),
    };
    const white = Colors.white;
    final muted = Colors.white.withValues(alpha: .7);
    return Material(
      color: Colors.black,
      child: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  const Icon(Icons.hub_outlined, color: white, size: 40),
                  const SizedBox(height: 16),
                  Text(title,
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: white,
                          fontSize: 20,
                          fontWeight: FontWeight.w600)),
                  if (sourceLabel != null) ...<Widget>[
                    const SizedBox(height: 6),
                    Text(sourceLabel!,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: muted, fontSize: 13)),
                  ],
                  const SizedBox(height: 24),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      key: const ValueKey<String>('torrent-buffer-bar'),
                      semanticsLabel: tx('Buffer'),
                      semanticsValue: '${(pct * 100).toLocalFixed(0)} %',
                      minHeight: 6,
                      value: progress.phase == TorrentPhase.buffering ||
                              progress.phase == TorrentPhase.ready
                          ? pct
                          : null,
                      backgroundColor: Colors.white24,
                      color: white,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(phase,
                      key: const ValueKey<String>('torrent-phase'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: white, fontSize: 15)),
                  if (notice != null) ...<Widget>[
                    const SizedBox(height: 8),
                    Text(notice!,
                        key: const ValueKey<String>('torrent-notice'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: muted, fontSize: 13)),
                  ],
                  const SizedBox(height: 16),
                  Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 18,
                    runSpacing: 8,
                    children: <Widget>[
                      _Stat(
                          Icons.people_alt_outlined,
                          tx('{0} peers{1}', [
                            st?.peers ?? 0,
                            (st?.seeds ?? 0) > 0
                                ? tx(' · {0} seeds', [st!.seeds])
                                : ''
                          ])),
                      _Stat(Icons.south_rounded, formatSpeed(speed)),
                      if (wait != null &&
                          wait > 0 &&
                          progress.phase == TorrentPhase.buffering)
                        _Stat(Icons.schedule_rounded, formatWait(wait),
                            key: const ValueKey<String>('torrent-eta')),
                      if ((st?.fileSize ?? 0) > 0)
                        _Stat(Icons.movie_outlined, formatBytes(st!.fileSize)),
                    ],
                  ),
                  if ((st?.file ?? '').isNotEmpty) ...<Widget>[
                    const SizedBox(height: 10),
                    Text(st!.file,
                        textAlign: TextAlign.center,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: muted, fontSize: 12)),
                  ],
                  const SizedBox(height: 28),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      if (onCancel != null)
                        TextButton(
                          onPressed: onCancel,
                          style: TextButton.styleFrom(foregroundColor: white),
                          child: Text(tx('Cancel')),
                        ),
                      if (onSkip != null) ...<Widget>[
                        const SizedBox(width: 12),
                        OutlinedButton(
                          onPressed: onSkip,
                          style: OutlinedButton.styleFrom(
                              foregroundColor: white,
                              side: const BorderSide(color: Colors.white54)),
                          child: Text(tx('Try another source')),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.icon, this.text, {super.key});
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, color: Colors.white70, size: 18),
          const SizedBox(width: 6),
          Text(text, style: const TextStyle(color: Colors.white, fontSize: 14)),
        ],
      );
}

/// The small live line over the player while a torrent plays.
class TorrentStatsChip extends StatelessWidget {
  const TorrentStatsChip({required this.progress, super.key});
  final Stream<TorrentProgress> progress;

  @override
  Widget build(BuildContext context) => StreamBuilder<TorrentProgress>(
        stream: progress,
        builder: (context, snap) {
          final st = snap.data?.status;
          if (st == null) return const SizedBox.shrink();
          return DecoratedBox(
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: .55),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Text(
                tx('⇣ {0} · {1} peers · {2}%', [
                  formatSpeed(st.downSpeed),
                  st.peers,
                  (st.progress * 100).toLocalFixed(0)
                ]),
                style: const TextStyle(color: Colors.white, fontSize: 12),
              ),
            ),
          );
        },
      );
}
