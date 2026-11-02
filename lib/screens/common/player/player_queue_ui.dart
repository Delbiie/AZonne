import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../../catalog/play_queue.dart';
import '../../../design/app_tokens.dart';
import '../../../l10n/tx.dart';
import '../../../mobile/widgets/media_art.dart';
import 'player_sheet_ui.dart';

/// The playlist's "Up next" list from the player: drag to reorder, swipe or
/// × to take a title out, tap to play it now.
Future<void> showUpNextQueueSheet(
  BuildContext context, {
  required void Function(int upNextIndex) onPlayNow,
  PlayQueue? queue,
}) {
  final q = queue ?? PlayQueue.instance;
  return showPlayerSheet<void>(
    context: context,
    useRootNavigator: true,
    builder: (sheetContext) => UpNextQueuePanel(
      queue: q,
      onPlayNow: (i) {
        Navigator.of(sheetContext).pop();
        onPlayNow(i);
      },
    ),
  );
}

class UpNextQueuePanel extends StatelessWidget {
  const UpNextQueuePanel(
      {required this.queue, required this.onPlayNow, super.key});

  final PlayQueue queue;
  final void Function(int upNextIndex) onPlayNow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: queue,
      builder: (context, _) {
        final items = queue.upNext;
        final current = queue.current;
        return ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .75),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 4),
                child: Text(tx('Up next'),
                    style: theme.textTheme.titleLarge
                        ?.copyWith(fontFamily: AppType.bold)),
              ),
              if (queue.name != null || current != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Text(
                    <String>[
                      if (queue.name case final n?) n,
                      if (current != null)
                        tx('Now: {0}', <Object?>[current.title]),
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              if (items.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(tx('Nothing else is queued.'),
                      textAlign: TextAlign.center),
                )
              else
                Flexible(
                  child: ReorderableListView.builder(
                    shrinkWrap: true,
                    buildDefaultDragHandles: false,
                    padding: const EdgeInsets.only(bottom: 16),
                    itemCount: items.length,
                    onReorder: queue.move,
                    itemBuilder: (context, i) {
                      final e = items[i];
                      return Dismissible(
                        key: ValueKey<String>('q-${e.key}'),
                        direction: DismissDirection.endToStart,
                        onDismissed: (_) => queue.remove(i),
                        background: Container(
                          alignment: AlignmentDirectional.centerEnd,
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          color: theme.colorScheme.error.withValues(alpha: .8),
                          child: Icon(PhosphorIcons.trash(),
                              color: Colors.white),
                        ),
                        child: ListTile(
                          key: ValueKey<String>('qt-${e.key}'),
                          onTap: () => onPlayNow(i),
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(4),
                            child: SizedBox(
                              width: 40,
                              height: 60,
                              child: MediaArt(
                                item: e.item,
                                path: e.item.posterPath ?? e.item.backdropPath,
                                width: 40,
                              ),
                            ),
                          ),
                          title: Text(e.title,
                              maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: i == 0 ? Text(tx('Plays next')) : null,
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              IconButton(
                                tooltip: tx('Remove from queue'),
                                icon: Icon(PhosphorIcons.x()),
                                onPressed: () => queue.remove(i),
                              ),
                              ReorderableDragStartListener(
                                index: i,
                                child: Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Icon(PhosphorIcons.dotsSixVertical()),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// At the end of a queued title: what plays next, with a countdown.
class UpNextQueueCard extends StatelessWidget {
  const UpNextQueueCard({
    required this.entry,
    required this.countdown,
    required this.total,
    required this.onPlay,
    required this.onCancel,
    this.liftedBy = 0,
    super.key,
  });

  final QueueEntry entry;
  final int countdown;
  final int total;
  final VoidCallback onPlay;
  final VoidCallback onCancel;
  final double liftedBy;

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return PlayerTheme(
      onVideo: true,
      child: Align(
        alignment: AlignmentDirectional.bottomEnd,
        child: Padding(
          padding: EdgeInsetsDirectional.only(
              end: 24 + pad.right, bottom: 24 + pad.bottom + liftedBy),
          child: Material(
            color: const Color(0xE6141414),
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              width: 320,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: <Widget>[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: SizedBox(
                        width: 54,
                        height: 80,
                        child: MediaArt(
                          item: entry.item,
                          path: entry.item.posterPath ??
                              entry.item.backdropPath,
                          width: 54,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(tx('Up next in {0}', <Object?>[countdown]),
                              style: const TextStyle(
                                  color: Colors.white70, fontSize: 12)),
                          const SizedBox(height: 2),
                          Text(entry.title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w600)),
                          const SizedBox(height: 6),
                          LinearProgressIndicator(
                            value: total == 0 ? 0 : 1 - countdown / total,
                            minHeight: 2,
                            color: Colors.white,
                            backgroundColor: Colors.white24,
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: <Widget>[
                              FilledButton(
                                key: const ValueKey<String>('queue-play-now'),
                                style: FilledButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: Colors.black,
                                  visualDensity: VisualDensity.compact,
                                ),
                                onPressed: onPlay,
                                child: Text(tx('Play now')),
                              ),
                              const SizedBox(width: 8),
                              TextButton(
                                style: TextButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    visualDensity: VisualDensity.compact),
                                onPressed: onCancel,
                                child: Text(tx('Cancel')),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
