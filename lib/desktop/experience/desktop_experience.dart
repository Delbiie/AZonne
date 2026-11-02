import '../../gamepad/pad_core.dart';
import '../platform.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../desktop_window.dart';

enum DesktopMode { pc, television }

/// Local to this installation. Never include these keys in cloud preferences.
class DesktopExperience extends ChangeNotifier {
  DesktopExperience._();
  static final instance = DesktopExperience._();
  static const duration = Duration(milliseconds: 200);
  static const modeKey = 'azonne.device.mode';
  static const setupKey = 'azonne.device.setupComplete';
  DesktopMode _mode = DesktopMode.television;
  bool _setupComplete = false;
  bool _switching = false;
  SharedPreferences? _preferences;
  bool _watchingControllers = false;
  DesktopMode get mode => _mode;
  bool get isTv => _mode == DesktopMode.television;
  bool get setupComplete => _setupComplete;
  bool get switching => _switching;

  Future<void> load() async {
    _preferences = await SharedPreferences.getInstance();
    _setupComplete = _preferences!.getBool(setupKey) ?? false;
    _mode = _setupComplete && _preferences!.getString(modeKey) == 'pc'
        ? DesktopMode.pc
        : DesktopMode.television;
    if (!_watchingControllers) {
      _watchingControllers = true;
      GamepadInput.instance.connections.addListener(_controllerConnected);
    }
    notifyListeners();
  }

  void _controllerConnected() {
    if (isTv || !_setupComplete) return;
    unawaited(select(DesktopMode.television).catchError((Object _) {}));
  }

  Future<void> select(DesktopMode value, {bool finishSetup = false}) async {
    if (_switching) return;
    _switching = true;
    final previous = _mode;
    _mode = value;
    notifyListeners();
    try {
      if (value == DesktopMode.television &&
          DesktopWindow.instance.compact.value) {
        await DesktopWindow.instance.setCompact(false);
      }
      await DesktopWindow.instance.setFullScreen(isTv);
      // A failed native request must not leave TV mode in a regular window.
      if (isTv && !DesktopWindow.instance.fullScreen.value) {
        _mode = previous;
        throw StateError('Vollbild konnte nicht aktiviert werden.');
      }
      await _preferences?.setString(modeKey, value.name);
      if (finishSetup) {
        await _preferences?.setBool(setupKey, true);
        _setupComplete = true;
      }
    } catch (_) {
      _mode = previous;
      // Restore the previous experience when the OS rejects the change.
      try {
        await DesktopWindow.instance
            .setFullScreen(previous == DesktopMode.television);
      } catch (_) {}
      rethrow;
    } finally {
      _switching = false;
      notifyListeners();
    }
  }

  Future<void> toggle() =>
      select(isTv ? DesktopMode.pc : DesktopMode.television);

  static DesktopExperience of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<DesktopExperienceScope>()
          ?.notifier ??
      instance;

  int columns(double width, {bool landscape = false}) {
    // The requested 12/8 counts apply to portrait posters. Wide cards need
    // room for their title and playback controls, particularly on a TV.
    if (landscape) {
      return isTv
          ? math.max(2, math.min(6, (width / 260).floor()))
          : math.max(2, math.min(8, (width / 200).floor()));
    }
    return isTv
        ? math.max(3, math.min(8, (width / 170).floor()))
        : math.max(3, math.min(12, (width / 108).floor()));
  }
}

class DesktopExperienceScope extends InheritedNotifier<DesktopExperience> {
  DesktopExperienceScope({required super.child, super.key})
      : super(notifier: DesktopExperience.instance);
}

/// Keeps the Navigator and every live player mounted across mode changes.
class DesktopExperienceHost extends StatefulWidget {
  const DesktopExperienceHost({required this.child, super.key});
  final Widget child;
  @override
  State<DesktopExperienceHost> createState() => _DesktopExperienceHostState();
}

