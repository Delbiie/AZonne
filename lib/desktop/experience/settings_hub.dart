import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import '../../screens/common/settings.dart' as legacy;
import '../desktop_settings_screen.dart';
import 'desktop_experience.dart';
import 'adaptive_sheet.dart';
import '../../sources/ui/tmdb_key_tile.dart';
import '../../local/ui/local_ai_settings_screen.dart';
import '../../screens/common/server_status_screen.dart';

/// Settings keep a local navigator, so deeper pages stay inside the flyout.
Future<void> openSettingsFlyout(
  BuildContext context,
  Widget page, {
  Rect? origin,
}) =>
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Einstellungen schließen',
      barrierColor: Colors.black.withValues(alpha: .35),
      transitionDuration: MediaQuery.disableAnimationsOf(context)
          ? Duration.zero
          : DesktopExperience.duration,
      pageBuilder: (context, animation, secondary) {
        return _SettingsFlyoutBody(page: page);
      },
      transitionBuilder: (context, animation, secondary, child) {
        final curve = animation.drive(CurveTween(
            curve: animation.status == AnimationStatus.reverse
                ? Curves.easeInCubic
                : Curves.easeOutCubic));
        final screen = MediaQuery.sizeOf(context);
        final anchor = origin == null
            ? Alignment.center
            : Alignment(
                (origin.center.dx / screen.width * 2 - 1).clamp(-1.0, 1.0),
                (origin.center.dy / screen.height * 2 - 1).clamp(-1.0, 1.0),
              );
        return AnimatedBuilder(
          animation: curve,
          builder: (context, _) => BackdropFilter(
            filter: ImageFilter.blur(
              sigmaX: 14 * curve.value,
              sigmaY: 14 * curve.value,
            ),
            child: FadeTransition(
              opacity: curve,
              child: ScaleTransition(
                alignment: anchor,
                scale: Tween<double>(begin: .84, end: 1).animate(curve),
                child: child,
              ),
            ),
          ),
        );
      },
    );

