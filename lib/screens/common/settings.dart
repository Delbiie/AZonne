import '../../sources/ui/sources_settings_screen.dart';
import '../../sources/ui/resume_cache_screen.dart';
import '../../l10n/tx.dart';
import 'dart:io';
import 'package:flixquest/models/app_colors.dart';
import 'package:flixquest/models/app_mode.dart';
import 'package:flixquest/models/default_home.dart';
import 'package:flixquest/services/globle_method.dart';

import '../../functions/function.dart';
import '/screens/common/language_choose.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import '/provider/settings_provider.dart';
import '/provider/app_dependency_provider.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'player_settings.dart';
import 'about.dart';
import 'downloads_screen.dart';
import 'provider_choose.dart';
import 'server_status_screen.dart';
import 'sync_screen.dart';
import '../../addons/ui/addons_screen.dart';
import '../../addons/addon_runtime.dart';
import '../../addons/ui/design_picker.dart';
import '../../ratings/ratings.dart';
import '../../ratings/ratings_settings_screen.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../mobile/widgets/page_kit.dart';
import '../../mobile/widgets/pill_button.dart';
import '../../mobile/widgets/settings_kit.dart';
import '../../mobile/widgets/wide_sections.dart';
import '../../ui_components/app_ui_components.dart';

class Settings extends StatefulWidget {
  const Settings({this.section, super.key});
  final String? section;

  @override
  State<Settings> createState() => _SettingsState();
}

class _SettingsState extends State<Settings> {
  String initialDropdownValue = 'w500';
  int initialHomeScreenValue = 0;

  String? languageFlag;
  String? languageName;
  String? release;
  bool isBelow33 = true;

  final AppColorsList appColors = AppColorsList();
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void androidVersionCheck() async {
    if (Platform.isAndroid) {
      var androidInfo = await DeviceInfoPlugin().androidInfo;
      var sdkInt = androidInfo.version.sdkInt;
      if (sdkInt >= 33) {
        setState(() {
          isBelow33 = false;
        });
      }
    }
  }

  @override
  void initState() {
    androidVersionCheck();
    super.initState();
  }