class _DesktopExperienceHostState extends State<DesktopExperienceHost>
    with SingleTickerProviderStateMixin {
  String? _error;
  late final AnimationController _transition = AnimationController(
    vsync: this,
    duration: DesktopExperience.duration,
    value: 1,
  );
  late DesktopMode _lastMode;
  late final Animation<double> _motion =
      _transition.drive(CurveTween(curve: Curves.easeOutCubic));
  late final Animation<double> _opacity =
      _motion.drive(Tween<double>(begin: .72, end: 1));
  late final Animation<double> _scale =
      _motion.drive(Tween<double>(begin: .985, end: 1));

  void _modeChanged() {
    final next = DesktopExperience.instance.mode;
    if (_lastMode == next) return;
    _lastMode = next;
    if (MediaQuery.maybeOf(context)?.disableAnimations ?? false) {
      _transition.value = 1;
    } else {
      _transition.forward(from: 0);
    }
  }

  @override
  void initState() {
    super.initState();
    _lastMode = DesktopExperience.instance.mode;
    if (!isDesktop) return;
    DesktopExperience.instance.addListener(_modeChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      try {
        await DesktopWindow.instance.setFullScreen(
          DesktopExperience.instance.isTv,
        );
      } catch (_) {
        if (mounted)
          setState(
            () => _error =
                'Vollbild ist momentan nicht verfügbar. Bitte erneut versuchen.',
          );
      }
    });
  }

  @override
  void dispose() {
    DesktopExperience.instance.removeListener(_modeChanged);
    _transition.dispose();
    super.dispose();
  }

  Future<void> _choose(DesktopMode mode) async {
    try {
      await DesktopExperience.instance.select(mode, finishSetup: true);
    } catch (_) {
      if (mounted)
        setState(
          () => _error =
              'Der Ansichtswechsel hat nicht funktioniert. Bitte erneut versuchen.',
        );
    }
  }

  @override
  Widget build(BuildContext context) => !isDesktop
      ? widget.child
      : DesktopExperienceScope(
          child: ListenableBuilder(
            listenable: DesktopExperience.instance,
            builder: (context, _) {
              final experience = DesktopExperience.of(context);
              final theme = Theme.of(context);
              final tv = experience.isTv;
              ButtonStyle buttonStyle(ButtonStyle? inherited) {
                final base = inherited ?? const ButtonStyle();
                return base.copyWith(
                  minimumSize: WidgetStatePropertyAll(Size(64, tv ? 60 : 36)),
                  textStyle: tv
                      ? WidgetStateProperty.resolveWith((states) =>
                          (base.textStyle?.resolve(states) ??
                                  theme.textTheme.labelLarge ??
                                  const TextStyle())
                              .copyWith(fontSize: 22))
                      : base.textStyle,
                );
              }

              return AnimatedTheme(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : DesktopExperience.duration,
                data: theme.copyWith(
                  textTheme: theme.textTheme
                      .apply(
                        fontSizeFactor: tv ? 1.18 : 1,
                      )
                      .copyWith(
                        bodyLarge: tv
                            ? theme.textTheme.bodyLarge?.copyWith(fontSize: 22)
                            : null,
                        bodyMedium: tv
                            ? theme.textTheme.bodyMedium?.copyWith(fontSize: 20)
                            : null,
                        bodySmall: tv
                            ? theme.textTheme.bodySmall?.copyWith(fontSize: 18)
                            : null,
                      ),
                  iconTheme: theme.iconTheme.copyWith(size: tv ? 28 : 22),
                  iconButtonTheme: IconButtonThemeData(
                      style:
                          (theme.iconButtonTheme.style ?? const ButtonStyle())
                              .copyWith(
                    minimumSize:
                        WidgetStatePropertyAll(Size.square(tv ? 64 : 40)),
                    iconSize: WidgetStatePropertyAll(tv ? 30 : 22),
                  )),
                  elevatedButtonTheme: ElevatedButtonThemeData(
                      style: buttonStyle(theme.elevatedButtonTheme.style)),
                  filledButtonTheme: FilledButtonThemeData(
                      style: buttonStyle(theme.filledButtonTheme.style)),
                  outlinedButtonTheme: OutlinedButtonThemeData(
                      style: buttonStyle(theme.outlinedButtonTheme.style)),
                  textButtonTheme: TextButtonThemeData(
                      style: buttonStyle(theme.textButtonTheme.style)),
                  chipTheme: tv
                      ? theme.chipTheme.copyWith(
                          labelStyle: (theme.chipTheme.labelStyle ??
                                  theme.textTheme.labelLarge)
                              ?.copyWith(fontSize: 20),
                          secondaryLabelStyle:
                              (theme.chipTheme.secondaryLabelStyle ??
                                      theme.chipTheme.labelStyle ??
                                      theme.textTheme.labelLarge)
                                  ?.copyWith(fontSize: 20),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 12),
                        )
                      : theme.chipTheme,
                  listTileTheme: theme.listTileTheme.copyWith(
                    minVerticalPadding: tv ? 18 : 8,
                    dense: tv ? false : null,
                    titleTextStyle: tv
                        ? (theme.listTileTheme.titleTextStyle ??
                                theme.textTheme.bodyLarge)
                            ?.copyWith(fontSize: 22)
                        : null,
                    subtitleTextStyle: tv
                        ? (theme.listTileTheme.subtitleTextStyle ??
                                theme.textTheme.bodyMedium)
                            ?.copyWith(fontSize: 18)
                        : null,
                  ),
                  dialogTheme: theme.dialogTheme.copyWith(
                    titleTextStyle: tv
                        ? (theme.dialogTheme.titleTextStyle ??
                                theme.textTheme.headlineSmall)
                            ?.copyWith(fontSize: 28)
                        : null,
                    contentTextStyle: tv
                        ? (theme.dialogTheme.contentTextStyle ??
                                theme.textTheme.bodyMedium)
                            ?.copyWith(fontSize: 22)
                        : null,
                  ),
                  visualDensity:
                      tv ? VisualDensity.standard : VisualDensity.compact,
                  materialTapTargetSize: tv
                      ? MaterialTapTargetSize.padded
                      : MaterialTapTargetSize.shrinkWrap,
                ),
                // Animate the existing surface without replacing Navigator,
                // player, scroll controllers or focused text fields.
                child: FadeTransition(
                    opacity: _opacity,
                    child: ScaleTransition(
                        scale: _scale,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ExcludeFocus(
                              excluding: !experience.setupComplete,
                              child: ExcludeSemantics(
                                excluding: !experience.setupComplete,
                                child: widget.child,
                              ),
                            ),
                            if (!experience.setupComplete)
                              Positioned.fill(
                                child: Material(
                                  color: theme.colorScheme.surface,
                                  child: Center(
                                    child: SingleChildScrollView(
                                      padding: const EdgeInsets.all(48),
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          maxWidth: 960,
                                        ),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              'AZonne',
                                              style: theme
                                                  .textTheme.displayLarge
                                                  ?.copyWith(
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                            const SizedBox(height: 20),
                                            Text(
                                              'Wie möchtest du schauen?',
                                              style:
                                                  theme.textTheme.headlineLarge,
                                            ),
                                            const SizedBox(height: 16),
                                            const Text(
                                              'Wähle mit Maus, Pfeiltasten oder Controller. Du kannst die Ansicht jederzeit oben rechts wechseln.',
                                              textAlign: TextAlign.center,
                                              style: TextStyle(fontSize: 22),
                                            ),
                                            const SizedBox(height: 40),
                                            Wrap(
                                              spacing: 24,
                                              runSpacing: 24,
                                              alignment: WrapAlignment.center,
                                              children: [
                                                _modeChoice(
                                                  Icons.desktop_windows_rounded,
                                                  'PC',
                                                  'Kompaktes Raster · Maus & Tastatur',
                                                  DesktopMode.pc,
                                                ),
                                                _modeChoice(
                                                  Icons.tv_rounded,
                                                  'TV',
                                                  'Große Elemente · Controller & Fernbedienung',
                                                  DesktopMode.television,
                                                ),
                                              ],
                                            ),
                                            if (_error != null)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                    top: 24),
                                                child: Text(
                                                  _error!,
                                                  style: TextStyle(
                                                    color:
                                                        theme.colorScheme.error,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ))),
              );
            },
          ),
        );

  Widget _modeChoice(
    IconData icon,
    String title,
    String description,
    DesktopMode mode,
  ) =>
      SizedBox(
        width: 400,
        height:
            300 * math.max(1, MediaQuery.textScalerOf(context).scale(18) / 18),
        child: OutlinedButton(
          autofocus: mode == DesktopMode.television,
          onPressed:
              DesktopExperience.instance.switching ? null : () => _choose(mode),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.all(32),
            minimumSize: const Size(300, 210),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 56),
              const SizedBox(height: 16),
              Text(
                title,
                style:
                    const TextStyle(fontSize: 30, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 64 *
                    math.max(
                        1, MediaQuery.textScalerOf(context).scale(18) / 18),
                child: Text(description,
                    textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 18)),
              ),
            ],
          ),
        ),
      );
}

class DesktopModeButton extends StatelessWidget {
  const DesktopModeButton({super.key});
  @override
  Widget build(BuildContext context) {
    final experience = DesktopExperience.of(context);
    return IconButton(
      tooltip: experience.isTv
          ? 'TV-Ansicht · Zu PC wechseln'
          : 'PC-Ansicht · Zu TV wechseln',
      onPressed: experience.switching
          ? null
          : () async {
              try {
                await experience.toggle();
              } catch (_) {
                if (context.mounted)
                  ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Die Ansicht konnte nicht gewechselt werden.',
                      ),
                    ),
                  );
              }
            },
      icon: AnimatedSwitcher(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : DesktopExperience.duration,
        child: Icon(
          experience.isTv ? Icons.tv_rounded : Icons.desktop_windows_rounded,
          key: ValueKey(experience.mode),
        ),
      ),
    );
  }
}
