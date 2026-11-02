import '../../desktop/experience/adaptive_sheet.dart';
import '../../desktop/platform.dart';
import '../../desktop/experience/desktop_experience.dart';
import '../addon_resume.dart';
import '../../l10n/tx.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../addon_aggregate.dart';
import '../addon_runtime.dart';
import '../stremio_models.dart';
import 'addon_player_screen.dart';
import '../../sources/addon_smart_play.dart';
import 'package:flixquest/perf/settled_future.dart';
import '../../design/toast.dart';

/// The stream picker: every stream add-on asked in parallel, results grouped
/// by add-on in load order; subtitle add-ons asked alongside.
Future<void> showAddonStreams(
  BuildContext context, {
  required String type,
  required List<String> ids,
  required String title,
  String? subtitle,
}) {
  if (addonStore.enabledStremio.isEmpty) {
    showToast(context, tx('No add-ons installed. Add some in Add-ons.'));
    return Future<void>.value();
  }
  return showAdaptiveSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: AppPalette.of(context).surface,
    builder: (_) => AdaptiveSheetBody(
      expand: false,
      initialChildSize: .7,
      maxChildSize: .95,
      builder: (context, scroll) => AddonStreamList(
        type: type,
        ids: ids,
        title: title,
        subtitle: subtitle,
        scroll: scroll,
      ),
    ),
  );
}

IconData _iconFor(StreamKind kind) => switch (kind) {
      StreamKind.http => Icons.play_circle_outline_rounded,
      StreamKind.torrent => Icons.hub_outlined,
      StreamKind.youtube => Icons.smart_display_outlined,
      StreamKind.external => Icons.open_in_new_rounded,
      StreamKind.unknown => Icons.help_outline_rounded,
    };

String _kindLabel(StreamKind kind) => switch (kind) {
      StreamKind.http => tx('Play'),
      StreamKind.torrent => tx('Torrent · streams in the app'),
      StreamKind.youtube => 'YouTube',
      StreamKind.external => tx('Opens externally'),
      StreamKind.unknown => '',
    };

/// Hands a non-playable stream to whatever app takes it; copies it when
/// nothing does.
Future<void> openStreamExternally(BuildContext context, StremioStream s) async {
  final target = s.externalTarget;
  final messenger = ScaffoldMessenger.of(context);
  if (target == null) {
    messenger.showSnackBar(SnackBar(content: Text(tx('Nothing to open.'))));
    return;
  }
  var opened = false;
  try {
    opened = await launchUrl(Uri.parse(target),
        mode: LaunchMode.externalApplication);
  } catch (_) {
    opened = false;
  }
  if (!opened) {
    await Clipboard.setData(ClipboardData(text: target));
    messenger.showSnackBar(SnackBar(
      content: Text(s.kind == StreamKind.torrent
          ? tx('No torrent app found. Magnet link copied.')
          : tx('No app could open it. Link copied.')),
    ));
  }
}

class AddonStreamList extends StatefulWidget {
  const AddonStreamList({
    required this.type,
    required this.ids,
    required this.title,
    this.subtitle,
    this.scroll,
    super.key,
  });

  final String type;
  final List<String> ids;
  final String title;
  final String? subtitle;
  final ScrollController? scroll;

  @override
  State<AddonStreamList> createState() => _AddonStreamListState();
}

