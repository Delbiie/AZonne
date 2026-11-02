// Settings › PC: player, HDR, window and tray, external player, downloads
// and the optional update check. Only on Windows / Linux.
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../design/app_tokens.dart';
import '../l10n/tx.dart';
import '../local/ui/local_files_screen.dart';
import '../mobile/widgets/page_kit.dart';
import '../mobile/widgets/settings_kit.dart';
import '../mobile/widgets/wide_sections.dart';
import 'desktop_app.dart';
import 'desktop_files.dart';
import 'desktop_settings.dart';
import 'ui_zoom.dart';
import 'update_check.dart';

class DesktopSettingsScreen extends StatefulWidget {
  const DesktopSettingsScreen({super.key, this.sections, this.title});
  final Set<int>? sections;
  final String? title;

  @override
  State<DesktopSettingsScreen> createState() => _DesktopSettingsScreenState();
}

class _DesktopSettingsScreenState extends State<DesktopSettingsScreen> {
  final DesktopSettings s = DesktopSettings.instance;
  String _folder = '';
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    s.addListener(_changed);
    unawaited(_loadFolder());
  }

  @override
  void dispose() {
    s.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _loadFolder() async {
    try {
      final d = await DesktopFiles.downloadFolder();
      if (mounted) setState(() => _folder = d.path);
    } catch (_) {}
  }

  Future<void> _set(void Function(DesktopSettings s) f) => s.update(f);

  Future<void> _pickFolder() async {
    final dir = await FilePicker.platform
        .getDirectoryPath(dialogTitle: tx('Download folder'));
    if (dir == null) return;
    await _set((s) => s.downloadFolder = dir);
    await _loadFolder();
  }

  Future<void> _pickPlayer() async {
    final r = await FilePicker.platform
        .pickFiles(dialogTitle: tx('External player'), type: FileType.any);
    final path = r?.files.single.path;
    if (path == null) return;
    await _set((s) => s.externalPlayerPath = path);
  }

  Future<void> _editUpdateUrl() async {
    final c = TextEditingController(text: s.updateUrl);
    final v = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('Update address')),
        content: TextField(
          controller: c,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'https://…/latest.json'),
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(tx('Cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(context, c.text.trim()),
              child: Text(tx('Save'))),
        ],
      ),
    );
    if (v != null) await _set((s) => s.updateUrl = v);
  }

  Future<void> _checkNow() async {
    setState(() => _checking = true);
    try {
      final info = await PackageInfo.fromPlatform();
      final u = await queryUpdate(s.updateUrl, info.version);
      if (!mounted) return;
      final m = ScaffoldMessenger.of(context);
      if (u == null) {
        m.showSnackBar(SnackBar(
            content: Text(tx('AZonne {0} is up to date.', [info.version]))));
      } else {
        m.showSnackBar(SnackBar(
          content: Text(tx('Version {0} is available.', [u.version])),
          action: u.url == null
              ? null
              : SnackBarAction(
                  label: tx('Open'),
                  onPressed: () => unawaited(launchUrl(Uri.parse(u.url!)))),
        ));
      }
    } catch (_) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Die Updatequelle konnte nicht geprüft werden. Bitte Verbindung und Adresse prüfen.'),
        ));
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    SettingsGroup group(String title, List<Widget> rows) =>
        SettingsGroup(title: title, children: rows);
    final groups = <SettingsGroup>[
      group(tx('Player'), <Widget>[
        SwitchRow(
          icon: PhosphorIcons.cornersOut(),
          label: tx('Start playback in full screen'),
          value: s.playerStartFullscreen,
          onChanged: (v) => _set((s) => s.playerStartFullscreen = v),
        ),
        ChoiceRow<int>(
          icon: PhosphorIcons.clockCounterClockwise(),
          label: tx('Seek step (J / L)'),
          value: s.seekSeconds,
          options: const <int, String>{
            5: '5 s',
            10: '10 s',
            15: '15 s',
            30: '30 s',
          },
          onChanged: (v) => _set((s) => s.seekSeconds = v),
        ),
        SwitchRow(
          icon: PhosphorIcons.cpu(),
          label: tx('Hardware decoding'),
          subtitle: tx('Off: decode on the processor (slower)'),
          value: s.hardwareDecoding,
          onChanged: (v) => _set((s) => s.hardwareDecoding = v),
        ),
        SwitchRow(
          icon: PhosphorIcons.monitorPlay(),
          label: tx('Mini player stays on top'),
          value: s.miniPlayerOnTop,
          onChanged: (v) => _set((s) => s.miniPlayerOnTop = v),
        ),
        SwitchRow(
          icon: PhosphorIcons.pause(),
          label: tx('Pause when minimised'),
          value: s.pauseOnMinimize,
          onChanged: (v) => _set((s) => s.pauseOnMinimize = v),
        ),
      ]),
      group(tx('HDR'), <Widget>[
        ChoiceRow<HdrMode>(
          icon: PhosphorIcons.sun(),
          label: tx('HDR output'),
          value: s.hdrMode,
          options: <HdrMode, String>{
            HdrMode.auto: tx('Automatic (when Windows HDR is on)'),
            HdrMode.on: tx('On'),
            HdrMode.off: tx('Off (tone-map to SDR)'),
          },
          onChanged: (v) => _set((s) => s.hdrMode = v),
        ),
        ChoiceRow<String>(
          icon: PhosphorIcons.sliders(),
          label: tx('Tone mapping'),
          value: s.toneMapping,
          options: <String, String>{
            'auto': tx('Automatic'),
            'bt.2390': 'BT.2390',
            'hable': 'Hable',
            'mobius': 'Mobius',
            'reinhard': 'Reinhard',
            'spline': 'Spline',
          },
          onChanged: (v) => _set((s) => s.toneMapping = v),
        ),
        SwitchRow(
          icon: PhosphorIcons.chartLine(),
          label: tx('Scene brightness detection'),
          value: s.hdrPeakDetect,
          onChanged: (v) => _set((s) => s.hdrPeakDetect = v),
        ),
        SwitchRow(
          icon: PhosphorIcons.monitor(),
          label: tx('Move HDR video to the HDR window'),
          value: s.hdrWindowAuto,
          onChanged: (v) => _set((s) => s.hdrWindowAuto = v),
        ),
      ]),
      group(tx('Window and tray'), <Widget>[
        ChoiceRow<double>(
          icon: PhosphorIcons.textAa(),
          label: tx('Interface size'),
          subtitle: tx(
              'Auto grows text and cards on big screens. Ctrl + / Ctrl − / Ctrl 0'),
          // 4.7.7: a size set with Ctrl +/- is listed too (it showed
          // "Auto" before, which it was not).
          value: s.uiScale <= 0 ? 0 : s.uiScale,
          options: <double, String>{
            for (final f in <double>[
              ...UiZoom.presets,
              if (s.uiScale > 0 && !UiZoom.presets.contains(s.uiScale))
                s.uiScale,
            ]..sort())
              f: f == 0 ? tx('Auto') : '${(f * 100).round()} %',
          },
          onChanged: (v) => _set((s) => s.uiScale = v),
        ),
        SwitchRow(
          icon: PhosphorIcons.trayArrowDown(),
          label: tx('Tray icon'),
          subtitle: tx('Applies after a restart'),
          value: s.showTrayIcon,
          onChanged: (v) => _set((s) => s.showTrayIcon = v),
        ),
        SwitchRow(
          icon: PhosphorIcons.xSquare(),
          label: tx('Closing the window keeps the app in the tray'),
          value: s.closeToTray,
          onChanged:
              s.showTrayIcon ? (v) => _set((s) => s.closeToTray = v) : null,
        ),
        ListRow(
          icon: PhosphorIcons.keyboard(),
          label: tx('Keyboard shortcuts'),
          value: 'F1',
          onTap: () => showShortcutHelp(context),
        ),
        ListRow(
          key: const ValueKey<String>('pc-local-files'),
          icon: PhosphorIcons.hardDrives(),
          label: tx('Local files'),
          subtitle: tx('Your own movies and series on this PC'),
          onTap: () => Navigator.of(context).push<void>(MaterialPageRoute<void>(
              builder: (_) => const LocalFilesScreen())),
        ),
      ]),
      group(tx('External player'), <Widget>[
        ChoiceRow<ExternalPlayer>(
          icon: PhosphorIcons.playCircle(),
          label: tx('External player'),
          subtitle: tx('E in the player opens the stream there'),
          value: s.externalPlayer,
          options: <ExternalPlayer, String>{
            ExternalPlayer.none: tx('None'),
            ExternalPlayer.mpv: 'mpv',
            ExternalPlayer.vlc: 'VLC',
            ExternalPlayer.custom: tx('Other program'),
          },
          onChanged: (v) => _set((s) => s.externalPlayer = v),
        ),
        if (s.externalPlayer != ExternalPlayer.none)
          ListRow(
            icon: PhosphorIcons.folderOpen(),
            label: tx('Program'),
            value: s.externalPlayerPath.isEmpty
                ? tx('Found automatically')
                : s.externalPlayerPath,
            onTap: _pickPlayer,
          ),
      ]),
      group(tx('Downloads'), <Widget>[
        ListRow(
          icon: PhosphorIcons.folderSimple(),
          label: tx('Download folder'),
          value: _folder,
          onTap: _pickFolder,
        ),
        if (s.downloadFolder.isNotEmpty)
          ListRow(
            icon: PhosphorIcons.arrowCounterClockwise(),
            label: tx('Use the standard folder'),
            showsNext: false,
            onTap: () async {
              await _set((s) => s.downloadFolder = '');
              await _loadFolder();
            },
          ),
        ListRow(
          icon: PhosphorIcons.arrowSquareOut(),
          label: tx('Open download folder'),
          showsNext: false,
          onTap: _folder.isEmpty
              ? null
              : () => unawaited(DesktopFiles.open(_folder)),
        ),
      ]),
      group(tx('Updates'), <Widget>[
        SwitchRow(
          icon: PhosphorIcons.arrowsClockwise(),
          label: tx('Check for updates at start'),
          subtitle: tx('Only with an address you enter'),
          value: s.updateCheck,
          onChanged: (v) => _set((s) => s.updateCheck = v),
        ),
        ListRow(
          icon: PhosphorIcons.link(),
          label: tx('Update address'),
          value: s.updateUrl.isEmpty ? tx('Not set') : s.updateUrl,
          onTap: _editUpdateUrl,
        ),
        if (s.updateUrl.isNotEmpty)
          ListRow(
            icon: PhosphorIcons.magnifyingGlass(),
            label: _checking ? tx('Checking…') : tx('Check now'),
            showsNext: false,
            onTap: _checking ? null : _checkNow,
          ),
      ]),
    ];
    final icons = <IconData>[
      PhosphorIcons.playCircle(),
      PhosphorIcons.sun(),
      PhosphorIcons.appWindow(),
      PhosphorIcons.arrowSquareOut(),
      PhosphorIcons.downloadSimple(),
      PhosphorIcons.arrowsClockwise(),
    ];
    final selected = [
      for (var i = 0; i < groups.length; i++)
        if (widget.sections == null || widget.sections!.contains(i)) i
    ];
    return Scaffold(
      appBar: PageAppBar(title: widget.title ?? 'Windows'),
      body: WideSections.isWide(context)
          ? WideSections(
              key: const ValueKey<String>('pc-settings-wide'),
              sections: <WideSection>[
                for (final i in selected)
                  WideSection.group(groups[i],
                      icon: i < icons.length ? icons[i] : null),
              ],
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 860),
                child: ListView(
                  padding: EdgeInsets.fromLTRB(gutter, AppSpace.lg, gutter,
                      AppSpace.xxxl + MediaQuery.paddingOf(context).bottom),
                  children: <Widget>[
                    for (final i in selected)
                      Padding(
                        padding: const EdgeInsets.only(bottom: AppSpace.lg),
                        child: groups[i],
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}
