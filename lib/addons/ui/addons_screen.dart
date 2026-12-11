import 'dart:async';
import '../../l10n/tx.dart';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../design/skeleton.dart';
import '../../mobile/widgets/wide_sections.dart';
import '../../mobile/widgets/filter_chips.dart';
import '../../mobile/widgets/page_kit.dart';
import '../../mobile/widgets/pill_button.dart';
import '../../mobile/widgets/settings_kit.dart';
import '../addon_classify.dart';
import '../addon_discovery.dart';
import '../addon_runtime.dart';
import '../addon_store.dart';
import '../addon_taxonomy.dart';
import '../stremio_client.dart';
import 'active_look.dart';
import 'addon_kit.dart';
import 'addon_setup.dart';
import 'addon_sync_tile.dart';
import 'addon_widgets.dart';
import 'package:flixquest/perf/settled_future.dart';

enum _View { installed, discover }

/// Add-ons: the installed list (enable, reorder, delete), add by URL or
/// pasted JSON, and Discover across the add-on sources.
class AddonsScreen extends StatefulWidget {
  const AddonsScreen({this.initialDiscover = false, this.discovery, super.key});
  final bool initialDiscover;

  /// Where Discover looks; the app's own sources by default.
  final AddonDiscovery? discovery;

  @override
  State<AddonsScreen> createState() => _AddonsScreenState();
}

class _AddonsScreenState extends State<AddonsScreen> {
  late _View _view = widget.initialDiscover ? _View.discover : _View.installed;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return Scaffold(
      backgroundColor: palette.page,
      appBar: PageAppBar(
        title: tx('Add-ons'),
        kicker: tx('AZonne'),
        actions: <Widget>[
          IconButton(
            tooltip: tx('Add by URL or JSON'),
            icon: Icon(PhosphorIcons.plus()),
            onPressed: () => showAddAddonSheet(context),
          ),
          IconButton(
            tooltip: tx('Refresh manifests'),
            icon: Icon(PhosphorIcons.arrowClockwise()),
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar();
              final n = await addonStore.refreshAll();
              AddonCatalogRow.clearCache();
              messenger.showSnackBar(
                  SnackBar(content: Text(tx('Refreshed {0} add-on(s).', [n]))));
            },
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Padding(
            padding: EdgeInsets.fromLTRB(gutter, 4, gutter, 8),
            child: SegmentSwitch<_View>(
              segments: <Segment<_View>>[
                Segment(_View.installed, tx('Installed'),
                    icon: PhosphorIcons.puzzlePiece()),
                Segment(_View.discover, tx('Discover'),
                    icon: PhosphorIcons.compass()),
              ],
              selected: _view,
              onChanged: (v) => setState(() => _view = v),
            ),
          ),
        ),
      ),
      body: IndexedStack(
        index: _view.index,
        children: <Widget>[
          const _InstalledView(),
          DiscoverAddonsView(discovery: widget.discovery),
        ],
      ),
    );
  }
}

Future<void> installWithFeedback(
  BuildContext context,
  Future<InstalledAddon> Function() job,
) async {
  await installOrSetUp(context, job);
}

Future<void> showAddAddonSheet(BuildContext context) =>
    showAppSheet<void>(context, builder: (_) => const _AddSheet());

class _AddSheet extends StatefulWidget {
  const _AddSheet();
  @override
  State<_AddSheet> createState() => _AddSheetState();
}

