import 'package:flutter/material.dart';
import '../../l10n/tx.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../mobile/app/mobile_tabs.dart';
import '../../mobile/widgets/filter_chips.dart';
import '../../mobile/widgets/page_kit.dart';
import '../../mobile/widgets/settings_kit.dart';
import '../addon_classify.dart';
import '../addon_runtime.dart';
import '../addon_store.dart';
import 'active_look.dart';
import 'addon_kit.dart';
import 'addon_widgets.dart';
import 'addons_screen.dart';

/// The Add-on Browser tab: every installed add-on's playlists, one section
/// per add-on, with "see all" and search within. Designs, sounds and
/// layouts are global, so they show here as switches only.
class AddonBrowserScreen extends StatefulWidget {
  const AddonBrowserScreen({super.key});

  @override
  State<AddonBrowserScreen> createState() => _AddonBrowserScreenState();
}

class _AddonBrowserScreenState extends State<AddonBrowserScreen> {
  final _search = TextEditingController();
  String _query = '';
  String? _only; // add-on key

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _manage({bool discover = false}) => Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => AddonsScreen(initialDiscover: discover),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return Scaffold(
      backgroundColor: palette.page,
      body: Column(children: <Widget>[
        SafeArea(
          bottom: false,
          child: Padding(
            padding: EdgeInsetsDirectional.fromSTEB(
                gutter, AppSpace.lg, gutter - 8, AppSpace.sm),
            child: Row(children: <Widget>[
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(tx('Add-on Browser'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.pageTitle
                          .copyWith(color: palette.foreground)),
                ),
              ),
              IconButton(
                tooltip: tx('Discover add-ons'),
                color: palette.foreground,
                icon: Icon(PhosphorIcons.compass()),
                onPressed: () => _manage(discover: true),
              ),
              IconButton(
                tooltip: tx('Manage add-ons'),
                color: palette.foreground,
                icon: Icon(PhosphorIcons.slidersHorizontal()),
                onPressed: _manage,
              ),
            ]),
          ),
        ),
        Expanded(
            child: ListenableBuilder(
          listenable: addonStore,
          builder: (context, _) {
            final refs = addonStore.catalogs();
            final byAddon = <String, List<AddonCatalogRef>>{};
            for (final r in refs) {
              (byAddon[r.addon.key] ??= <AddonCatalogRef>[]).add(r);
            }
            final playlistAddons = addonStore.enabled
                .where((a) => byAddon.containsKey(a.key))
                .toList();
            if (_only != null && !byAddon.containsKey(_only)) _only = null;
            final features = addonStore.all
                .where((a) => a.kind == AddonKind.flixquest)
                .toList();
            final plugins = addonStore.enabled
                .where((a) =>
                    a.kind == AddonKind.stremio && !byAddon.containsKey(a.key))
                .toList();

            if (addonStore.all.isEmpty) {
              return EmptyState(
                icon: PhosphorIcons.puzzlePiece(),
                title: tx('Nothing installed yet'),
                message: tx(
                    'Install playlist add-ons to browse their catalogs here.'),
                actionLabel: tx('Discover add-ons'),
                actionIcon: PhosphorIcons.compass(),
                onAction: () => _manage(discover: true),
              );
            }

            final shown = _only == null
                ? playlistAddons
                : playlistAddons.where((a) => a.key == _only).toList();
            return CustomScrollView(
              controller: MobileTabScope.maybeOf(context)
                  ?.scrollController(MobileTab.addons),
              slivers: <Widget>[
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                        gutter, AppSpace.md, gutter, AppSpace.xs),
                    child: SearchPill(
                      controller: _search,
                      hint: _only == null
                          ? tx('Search your add-ons')
                          : tx('Search {0}', [
                              addonStore.all
                                      .where((a) => a.key == _only)
                                      .firstOrNull
                                      ?.name ??
                                  'add-on'
                            ]),
                      onChanged: (v) => setState(() => _query = v),
                      onClear: () => setState(() => _query = ''),
                    ),
                  ),
                ),
                if (playlistAddons.length > 1)
                  SliverToBoxAdapter(
                    child: FilterChips(chips: <FilterChipSpec>[
                      FilterChipSpec(
                        label: tx('All'),
                        selected: _only == null,
                        onTap: () => setState(() => _only = null),
                      ),
                      for (final a in playlistAddons)
                        FilterChipSpec(
                          label: a.name,
                          selected: _only == a.key,
                          onTap: () => setState(() => _only = a.key),
                        ),
                    ]),
                  ),
                if (_query.trim().length >= 2)
                  SliverToBoxAdapter(
                    child: AddonSearchSection(query: _query, addonKey: _only),
                  )
                else ...<Widget>[
                  if (playlistAddons.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding:
                            const EdgeInsets.symmetric(vertical: AppSpace.xl),
                        child: EmptyState(
                          icon: PhosphorIcons.playlist(),
                          title: tx('No playlists'),
                          message: tx(
                              'None of your enabled add-ons has a catalog to browse. Find one under Discover → Playlists.'),
                          actionLabel: tx('Find playlists'),
                          actionIcon: PhosphorIcons.compass(),
                          onAction: () => _manage(discover: true),
                        ),
                      ),
                    ),
                  for (final a in shown) ...<Widget>[
                    SliverToBoxAdapter(
                      child: _AddonHeader(
                        addon: a,
                        count: byAddon[a.key]!.length,
                      ),
                    ),
                    SliverList.builder(
                      itemCount: byAddon[a.key]!.length,
                      itemBuilder: (context, i) => Padding(
                        padding: const EdgeInsets.only(bottom: AppSpace.rowGap),
                        child: AddonCatalogRow(
                          key: ValueKey<String>(byAddon[a.key]![i].rowId),
                          ref: byAddon[a.key]![i],
                          showAddon: false,
                        ),
                      ),
                    ),
                  ],
                  if (_only == null && plugins.isNotEmpty) ...<Widget>[
                    SliverToBoxAdapter(child: KickerHeading(tx('Plugins'))),
                    SliverList.list(children: <Widget>[
                      for (final a in plugins)
                        ListRow(
                          leading: AddonLogo(
                              url: a.logo, category: AddonCategory.plugins),
                          label: a.name,
                          subtitle: _pluginLine(a),
                        ),
                    ]),
                  ],
                  if (_only == null && features.isNotEmpty) ...<Widget>[
                    SliverToBoxAdapter(
                      child: KickerHeading(
                          tx('Designs, sounds & layouts · whole app')),
                    ),
                    SliverList.list(children: <Widget>[
                      for (final a in features)
                        SwitchRow(
                          icon: categoryIcon(classOf(a).primary),
                          label: a.name,
                          subtitle: categoryLine(classOf(a)),
                          value: a.enabled,
                          onChanged: (v) async {
                            final replaced =
                                await addonStore.setEnabled(a.key, v);
                            if (v && context.mounted) {
                              announceLookSwitch(
                                  context, addonStore, a, replaced);
                            }
                          },
                        ),
                    ]),
                  ],
                  SliverToBoxAdapter(
                    child: ListRow(
                      icon: PhosphorIcons.slidersHorizontal(),
                      label: tx('Manage add-ons'),
                      onTap: _manage,
                    ),
                  ),
                ],
                SliverToBoxAdapter(
                  child: SizedBox(
                      height:
                          MediaQuery.paddingOf(context).bottom + AppSpace.xxl),
                ),
              ],
            );
          },
        )),
      ]),
    );
  }

  static String _pluginLine(InstalledAddon a) {
    final m = a.stremio!;
    return <String>[
      if (m.hasResource('stream')) tx('Streams'),
      if (m.hasResource('subtitles')) tx('Subtitles'),
      if (m.hasResource('meta')) tx('Details'),
      if (m.hasResource('addon_catalog')) tx('Add-on lists'),
    ].join(' · ');
  }
}

class _AddonHeader extends StatelessWidget {
  const _AddonHeader({required this.addon, required this.count});
  final InstalledAddon addon;
  final int count;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, AppSpace.xl, gutter, AppSpace.sm),
      child: Row(children: <Widget>[
        AddonLogo(url: addon.logo, category: AddonCategory.playlists, size: 32),
        const SizedBox(width: AppSpace.md),
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              addon.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.sectionHeader.copyWith(
                  fontFamily: AppType.bold, color: palette.foreground),
            ),
          ),
        ),
        Text(count == 1 ? tx('1 playlist') : tx('{0} playlists', [count]),
            style: AppType.metadata.copyWith(color: palette.mutedText)),
      ]),
    );
  }
}
