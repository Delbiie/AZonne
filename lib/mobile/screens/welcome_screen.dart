import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../addons/addon_runtime.dart';
import '../../addons/addon_store.dart';
import '../../addons/ui/design_picker.dart';
import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../l10n/live_language.dart';
import '../../l10n/tx.dart';
import '../../provider/settings_provider.dart';
import '../../widgets/app_logo.dart';
import '../widgets/pill_button.dart';

/// The preference that marks the first-run welcome as seen.
const welcomeSeenKey = 'fq_welcome_seen_460';

/// Shows [WelcomeFlow] once, before [child], on a fresh install or the first
/// start after updating to 4.6. Skipping counts as seen.
class FirstRunGate extends StatefulWidget {
  const FirstRunGate({required this.child, this.prefs, super.key});
  final Widget child;
  final Future<SharedPreferences>? prefs;

  @override
  State<FirstRunGate> createState() => _FirstRunGateState();
}

class _FirstRunGateState extends State<FirstRunGate> {
  bool? _seen;
  SharedPreferences? _p;

  @override
  void initState() {
    super.initState();
    (widget.prefs ?? SharedPreferences.getInstance()).then((p) {
      if (!mounted) return;
      _p = p;
      setState(() => _seen = p.getBool(welcomeSeenKey) ?? false);
    }, onError: (_) {
      if (mounted) setState(() => _seen = true);
    });
  }

  void _done() {
    _p?.setBool(welcomeSeenKey, true);
    setState(() => _seen = true);
  }

  @override
  Widget build(BuildContext context) {
    final seen = _seen;
    if (seen == null) {
      return ColoredBox(color: AppPalette.of(context).page);
    }
    return AnimatedSwitcher(
      duration: AppMotion.slow,
      child: seen
          ? KeyedSubtree(key: const ValueKey('app'), child: widget.child)
          : WelcomeFlow(key: const ValueKey('welcome'), onDone: _done),
    );
  }
}

/// Three short steps: language, look, and what the app does for you.
class WelcomeFlow extends StatefulWidget {
  const WelcomeFlow(
      {required this.onDone, this.store, this.initialPage = 0, super.key});
  final VoidCallback onDone;
  final int initialPage;
  final AddonStore? store;

  @override
  State<WelcomeFlow> createState() => _WelcomeFlowState();
}