  void _push(Widget page) {
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page));
  }

  Widget _paletteSwatch({
    required Color color,
    required Color onColor,
    required bool selected,
    required VoidCallback onTap,
    EdgeInsetsGeometry margin = const EdgeInsetsDirectional.only(end: 14),
    Widget? iconOverride,
  }) {
    return Padding(
      padding: margin,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 50,
          height: 50,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? color : Colors.transparent,
              width: 2.5,
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            child: Center(
              child:
                  iconOverride ??
                  (selected
                      ? Icon(PhosphorIcons.check(), color: onColor)
                      : null),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _pickCustomColor(SettingsProvider settingsValues) async {
    final picked = await showColorPickerSheet(
      context,
      title: tr('custom_color'),
      initialColor: settingsValues.customAppColor > 0
          ? Color(settingsValues.customAppColor)
          : Theme.of(context).colorScheme.primary,
    );
    if (picked == null) return;
    setState(() {
      settingsValues.customAppColor = picked.toARGB32();
      settingsValues.appColorIndex = AppColor.customIndex;
    });
  }

  @override
  Widget build(BuildContext context) {
    final settingsValues = Provider.of<SettingsProvider>(context);
    final palette = AppPalette.of(context);
    final appDependencies = context.watch<AppDependencyProvider>();
    final occasionalCatalog = appDependencies.occasionalThemeCatalog;
    final occasionalThemes = appDependencies.availableOccasionalThemes;

    final langs = appLanguageChoices();

    for (final language in langs) {
      if (language.languageCode.contains(settingsValues.appLanguage)) {
        languageFlag = language.languageFlag;
        languageName = language.languageName;
        break;
      }
    }

    return Scaffold(
      backgroundColor: palette.page,
      appBar: PageAppBar(title: tr('settings')),
      body: _body(context, [
        const SizedBox(height: 12),
        SettingsGroup(
          key: const ValueKey<String>('settings-account'),
          title: Platform.isWindows || Platform.isLinux
              ? 'Sprache & Startseite'
              : tx('Account'),
          children: [
            ListRow(
              onTap: (() {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: ((context) {
                      return const AppLanguageChoose();
                    }),
                  ),
                );
              }),
              icon: PhosphorIcons.translate(),
              label: tr('app_language'),
              showsNext: true,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (languageFlag != null) ...[
                    LanguageFlag(languageFlag!),
                    const SizedBox(width: AppSpace.sm),
                  ],
                  Text(
                    languageName ?? settingsValues.appLanguage,
                    style: AppType.body.copyWith(color: palette.mutedText),
                  ),
                ],
              ),
            ),
            ChoiceRow<DefaultHome>(
              icon: PhosphorIcons.deviceMobile(),
              label: tx('Start page'),
              value: settingsValues.defaultHome,
              options: {
                DefaultHome.home: tr('home'),
                DefaultHome.homeMovies: tr('home_movies'),
                DefaultHome.homeSeries: tr('home_series'),
                DefaultHome.search: tr('search'),
                DefaultHome.mine: tr('my_flixquest'),
              },
              onChanged: (value) =>
                  setState(() => settingsValues.defaultHome = value),
            ),
            if (!Platform.isWindows && !Platform.isLinux)
              ListRow(
                key: const ValueKey<String>('settings-sync'),
                icon: PhosphorIcons.arrowsDownUp(),
                label: tr('sync'),
                onTap: () => _push(const SyncScreen()),
              ),
          ],
        ),
        const SizedBox(height: 24),
        SettingsGroup(
          key: const ValueKey<String>('settings-appearance'),
          title: tr('appearance'),
          children: [
            SettingsSearchTerms(
              terms:
                  '${tx('Layout & design')} ${tx('Whole-app presets in the style of the big streaming apps')} Netflix Prime Apple Disney',
              child: ListenableBuilder(
                listenable: addonStore,
                builder: (context, _) => ListRow(
                  key: const ValueKey<String>('settings-design'),
                  icon: PhosphorIcons.layout(),
                  label: tx('Layout & design'),
                  subtitle: tx(
                    'Whole-app presets in the style of the big streaming apps',
                  ),
                  value: addonStore.design.labelText,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => const DesignPickerScreen(),
                    ),
                  ),
                ),
              ),
            ),
            SettingsSearchTerms(
              terms: '${tx('Ratings')} IMDb TMDB Rotten Tomatoes Metacritic',
              child: ListenableBuilder(
                listenable: RatingsPrefs.instance,
                builder: (context, _) => ListRow(
                  key: const ValueKey<String>('settings-ratings'),
                  icon: PhosphorIcons.star(),
                  label: tx('Ratings'),
                  subtitle: tx('IMDb, TMDB, Rotten Tomatoes and Metacritic'),
                  value: RatingsSettingsScreen.summary(RatingsPrefs.instance),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => const RatingsSettingsScreen(),
                    ),
                  ),
                ),
              ),
            ),
            ChoiceRow<String>(
              icon: PhosphorIcons.moon(),
              label: tr('theme_mode'),
              value: settingsValues.appTheme,
              options: {
                'dark': tr('dark'),
                'light': tr('light'),
                'amoled': tr('amoled'),
              },
              onChanged: (value) =>
                  setState(() => settingsValues.appTheme = value),
            ),
            ListRow(
              icon: PhosphorIcons.palette(),
              label: tx('Accent color'),
              showsNext: false,
            ),
            SettingsSearchTerms(
              terms: tx('Accent color'),
              child: SizedBox(
                width: double.infinity,
                height: 68,
                child: ListView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  scrollDirection: Axis.horizontal,
                  children: [
                    ...appColors
                        .featuredColors(
                          settingsValues.appTheme == 'dark' ||
                              settingsValues.appTheme == 'amoled',
                          selected: settingsValues.appColorIndex,
                        )
                        .map(
                          (AppColor appColor) => _paletteSwatch(
                            color: appColor.cs.primary,
                            onColor: appColor.cs.onPrimary,
                            selected:
                                settingsValues.appColorIndex == appColor.index,
                            onTap: () {
                              final selected =
                                  settingsValues.appColorIndex ==
                                  appColor.index;
                              setState(() {
                                settingsValues.appColorIndex = selected
                                    ? AppColor.defaultIndex
                                    : appColor.index;
                              });
                            },
                          ),
                        ),
                    if (settingsValues.customAppColor > 0)
                      _paletteSwatch(
                        color: Color(settingsValues.customAppColor),
                        onColor:
                            ThemeData.estimateBrightnessForColor(
                                  Color(settingsValues.customAppColor),
                                ) ==
                                Brightness.dark
                            ? Colors.white
                            : Colors.black,
                        selected:
                            settingsValues.appColorIndex ==
                            AppColor.customIndex,
                        onTap: () {
                          final selected =
                              settingsValues.appColorIndex ==
                              AppColor.customIndex;
                          setState(() {
                            settingsValues.appColorIndex = selected
                                ? AppColor.defaultIndex
                                : AppColor.customIndex;
                          });
                        },
                      ),
                    _paletteSwatch(
                      color: palette.idleFill,
                      onColor: palette.foreground,
                      selected: false,
                      margin: EdgeInsets.zero,
                      iconOverride: Icon(
                        PhosphorIcons.plus(),
                        color: palette.foreground,
                      ),
                      onTap: () => _pickCustomColor(settingsValues),
                    ),
                  ],
                ),
              ),
            ),
            if (!isBelow33)
              SwitchRow(
                subtitle: tr('android_12'),
                value: settingsValues.isMaterial3Enabled,
                icon: PhosphorIcons.palette(),
                label: tr('material_theming'),
                onChanged: (bool value) {
                  setState(() {
                    settingsValues.isMaterial3Enabled = value;
                  });
                },
              ),
            ChoiceRow<String>(
              icon: PhosphorIcons.image(),
              label: tx('Poster quality'),
              subtitle: Platform.isWindows || Platform.isLinux
                  ? 'Höhere Qualität für große Bildschirme, kleinere Bilder für langsame Verbindungen.'
                  : tx('Standard is sharp on phones and uses less data.'),
              value: settingsValues.imageQuality,
              // Say what each one is: w500 is still sharp on a
              // phone, it just saves data.
              options: {
                'original/': tx('Original'),
                'w600_and_h900_bestv2/': tr('high'),
                'w500/': tx('Standard'),
              },
              onChanged: (value) =>
                  setState(() => settingsValues.imageQuality = value),
            ),
            if (!Platform.isWindows && !Platform.isLinux)
              ChoiceRow<AppMode>(
                icon: PhosphorIcons.monitor(),
                label: tr('app_mode'),
                subtitle: tr('app_mode_description'),
                value: settingsValues.appMode,
                options: {
                  AppMode.automatic: tr('automatic'),
                  AppMode.television: tr('app_mode_tv'),
                  AppMode.mobile: tr('app_mode_mobile'),
                },
                onChanged: (value) => settingsValues.appMode = value,
              ),
            SwitchRow(
              value: appDependencies.ambientModeEnabled,
              icon: PhosphorIcons.imageSquare(),
              label: tr('ambient_mode'),
              subtitle: tr('ambient_mode_description'),
              onChanged: (value) {
                appDependencies.ambientModeEnabled = value;
              },
            ),
            if (occasionalCatalog.enabled)
              SwitchRow(
                value: appDependencies.occasionalThemeEnabled,
                icon: PhosphorIcons.sparkle(),
                label: tr('seasonal_themes'),
                subtitle: tr('seasonal_themes_description'),
                onChanged: (value) {
                  appDependencies.occasionalThemeEnabled = value;
                },
              ),
            if (occasionalCatalog.enabled &&
                appDependencies.occasionalThemeEnabled &&
                occasionalCatalog.allowUserSelection &&
                occasionalThemes.isNotEmpty)
              SettingsSearchTerms(
                terms: tr('occasional_theme'),
                child: _OccasionalThemeChoiceTile(provider: appDependencies),
              ),
            if (occasionalCatalog.enabled &&
                appDependencies.occasionalThemeEnabled &&
                occasionalCatalog.effectsEnabled &&
                occasionalCatalog.allowUserEffectsToggle)
              SwitchRow(
                value: appDependencies.occasionalEffectsEnabled,
                icon: PhosphorIcons.confetti(),
                label: tr('seasonal_effects'),
                subtitle: tr('seasonal_effects_description'),
                onChanged: (value) {
                  appDependencies.occasionalEffectsEnabled = value;
                },
              ),
          ],
        ),
        const SizedBox(height: 24),
        SettingsGroup(
          key: const ValueKey<String>('settings-playback'),
          title: tx('Playback'),
          children: [
            ListRow(
              key: const ValueKey<String>('settings-player'),
              icon: PhosphorIcons.play(),
              label: tx('Playback'),
              subtitle: tx('Auto-play, quality, audio and subtitles'),
              onTap: () => _push(const PlayerSettings()),
            ),
          ],
        ),
        const SizedBox(height: 24),
        SettingsGroup(
          key: const ValueKey<String>('settings-sources'),
          title: tx('Sources & add-ons'),
          children: [
            ListRow(
              key: const ValueKey<String>('settings-addons'),
              icon: PhosphorIcons.puzzlePiece(),
              label: tx('Add-ons'),
              onTap: () => _push(const AddonsScreen()),
            ),
            ListRow(
              key: const ValueKey<String>('settings-source-prefs'),
              icon: PhosphorIcons.stack(),
              label: tx('Sources'),
              subtitle: tx('Which sources Play may use and how long it waits'),
              onTap: () => _push(
                const SourcesSettingsScreen(
                  sections: <SourcesSection>{SourcesSection.sources},
                ),
              ),
            ),
            ListRow(
              key: const ValueKey<String>('settings-precedence'),
              icon: PhosphorIcons.arrowsDownUp(),
              label: tr('provider_precedence'),
              onTap: () => _push(const ProviderChooseScreen()),
            ),
            SwitchRow(
              subtitle: tr('enable_warning'),
              value: settingsValues.enableProxy,
              icon: PhosphorIcons.globe(),
              label: tr('use_proxy'),
              onChanged: (bool value) async {
                if (value) {
                  final enable = await showConfirmDialog(
                    context,
                    icon: PhosphorIcons.globe(),
                    title: tr('use_proxy_title'),
                    message: tr('use_proxy_detail'),
                    confirmLabel: tr('enable'),
                  );
                  if (enable == true && mounted) {
                    setState(() {
                      settingsValues.enableProxy = value;
                    });
                  }
                } else {
                  setState(() {
                    settingsValues.enableProxy = value;
                  });
                }
              },
            ),
          ],
        ),
        const SizedBox(height: 24),
        SettingsGroup(
          key: const ValueKey<String>('settings-torrent'),
          title: tx('Torrent'),
          children: [
            ListRow(
              key: const ValueKey<String>('settings-torrent-link'),
              icon: PhosphorIcons.magnet(),
              label: tx('Torrent streaming'),
              subtitle: Platform.isWindows || Platform.isLinux
                  ? 'Upload, Verbindungen und Cache'
                  : tx('Wi-Fi only, upload, seeding and cache'),
              onTap: () => _push(const SourcesSettingsScreen.torrent()),
            ),
          ],
        ),
        const SizedBox(height: 24),
        SettingsGroup(
          key: const ValueKey<String>('settings-downloads'),
          title: tx('Downloads'),
          children: [
            ListRow(
              key: const ValueKey<String>('settings-downloaded'),
              icon: PhosphorIcons.downloadSimple(),
              label: tx('Downloaded'),
              onTap: () => _push(const DownloadsScreen()),
            ),
          ],
        ),
        const SizedBox(height: 24),
        SettingsGroup(
          key: const ValueKey<String>('settings-storage'),
          title: tr('storage'),
          children: [
            ListRow(
              icon: PhosphorIcons.eraser(),
              label: tx('Image cache'),
              subtitle: tr('clear_cache'),
              showsNext: false,
              trailing: PillButton(
                label: tr('clear'),
                icon: PhosphorIcons.eraser(),
                onPressed: () async {
                  await clearCache().then((value) {
                    if (!context.mounted) {
                      return;
                    }
                    GlobalMethods.showCustomScaffoldMessage(
                      SnackBar(
                        duration: const Duration(seconds: 1, milliseconds: 500),
                        content: Text(
                          value
                              ? tr('cleared_cache')
                              : tr('cache_doesnt_exist'),
                        ),
                      ),
                      context,
                    );
                  });
                  await clearTempCache().then((value) {
                    if (!context.mounted) {
                      return;
                    }
                    GlobalMethods.showCustomScaffoldMessage(
                      SnackBar(
                        duration: const Duration(seconds: 1, milliseconds: 500),
                        content: Text(
                          value
                              ? tr('cleared_cache')
                              : tr('cache_doesnt_exist'),
                        ),
                      ),
                      context,
                    );
                  });
                },
              ),
            ),
            ListRow(
              key: const ValueKey<String>('settings-torrent-cache'),
              icon: PhosphorIcons.hardDrives(),
              label: tx('Torrent cache'),
              onTap: () => _push(const SourcesSettingsScreen.torrent()),
            ),
            ListRow(
              key: const ValueKey<String>('settings-resume-cache'),
              icon: PhosphorIcons.clockCounterClockwise(),
              label: tx('Resume cache'),
              subtitle: tx('Continue Watching from the last source'),
              onTap: () => _push(const ResumeCacheScreen()),
            ),
          ],
        ),
        const SizedBox(height: 24),
        SettingsGroup(
          key: const ValueKey<String>('settings-about'),
          title: tx('About'),
          children: [
            ListRow(
              key: const ValueKey<String>('settings-server'),
              icon: PhosphorIcons.database(),
              label: tr('check_server'),
              onTap: () => _push(const ServerStatusScreen()),
            ),
            ListRow(
              key: const ValueKey<String>('settings-about-link'),
              icon: PhosphorIcons.info(),
              label: tx('About'),
              onTap: () => _push(const AboutPage()),
            ),
          ],
        ),
        const SizedBox(height: 24),
      ]),
    );
  }

  static final Map<String, IconData Function()> _groupIcons =
      <String, IconData Function()>{
        'settings-account': PhosphorIcons.userCircle,
        'settings-appearance': PhosphorIcons.palette,
        'settings-playback': PhosphorIcons.playCircle,
        'settings-sources': PhosphorIcons.puzzlePiece,
        'settings-torrent': PhosphorIcons.magnet,
        'settings-downloads': PhosphorIcons.downloadSimple,
        'settings-storage': PhosphorIcons.hardDrives,
        'settings-about': PhosphorIcons.info,
      };

  /// Phone / tablet: one readable column. PC (wide): categories on the
  /// left and the groups in two columns.
  Widget _body(BuildContext context, List<Widget> sections) {
    if (widget.section != null) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: [
          for (final group in sections.whereType<SettingsGroup>())
            if ((group.key as ValueKey<String>?)?.value == widget.section)
              group,
        ],
      );
    }
    if (!WideSections.isWide(context)) {
      return AppResponsiveContent(
        padding: EdgeInsets.zero,
        maxWidth: 760,
        child: _searchable(context, sections),
      );
    }
    final palette = AppPalette.of(context);
    final q = _query.trim();
    final groups = <SettingsGroup>[
      for (final g in sections.whereType<SettingsGroup>())
        if (q.isEmpty || g.visibleFor(q).isNotEmpty) g,
    ];
    return SettingsSearch(
      query: q,
      child: WideSections(
        key: const ValueKey<String>('settings-wide'),
        sections: <WideSection>[
          for (final g in groups)
            WideSection.group(
              g,
              icon: _groupIcons[(g.key as ValueKey<String>?)?.value]?.call(),
            ),
        ],
        header: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SearchPill(
              key: const ValueKey<String>('settings-search'),
              controller: _search,
              hint: tx('Search settings'),
              onChanged: (v) => setState(() => _query = v),
            ),
            if (groups.isEmpty)
              Padding(
                key: const ValueKey<String>('settings-search-empty'),
                padding: const EdgeInsets.symmetric(vertical: AppSpace.xl),
                child: Text(
                  tx('No setting matches “{0}”.', [q]),
                  textAlign: TextAlign.center,
                  style: AppType.body.copyWith(color: palette.mutedText),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// The settings list under a search box. While searching, only groups
  /// with a matching row show (each with just those rows), and a plain
  /// line says when nothing matches.
  Widget _searchable(BuildContext context, List<Widget> sections) {
    final palette = AppPalette.of(context);
    final q = _query.trim();
    final List<Widget> shown;
    if (q.isEmpty) {
      shown = sections;
    } else {
      shown = <Widget>[
        const SizedBox(height: 12),
        for (final g in sections.whereType<SettingsGroup>())
          if (g.visibleFor(q).isNotEmpty) ...<Widget>[
            g,
            const SizedBox(height: 24),
          ],
      ];
      if (shown.length == 1) {
        shown.add(
          Padding(
            key: const ValueKey<String>('settings-search-empty'),
            padding: const EdgeInsets.symmetric(vertical: AppSpace.xl),
            child: Text(
              tx('No setting matches “{0}”.', [q]),
              textAlign: TextAlign.center,
              style: AppType.body.copyWith(color: palette.mutedText),
            ),
          ),
        );
      }
    }
    return SettingsSearch(
      query: q,
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          AppSpace.gutter(context),
          AppSpace.sm,
          AppSpace.gutter(context),
          AppSpace.xxxl + MediaQuery.paddingOf(context).bottom,
        ),
        children: <Widget>[
          SearchPill(
            key: const ValueKey<String>('settings-search'),
            controller: _search,
            hint: tx('Search settings'),
            onChanged: (v) => setState(() => _query = v),
          ),
          const SizedBox(height: 8),
          ...shown,
        ],
      ),
    );
  }
}

class _OccasionalThemeChoiceTile extends StatelessWidget {
  const _OccasionalThemeChoiceTile({required this.provider});

  final AppDependencyProvider provider;

  String get _selectedLabel {
    if (provider.selectedOccasionalThemeId == 'automatic') {
      return tr('automatic');
    }
    for (final theme in provider.availableOccasionalThemes) {
      if (theme.id == provider.selectedOccasionalThemeId) {
        return theme.displayName;
      }
    }
    return tr('automatic');
  }

  @override
  Widget build(BuildContext context) {
    return ListRow(
      onTap: () => _showChoices(context),
      icon: PhosphorIcons.sparkle(),
      label: tr('occasional_theme'),
      subtitle: tr('seasonal_theme_selection_description'),
      value: _selectedLabel,
    );
  }

  Future<void> _showChoices(BuildContext context) {
    return showAppSheet<void>(
      context,
      builder: (sheetContext) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetContext).height * .78,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: EdgeInsets.only(
            bottom: MediaQuery.paddingOf(sheetContext).bottom + AppSpace.lg,
          ),
          children: [
            SheetTitle(tr('occasional_theme')),
            _OccasionalThemeOption(
              title: tr('automatic'),
              description: tr('automatic_theme_description'),
              colors: const [],
              selected: provider.selectedOccasionalThemeId == 'automatic',
              onTap: () {
                provider.selectOccasionalTheme('automatic');
                Navigator.pop(sheetContext);
              },
            ),
            for (final theme in provider.availableOccasionalThemes)
              _OccasionalThemeOption(
                title: theme.displayName,
                description: theme.description.isEmpty
                    ? tr('active_seasonal_theme')
                    : theme.description,
                colors: [
                  theme.primaryColor,
                  theme.secondaryColor,
                  theme.tertiaryColor,
                ],
                selected: provider.selectedOccasionalThemeId == theme.id,
                onTap: () {
                  provider.selectOccasionalTheme(theme.id);
                  Navigator.pop(sheetContext);
                },
              ),
          ],
        ),
      ),
    );
  }
}

