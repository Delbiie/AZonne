// The PC layer around the app: keyboard shortcuts, the mouse's back button,
// drag & drop, Ctrl+V of a magnet link, the tray icon and the window title.
// A pass-through on phones and TVs.
import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:tray_manager/tray_manager.dart';

import '../addons/stremio_models.dart';
import '../addons/ui/addon_player_screen.dart';
import '../l10n/tx.dart';
import '../mobile/app/mobile_tabs.dart';
import '../services/app_navigator.dart';
import '../sources/addon_smart_play.dart';
import 'desktop_settings.dart';
import 'ui_zoom.dart';
import 'desktop_window.dart';
import 'key_mods.dart';
import 'drop_intake.dart';
import 'now_playing.dart';
import 'platform.dart';
import 'update_check.dart';
import '../design/toast.dart';

class DesktopAppShell extends StatefulWidget {
  const DesktopAppShell({super.key, required this.child});
  final Widget child;

  /// The command line (a file or a magnet link from Explorer / the browser).
  static List<String> launchArgs = const <String>[];

  @override
  State<DesktopAppShell> createState() => _DesktopAppShellState();
}

class _DesktopAppShellState extends State<DesktopAppShell> with TrayListener {
  bool _dragging = false;
  bool _tray = false;

  NavigatorState? get _nav => AppNavigator.navigatorKey.currentState;