class _WelcomeFlowState extends State<WelcomeFlow> {
  late final _pages = PageController(initialPage: widget.initialPage);
  late int _page = widget.initialPage;
  static const _count = 3;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int i) => _pages.animateToPage(i,
      duration: AppMotion.medium, curve: AppMotion.enter);

  void _next() => _page == _count - 1 ? widget.onDone() : _go(_page + 1);

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    final accent = Theme.of(context).colorScheme.primary;
    // Back (Android) or Esc/arrow keys (PC) step through the pages instead
    // of closing the app from step 2.
    return PopScope(
      canPop: _page == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _page > 0) _go(_page - 1);
      },
      child: CallbackShortcuts(
        bindings: <ShortcutActivator, VoidCallback>{
          const SingleActivator(LogicalKeyboardKey.arrowRight): () {
            if (_page < _count - 1) _go(_page + 1);
          },
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
            if (_page > 0) _go(_page - 1);
          },
          const SingleActivator(LogicalKeyboardKey.escape): widget.onDone,
        },
        child: Focus(
          autofocus: true,
          child: _scaffold(context, palette, gutter, accent),
        ),
      ),
    );
  }

  Widget _scaffold(
      BuildContext context, AppPalette palette, double gutter, Color accent) {
    return Scaffold(
      backgroundColor: palette.page,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              children: <Widget>[
                Padding(
                  padding: EdgeInsets.fromLTRB(gutter, AppSpace.sm, 4, 0),
                  child: Row(
                    children: <Widget>[
                      for (var i = 0; i < _count; i++)
                        AnimatedContainer(
                          duration: AppMotion.medium,
                          margin: const EdgeInsets.only(right: 6),
                          width: i == _page ? 22 : 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: i == _page ? accent : palette.idleFillStrong,
                            borderRadius: BorderRadius.circular(4),
                          ),
                        ),
                      const Spacer(),
                      TextButton(
                        key: const ValueKey('welcome-skip'),
                        onPressed: widget.onDone,
                        child: Text(tx('Skip'),
                            style: AppType.button
                                .copyWith(color: palette.secondaryText)),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: PageView(
                    controller: _pages,
                    onPageChanged: (i) => setState(() => _page = i),
                    children: <Widget>[
                      _LanguageStep(gutter: gutter),
                      _DesignStep(gutter: gutter, store: widget.store),
                      _ReadyStep(gutter: gutter),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                      gutter, AppSpace.sm, gutter, AppSpace.lg),
                  child: Row(
                    children: <Widget>[
                      if (_page > 0) ...<Widget>[
                        PillButton(
                          key: const ValueKey('welcome-back'),
                          label: tx('Back'),
                          icon: PhosphorIcons.caretLeft(),
                          onPressed: () => _go(_page - 1),
                        ),
                        const SizedBox(width: AppSpace.md),
                      ],
                      Expanded(
                        child: PillButton(
                          key: const ValueKey('welcome-next'),
                          primary: true,
                          label: _page == _count - 1
                              ? tx('Start watching')
                              : tx('Continue'),
                          icon: _page == _count - 1
                              ? PhosphorIcons.play(PhosphorIconsStyle.fill)
                              : null,
                          onPressed: _next,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StepHeader extends StatelessWidget {
  const _StepHeader({required this.title, required this.body});
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(title,
            style: AppType.pageTitle.copyWith(color: palette.foreground)),
        const SizedBox(height: AppSpace.sm),
        Text(body, style: AppType.body.copyWith(color: palette.secondaryText)),
        const SizedBox(height: AppSpace.xxl),
      ],
    );
  }
}

class _LanguageStep extends StatelessWidget {
  const _LanguageStep({required this.gutter});
  final double gutter;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final settings = context.watch<SettingsProvider>();
    return ListView(
      padding: EdgeInsets.fromLTRB(gutter, AppSpace.xxl, gutter, AppSpace.lg),
      children: <Widget>[
        Row(
          children: <Widget>[
            Image.asset('assets/images/logo.png', height: 40),
            const SizedBox(width: 8),
            const ProBadge(height: 20),
          ],
        ),
        const SizedBox(height: AppSpace.xxxl),
        _StepHeader(
          title: tx('Welcome to AZonne'),
          body: tx(
              'Movies and shows from your add-ons, in one place. Pick your language to start.'),
        ),
        for (final (code, name, flag) in const <(String, String, String)>[
          ('de', 'Deutsch', 'assets/images/country_flags/germany.png'),
          ('en', 'English', 'assets/images/country_flags/united-kingdom.png'),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.md),
            child: _ChoiceCard(
              key: ValueKey('welcome-lang-$code'),
              selected: settings.appLanguage == code,
              onTap: () => switchAppLanguage(context, settings, code),
              child: Row(
                children: <Widget>[
                  ClipOval(
                    child: Image.asset(flag,
                        width: 32, height: 32, fit: BoxFit.cover),
                  ),
                  const SizedBox(width: AppSpace.lg),
                  Text(name,
                      style: AppType.cardTitle
                          .copyWith(color: palette.foreground, fontSize: 17)),
                ],
              ),
            ),
          ),
        Text(tx('More languages are in Settings.'),
            style: AppType.metadata.copyWith(color: palette.mutedText)),
      ],
    );
  }
}

class _ChoiceCard extends StatelessWidget {
  const _ChoiceCard(
      {required this.selected,
      required this.onTap,
      required this.child,
      super.key});
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final radius = BorderRadius.circular(AppRadii.card);
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: palette.raisedSurface,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: AnimatedContainer(
            duration: AppMotion.quick,
            padding: const EdgeInsets.symmetric(
                horizontal: AppSpace.lg, vertical: AppSpace.lg),
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(
                  color: selected ? accent : Colors.transparent, width: 2),
            ),
            child: Row(
              children: <Widget>[
                Expanded(child: child),
                Icon(
                  selected
                      ? PhosphorIcons.checkCircle(PhosphorIconsStyle.fill)
                      : PhosphorIcons.circle(),
                  color: selected ? accent : palette.mutedText,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DesignStep extends StatelessWidget {
  const _DesignStep({required this.gutter, this.store});
  final double gutter;
  final AddonStore? store;

  @override
  Widget build(BuildContext context) {
    final s = store ?? addonStore;
    return ListenableBuilder(
      listenable: s,
      builder: (context, _) => ListView(
        padding: EdgeInsets.fromLTRB(gutter, AppSpace.xxl, gutter, AppSpace.lg),
        children: <Widget>[
          _StepHeader(
            title: tx('Choose your look'),
            body: tx(
                'Each style changes the whole app. You can switch any time in Settings › Layout & design.'),
          ),
          for (final d in AppDesign.presets)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.md),
              child: DesignPresetTile(
                design: d,
                selected: s.design.id == d.id,
                onTap: () => chooseDesign(d, store: s),
              ),
            ),
        ],
      ),
    );
  }
}

class _ReadyStep extends StatelessWidget {
  const _ReadyStep({required this.gutter});
  final double gutter;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final points = <(IconData, String, String)>[
      (
        PhosphorIcons.translate(),
        tx('Your language first'),
        tx('Streams and audio in your language, then English, in the best quality there is.'),
      ),
      (
        PhosphorIcons.subtitles(),
        tx('Subtitles only when needed'),
        tx('Off for German and English audio; on by themselves for anything else.'),
      ),
      (
        PhosphorIcons.puzzlePiece(),
        tx('Add-ons bring the catalogue'),
        tx('Find them in Discover › Add-ons. Your list, history and settings stay on this device.'),
      ),
    ];
    return ListView(
      padding: EdgeInsets.fromLTRB(gutter, AppSpace.xxl, gutter, AppSpace.lg),
      children: <Widget>[
        _StepHeader(
          title: tx('You are all set'),
          body: tx('A few things AZonne does for you:'),
        ),
        for (final (icon, title, body) in points)
          Padding(
            padding: const EdgeInsets.only(bottom: AppSpace.xl),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: .16),
                    borderRadius: BorderRadius.circular(AppRadii.card),
                  ),
                  child: Icon(icon, color: accent, size: 22),
                ),
                const SizedBox(width: AppSpace.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(title,
                          style: AppType.cardTitle.copyWith(
                              color: palette.foreground, fontSize: 16)),
                      const SizedBox(height: 4),
                      Text(body,
                          style: AppType.metadata
                              .copyWith(color: palette.mutedText)),
                    ],
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
