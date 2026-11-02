import 'package:flutter/material.dart';
import '../../l10n/tx.dart';

import '../../addons/addon_runtime.dart';
import '../../addons/addon_store.dart';
import '../playback_prefs.dart';
import '../../mobile/widgets/page_kit.dart';

/// One source the user can include or leave out.
class SelectableSource {
  const SelectableSource(this.key, this.name, {this.installed = true});

  /// `builtin:<code>` or `addon:<id>`.
  final String key;
  final String name;

  /// Still installed (add-ons) or seen recently (built-in servers).
  final bool installed;

  bool get isAddon => key.startsWith('addon:');
}

/// Built-in servers seen so far and every enabled stream add-on, add-ons
/// first in load order, then servers by name.
List<SelectableSource> selectableSources(PlaybackPrefs p, AddonStore store) {
  final out = <SelectableSource>[];
  final keys = <String>{};
  for (final a in store.enabledStremio) {
    final serves = a.stremio!.resources.any((r) => r.name == 'stream');
    if (!serves) continue;
    final key = 'addon:${a.id}';
    if (keys.add(key)) out.add(SelectableSource(key, a.name));
  }
  final builtIns = p.seenSources.entries
      .where((e) => e.key.startsWith('builtin:') && keys.add(e.key))
      .map((e) => SelectableSource(e.key, e.value))
      .toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  out.addAll(builtIns);
  return out;
}

/// Settings › Sources & torrents › Sources to search: per source, whether
/// it is asked at all and whether it may be auto-played.
class SourceSelectionScreen extends StatefulWidget {
  const SourceSelectionScreen({this.prefs, this.store, super.key});
  final PlaybackPrefs? prefs;
  final AddonStore? store;

  @override
  State<SourceSelectionScreen> createState() => _SourceSelectionScreenState();
}

class _SourceSelectionScreenState extends State<SourceSelectionScreen> {
  PlaybackPrefs get p => widget.prefs ?? PlaybackPrefs.instance;
  AddonStore get store => widget.store ?? addonStore;

  Future<void> _search(String key, bool on) => p.update((p) {
        on ? p.searchOff.remove(key) : p.searchOff.add(key);
      });

  Future<void> _auto(String key, bool on) => p.update((p) {
        on ? p.autoPlayOff.remove(key) : p.autoPlayOff.add(key);
      });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: PageAppBar(title: tx('Sources to search')),
      body: ListenableBuilder(
        listenable: Listenable.merge(<Listenable>[p, store]),
        builder: (context, _) {
          final sources = selectableSources(p, store);
          if (sources.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                    tx('Sources appear here after the first search, and when you install stream add-ons.'),
                    textAlign: TextAlign.center),
              ),
            );
          }
          final searched = sources.where((s) => p.searches(s.key)).length;
          final auto = sources
              .where((s) => p.searches(s.key) && p.autoPlays(s.key))
              .length;
          return ListView(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Text(
                    tx('Search: asked when you press Play. Auto-play: may be picked without asking; off keeps it in the list for you to choose. {0} of {1} searched, {2} used for auto-play.',
                        [searched, sources.length, auto]),
                    style: theme.textTheme.bodySmall),
              ),
              for (final s in sources)
                _SourceRow(
                  key: ValueKey<String>('src-${s.key}'),
                  source: s,
                  search: p.searches(s.key),
                  auto: p.autoPlays(s.key),
                  onSearch: (v) => _search(s.key, v),
                  onAuto: (v) => _auto(s.key, v),
                ),
              const SizedBox(height: 32),
            ],
          );
        },
      ),
    );
  }
}

class _SourceRow extends StatelessWidget {
  const _SourceRow({
    required this.source,
    required this.search,
    required this.auto,
    required this.onSearch,
    required this.onAuto,
    super.key,
  });

  final SelectableSource source;
  final bool search;
  final bool auto;
  final ValueChanged<bool> onSearch;
  final ValueChanged<bool> onAuto;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.labelSmall;
    Widget labelled(String label, Widget child) => Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(label, style: muted),
            SizedBox(height: 40, child: FittedBox(child: child)),
          ],
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(source.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyLarge),
                Text(
                    source.isAddon
                        ? tx('Stream add-on')
                        : tx('Built-in server'),
                    style: theme.textTheme.bodySmall),
              ],
            ),
          ),
          labelled(
            tx('Search'),
            Switch(
              key: ValueKey<String>('search-${source.key}'),
              value: search,
              onChanged: onSearch,
            ),
          ),
          const SizedBox(width: 8),
          labelled(
            tx('Auto-play'),
            Switch(
              key: ValueKey<String>('auto-${source.key}'),
              value: search && auto,
              onChanged: search ? onAuto : null,
            ),
          ),
        ],
      ),
    );
  }
}