class _AddSheetState extends State<_AddSheet> {
  final _url = TextEditingController();
  final _json = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _url.dispose();
    _json.dispose();
    super.dispose();
  }

  Future<void> _run(Future<InstalledAddon> Function() job) async {
    setState(() => _busy = true);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    try {
      final a = await job();
      AddonCatalogRow.clearCache();
      navigator.pop();
      messenger.showSnackBar(SnackBar(
          content: Text(tx('Installed {0}.', [addonDisplayName(a.name)]))));
    } on AddonNeedsSetupException catch (e) {
      navigator.pop();
      unawaited(openAddonSetupIn(navigator,
          manifestUrl: e.manifestUrl,
          manifest: e.manifest,
          configurePage: e.configurePage,
          reason: e.message));
    } on AddonInstallException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } catch (e) {
      messenger.showSnackBar(
          SnackBar(content: Text(tx('Install failed: {0}', [e]))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  InputDecoration _field(BuildContext context, String hint) {
    final palette = AppPalette.of(context);
    return InputDecoration(
      hintText: hint,
      hintStyle: AppType.body.copyWith(color: palette.mutedText),
      filled: true,
      fillColor: palette.idleFill,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadii.hero),
        borderSide: BorderSide.none,
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SheetTitle(tx('Add an add-on')),
            KickerHeading(tx('By URL'),
                padding: const EdgeInsets.only(bottom: 8)),
            Text(
              tx('A Stremio manifest.json, stremio:// link or setup (/configure) page, or a AZonne add-on JSON URL.'),
              style: AppType.metadata.copyWith(color: palette.mutedText),
            ),
            const SizedBox(height: AppSpace.sm),
            TextField(
              controller: _url,
              keyboardType: TextInputType.url,
              autocorrect: false,
              style: AppType.body.copyWith(color: palette.foreground),
              decoration: _field(context, 'https://…/manifest.json').copyWith(
                suffixIcon: IconButton(
                  tooltip: tx('Paste'),
                  icon: Icon(PhosphorIcons.clipboardText()),
                  onPressed: () async {
                    final d = await Clipboard.getData(Clipboard.kTextPlain);
                    if (d?.text != null) _url.text = d!.text!.trim();
                  },
                ),
              ),
            ),
            const SizedBox(height: AppSpace.md),
            PillButton(
              label: tx('Install from URL'),
              icon: PhosphorIcons.downloadSimple(),
              primary: true,
              busy: _busy,
              onPressed: _busy
                  ? null
                  : () {
                      if (_url.text.trim().isEmpty) return;
                      _run(() => addonStore.installFromUrl(_url.text));
                    },
            ),
            KickerHeading(tx('Paste JSON'),
                padding: const EdgeInsets.only(top: AppSpace.xl, bottom: 8)),
            Text(
              tx('A AZonne add-on (design, sounds, layout). Stremio manifests need their URL.'),
              style: AppType.metadata.copyWith(color: palette.mutedText),
            ),
            const SizedBox(height: AppSpace.sm),
            TextField(
              controller: _json,
              minLines: 4,
              maxLines: 10,
              autocorrect: false,
              style: AppType.metadata
                  .copyWith(fontFamily: 'monospace', color: palette.foreground),
              decoration:
                  _field(context, '{ "flixquest": 1, "id": "my.theme", … }'),
            ),
            const SizedBox(height: AppSpace.md),
            PillButton(
              label: tx('Install JSON'),
              icon: PhosphorIcons.code(),
              onPressed: _busy
                  ? null
                  : () {
                      if (_json.text.trim().isEmpty) return;
                      _run(() => addonStore.installJson(_json.text));
                    },
            ),
          ],
        ),
      ),
    );
  }
}

AddonClass classOf(InstalledAddon a) => a.kind == AddonKind.flixquest
    ? classifyAZonne(a.flixquest!)
    : classifyStremio(a.stremio!);

