import '../../desktop/platform.dart';
import 'dart:async';
import '../speed_test.dart';
import '../../l10n/tx.dart';

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_tokens.dart';
import '../../design/toast.dart';
import '../../mobile/widgets/page_kit.dart';
import '../../mobile/widgets/settings_kit.dart';

import '../../torrent/torrent_runtime.dart';
import '../playback_prefs.dart';
import '../stream_quality.dart';
import 'source_selection_screen.dart';
import '../source_list.dart';
import 'debrid_settings_rows.dart';
import 'tmdb_key_tile.dart';
import 'torrent_notice.dart';
import 'usenet_settings_rows.dart';

String heightLabel(int? h) =>
    h == null ? tx('No limit') : (h >= 2160 ? '4K (2160p)' : '${h}p');

Map<String, String> get _languageChoices => languageNames;

/// The groups of source and torrent settings, so each settings page shows
/// the ones it is about.
enum SourcesSection {
  /// What happens on Play: auto-play, countdown, quality caps, audio.
  play,

  /// Which sources, and how long to wait for them.
  sources,

  /// The built-in torrent engine and its cache.
  torrent,
}

/// Settings › Sources & add-ons (and, with [sections], the Playback and
/// Torrent pages' share of the same settings).
class SourcesSettingsScreen extends StatelessWidget {
  const SourcesSettingsScreen({
    this.prefs,
    this.runtime,
    this.sections = const <SourcesSection>{
      SourcesSection.play,
      SourcesSection.sources,
      SourcesSection.torrent,
    },
    this.title,
    super.key,
  });

  /// Settings › Torrent streaming.
  const SourcesSettingsScreen.torrent({this.prefs, this.runtime, super.key})
      : sections = const <SourcesSection>{SourcesSection.torrent},
        title = null;

  final PlaybackPrefs? prefs;
  final TorrentRuntime? runtime;
  final Set<SourcesSection> sections;
  final String? title;

  String _title() =>
      title ??
      (sections.length == 1 && sections.contains(SourcesSection.torrent)
          ? tx('Torrent streaming')
          : sections.length == 1 && sections.contains(SourcesSection.sources)
              ? tx('Sources')
              : sections.contains(SourcesSection.torrent)
                  ? tx('Sources & torrents')
                  : tx('Sources & add-ons'));

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: PageAppBar(title: _title()),
        body: ListView(
          padding: EdgeInsets.fromLTRB(
            AppSpace.gutter(context),
            AppSpace.lg,
            AppSpace.gutter(context),
            AppSpace.xxxl + MediaQuery.paddingOf(context).bottom,
          ),
          children: <Widget>[
            SourcesSettingsPanel(
              prefs: prefs,
              runtime: runtime,
              sections: sections,
            ),
          ],
        ),
      );
}

/// The settings of [sections] as grouped rows, for any settings page.
class SourcesSettingsPanel extends StatefulWidget {
  const SourcesSettingsPanel({
    required this.sections,
    this.prefs,
    this.runtime,
    super.key,
  });
  final PlaybackPrefs? prefs;
  final TorrentRuntime? runtime;
  final Set<SourcesSection> sections;

  @override
  State<SourcesSettingsPanel> createState() => _SourcesSettingsPanelState();
}

class _SourcesSettingsPanelState extends State<SourcesSettingsPanel> {
  late final PlaybackPrefs p = widget.prefs ?? PlaybackPrefs.instance;
  late final TorrentRuntime rt = widget.runtime ?? TorrentRuntime.instance;
  int? _cacheBytes;

