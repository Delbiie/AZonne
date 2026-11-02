import 'dart:async';
import '../../desktop/platform.dart';

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_tokens.dart';
import '../../design/toast.dart';
import '../../l10n/tx.dart';
import '../../mobile/widgets/page_kit.dart';
import '../../mobile/widgets/settings_kit.dart';
import '../playback_prefs.dart';
import '../resume_cache.dart';
import '../stream_quality.dart';

/// Settings › Storage › Resume cache (4.5.0 item 6): on/off, the size
/// limit next to the free space, what is kept, and clearing it.
class ResumeCacheScreen extends StatelessWidget {
  const ResumeCacheScreen({this.cache, this.prefs, super.key});
  final ResumeCache? cache;
  final PlaybackPrefs? prefs;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: PageAppBar(title: tx('Resume cache')),
        body: ListView(
          padding: EdgeInsets.fromLTRB(
            AppSpace.gutter(context),
            AppSpace.lg,
            AppSpace.gutter(context),
            AppSpace.xxxl + MediaQuery.paddingOf(context).bottom,
          ),
          children: <Widget>[ResumeCachePanel(cache: cache, prefs: prefs)],
        ),
      );
}

/// Size limits offered, GB.
const resumeCacheSizes = <int>[10, 25, 50, 100, 200];

/// Spaces that do not break a line.
String _keep(String s) => s.replaceAll(' ', '\u00A0');

String ageLabel(Duration d) => d.inDays >= 1
    ? tx('{0} d ago', [d.inDays])
    : d.inHours >= 1
        ? tx('{0} h ago', [d.inHours])
        : tx('Just now');

class ResumeCachePanel extends StatefulWidget {
  const ResumeCachePanel({this.cache, this.prefs, super.key});
  final ResumeCache? cache;
  final PlaybackPrefs? prefs;

  @override
  State<ResumeCachePanel> createState() => _ResumeCachePanelState();
}

class _ResumeCachePanelState extends State<ResumeCachePanel> {
  late final ResumeCache c = widget.cache ?? ResumeCache.instance;
  late final PlaybackPrefs p = widget.prefs ?? c.prefs;
  ResumeCacheUsage? _usage;

  @override
  void initState() {
    super.initState();
    p.addListener(_changed);
    c.addListener(_measureSoon);
    unawaited(_measure());
  }

  @override
  void dispose() {
    p.removeListener(_changed);
    c.removeListener(_measureSoon);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _measureSoon() => unawaited(_measure());

  Future<void> _measure() async {
    final u = await c.usage();
    if (mounted) setState(() => _usage = u);
  }

  @override
  Widget build(BuildContext context) {
    final u = _usage;
    final now = DateTime.now();
    final sizes = <int>{...resumeCacheSizes, p.resumeCacheGb}.toList()..sort();
    final usedLine = u == null
        ? tx('Measuring…')
        : u.freeBytes >= 0
            ? tx(
                isDesktop
                    ? '{0} of {1} used · {2} free on this PC'
                    : '{0} of {1} used · {2} free on this phone',
                [
                    formatBytes(u.cachedBytes),
                    formatBytes(u.limitBytes),
                    formatBytes(u.freeBytes),
                  ])
            : tx('{0} of {1} used', [
                formatBytes(u.cachedBytes),
                formatBytes(u.limitBytes),
              ]);
    final limited =
        u != null && u.freeBytes >= 0 && u.budgetBytes < u.limitBytes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        SettingsGroup(
          title: tx('Continue Watching'),
          children: <Widget>[
            SwitchRow(
              key: const ValueKey<String>('resume-enabled'),
              icon: PhosphorIcons.clockCounterClockwise(),
              label: tx('Resume from the last source'),
              subtitle: tx(
                  'Titles watched in the last 8 days play the same stream again, torrents straight from storage'),
              value: p.resumeCacheEnabled,
              onChanged: (v) => p.update((p) => p.resumeCacheEnabled = v),
            ),
            ChoiceRow<int>(
              key: const ValueKey<String>('resume-size'),
              icon: PhosphorIcons.chartPie(),
              label: tx('Cache size'),
              subtitle: limited
                  ? tx('Up to {0} now: 2 GB always stay free',
                      [formatBytes(u.budgetBytes)])
                  : tx('Nothing is reserved; it fills as you watch'),
              value: p.resumeCacheGb,
              options: <int, String>{for (final g in sizes) g: '$g GB'},
              onChanged: (v) async {
                await p.update((p) => p.resumeCacheGb = v);
                await c.sweep();
              },
            ),
            ListRow(
              key: const ValueKey<String>('resume-usage'),
              icon: PhosphorIcons.hardDrives(),
              label: tx('In use'),
              subtitle: usedLine,
              showsNext: false,
            ),
          ],
        ),
        const SizedBox(height: AppSpace.xxl),
        SettingsGroup(
          title: tx('Kept titles'),
          children: <Widget>[
            if (u != null && u.entries.isEmpty)
              ListRow(
                icon: PhosphorIcons.info(),
                label: tx('Nothing kept yet'),
                subtitle: tx(
                    'A title is kept after more than 60 s of watching and leaves when it is over 90 % watched or 8 days old'),
                showsNext: false,
              ),
            for (final e in u?.entries ?? const <LastSource>[])
              ListRow(
                key: ValueKey<String>('resume-entry-${e.titleKey}'),
                icon: e.kind == LastSourceKind.torrent
                    ? PhosphorIcons.magnet()
                    : PhosphorIcons.playCircle(),
                label: <String>[
                  if (e.title.isNotEmpty) e.title else e.titleKey,
                  if (e.subtitle.isNotEmpty) e.subtitle,
                ].join(' · '),
                // Number and unit stay on one line ("2 d ago", "7.3 GB").
                subtitle: <String>[
                  e.originName,
                  if (e.quality.isNotEmpty) e.quality,
                  _keep(tx('{0} % watched', [(e.fraction * 100).round()])),
                  if (e.cached) _keep(formatBytes(e.bytes)),
                  _keep(ageLabel(now.difference(e.savedAt))),
                ].join(' · '),
                showsNext: false,
                trailing: IconButton(
                  tooltip: tx('Remove'),
                  icon: Icon(PhosphorIcons.x()),
                  onPressed: () => unawaited(c.remove(e.titleKey)),
                ),
              ),
            ListRow(
              key: const ValueKey<String>('resume-clear'),
              icon: PhosphorIcons.trash(),
              label: tx('Clear resume cache'),
              destructive: true,
              showsNext: false,
              onTap: () async {
                final messenger = ScaffoldMessenger.of(context);
                final freed = await c.clear();
                toastVia(messenger, tx('Freed {0}.', [formatBytes(freed)]));
              },
            ),
          ],
        ),
      ],
    );
  }
}