class _OccasionalThemeOption extends StatelessWidget {
  const _OccasionalThemeOption({
    required this.title,
    required this.description,
    required this.colors,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final String description;
  final List<Color> colors;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    final titleColor = selected ? palette.onFocus : palette.foreground;
    final detailColor = selected
        ? palette.onFocus.withValues(alpha: .72)
        : palette.mutedText;
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.sm),
      child: Material(
        color: selected ? palette.focusFill : palette.idleFill,
        borderRadius: BorderRadius.circular(AppRadii.card),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadii.card),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                SizedBox(
                  width: 48,
                  height: 34,
                  child: colors.isEmpty
                      ? Icon(
                          PhosphorIcons.magicWand(),
                          color: selected ? palette.onFocus : palette.mutedText,
                        )
                      : Stack(
                          children: [
                            for (var index = 0; index < colors.length; index++)
                              Positioned(
                                left: index * 11.0,
                                top: index.isOdd ? 7 : 1,
                                child: Container(
                                  width: 25,
                                  height: 25,
                                  decoration: BoxDecoration(
                                    color: colors[index],
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: selected
                                          ? palette.focusFill
                                          : palette.surface,
                                      width: 2,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: AppType.cardTitle.copyWith(
                          fontSize: 15,
                          color: titleColor,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppType.metadata.copyWith(color: detailColor),
                      ),
                    ],
                  ),
                ),
                if (selected)
                  Icon(PhosphorIcons.check(), color: palette.onFocus),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