  @override
  void initState() {
    super.initState();
    p.addListener(_changed);
    unawaited(p.ensureLoaded());
    unawaited(SpeedTestService.instance.load());
    if (widget.sections.contains(SourcesSection.torrent)) {
      unawaited(_measure());
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _measure() async {
    try {
      final n = await rt.cacheSize(p);
      if (mounted) setState(() => _cacheBytes = n);
    } catch (_) {
      if (mounted) setState(() => _cacheBytes = 0);
    }
  }

  @override
  void dispose() {
    p.removeListener(_changed);
    super.dispose();
  }

  Future<void> _set(void Function(PlaybackPrefs p) change) async {
    await p.update(change);
    // Engine settings apply when nothing is playing.
    rt.stopIfIdle();
  }

  String _selectionSummary() {
    final off = p.searchOff.length;
    final manual = p.autoPlayOff.difference(p.searchOff).length;
    if (off == 0 && manual == 0) {
      return tx('All sources, all used for auto-play');
    }
    return <String>[
      if (off > 0) tx('{0} not searched', [off]),
      if (manual > 0) tx('{0} not auto-played', [manual]),
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    const heights = <int?>[null, 2160, 1440, 1080, 720, 480];
    final upload = p.uploadLimitKBs;
    final s = widget.sections;
    final groups = <Widget>[
      if (s.contains(SourcesSection.play))
        SettingsGroup(
          title: tx('When you press Play'),
          children: <Widget>[
            SwitchRow(
              key: const ValueKey<String>('pref-autoplay'),
              icon: PhosphorIcons.playCircle(),
              label: tx('Auto-play the best source'),
              subtitle: p.autoPlay
                  ? tx(
                      'Built-in servers and all stream add-ons are searched; the best plays after {0} s',
                      [p.countdownSeconds],
                    )
                  : tx('Show the full sorted list'),
              value: p.autoPlay,
              onChanged: (v) => _set((p) => p.autoPlay = v),
            ),
            ChoiceRow<int>(
              icon: PhosphorIcons.timer(),
              label: tx('Countdown'),
              value: p.countdownSeconds,
              options: <int, String>{
                for (final s in const <int>[0, 3, 5, 8, 10])
                  s: s == 0 ? tx('Play at once') : tx('{0} seconds', [s]),
              },
              onChanged: (v) => _set((p) => p.countdownSeconds = v),
            ),
            ChoiceRow<int>(
              key: const ValueKey<String>('pref-max-quality'),
              icon: PhosphorIcons.monitorPlay(),
              label: tx('Highest quality'),
              // 0 stands for "no limit".
              value: p.maxHeight ?? 0,
              options: <int, String>{
                for (final h in heights) h ?? 0: heightLabel(h),
              },
              onChanged: (v) => _set((p) => p.maxHeight = v == 0 ? null : v),
            ),
            if (!isDesktop)
              ChoiceRow<int>(
                key: const ValueKey<String>('pref-mobile-cap'),
                icon: PhosphorIcons.cellSignalHigh(),
                label: tx('Highest quality on mobile data'),
                value: p.maxHeightOnMobileData ?? 0,
                options: <int, String>{
                  for (final h in heights) h ?? 0: heightLabel(h),
                },
                onChanged: (v) =>
                    _set((p) => p.maxHeightOnMobileData = v == 0 ? null : v),
              ),
            ValueListenableBuilder<bool>(
              valueListenable: SpeedTestService.instance.running,
              builder: (_, running, __) =>
                  ValueListenableBuilder<SpeedTestResult?>(
                valueListenable: SpeedTestService.instance.result,
                builder: (_, r, __) => ListRow(
                  key: const ValueKey<String>('pref-speed-test'),
                  icon: PhosphorIcons.gauge(),
                  label: running ? tx('Measuring speed…') : speedTestLabel(r),
                  subtitle: tx(
                    'Measured at start and when the network changes',
                  ),
                  value: running
                      ? null
                      : (r == null ? tx('Test now') : tx('Test again')),
                  onTap: running
                      ? null
                      : () => unawaited(
                            SpeedTestService.instance.maybeRun(force: true),
                          ),
                ),
              ),
            ),
            SwitchRow(
              key: const ValueKey<String>('pref-limit-connection'),
              icon: PhosphorIcons.speedometer(),
              label: tx('Limit quality to my connection'),
              subtitle: tx(
                'Picks the best stream your measured speed plays without buffering',
              ),
              value: p.limitQualityToConnection,
              onChanged: (v) => _set((p) => p.limitQualityToConnection = v),
            ),
            if (!isDesktop)
              SwitchRow(
                key: const ValueKey<String>('pref-speed-mobile'),
                icon: PhosphorIcons.cellSignalFull(),
                label: tx('Speed test on mobile data'),
                subtitle: tx('Uses up to 25 MB'),
                value: p.speedTestOnMobile,
                onChanged: (v) => _set((p) => p.speedTestOnMobile = v),
              ),
            ListRow(
              icon: PhosphorIcons.speakerHigh(),
              label: tx('Preferred audio languages'),
              subtitle: p.preferredLanguages.isEmpty
                  ? tx('App language, then English')
                  : p.preferredLanguages
                      .map((l) => _languageChoices[l] ?? l)
                      .join(', '),
              onTap: _pickLanguages,
            ),
          ],
        ),
      if (s.contains(SourcesSection.play))
        SettingsGroup(
          title: tx('Intro & credits'),
          children: <Widget>[
            SwitchRow(
              key: const ValueKey<String>('pref-auto-skip-intro'),
              icon: PhosphorIcons.fastForward(),
              label: tx('Auto-skip intro'),
              subtitle: tx(
                'From the second episode of a season you watch; the first one plays it with a Skip button',
              ),
              value: p.autoSkipIntro,
              onChanged: (v) => _set((p) => p.autoSkipIntro = v),
            ),
            SwitchRow(
              key: const ValueKey<String>('pref-auto-skip-credits'),
              icon: PhosphorIcons.skipForward(),
              label: tx('Auto-skip credits'),
              subtitle: tx(
                'At the credits the next episode starts after a countdown',
              ),
              value: p.autoSkipCredits,
              onChanged: (v) => _set((p) => p.autoSkipCredits = v),
            ),
          ],
        ),
      if (s.contains(SourcesSection.sources)) ...<Widget>[
        SettingsGroup(
          title: tx('Which sources'),
          children: <Widget>[
            ListRow(
              key: const ValueKey<String>('pref-source-selection'),
              icon: PhosphorIcons.listChecks(),
              label: tx('Sources to search & auto-play'),
              subtitle: _selectionSummary(),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SourceSelectionScreen(prefs: p),
                  ),
                );
                if (mounted) setState(() {});
              },
            ),
            SwitchRow(
              key: const ValueKey<String>('pref-direct'),
              icon: PhosphorIcons.link(),
              label: tx('Direct links'),
              subtitle: tx('Built-in servers and http add-on streams'),
              value: p.allowDirect,
              onChanged: (v) => _set((p) => p.allowDirect = v),
            ),
            SwitchRow(
              key: const ValueKey<String>('pref-debrid'),
              icon: PhosphorIcons.cloudArrowDown(),
              label: tx('Debrid links'),
              subtitle: tx('Streams resolved by a debrid service'),
              value: p.allowDebrid,
              onChanged: (v) => _set((p) => p.allowDebrid = v),
            ),
            SwitchRow(
              icon: PhosphorIcons.filmSlate(),
              label: tx('Leave out CAM / TS releases'),
              subtitle: tx('Cinema recordings are never auto-played'),
              value: p.excludeCam,
              onChanged: (v) => _set((p) => p.excludeCam = v),
            ),
            SwitchRow(
              key: const ValueKey<String>('pref-auto-upgrade'),
              icon: PhosphorIcons.arrowFatLinesUp(),
              label: tx('Upgrade to better source automatically'),
              subtitle: tx(
                'Starts the built-in stream at once, then switches to a better torrent in the same language when it is ready',
              ),
              value: p.autoUpgrade,
              onChanged: (v) => _set((p) => p.autoUpgrade = v),
            ),
          ],
        ),
        SettingsGroup(
          title: tx('Debrid & Usenet'),
          children: <Widget>[
            if (p.allowDebrid) const DebridServiceRows(),
            if (p.allowUsenet) const UsenetIndexerRows(),
            SwitchRow(
              key: const ValueKey<String>('pref-usenet'),
              icon: PhosphorIcons.newspaper(),
              label: tx('Usenet streams'),
              subtitle: tx(
                'Ranked above torrents, even with a Debrid service',
              ),
              value: p.allowUsenet,
              onChanged: (v) => _set((p) => p.allowUsenet = v),
            ),
            SwitchRow(
              key: const ValueKey<String>('pref-prefer-usenet'),
              icon: PhosphorIcons.arrowFatLinesUp(),
              label: tx('Prefer Usenet over everything'),
              subtitle: tx(
                'Usenet wins over Debrid, direct links and torrents',
              ),
              value: p.preferUsenet,
              onChanged: (v) => _set((p) => p.preferUsenet = v),
            ),
            SwitchRow(
              key: const ValueKey<String>('pref-prefer-debrid'),
              icon: PhosphorIcons.cloudCheck(),
              label: tx('Prefer Debrid over direct torrents'),
              subtitle: tx(
                'Cached Debrid links play first; the torrent stays as fallback',
              ),
              value: p.preferDebrid,
              onChanged: (v) => _set((p) => p.preferDebrid = v),
            ),
            SwitchRow(
              key: const ValueKey<String>('pref-debrid-cached-only'),
              icon: PhosphorIcons.lightning(),
              label: tx('Auto-play cached Debrid only'),
              subtitle: tx('Uncached links never play automatically'),
              value: p.debridCachedOnly,
              onChanged: (v) => _set((p) => p.debridCachedOnly = v),
            ),
          ],
        ),
        SettingsGroup(
          title: tx('Waiting'),
          children: <Widget>[
            ChoiceRow<int>(
              icon: PhosphorIcons.hourglass(),
              label: tx('Wait for each source'),
              subtitle: tx(
                'At most {0} s; plays sooner once a good match in your language is in',
                [p.sourceTimeoutSeconds],
              ),
              value: p.sourceTimeoutSeconds,
              options: <int, String>{
                for (final s in const <int>[5, 8, 10, 15, 20, 30, 45])
                  s: tx('{0} seconds', [s]),
              },
              onChanged: (v) => _set((p) => p.sourceTimeoutSeconds = v),
            ),
            ChoiceRow<int>(
              icon: PhosphorIcons.arrowsClockwise(),
              label: tx('Next source when stuck'),
              subtitle: tx(
                'After {0} s without starting (or twice that buffering)',
                [p.stallSeconds],
              ),
              value: p.stallSeconds,
              options: <int, String>{
                for (final s in const <int>[15, 20, 30, 45, 60, 90])
                  s: tx('{0} seconds', [s]),
              },
              onChanged: (v) => _set((p) => p.stallSeconds = v),
            ),
            ChoiceRow<int>(
              icon: PhosphorIcons.usersThree(),
              label: tx('Minimum seeders for torrents'),
              value: p.minSeeders,
              options: <int, String>{
                for (final s in const <int>[0, 1, 3, 5, 10, 25]) s: '$s',
              },
              onChanged: (v) => _set((p) => p.minSeeders = v),
            ),
          ],
        ),
        SettingsGroup(
          title: tx('Metadata'),
          children: const <Widget>[TmdbKeyTile()],
        ),
      ],
      if (s.contains(SourcesSection.torrent)) ...<Widget>[
        SettingsGroup(
          // On its own page the bar already says "Torrent streaming".
          title: s.length == 1 ? tx('Streaming') : tx('Torrent streaming'),
          children: <Widget>[
            SwitchRow(
              key: const ValueKey<String>('pref-torrents'),
              icon: PhosphorIcons.magnet(),
              label: tx('Stream torrents in the app'),
              subtitle: tx('Built-in engine, no debrid service needed'),
              value: p.torrentsEnabled,
              onChanged: (v) => _set((p) => p.torrentsEnabled = v),
            ),
            if (!isDesktop)
              SwitchRow(
                key: const ValueKey<String>('pref-wifi-only'),
                icon: PhosphorIcons.wifiHigh(),
                label: tx('Wi-Fi only'),
                subtitle: tx('No torrents on mobile data'),
                value: p.wifiOnly,
                onChanged: p.torrentsEnabled
                    ? (v) => _set((p) => p.wifiOnly = v)
                    : null,
              ),
            ChoiceRow<int>(
              key: const ValueKey<String>('pref-upload'),
              icon: PhosphorIcons.uploadSimple(),
              label: tx('Upload limit'),
              value: upload,
              options: <int, String>{
                -1: tx('No upload'),
                50: tx('50 KB/s'),
                100: tx('100 KB/s'),
                250: tx('250 KB/s'),
                500: tx('500 KB/s'),
                1000: tx('1 MB/s'),
                0: tx('Unlimited'),
              },
              onChanged: (v) => _set((p) => p.uploadLimitKBs = v),
            ),
            SwitchRow(
              key: const ValueKey<String>('pref-seed'),
              icon: PhosphorIcons.shareNetwork(),
              label: tx('Keep sharing after a download completes'),
              subtitle: tx('Off: upload stops at 100% (0 upload after finish)'),
              value: p.seedAfterFinish,
              onChanged: (v) => _set((p) => p.seedAfterFinish = v),
            ),
            ChoiceRow<int>(
              icon: PhosphorIcons.plugs(),
              label: tx('Connections per torrent'),
              value: p.maxConnections,
              options: <int, String>{
                for (final s in const <int>[15, 30, 55, 80, 120, 200]) s: '$s',
              },
              onChanged: (v) => _set((p) => p.maxConnections = v),
            ),
          ],
        ),
        SettingsGroup(
          title: tx('Torrent cache'),
          children: <Widget>[
            if (!isDesktop)
              ChoiceRow<TorrentCacheLocation>(
                icon: PhosphorIcons.hardDrives(),
                label: tx('Cache location'),
                value: p.cacheLocation,
                options: <TorrentCacheLocation, String>{
                  TorrentCacheLocation.internal: tx(
                    'Internal storage (app cache)',
                  ),
                  TorrentCacheLocation.external: tx(
                    'External / SD storage (app folder)',
                  ),
                },
                onChanged: (v) async {
                  await _set((p) => p.cacheLocation = v);
                  await _measure();
                },
              ),
            ChoiceRow<int>(
              icon: PhosphorIcons.chartPie(),
              label: tx('Cache size'),
              subtitle: tx('Up to {0}; oldest torrents are removed first', [
                formatBytes(p.cacheMaxMb * 1024 * 1024),
              ]),
              value: p.cacheMaxMb,
              options: <int, String>{
                for (final mb in const <int>[
                  1024,
                  2048,
                  4096,
                  8192,
                  16384,
                  32768,
                ])
                  mb: formatBytes(mb * 1024 * 1024),
              },
              onChanged: (v) => _set((p) => p.cacheMaxMb = v),
            ),
            SwitchRow(
              key: const ValueKey<String>('pref-autoclear'),
              icon: PhosphorIcons.broom(),
              label: tx('Clear after watching'),
              subtitle: tx('Delete a torrent\'s data when playback ends'),
              value: p.autoClearCache,
              onChanged: (v) => _set((p) => p.autoClearCache = v),
            ),
            ListRow(
              key: const ValueKey<String>('pref-clear'),
              icon: PhosphorIcons.trash(),
              label: tx('Clear torrent cache'),
              subtitle: _cacheBytes == null
                  ? tx('Measuring…')
                  : tx('In use: {0}', [formatBytes(_cacheBytes!)]),
              showsNext: false,
              onTap: () async {
                final messenger = ScaffoldMessenger.of(context);
                final freed = await rt.clearCache(p);
                await _measure();
                toastVia(messenger, tx('Freed {0}.', [formatBytes(freed)]));
              },
            ),
            ListRow(
              icon: PhosphorIcons.info(),
              label: tx('About torrent streaming'),
              onTap: () => showConfirmDialog(
                context,
                title: tx('Torrent streaming'),
                message: torrentNoticeText,
                confirmLabel: tx('OK'),
              ),
            ),
          ],
        ),
      ],
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        for (var i = 0; i < groups.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(height: AppSpace.xxl),
          groups[i],
        ],
      ],
    );
  }

  Future<void> _pickLanguages() async {
    final chosen = List<String>.of(p.preferredLanguages);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(tx('Preferred audio')),
          content: SizedBox(
            width: 320,
            child: ListView(
              shrinkWrap: true,
              children: <Widget>[
                for (final e in _languageChoices.entries)
                  CheckboxListTile(
                    value: chosen.contains(e.key),
                    title: Text(e.value),
                    secondary: chosen.contains(e.key)
                        ? Text('${chosen.indexOf(e.key) + 1}')
                        : null,
                    onChanged: (v) => setLocal(() {
                      v == true ? chosen.add(e.key) : chosen.remove(e.key);
                    }),
                  ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tx('Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tx('Save')),
            ),
          ],
        ),
      ),
    );
    if (ok == true) await _set((p) => p.preferredLanguages = chosen);
  }
}