class _AddonStreamListState extends State<AddonStreamList> {
  late Future<List<AddonAnswer<StremioStream>>> _streams;
  late Future<List<StremioSubtitle>> _subs;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    _streams = fetchStreams(addonStore, widget.type, widget.ids);
    _subs = fetchSubtitles(addonStore, widget.type, widget.ids)
        .then((answers) => <StremioSubtitle>[
              for (final a in answers) ...a.items,
            ])
        .catchError((Object _) => const <StremioSubtitle>[]);
  }

  Future<void> _play(StremioStream s) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      await _openStream(s);
    } catch (_) {
      if (mounted) {
        showToast(
            context, tx('Could not load add-on streams. Please try again.'));
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _openStream(StremioStream s) async {
    if (s.kind == StreamKind.torrent) {
      final fromAddons = await _subs.timeout(const Duration(seconds: 4),
          onTimeout: () => const <StremioSubtitle>[]);
      final answers = await _streams;
      if (!mounted) return;
      final navigator = Navigator.of(context);
      navigator.pop();
      await playAddonStream(
        navigator.context,
        s,
        type: widget.type,
        ids: widget.ids,
        title: widget.title,
        subtitle: widget.subtitle,
        subtitles: fromAddons,
        others: <StremioStream>[for (final a in answers) ...a.items],
      );
      return;
    }
    if (s.kind != StreamKind.http) {
      await openStreamExternally(context, s);
      return;
    }
    // Subtitles from add-ons plus any the stream carries itself.
    final fromAddons = await _subs.timeout(const Duration(seconds: 6),
        onTimeout: () => const <StremioSubtitle>[]);
    if (!mounted) return;
    final subs =
        pickSubtitles(<StremioSubtitle>[...s.subtitles, ...fromAddons]);
    final navigator = Navigator.of(context);
    navigator.pop();
    await navigator.push<void>(MaterialPageRoute<void>(
      builder: (_) => AddonPlayerScreen(
        stream: s,
        title: widget.title,
        subtitle: widget.subtitle,
        subtitles: subs,
        resumeKey: AddonResume.keyFor(widget.type, widget.ids, s.url!),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    return SettledFutureBuilder<List<AddonAnswer<StremioStream>>>(
      future: _streams,
      builder: (context, snap) {
        final answers = snap.data;
        final children = <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
            child: Text(widget.title,
                style: AppType.sectionHeader.copyWith(
                    color: palette.foreground, fontSize: tv ? 28 : null)),
          ),
          if (widget.subtitle != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(widget.subtitle!,
                  style: AppType.metadata.copyWith(
                      color: palette.mutedText, fontSize: tv ? 20 : null)),
            ),
          const SizedBox(height: 8),
        ];
        if (snap.hasError) {
          children.add(ListTile(
            title: Text(tx('Could not load add-on streams. Please try again.')),
            trailing: TextButton(
                onPressed: () => setState(_load), child: Text(tx('Retry'))),
          ));
        } else if (answers == null) {
          children.add(const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          ));
        } else if (answers.isEmpty) {
          children.add(Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              tx('None of your add-ons serves streams for this title. Find stream add-ons under Add-ons › Discover.'),
              style: AppType.body.copyWith(color: palette.mutedText),
            ),
          ));
        } else {
          for (final a in answers) {
            children.add(Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Text(a.addon.name.toUpperCase(),
                  style: AppType.kicker.copyWith(
                      color: palette.mutedText, fontSize: tv ? 18 : null)),
            ));
            if (a.error != null) {
              children.add(ListTile(
                dense: !tv,
                leading: const Icon(Icons.error_outline_rounded),
                title: Text(tx('This add-on did not answer.')),
                // Configured add-on URLs can contain private access tokens.
                // Keep raw transport exceptions out of the visible interface.
                trailing: TextButton(
                    onPressed: () => setState(_load), child: Text(tx('Retry'))),
              ));
            } else if (a.items.isEmpty) {
              children.add(ListTile(
                  dense: !tv, title: Text(tx('No streams from this add-on.'))));
            }
            for (final s in a.items) {
              children.add(ListTile(
                leading: Icon(_iconFor(s.kind)),
                title: Text(s.label.replaceAll('\n', ' '),
                    maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text(
                  [
                    if (s.detail.isNotEmpty) s.detail,
                    _kindLabel(s.kind),
                  ].join('\n'),
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                ),
                isThreeLine: s.detail.isNotEmpty,
                enabled: !_opening,
                onTap: _opening ? null : () => _play(s),
                onLongPress: () async {
                  final t = s.externalTarget;
                  if (t == null) return;
                  await Clipboard.setData(ClipboardData(text: t));
                  if (context.mounted) {
                    showToast(context, tx('Link copied.'));
                  }
                },
              ));
            }
          }
          children
              .add(SizedBox(height: MediaQuery.paddingOf(context).bottom + 24));
        }
        if (_opening) {
          children.insert(0, const LinearProgressIndicator());
        }
        final list = ListView(controller: widget.scroll, children: children);
        if (!tv) return list;
        return ListTileTheme(
          data: ListTileTheme.of(context).copyWith(
            minVerticalPadding: 18,
            titleTextStyle: TextStyle(fontSize: 22, color: palette.foreground),
            subtitleTextStyle:
                TextStyle(fontSize: 18, color: palette.mutedText),
          ),
          child: list,
        );
      },
    );
  }
}

/// Asks which episode to find streams for. [seasons] is (number, episodes);
/// empty means free entry.
Future<(int, int)?> pickAddonEpisode(
  BuildContext context,
  List<(int, int)> seasons,
) =>
    showDialog<(int, int)>(
      context: context,
      builder: (_) => _EpisodePicker(seasons: seasons),
    );

class _EpisodePicker extends StatefulWidget {
  const _EpisodePicker({required this.seasons});
  final List<(int, int)> seasons;
  @override
  State<_EpisodePicker> createState() => _EpisodePickerState();
}

class _EpisodePickerState extends State<_EpisodePicker> {
  late int _season = widget.seasons.isEmpty ? 1 : widget.seasons.first.$1;
  int _episode = 1;

  int get _count {
    for (final (s, n) in widget.seasons) {
      if (s == _season) return n;
    }
    return 50;
  }

  @override
  Widget build(BuildContext context) {
    final seasons = widget.seasons.isEmpty
        ? <int>[for (var i = 1; i <= 30; i++) i]
        : <int>[for (final (s, _) in widget.seasons) s];
    return AlertDialog(
      title: Text(tx('Which episode?')),
      content: Row(
        children: <Widget>[
          Expanded(
            child: DropdownButtonFormField<int>(
              initialValue: _season,
              decoration: InputDecoration(labelText: tx('Season')),
              items: <DropdownMenuItem<int>>[
                for (final s in seasons)
                  DropdownMenuItem<int>(value: s, child: Text('$s')),
              ],
              onChanged: (v) => setState(() {
                _season = v ?? _season;
                _episode = 1;
              }),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: DropdownButtonFormField<int>(
              key: ValueKey<int>(_season),
              initialValue: _episode,
              decoration: InputDecoration(labelText: tx('Episode')),
              items: <DropdownMenuItem<int>>[
                for (var e = 1; e <= _count; e++)
                  DropdownMenuItem<int>(value: e, child: Text('$e')),
              ],
              onChanged: (v) => setState(() => _episode = v ?? _episode),
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
            onPressed: () => Navigator.pop(context), child: Text(tx('Cancel'))),
        FilledButton(
            onPressed: () => Navigator.pop(context, (_season, _episode)),
            child: Text(tx('Find streams'))),
      ],
    );
  }
}