class _InstalledView extends StatelessWidget {
  const _InstalledView();

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return ListenableBuilder(
      listenable: addonStore,
      builder: (context, _) {
        final addons = addonStore.all;
        if (addons.isEmpty) {
          return EmptyState(
            icon: PhosphorIcons.puzzlePiece(),
            title: tx('No add-ons yet'),
            message: tx(
                'Add playlists, stream plugins, designs, sounds and layouts from Discover, or add one by URL.'),
            actionLabel: tx('Add by URL'),
            actionIcon: PhosphorIcons.plus(),
            onAction: () => showAddAddonSheet(context),
          );
        }
        final classic = AppDesign.of(context).isClassic;
        final apple = AppDesign.of(context).kind == DesignKind.apple;
        final order = tx(
            'Load order: the top add-on wins for rows and streams. Drag the handle to reorder.');
        // PC: the list on the left, the look panel and device sync in a
        // side column instead of a single full-width stack.
        final wide = WideSections.isWide(context);
        final sync = SettingsGroup(
          title: tx('Your devices'),
          children: const <Widget>[AddonSyncTile()],
        );
        final list = ReorderableListView.builder(
          padding: EdgeInsets.only(
              bottom: MediaQuery.paddingOf(context).bottom + 96),
          buildDefaultDragHandles: false,
          header: Padding(
            padding:
                EdgeInsets.fromLTRB(gutter, AppSpace.md, gutter, AppSpace.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                if (!wide) ...<Widget>[
                  ActiveLookPanel(store: addonStore),
                  const SizedBox(height: AppSpace.md),
                  const SizedBox(height: AppSpace.md),
                ],
                SettingsGroup.headingOf(context, tx('Installed')),
              ],
            ),
          ),
          // The same place on every design: under the list it explains.
          footer: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: EdgeInsetsDirectional.fromSTEB(
                    gutter + (apple ? 16 : (classic ? 0 : 4)), 8, gutter, 0),
                child: Text(order,
                    style: AppType.metadata.copyWith(color: palette.mutedText)),
              ),
              if (!wide)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                      gutter, AppSpace.lg, gutter, AppSpace.sm),
                  child: sync,
                ),
            ],
          ),
          itemCount: addons.length,
          onReorder: (a, b) {
            addonStore.reorder(a, b);
            AddonCatalogRow.clearCache();
          },
          itemBuilder: (context, i) {
            final a = addons[i];
            final c = classOf(a);
            final row = ListRow(
              leading: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  ReorderableDragStartListener(
                    index: i,
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: Icon(PhosphorIcons.dotsSixVertical(),
                          color: palette.mutedText,
                          semanticLabel: tx('Reorder')),
                    ),
                  ),
                  AddonLogo(url: a.logo, category: c.primary),
                ],
              ),
              label: addonDisplayName(a.name),
              subtitle: a.needsSetupAgain
                  ? tx('Set up again: its keys were not found')
                  : '${categoryLine(c)} · v${a.version}'
                      '${a.setup != null ? ' · set up' : ''}',
              onTap: () => _details(context, a, c),
              trailing: AppSwitch(
                value: a.enabled,
                onChanged: (v) async {
                  final replaced = await addonStore.setEnabled(a.key, v);
                  AddonCatalogRow.clearCache();
                  if (v && context.mounted) {
                    announceLookSwitch(context, addonStore, a, replaced);
                  }
                },
              ),
            );
            // Each app's settings list: the add-ons as one group.
            return classic
                ? Material(
                    key: ValueKey<String>(a.key),
                    color: palette.page,
                    child: row)
                : GroupSlice(
                    key: ValueKey<String>(a.key),
                    index: i,
                    count: addons.length,
                    child: row);
          },
        );
        if (!wide) return list;
        return Row(
          key: const ValueKey<String>('addons-wide'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Expanded(child: list),
            SizedBox(
              width:
                  (MediaQuery.sizeOf(context).width * 0.32).clamp(340.0, 520.0),
              child: SingleChildScrollView(
                primary: false,
                padding:
                    EdgeInsets.fromLTRB(0, AppSpace.md, gutter, AppSpace.xxl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    ActiveLookPanel(store: addonStore),
                    const SizedBox(height: AppSpace.xxl),
                    sync,
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  void _details(BuildContext context, InstalledAddon a, AddonClass c) {
    showAppSheet<void>(context, builder: (sheet) {
      final palette = AppPalette.of(sheet);
      final gutter = AppSpace.gutter(sheet);
      final catalogs = a.stremio?.catalogs ?? const [];
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                AddonLogo(url: a.logo, category: c.primary, size: 48),
                const SizedBox(width: AppSpace.lg),
                Expanded(child: SheetTitle(addonDisplayName(a.name))),
              ],
            ),
            Text('${categoryLine(c)} · ${a.id} · v${a.version}',
                style: AppType.metadata.copyWith(color: palette.mutedText)),
            if (a.description.isNotEmpty) ...<Widget>[
              const SizedBox(height: AppSpace.md),
              Text(tx(a.description),
                  style: AppType.body.copyWith(color: palette.secondaryText)),
            ],
            if (catalogs.isNotEmpty) ...<Widget>[
              KickerHeading(tx('Playlists'),
                  padding: const EdgeInsets.only(top: AppSpace.xl, bottom: 6)),
              Text(catalogs.map((c) => '${c.name} (${c.type})').join(', '),
                  style: AppType.metadata.copyWith(color: palette.mutedText)),
            ],
            if (a.url != null) ...<Widget>[
              KickerHeading(tx('Source'),
                  padding: const EdgeInsets.only(top: AppSpace.xl, bottom: 6)),
              SelectableText(
                  a.hasSecrets
                      ? addonBaseUrlSafe(a.setup!.baseManifestUrl)
                      : a.url!,
                  style: AppType.metadata.copyWith(color: palette.mutedText)),
              if (a.hasSecrets)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                      tx(
                          'Its link holds your keys, so it is kept in secure storage.'),
                      style:
                          AppType.metadata.copyWith(color: palette.mutedText)),
                ),
              if (a.hasSecrets && a.installUrl != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                      tx(
                          'The install link contains those keys: sharing it shares them.'),
                      style:
                          AppType.metadata.copyWith(color: palette.mutedText)),
                ),
            ],
            if (a.configurable || a.needsSetupAgain) ...<Widget>[
              const SizedBox(height: AppSpace.xl),
              PillButton(
                key: const ValueKey<String>('addon-reconfigure'),
                label: a.needsSetupAgain
                    ? tx('Set up again')
                    : a.setup == null
                        ? tx('Set up')
                        : tx('Change settings'),
                icon: PhosphorIcons.slidersHorizontal(),
                primary: a.needsSetupAgain,
                onPressed: () {
                  Navigator.pop(sheet);
                  unawaited(reconfigureAddon(context, a));
                },
              ),
            ],
            const SizedBox(height: AppSpace.md),
            Row(
              children: <Widget>[
                if (a.installUrl != null) ...<Widget>[
                  Expanded(
                    child: _CopyTextButton(
                      buttonKey:
                          const ValueKey<String>('addon-copy-install-url'),
                      value: a.installUrl!,
                      label: a.hasSecrets
                          ? tx('Copy install link (with keys)')
                          : tx('Copy install link'),
                      icon: PhosphorIcons.link(),
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                ],
                Expanded(
                  child: _CopyTextButton(
                    buttonKey:
                        const ValueKey<String>('addon-copy-manifest'),
                    value: a.shareManifestJson,
                    label: tx('Copy manifest JSON'),
                    icon: PhosphorIcons.bracketsCurly(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.md),
            Row(
              children: <Widget>[
                Expanded(
                  child: PillButton(
                    label: tx('Delete'),
                    icon: PhosphorIcons.trash(),
                    destructive: true,
                    onPressed: () async {
                      final ok = await showConfirmDialog(
                        sheet,
                        title: tx('Delete {0}?', [addonDisplayName(a.name)]),
                        message: tx('You can install it again from Discover.'),
                        confirmLabel: tx('Delete'),
                        destructive: true,
                      );
                      if (ok != true) return;
                      await addonStore.remove(a.key);
                      AddonCatalogRow.clearCache();
                      if (sheet.mounted) Navigator.pop(sheet);
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    });
  }
}

/// Discover: every source merged, grouped by what the add-ons do.
class DiscoverAddonsView extends StatefulWidget {
  const DiscoverAddonsView({super.key, this.discovery, this.checker});
  final AddonDiscovery? discovery;

  /// Checks add-ons in the background; the app's by default (none under
  /// `flutter test` unless one is passed).
  final AddonChecker? checker;

  @override
  State<DiscoverAddonsView> createState() => _DiscoverAddonsViewState();
}

Map<String, String> get _typeLabels => <String, String>{
      'movie': tx('Movies'),
      'series': tx('Series'),
      'anime': tx('Anime'),
      'tv': tx('TV'),
    };

class _DiscoverAddonsViewState extends State<DiscoverAddonsView>
    with AutomaticKeepAliveClientMixin {
  DiscoveryResult? _data;
  bool _loading = true;
  bool _refreshing = false;
  final _query = TextEditingController();
  Timer? _debounce;
  AddonFilter _f = const AddonFilter();
  final Set<String> _installing = <String>{};
  bool _showAllHosted = false;

  AddonDiscovery get _discovery => widget.discovery ?? addonDiscovery;
  AddonChecker? get _checker =>
      widget.checker ??
      (const bool.fromEnvironment('FLUTTER_TEST') || _underTest
          ? null
          : AddonChecker.instance);
  static final bool _underTest =
      Platform.environment.containsKey('FLUTTER_TEST');

  /// Kept for the Sources sheet.
  Future<DiscoveryResult> _result = Future<DiscoveryResult>.value(
      const DiscoveryResult(<DiscoveredAddon>[], <String, String>{}));

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Stale-while-revalidate: the saved list at once, the fresh one when it
  /// lands; then a background check of what each add-on really returns.
  Future<void> _load({bool refresh = false}) async {
    if (!refresh) {
      final cached = await _discovery.cached();
      if (cached != null && mounted && _data == null) {
        setState(() {
          _data = cached;
          _loading = false;
        });
      }
    }
    if (mounted) setState(() => _refreshing = true);
    final f = _discovery.fetchAll(refresh: refresh);
    _result = f;
    DiscoveryResult fresh;
    try {
      fresh = await f;
    } catch (e) {
      fresh = DiscoveryResult(
          const <DiscoveredAddon>[], <String, String>{'all': '$e'});
    }
    if (!mounted) return;
    setState(() {
      if (fresh.addons.isNotEmpty || _data == null) _data = fresh;
      _loading = false;
      _refreshing = false;
    });
    final c = _checker;
    if (c != null && fresh.addons.isNotEmpty) {
      unawaited(c.load().then((_) => c.checkAll(fresh.addons)));
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _reload() => _load(refresh: true);

  Future<void> _installOne(DiscoveredAddon d) async {
    setState(() => _installing.add(d.key));
    await installWithFeedback(context, () => d.installInto(addonStore));
    if (mounted) setState(() => _installing.remove(d.key));
  }

  void _set(AddonFilter f) => setState(() => _f = f);

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final gutter = AppSpace.gutter(context);
    final palette = AppPalette.of(context);
    // Only offer chips for groups that actually have add-ons in the list.
    final loaded = _data?.addons;
    final present = <AddonPurpose>{
      if (loaded == null || loaded.isEmpty)
        ...AddonPurpose.values
      else
        for (final a in loaded) profileOf(a).primary,
      if (_f.kind case final k?) k,
    };
    final head = <Widget>[
      SliverToBoxAdapter(
        child: Padding(
          padding:
              EdgeInsets.fromLTRB(gutter, AppSpace.md, gutter, AppSpace.xs),
          child: SearchPill(
            controller: _query,
            hint: tx('Search add-ons'),
            onChanged: (v) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 250),
                  () => _set(_f.copyWith(query: v)));
            },
            onClear: () => _set(_f.copyWith(query: '')),
          ),
        ),
      ),
      SliverToBoxAdapter(
        child: FilterChips(chips: <FilterChipSpec>[
          FilterChipSpec(
            label: tx('All'),
            selected: _f.kind == null,
            onTap: () => _set(_f.copyWith(kind: null)),
          ),
          for (final k in AddonPurpose.values)
            if (present.contains(k))
              FilterChipSpec(
                label: k.label,
                icon: kindIcon(k),
                selected: _f.kind == k,
                onTap: () => _set(_f.copyWith(kind: _f.kind == k ? null : k)),
              ),
        ]),
      ),
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(gutter - 4, 0, gutter - 8, 0),
          child: Row(children: <Widget>[
            TextButton.icon(
              key: const ValueKey<String>('discover-filters'),
              icon: Icon(PhosphorIcons.funnel(), size: 18),
              label: Text(_f.activeCount == 0
                  ? tx('Filters')
                  : tx('Filters ({0})', [_f.activeCount])),
              onPressed: () => _filters(context),
            ),
            const Spacer(),
            PopupMenuButton<AddonSort>(
              key: const ValueKey<String>('discover-sort'),
              tooltip: tx('Sort'),
              initialValue: _f.sort,
              onSelected: (v) => _set(_f.copyWith(sort: v)),
              itemBuilder: (_) => <PopupMenuEntry<AddonSort>>[
                for (final s in AddonSort.values)
                  PopupMenuItem<AddonSort>(
                    key: ValueKey<String>('sort-${s.name}'),
                    value: s,
                    child: Text(s.label),
                  ),
              ],
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Row(mainAxisSize: MainAxisSize.min, children: <Widget>[
                  Icon(PhosphorIcons.sortAscending(),
                      size: 18, color: palette.foreground),
                  const SizedBox(width: 6),
                  Text(_f.sort.label,
                      style: AppType.metadata.copyWith(
                          fontFamily: AppType.semiBold,
                          color: palette.foreground)),
                ]),
              ),
            ),
          ]),
        ),
      ),
    ];
    if (_loading) {
      return CustomScrollView(slivers: <Widget>[
        ...head,
        SliverToBoxAdapter(
          child: SkeletonPulse(
              label: tx('Loading add-ons'), child: const ListSkeleton()),
        ),
      ]);
    }
    final r = _data ?? const DiscoveryResult([], {'all': 'failed'});
    if (r.addons.isEmpty) {
      return CustomScrollView(slivers: <Widget>[
        ...head,
        SliverFillRemaining(
          hasScrollBody: false,
          child: EmptyState.error(
            message: tx('Could not reach the add-on catalogs.'),
            onRetry: _reload,
          ),
        ),
      ]);
    }
    final checker = _checker;
    return ListenableBuilder(
      listenable: Listenable.merge(<Listenable>[
        addonStore,
        if (checker != null) checker,
      ]),
      builder: (context, _) {
        final filtered = filterAddons(r.addons, _f,
            checkOf: checker?.checkOf ?? (_) => null);
        final browsing =
            _f.kind == null && _f.query.isEmpty && _f.activeCount == 0;
        final hosted = browsing
            ? filtered.where((e) => e.$1.hosted != null).toList()
            : const <(DiscoveredAddon, AddonProfile)>[];
        final sections =
            <(AddonPurpose, List<(DiscoveredAddon, AddonProfile)>)>[
          if (browsing)
            for (final k in AddonPurpose.values)
              (
                k,
                filtered
                    .where((e) => e.$2.primary == k && e.$1.hosted == null)
                    .toList(),
              )
          else
            (_f.kind ?? AddonPurpose.catalogs, filtered),
        ];
        final total = filtered.length;
        final languages = <String>{
          for (final a in r.addons) ...profileOf(a).languages,
        }.toList()
          ..sort();
        _languages = languages;
        return CustomScrollView(
          slivers: <Widget>[
            ...head,
            SliverToBoxAdapter(
              child: InkWell(
                onTap: () => _sources(context, r),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                      gutter, AppSpace.xs, gutter, AppSpace.sm),
                  child: Row(children: <Widget>[
                    Icon(PhosphorIcons.database(),
                        size: 16, color: palette.mutedText),
                    const SizedBox(width: AppSpace.sm),
                    Expanded(
                      child: Text(
                        tx('{0} add-ons · {1} of {2} sources{3}{4}', [
                          total,
                          r.counts.length,
                          _discovery.allSources.length,
                          r.failures.isEmpty
                              ? ''
                              : tx(' · {0} unavailable', [r.failures.length]),
                          _refreshing
                              ? tx(' · refreshing…')
                              : r.cachedAt != null
                                  ? tx(' · saved list')
                                  : ''
                        ]),
                        style:
                            AppType.metadata.copyWith(color: palette.mutedText),
                      ),
                    ),
                    Text(tx('Sources'),
                        style: AppType.metadata.copyWith(
                            fontFamily: AppType.semiBold,
                            color: palette.foreground)),
                    Icon(PhosphorIcons.caretRight(),
                        size: 14, color: palette.mutedText),
                  ]),
                ),
              ),
            ),
            if (total == 0)
              SliverFillRemaining(
                hasScrollBody: false,
                child: EmptyState(
                  icon: PhosphorIcons.magnifyingGlass(),
                  title: tx('No matches'),
                  message: tx('Try another word, category or filter.'),
                ),
              ),
            if (hosted.isNotEmpty) ...<Widget>[
              SliverToBoxAdapter(
                child: KickerHeading(
                  tx('Hosted instances'),
                  trailing: Text('${hosted.length}',
                      style: AppType.kicker.copyWith(color: palette.mutedText)),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.sm),
                  child: Text(
                    tx('Free public servers for popular add-ons, checked on 17 Oct 2026. Some need your own key or account; set them up right here.'),
                    style: AppType.metadata.copyWith(color: palette.mutedText),
                  ),
                ),
              ),
              SliverList.builder(
                itemCount: !_showAllHosted
                    ? hosted.length.clamp(0, 12)
                    : hosted.length,
                itemBuilder: (context, i) =>
                    _row(context, hosted[i].$1, hosted[i].$2),
              ),
              if (!_showAllHosted && hosted.length > 12)
                SliverToBoxAdapter(
                  child: ListRow(
                    label: tx('See all {0} hosted instances', [hosted.length]),
                    icon: PhosphorIcons.arrowRight(),
                    onTap: () => setState(() => _showAllHosted = true),
                  ),
                ),
            ],
            for (final (k, list) in sections)
              if (list.isNotEmpty) ...<Widget>[
                SliverToBoxAdapter(
                  child: KickerHeading(
                    browsing || _f.kind != null ? k.label : tx('Results'),
                    trailing: Text('${list.length}',
                        style:
                            AppType.kicker.copyWith(color: palette.mutedText)),
                  ),
                ),
                SliverList.builder(
                  itemCount: browsing ? list.length.clamp(0, 20) : list.length,
                  itemBuilder: (context, i) =>
                      _row(context, list[i].$1, list[i].$2),
                ),
                if (browsing && list.length > 20)
                  SliverToBoxAdapter(
                    child: ListRow(
                      label: tx('See all {0} {1}',
                          [list.length, k.label.toLowerCase()]),
                      icon: PhosphorIcons.arrowRight(),
                      onTap: () => _set(_f.copyWith(kind: k)),
                    ),
                  ),
              ],
            SliverToBoxAdapter(
              child: SizedBox(
                  height: MediaQuery.paddingOf(context).bottom + AppSpace.xxl),
            ),
          ],
        );
      },
    );
  }

  List<String> _languages = const <String>[];

  void _filters(BuildContext context) {
    showAppSheet<void>(context, builder: (sheet) {
      return StatefulBuilder(builder: (sheet, setSheet) {
        void apply(AddonFilter f) {
          _set(f);
          setSheet(() {});
        }

        final palette = AppPalette.of(sheet);
        Widget label(String t) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
              child: Text(t,
                  style: AppType.kicker.copyWith(color: palette.mutedText)),
            );
        Widget chips(List<(String, bool, VoidCallback, String)> c) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Wrap(spacing: 8, runSpacing: 4, children: <Widget>[
                for (final x in c)
                  ChoiceChip(
                    key: ValueKey<String>(x.$4),
                    label: Text(x.$1,
                        style: AppType.metadata.copyWith(
                            fontFamily: AppType.semiBold,
                            color:
                                x.$2 ? palette.onFocus : palette.foreground)),
                    selected: x.$2,
                    onSelected: (_) => x.$3(),
                  ),
              ]),
            );
        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: SheetTitle(tx('Filter add-ons')),
              ),
              label(tx('TYPE')),
              chips(<(String, bool, VoidCallback, String)>[
                (
                  tx('Any'),
                  _f.type == null,
                  () => apply(_f.copyWith(type: null)),
                  'filter-type-any'
                ),
                for (final e in _typeLabels.entries)
                  (
                    e.value,
                    _f.type == e.key,
                    () => apply(_f.copyWith(type: e.key)),
                    'filter-type-${e.key}'
                  ),
              ]),
              if (_languages.isNotEmpty) ...<Widget>[
                label(tx('LANGUAGE')),
                chips(<(String, bool, VoidCallback, String)>[
                  (
                    tx('Any'),
                    _f.language == null,
                    () => apply(_f.copyWith(language: null)),
                    'filter-lang-any'
                  ),
                  for (final l in _languages)
                    (
                      l.toUpperCase(),
                      _f.language == l,
                      () => apply(_f.copyWith(language: l)),
                      'filter-lang-$l'
                    ),
                ]),
              ],
              label(tx('SETUP')),
              chips(<(String, bool, VoidCallback, String)>[
                (
                  tx('Any'),
                  _f.needsSetup == null,
                  () => apply(_f.copyWith(needsSetup: null)),
                  'filter-setup-any'
                ),
                (
                  tx('Ready to use'),
                  _f.needsSetup == false,
                  () => apply(_f.copyWith(needsSetup: false)),
                  'filter-setup-ready'
                ),
                (
                  tx('Needs setup'),
                  _f.needsSetup == true,
                  () => apply(_f.copyWith(needsSetup: true)),
                  'filter-setup-needed'
                ),
              ]),
              const SizedBox(height: 8),
              SwitchListTile(
                key: const ValueKey<String>('filter-no-debrid'),
                title: Text(tx('Works without debrid')),
                value: _f.withoutDebrid,
                onChanged: (v) => apply(_f.copyWith(withoutDebrid: v)),
              ),
              SwitchListTile(
                key: const ValueKey<String>('filter-show-debrid'),
                title: Text(tx('Show add-ons that require debrid')),
                subtitle: Text(tx(
                    'Comet (ElfHosted), Jackettio, StremThru Store and others only work with a paid debrid account')),
                value: _f.showDebrid,
                onChanged: (v) => apply(_f.copyWith(showDebrid: v)),
              ),
              SwitchListTile(
                key: const ValueKey<String>('filter-verified'),
                title: Text(tx('Verified working only')),
                subtitle:
                    Text(tx('Answered with real content when last checked')),
                value: _f.verifiedOnly,
                onChanged: (v) => apply(_f.copyWith(verifiedOnly: v)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                child: TextButton(
                  key: const ValueKey<String>('filter-reset'),
                  onPressed: () => apply(AddonFilter(
                      kind: _f.kind, query: _f.query, sort: _f.sort)),
                  child: Text(tx('Reset filters')),
                ),
              ),
            ],
          ),
        );
      });
    });
  }

  Widget _row(BuildContext context, DiscoveredAddon d, AddonProfile p) {
    final palette = AppPalette.of(context);
    final installed = d.isInstalledIn(addonStore);
    final busy = _installing.contains(d.key);
    final needsSetup = d.needsSetup;
    return ListRow(
      key: ValueKey<String>('discover-${d.key}'),
      leading: AddonLogo(
          url: d.logo,
          category: d.classification.primary,
          icon: kindIcon(p.primary)),
      label: addonDisplayName(d.name),
      subtitle: <String>[
        if (d.description.isNotEmpty)
          tx(d.description).replaceAll(RegExp(r'\s+'), ' '),
        kindLine(p),
        if (d.hosted != null)
          tx('Hosted by {0}{1}', [
            d.hosted!.by,
            d.hosted!.note == null ? '' : ' · ${d.hosted!.note}'
          ]),
      ].join('\n'),
      badge: p.needsDebrid
          ? tx('Needs debrid')
          : p.needsSetup
              ? tx('Needs setup')
              : p.verified
                  ? tx('Verified')
                  : null,
      onTap: () => _preview(context, d),
      trailing: installed
          ? Icon(PhosphorIcons.checkCircle(PhosphorIconsStyle.fill),
              color: palette.foreground, semanticLabel: tx('Installed'))
          : busy
              ? const SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : IconButton(
                  tooltip: needsSetup
                      ? tx('Set up {0}', [addonDisplayName(d.name)])
                      : tx('Install {0}', [addonDisplayName(d.name)]),
                  icon: Icon(needsSetup
                      ? PhosphorIcons.slidersHorizontal()
                      : PhosphorIcons.downloadSimple()),
                  onPressed: () => _installOne(d),
                ),
    );
  }

  void _preview(BuildContext context, DiscoveredAddon d) {
    showAppSheet<void>(context, builder: (sheet) {
      final palette = AppPalette.of(sheet);
      final gutter = AppSpace.gutter(sheet);
      final installed = d.isInstalledIn(addonStore);
      final theme = d.flixquest?.theme;
      final installedLook = addonStore.all
          .where((a) =>
              a.key == 'flixquest:${d.id}' && a.lookSlot == LookSlot.design)
          .firstOrNull;
      final canActivate = installedLook != null && !installedLook.enabled;
      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(gutter, 0, gutter, AppSpace.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(children: <Widget>[
              AddonLogo(
                  url: d.logo, category: d.classification.primary, size: 48),
              const SizedBox(width: AppSpace.lg),
              Expanded(child: SheetTitle(addonDisplayName(d.name))),
            ]),
            Text(kindLine(profileOf(d, check: _checker?.checkOf(d))),
                style: AppType.metadata.copyWith(color: palette.mutedText)),
            if (theme != null && !theme.isEmpty) ...<Widget>[
              const SizedBox(height: AppSpace.lg),
              Row(children: <Widget>[
                for (final c in <int?>[
                  theme.background,
                  theme.surface,
                  theme.accent,
                  theme.text
                ])
                  if (c != null)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(end: 8),
                      child: ColorDot(Color(c)),
                    ),
              ]),
            ],
            if (d.description.isNotEmpty) ...<Widget>[
              const SizedBox(height: AppSpace.md),
              Text(tx(d.description),
                  style: AppType.body.copyWith(color: palette.secondaryText)),
            ],
            const SizedBox(height: AppSpace.md),
            Text(
              tx('{0}\nFrom: {1}{2}', [
                d.summary,
                d.sources.join(', '),
                d.manifestUrl == null ? '' : '\n${d.manifestUrl}'
              ]),
              style: AppType.metadata.copyWith(color: palette.mutedText),
            ),
            if (d.needsSetup) ...<Widget>[
              const SizedBox(height: AppSpace.md),
              Text(
                d.hasConfigForm
                    ? tx(
                        'Needs setup: fill in its settings here (keys are kept in secure storage).')
                    : tx(
                        'Needs setup: its setup page opens here and installs when you press Install.'),
                style: AppType.metadata.copyWith(color: palette.secondaryText),
              ),
            ],
            const SizedBox(height: AppSpace.xl),
            PillButton(
              label: installed
                  ? installedLook != null
                      ? canActivate
                          ? tx('Use this design')
                          : tx('Active design')
                      : tx('Installed')
                  : d.needsSetup
                      ? tx('Set up')
                      : tx('Install'),
              icon: installed
                  ? PhosphorIcons.check()
                  : d.needsSetup
                      ? PhosphorIcons.slidersHorizontal()
                      : PhosphorIcons.downloadSimple(),
              primary: !installed || canActivate,
              onPressed: installed && !canActivate
                  ? null
                  : () async {
                      Navigator.pop(sheet);
                      if (canActivate) {
                        final replaced = await addonStore.setEnabled(
                            installedLook.key, true);
                        AddonCatalogRow.clearCache();
                        if (context.mounted) {
                          announceLookSwitch(
                              context, addonStore, installedLook, replaced);
                        }
                      } else {
                        _installOne(d);
                      }
                    },
            ),
          ],
        ),
      );
    });
  }

  void _sources(BuildContext context, DiscoveryResult? r) {
    showAppSheet<void>(context,
        builder: (sheet) => _SourcesSheet(
              result: () => _result,
              discovery: _discovery,
              onChanged: () {
                _discovery.invalidate();
                _reload();
              },
            ));
  }
}