class SettingsHub extends StatelessWidget {
  const SettingsHub({super.key});
  @override
  Widget build(BuildContext context) {
    final tv = DesktopExperience.of(context).isTv;
    final entries = <(IconData, String, String, Widget)>[
      (
        PhosphorIcons.palette(),
        'Darstellung & Design',
        'Themes, Farben, Poster und Oberfläche',
        const legacy.Settings(section: 'settings-appearance'),
      ),
      (
        PhosphorIcons.translate(),
        'Sprache & Startseite',
        'Sprache und bevorzugter Startbereich',
        const legacy.Settings(section: 'settings-account'),
      ),
      (
        PhosphorIcons.desktop(),
        'Windows & Wiedergabe',
        'Bild, HDR, Ton, Fenster und externe Player',
        const DesktopSettingsScreen(
          sections: {0, 1, 3},
          title: 'Wiedergabe, Bild & Ton',
        ),
      ),
      (
        PhosphorIcons.subtitles(),
        'Sprache, Untertitel & Fortsetzen',
        'Audiosprache, Untertitel, Vorspulen und nächste Episode',
        const legacy.Settings(section: 'settings-playback'),
      ),
      (
        PhosphorIcons.appWindow(),
        'Fenster & Bedienung',
        'Skalierung, Tastenkürzel und Infobereich',
        const DesktopSettingsScreen(
          sections: {2},
          title: 'Fenster & Bedienung',
        ),
      ),
      (
        PhosphorIcons.arrowsClockwise(),
        'Updates',
        'Versionsprüfung und Updatequelle',
        const DesktopSettingsScreen(sections: {5}, title: 'Updates'),
      ),
      (
        PhosphorIcons.database(),
        'Filmdaten & Kataloge',
        'TMDB-Zugang für Home, Neuheiten, Suche und Details',
        const Scaffold(
            body: SingleChildScrollView(
                padding: EdgeInsets.all(24), child: TmdbKeyTile())),
      ),
      (
        PhosphorIcons.puzzlePiece(),
        'Quellen & Add-ons',
        'Anbieter, Erweiterungen und Stream-Auswahl',
        const legacy.Settings(section: 'settings-sources'),
      ),
      (
        PhosphorIcons.globe(),
        'Anbieter & Serverstatus',
        'Verfügbarkeit der bisherigen Streaming-Anbieter',
        const ServerStatusScreen(),
      ),
      (
        PhosphorIcons.brain(),
        'Lokale Erkennung & KI',
        'KI-Anbieter, Modelle, Zugangsdaten und Dateierkennung',
        const LocalAiSettingsScreen(),
      ),
      (
        PhosphorIcons.magnet(),
        'Torrent-Streaming',
        'Verbindungen, Cache und Streaming',
        const legacy.Settings(section: 'settings-torrent'),
      ),
      (
        PhosphorIcons.downloadSimple(),
        'Downloads',
        'Offline ansehen und Downloads verwalten',
        const DesktopSettingsScreen(sections: {4}, title: 'Downloads'),
      ),
      (
        PhosphorIcons.hardDrives(),
        'Speicher & Daten',
        'Lokale Daten, Cache und Sicherungen',
        const legacy.Settings(section: 'settings-storage'),
      ),
      (
        PhosphorIcons.info(),
        'Über AZonne',
        'Version, Lizenzen und Informationen',
        const legacy.Settings(section: 'settings-about'),
      ),
    ];
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.all(tv ? 40 : 24),
          children: [
            Text(
              'Einstellungen',
              style: Theme.of(context).textTheme.headlineLarge,
            ),
            const SizedBox(height: 8),
            Text(
              'Gestalte AZonne so, wie du schaust.',
              style: Theme.of(context).textTheme.bodyLarge,
            ),
            const SizedBox(height: 28),
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 900 ? 2 : 1;
                final width =
                    (constraints.maxWidth - 16 * (columns - 1)) / columns;
                return Wrap(
                  spacing: 16,
                  runSpacing: 16,
                  children: [
                    for (final e in entries)
                      SizedBox(
                        width: width,
                        child: Builder(
                          builder: (context) => Card(
                            margin: EdgeInsets.zero,
                            child: ListTile(
                              minVerticalPadding: tv ? 26 : 18,
                              leading: Icon(e.$1, size: tv ? 36 : 26),
                              title: Text(
                                e.$2,
                                style: TextStyle(
                                  fontSize: tv ? 24 : 18,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Padding(
                                padding: const EdgeInsets.only(top: 6),
                                child: Text(e.$3),
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () {
                                final box =
                                    context.findRenderObject() as RenderBox?;
                                final rect = box == null
                                    ? null
                                    : box.localToGlobal(Offset.zero) & box.size;
                                openSettingsFlyout(context, e.$4, origin: rect);
                              },
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsFlyoutBody extends StatefulWidget {
  const _SettingsFlyoutBody({required this.page});
  final Widget page;
  @override
  State<_SettingsFlyoutBody> createState() => _SettingsFlyoutBodyState();
}

class _SettingsFlyoutBodyState extends State<_SettingsFlyoutBody> {
  final _navigator = GlobalKey<NavigatorState>();
  Future<void> _back() async {
    if (_navigator.currentState?.canPop() == true) {
      await _navigator.currentState!.maybePop();
    } else if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final tv = DesktopExperience.of(context).isTv;
    // A nested MaterialPageRoute disables the outer dialog's DismissIntent.
    // Give keyboard remotes the same back path as the visible toolbar.
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _back,
        const SingleActivator(LogicalKeyboardKey.browserBack): _back,
      },
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _back();
        },
        child: Center(
          child: SizedBox(
            width: size.width * .84,
            height: size.height * .84,
            child: Material(
              clipBehavior: Clip.antiAlias,
              borderRadius: BorderRadius.circular(24),
              elevation: 24,
              child: Column(
                children: [
                  Padding(
                      padding: EdgeInsets.symmetric(
                          horizontal: 16, vertical: tv ? 12 : 6),
                      child: Row(
                        children: [
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              minimumSize: Size(64, tv ? 64 : 36),
                              textStyle: TextStyle(fontSize: tv ? 22 : 14),
                            ),
                            label: const Text('Zurück'),
                            onPressed: _back,
                            icon: Icon(Icons.arrow_back, size: tv ? 28 : 20),
                          ),
                          const Spacer(),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              minimumSize: Size(64, tv ? 64 : 36),
                              textStyle: TextStyle(fontSize: tv ? 22 : 14),
                            ),
                            label: const Text('Schließen'),
                            onPressed: () => Navigator.of(context).pop(),
                            icon: Icon(Icons.close, size: tv ? 28 : 20),
                          ),
                        ],
                      )),
                  const Divider(height: 1),
                  Expanded(
                    child: DialogViewport(
                        builder: (_) => Navigator(
                              key: _navigator,
                              onGenerateRoute: (_) => MaterialPageRoute<void>(
                                  builder: (_) => widget.page),
                            )),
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