  @override
  void initState() {
    super.initState();
    if (!isDesktop) return;
    NowPlaying.instance.addListener(_nowPlayingChanged);
    DesktopWindow.instance.onCloseRequested = _onClose;
    unawaited(_initTray());
    unawaited(_startupUpdateCheck());
    if (DesktopAppShell.launchArgs.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        Future<void>.delayed(
          const Duration(seconds: 2),
          () => _intake(DesktopAppShell.launchArgs),
        );
      });
    }
  }

  @override
  void dispose() {
    if (isDesktop) {
      NowPlaying.instance.removeListener(_nowPlayingChanged);
      if (_tray) {
        trayManager.removeListener(this);
        unawaited(trayManager.destroy());
      }
    }
    super.dispose();
  }

  Future<void> _startupUpdateCheck() async {
    final s = DesktopSettings.instance;
    if (!s.updateCheck || s.updateUrl.isEmpty) return;
    await Future<void>.delayed(const Duration(seconds: 8));
    final info = await PackageInfo.fromPlatform();
    final u = await checkForUpdate(s.updateUrl, info.version);
    if (u != null) _snack(tx('Version {0} is available.', [u.version]));
  }

  // ---- tray

  Future<void> _initTray() async {
    final s = DesktopSettings.instance;
    if (!s.showTrayIcon) return;
    try {
      await trayManager.setIcon(
        Platform.isWindows
            ? 'assets/desktop/tray.ico'
            : 'assets/desktop/tray.png',
      );
      await trayManager.setToolTip('AZonne');
      trayManager.addListener(this);
      _tray = true;
      await _updateTrayMenu();
    } catch (e) {
      // No tray on this desktop (e.g. a bare X server): the app runs on.
      debugPrint('[tray] unavailable: $e');
    }
  }

  Future<void> _updateTrayMenu() async {
    if (!_tray) return;
    final np = NowPlaying.instance.value;
    try {
      await trayManager.setContextMenu(
        Menu(
          items: <MenuItem>[
            MenuItem(key: 'show', label: tx('Show AZonne')),
            if (np != null) ...<MenuItem>[
              MenuItem.separator(),
              MenuItem(key: 'title', label: np.title, disabled: true),
              MenuItem(
                key: 'toggle',
                label: np.playing ? tx('Pause') : tx('Play'),
              ),
              if (np.hasNext) MenuItem(key: 'next', label: tx('Next episode')),
              MenuItem(key: 'stop', label: tx('Stop')),
            ],
            MenuItem.separator(),
            MenuItem(key: 'quit', label: tx('Quit')),
          ],
        ),
      );
    } catch (e) {
      debugPrint('[tray] menu: $e');
    }
  }

  @override
  void onTrayIconMouseDown() =>
      unawaited(DesktopWindow.instance.showAndFocus());

  @override
  void onTrayIconRightMouseDown() => unawaited(trayManager.popUpContextMenu());

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    final c = NowPlaying.instance.controls;
    switch (menuItem.key) {
      case 'show':
        unawaited(DesktopWindow.instance.showAndFocus());
      case 'toggle':
        c?.togglePlay();
      case 'next':
        c?.next();
      case 'stop':
        c?.stop();
      case 'quit':
        _quitting = true;
        unawaited(windowClose());
    }
  }

  bool _quitting = false;

  Future<void> windowClose() async {
    DesktopWindow.instance.onCloseRequested = null;
    DesktopWindow.instance.onWindowClose();
  }

  /// Close to tray: the window hides and the app keeps playing / seeding.
  Future<bool> _onClose() async {
    if (_quitting || !_tray || !DesktopSettings.instance.closeToTray) {
      return true;
    }
    await DesktopWindow.instance.hideToTray();
    return false;
  }

  String? _lastTitle;
  bool? _lastPlaying;
  void _nowPlayingChanged() {
    final np = NowPlaying.instance.value;
    // Position ticks change the value often; the menu only needs these.
    if (np?.title == _lastTitle && np?.playing == _lastPlaying) return;
    _lastTitle = np?.title;
    _lastPlaying = np?.playing;
    unawaited(_updateTrayMenu());
    if (_tray) {
      unawaited(
        trayManager
            .setToolTip(
              np == null ? 'AZonne' : 'AZonne – ${np.title}',
            )
            .catchError((_) {}),
      );
    }
  }

  // ---- keyboard

  bool _typing() => isTypingInTextField();

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final k = e.logicalKey;
    final mods = KeyMods.current();
    final c = NowPlaying.instance.controls;
    // Media keys (keyboards with play/next keys) while the window has focus.
    if (k == LogicalKeyboardKey.mediaPlayPause) {
      c?.togglePlay();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPlay) {
      c?.play();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaPause) {
      c?.pause();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaTrackNext) {
      c?.next();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.mediaStop) {
      c?.stop();
      return KeyEventResult.handled;
    }
    if (k == LogicalKeyboardKey.f11) {
      unawaited(DesktopWindow.instance.toggleFullScreen());
      return KeyEventResult.handled;
    }

    // Esc in a text field leaves the field; elsewhere it goes back a page,
    // like the mouse back button (dialogs and menus close themselves first).
    if (k == LogicalKeyboardKey.escape) {
      if (_typing()) {
        FocusManager.instance.primaryFocus?.unfocus();
      } else {
        if (_nav?.canPop() ?? false) {
          unawaited(_nav?.maybePop());
        } else {
          MobileTabController.primary?.reselect();
        }
      }
      return KeyEventResult.handled;
    }
    if ((mods.alt && !mods.isAltGr && k == LogicalKeyboardKey.arrowLeft) ||
        k == LogicalKeyboardKey.browserBack ||
        (k == LogicalKeyboardKey.backspace && !_typing())) {
      unawaited(_nav?.maybePop());
      return KeyEventResult.handled;
    }
    switch (resolveDesktopShortcut(
      k,
      mods,
      typing: _typing(),
      character: e.character,
    )) {
      case DesktopShortcut.zoom:
        // Interface size: Ctrl + / Ctrl - / Ctrl 0, as in a browser.
        final window =
            View.of(context).physicalSize / View.of(context).devicePixelRatio;
        final display = UiZoom.displayOf(context);
        final size = display.isEmpty ? window : display;
        unawaited(
          DesktopSettings.instance.update(
            (s) => s.uiScale = UiZoom.step(size, s.uiScale, k),
          ),
        );
        return KeyEventResult.handled;
      case DesktopShortcut.search:
        _openSearch();
        return KeyEventResult.handled;
      case DesktopShortcut.paste:
        unawaited(_paste());
        return KeyEventResult.handled;
      case DesktopShortcut.quit:
        _quitting = true;
        unawaited(windowClose());
        return KeyEventResult.handled;
      case DesktopShortcut.help:
        _showShortcuts();
        return KeyEventResult.handled;
      case null:
        break;
    }
    return KeyEventResult.ignored;
  }

  void _openSearch() {
    final nav = _nav;
    final tabs = MobileTabController.primary;
    if (nav == null || tabs == null) return;
    nav.popUntil((r) => r.isFirst);
    if (tabs.current != MobileTab.search) tabs.select(MobileTab.search);
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null) return;
    await _intake(<String>[text]);
  }

  void _showShortcuts() {
    final ctx = _nav?.overlay?.context;
    if (ctx != null) showShortcutHelp(ctx);
  }

  // ---- drop / paste / command line

  Future<void> _intake(List<String> items) async {
    final intake = await intakeFromPaths(items);
    final nav = _nav;
    if (nav == null) return;
    if (intake == null) {
      _snack(tx('Drop a video file, a .torrent file or a magnet link.'));
      return;
    }
    await DesktopWindow.instance.showAndFocus();
    final ctx = nav.context;
    if (!ctx.mounted) return;
    switch (intake.kind) {
      case IntakeKind.video:
        unawaited(
          nav.push<void>(
            MaterialPageRoute<void>(
              builder: (_) => AddonPlayerScreen(
                stream: StremioStream(
                  url: Uri.file(intake.target).toString(),
                  name: intake.title,
                  fileName: intake.target,
                ),
                urlOverride: intake.target,
                title: intake.title,
                resumeKey: 'file:${intake.target}',
              ),
            ),
          ),
        );
      case IntakeKind.magnet:
        unawaited(
          playAddonStream(
            ctx,
            StremioStream(url: intake.target, name: intake.title),
            type: 'movie',
            ids: <String>['magnet:${infoHashOf(intake.target)}'],
            title: intake.title,
          ),
        );
    }
  }

  void _snack(String text) {
    final ctx = _nav?.overlay?.context;
    if (ctx == null) return;
    showToast(ctx, text);
  }

  @override
  Widget build(BuildContext context) {
    if (!isDesktop) return widget.child;
    return Focus(
      debugLabel: 'DesktopAppShell',
      onKeyEvent: _onKey,
      child: Listener(
        // The mouse's back button goes back a page.
        onPointerDown: (e) {
          if (e.kind == PointerDeviceKind.mouse &&
              e.buttons & kBackMouseButton != 0) {
            unawaited(_nav?.maybePop());
          }
        },
        child: DropTarget(
          onDragEntered: (_) => setState(() => _dragging = true),
          onDragExited: (_) => setState(() => _dragging = false),
          onDragDone: (d) {
            setState(() => _dragging = false);
            unawaited(_intake(<String>[for (final f in d.files) f.path]));
          },
          child: Stack(
            textDirection: TextDirection.ltr,
            children: <Widget>[
              widget.child,
              if (_dragging)
                const Positioned.fill(child: IgnorePointer(child: _DropHint())),
            ],
          ),
        ),
      ),
    );
  }
}