class _SourcesSheet extends StatefulWidget {
  const _SourcesSheet(
      {required this.result, required this.discovery, required this.onChanged});
  final Future<DiscoveryResult> Function() result;
  final AddonDiscovery discovery;
  final VoidCallback onChanged;
  @override
  State<_SourcesSheet> createState() => _SourcesSheetState();
}

class _SourcesSheetState extends State<_SourcesSheet> {
  final _url = TextEditingController();

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ListenableBuilder(
        listenable: addonStore,
        builder: (context, _) => SettledFutureBuilder<DiscoveryResult>(
          future: widget.result(),
          builder: (context, snap) {
            final r =
                snap.connectionState == ConnectionState.done ? snap.data : null;
            return ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.only(bottom: AppSpace.xl),
              children: <Widget>[
                SheetTitle(tx('Add-on sources')),
                for (final s in widget.discovery.allSources)
                  ListRow(
                    icon: s.kind == SourceKind.asset
                        ? PhosphorIcons.package()
                        : s.kind == SourceKind.addonCatalogManifest
                            ? PhosphorIcons.puzzlePiece()
                            : PhosphorIcons.globe(),
                    label: s.name,
                    subtitle: r == null
                        ? (snap.connectionState == ConnectionState.done
                            ? s.url
                            : tx('Checking…'))
                        : r.failures.containsKey(s.name)
                            ? tx('Unavailable: {0}', [r.failures[s.name]])
                            : tx('{0} add-ons', [r.counts[s.name] ?? 0]),
                    trailing: s.custom
                        ? IconButton(
                            tooltip: tx('Remove source'),
                            icon: Icon(PhosphorIcons.trash()),
                            onPressed: () async {
                              await addonStore.removeCustomSource(s.url);
                              widget.onChanged();
                            },
                          )
                        : null,
                  ),
                Padding(
                  padding: EdgeInsets.fromLTRB(gutter, AppSpace.lg, gutter, 0),
                  child: Text(
                    tx('Add a source: a JSON add-on list (Stremio collection or AZonne catalog), or a Stremio add-on that lists add-ons.'),
                    style: AppType.metadata.copyWith(color: palette.mutedText),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(gutter, AppSpace.sm, gutter, 0),
                  child: Row(children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _url,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        style: AppType.body.copyWith(color: palette.foreground),
                        decoration: InputDecoration(
                          hintText: 'https://…/addons.json',
                          filled: true,
                          fillColor: palette.idleFill,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(AppRadii.hero),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpace.sm),
                    IconButton.filledTonal(
                      tooltip: tx('Add source'),
                      icon: Icon(PhosphorIcons.plus()),
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context)
                          ..hideCurrentSnackBar();
                        try {
                          await addonStore.addCustomSource(_url.text);
                          _url.clear();
                          widget.onChanged();
                        } on AddonInstallException catch (e) {
                          messenger
                              .showSnackBar(SnackBar(content: Text(e.message)));
                        }
                      },
                    ),
                  ]),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Copies a text to the clipboard. The label confirms for a moment, because
/// a modal sheet covers where a snack bar would show.
class _CopyTextButton extends StatefulWidget {
  const _CopyTextButton({
    required this.value,
    required this.label,
    required this.icon,
    this.buttonKey,
  });

  final String value;
  final String label;
  final IconData icon;
  final Key? buttonKey;

  @override
  State<_CopyTextButton> createState() => _CopyTextButtonState();
}

class _CopyTextButtonState extends State<_CopyTextButton> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.value));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) => PillButton(
        key: widget.buttonKey,
        label: _copied ? tx('Copied') : widget.label,
        icon: _copied ? PhosphorIcons.check() : widget.icon,
        onPressed: _copy,
      );
}