/// The shortcut help (F1, Settings › PC).
Future<void> showShortcutHelp(BuildContext context) => showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tx('Keyboard shortcuts')),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (final row in shortcutRows())
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: <Widget>[
                        SizedBox(
                          width: 200,
                          child: Text(
                            row.$1,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        Expanded(child: Text(row.$2)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tx('Close')),
          ),
        ],
      ),
    );

/// The rows of the shortcut help (F1).
List<(String, String)> shortcutRows() {
  final ctrl = tx('Ctrl');
  return <(String, String)>[
    ('F11', tx('Full screen on / off')),
    ('Esc', tx('Leave full screen')),
    ('Esc, Alt+←, Backspace, ${tx('mouse back button')}', tx('Back')),
    ('$ctrl+F, /', tx('Search')),
    ('$ctrl+V', tx('Play a copied magnet link')),
    ('$ctrl+Q', tx('Quit')),
    (tx('Media keys'), tx('Play / pause, next, stop')),
    (tx('In the player'), ''),
    ('Space, K', tx('Play / pause')),
    ('J / L', tx('Back / forward (seek step)')),
    ('← / →', tx('Seek 5 s (Ctrl: 60 s)')),
    ('↑ / ↓', tx('Volume')),
    ('F, F11', tx('Full screen on / off')),
    ('M', tx('Mute')),
    ('A', tx('Language (audio and subtitles)')),
    ('Shift+A', tx('Next audio track')),
    ('C', tx('Subtitles on / off')),
    ('N', tx('Next episode')),
    ('Q', tx('Queue')),
    ('P, I', tx('Mini player')),
    ('S', tx('Screenshot')),
    ('E', tx('Open in external player')),
    ('< / >', tx('Speed')),
    ('Esc', tx('Close menu / leave player')),
    ('F1', tx('Keyboard shortcuts')),
  ];
}

class _DropHint extends StatelessWidget {
  const _DropHint();

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: Container(
        color: const Color(0xCC000000),
        alignment: Alignment.center,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 28),
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFFFFFFFF), width: 2),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Text(
            tx('Drop to play: video file, .torrent or magnet link'),
            style: const TextStyle(
              color: Color(0xFFFFFFFF),
              fontSize: 22,
              fontWeight: FontWeight.w600,
              decoration: TextDecoration.none,
            ),
          ),
        ),
      ),
    );
  }
}
