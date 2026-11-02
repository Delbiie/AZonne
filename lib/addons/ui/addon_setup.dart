import 'dart:async';
import '../../l10n/tx.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import '../../desktop/platform.dart';

import '../../design/app_design.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../design/toast.dart';
import '../../mobile/widgets/page_kit.dart';
import '../../mobile/widgets/pill_button.dart';
import '../../mobile/widgets/settings_kit.dart';
import '../addon_classify.dart';
import '../addon_config.dart';
import '../addon_runtime.dart';
import '../addon_store.dart';
import '../stremio_client.dart';
import '../stremio_models.dart';
import 'addon_kit.dart';
import 'addon_widgets.dart';

/// Runs an install and reports it. An add-on that has to be set up first
/// opens its setup instead of failing.
Future<InstalledAddon?> installOrSetUp(
  BuildContext context,
  Future<InstalledAddon> Function() job, {
  AddonStore? store,
}) async {
  final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
  try {
    final a = await job();
    AddonCatalogRow.clearCache();
    toastVia(messenger, tx('Installed {0}.', [a.name]));
    return a;
  } on AddonNeedsSetupException catch (e) {
    if (!context.mounted) return null;
    return openAddonSetup(
      context,
      manifestUrl: e.manifestUrl,
      manifest: e.manifest,
      configurePage: e.configurePage,
      reason: e.message,
      store: store,
    );
  } on AddonInstallException catch (e) {
    toastVia(messenger, e.message);
  } catch (e) {
    toastVia(messenger, tx('Install failed: {0}', [e]));
  }
  return null;
}

/// Opens setup for an add-on: the in-app form when its manifest lists its
/// settings, otherwise its own setup page. With [existing], the answers
/// already given are filled in and the new install takes its place.
Future<InstalledAddon?> openAddonSetup(
  BuildContext context, {
  required String manifestUrl,
  Map<String, dynamic>? manifest,
  String? configurePage,
  String? reason,
  InstalledAddon? existing,
  AddonStore? store,
}) =>
    openAddonSetupIn(Navigator.of(context),
        manifestUrl: manifestUrl,
        manifest: manifest,
        configurePage: configurePage,
        reason: reason,
        existing: existing,
        store: store);

/// [openAddonSetup] on a navigator held across an await.
Future<InstalledAddon?> openAddonSetupIn(
  NavigatorState nav, {
  required String manifestUrl,
  Map<String, dynamic>? manifest,
  String? configurePage,
  String? reason,
  InstalledAddon? existing,
  AddonStore? store,
}) {
  final s = store ?? addonStore;
  final fields =
      manifest == null ? const <AddonConfigField>[] : configFieldsOf(manifest);
  final base =
      existing?.setup?.baseManifestUrl ?? splitConfiguredUrl(manifestUrl).$1;
  final page = configurePage ??
      (manifest == null
          ? '${addonBaseUrl(base)}/configure'
          : configurePageFor(manifest, base));
  if (fields.isEmpty) {
    return nav.push<InstalledAddon>(MaterialPageRoute(
      builder: (_) => AddonWebSetupScreen(
        page: page,
        baseManifestUrl: base,
        name: _nameOf(manifest, existing),
        replacing: existing?.key,
        store: s,
      ),
    ));
  }
  return nav.push<InstalledAddon>(MaterialPageRoute(
    builder: (_) => AddonSetupScreen(
      manifest: manifest!,
      baseManifestUrl: base,
      configurePage: page,
      reason: reason,
      existing: existing,
      store: s,
    ),
  ));
}

/// Set up an installed add-on again, e.g. to change a key. Fetches its
/// plain manifest for the current list of settings.
Future<InstalledAddon?> reconfigureAddon(
  BuildContext context,
  InstalledAddon a, {
  AddonStore? store,
}) async {
  final s = store ?? addonStore;
  final base = a.setup?.baseManifestUrl ??
      (a.url == null ? null : splitConfiguredUrl(a.url!).$1);
  if (base == null) return null;
  Map<String, dynamic>? manifest;
  try {
    final json = await s.client.getJson(base);
    if (json is Map) manifest = Map<String, dynamic>.from(json);
  } catch (_) {}
  manifest ??= a.json;
  if (!context.mounted) return null;
  return openAddonSetup(
    context,
    manifestUrl: base,
    manifest: manifest,
    existing: a,
    store: s,
  );
}

String _nameOf(Map<String, dynamic>? manifest, InstalledAddon? existing) =>
    existing?.name ?? manifest?['name']?.toString() ?? tx('Add-on');

/// The in-app setup form, built from the manifest's `config` list the way
/// the Stremio add-on SDK's own page builds it.
/// Side padding that keeps the setup form at most [setupFormWidth] wide.
double setupSide(BuildContext context, double gutter) {
  final width = MediaQuery.sizeOf(context).width;
  final side = (width - setupFormWidth) / 2;
  return side > gutter ? side : gutter;
}

const double setupFormWidth = 920;

class AddonSetupScreen extends StatefulWidget {
  const AddonSetupScreen({
    required this.manifest,
    required this.baseManifestUrl,
    this.configurePage,
    this.reason,
    this.existing,
    this.store,
    super.key,
  });

  final Map<String, dynamic> manifest;
  final String baseManifestUrl;
  final String? configurePage;
  final String? reason;
  final InstalledAddon? existing;
  final AddonStore? store;

  @override
  State<AddonSetupScreen> createState() => AddonSetupScreenState();
}

class AddonSetupScreenState extends State<AddonSetupScreen> {
  late final List<AddonConfigField> fields = configFieldsOf(widget.manifest);
  late final Map<String, String> values = _initial();
  final Map<String, TextEditingController> _text =
      <String, TextEditingController>{};
  final Set<String> _shown = <String>{};
  Map<String, String> _errors = const <String, String>{};
  bool _busy = false;

  AddonStore get _store => widget.store ?? addonStore;

  /// Fields the add-on needs that are still blank. Install waits for them,
  /// and the line over the button names them.
  List<AddonConfigField> get missing => <AddonConfigField>[
        for (final f in fields)
          if (f.required && (values[f.key] ?? '').trim().isEmpty) f,
      ];

  void _edited(AddonConfigField f, String v) {
    final wasMissing = missing.length;
    values[f.key] = v;
    final hadError = _errors.containsKey(f.key);
    if (hadError || missing.length != wasMissing) {
      setState(() {
        if (hadError) {
          _errors = Map<String, String>.of(_errors)..remove(f.key);
        }
      });
    }
  }

  Map<String, String> _initial() {
    final v = initialConfigValues(fields);
    final e = widget.existing;
    final previous = e?.setup?.values ??
        (e?.url == null ? null : splitConfiguredUrl(e!.url!).$2);
    if (previous != null) {
      for (final f in fields) {
        final p = previous[f.key];
        if (p != null) {
          v[f.key] = p;
        } else if (f.type == ConfigFieldType.checkbox) {
          v[f.key] = '';
        }
      }
    }
    return v;
  }

  @override
  void dispose() {
    for (final c in _text.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _controller(AddonConfigField f) => _text.putIfAbsent(
      f.key, () => TextEditingController(text: values[f.key]));

  /// The manifest URL these answers make.
  String get configuredUrl => buildConfiguredManifestUrl(
        widget.baseManifestUrl,
        sdkConfigPayload(fields, values),
        encoding: widget.existing?.setup?.encoding ?? ConfigEncoding.uriJson,
      );

  Future<void> install() async {
    final errors = validateConfig(fields, values);
    setState(() => _errors = errors);
    if (errors.isNotEmpty) return;
    setState(() => _busy = true);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    try {
      final setup = AddonSetup(
        baseManifestUrl: widget.baseManifestUrl,
        values: Map<String, String>.from(values),
        secretKeys: <String>{
          for (final f in fields)
            if (f.secret && (values[f.key] ?? '').isNotEmpty) f.key,
        },
        encoding: widget.existing?.setup?.encoding ?? ConfigEncoding.uriJson,
      );
      final a = await _store.installFromUrl(
        configuredUrl,
        force: true,
        setup: setup,
        replacing: widget.existing?.key,
      );
      AddonCatalogRow.clearCache();
      toastVia(
          messenger,
          widget.existing == null
              ? tx('Installed {0}.', [a.name])
              : tx('Saved {0}.', [a.name]));
      navigator.pop(a);
    } on AddonInstallException catch (e) {
      // Some add-ons list their settings but build their URL their own
      // way; their page then knows better.
      messenger.showSnackBar(SnackBar(
        content:
            Text(tx('{0} Its own setup page may work instead.', [e.message])),
        action: widget.configurePage == null
            ? null
            : SnackBarAction(label: tx('Open page'), onPressed: _openPage),
      ));
    } catch (e) {
      messenger
          .showSnackBar(SnackBar(content: Text(tx('Setup failed: {0}', [e]))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openPage() async {
    final page = widget.configurePage;
    if (page == null) return;
    final navigator = Navigator.of(context);
    final a = await navigator.push<InstalledAddon>(MaterialPageRoute(
        builder: (_) => AddonWebSetupScreen(
              page: page,
              baseManifestUrl: widget.baseManifestUrl,
              name: _nameOf(widget.manifest, widget.existing),
              replacing: widget.existing?.key,
              store: _store,
            )));
    if (a != null && mounted) navigator.pop(a);
  }

  Future<void> _installAnyway() async {
    final navigator = Navigator.of(context);
    final a = await installOrSetUp(context,
        () => _store.installFromUrl(widget.baseManifestUrl, force: true),
        store: _store);
    if (a != null) navigator.pop(a);
  }

  InputDecoration _decoration(BuildContext context, AddonConfigField f,
      {Widget? suffix}) {
    final palette = AppPalette.of(context);
    final kind = AppDesign.of(context).kind;
    // Each app's text box: iOS fields sit bare in their row; Netflix's
    // grey box, Prime Video's dark box with a hairline and Disney+'s slate
    // box have small corners; the classic look keeps its soft pill.
    final (Color? fill, double radius, BorderSide side) = switch (kind) {
      DesignKind.apple => (null, 0.0, BorderSide.none),
      DesignKind.netflix => (const Color(0xFF333333), 4.0, BorderSide.none),
      DesignKind.prime => (
          palette.page,
          4.0,
          BorderSide(color: palette.foreground.withValues(alpha: .25))
        ),
      DesignKind.disney => (const Color(0xFF31343E), 4.0, BorderSide.none),
      DesignKind.classic => (palette.idleFill, AppRadii.hero, BorderSide.none),
    };
    final border = kind == DesignKind.apple
        ? InputBorder.none
        : OutlineInputBorder(
            borderRadius: BorderRadius.circular(radius), borderSide: side);
    return InputDecoration(
      hintText: f.placeholder ??
          f.defaultValue ??
          (kind == DesignKind.apple
              ? (f.required ? tx('Required') : tx('Optional'))
              : null),
      hintStyle: AppType.body.copyWith(color: palette.mutedText),
      errorText: _errors[f.key] == null ? null : tx(_errors[f.key]!),
      filled: fill != null,
      fillColor: fill,
      suffixIcon: suffix,
      border: border,
      enabledBorder: border,
      focusedBorder: kind == DesignKind.apple
          ? InputBorder.none
          : OutlineInputBorder(
              borderRadius: BorderRadius.circular(radius),
              borderSide: BorderSide(color: palette.foreground, width: 1.2)),
      isDense: kind == DesignKind.apple,
      contentPadding: kind == DesignKind.apple
          ? const EdgeInsets.symmetric(vertical: 12)
          : const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    );
  }

  Widget _field(BuildContext context, AddonConfigField f) {
    final palette = AppPalette.of(context);
    final label = '${f.title}${f.required ? ' *' : ''}';
    switch (f.type) {
      case ConfigFieldType.checkbox:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SwitchRow(
              label: label,
              subtitle: f.description,
              value: values[f.key] == 'on',
              onChanged: (v) => setState(() {
                values[f.key] = v ? 'on' : '';
                _errors = Map<String, String>.of(_errors)..remove(f.key);
              }),
            ),
            if (_errors[f.key] != null)
              Padding(
                padding: const EdgeInsets.only(left: 16, bottom: 8),
                child: Text(tx(_errors[f.key]!),
                    style: AppType.metadata
                        .copyWith(color: Theme.of(context).colorScheme.error)),
              ),
          ],
        );
      case ConfigFieldType.select:
        return ChoiceRow<String>(
          label: label,
          subtitle: f.description,
          value: values[f.key] ?? '',
          options: <String, String>{
            for (final o in f.options) o.value: o.label,
          },
          onChanged: (v) => setState(() => values[f.key] = v),
        );
      case ConfigFieldType.text:
      case ConfigFieldType.number:
      case ConfigFieldType.password:
        final hidden = f.secret && !_shown.contains(f.key);
        final kind = AppDesign.of(context).kind;
        final grouped = kind != DesignKind.classic;
        final field = TextField(
          key: ValueKey<String>('config-${f.key}'),
          controller: _controller(f),
          obscureText: hidden,
          autocorrect: false,
          enableSuggestions: !f.secret,
          keyboardType: f.type == ConfigFieldType.number
              ? const TextInputType.numberWithOptions(
                  decimal: true, signed: true)
              : TextInputType.text,
          textAlign: kind == DesignKind.apple ? TextAlign.end : TextAlign.start,
          style: AppType.body.copyWith(color: palette.foreground),
          onChanged: (v) => _edited(f, v),
          decoration: _decoration(
            context,
            f,
            suffix: f.secret
                ? IconButton(
                    tooltip: hidden ? tx('Show') : tx('Hide'),
                    icon: Icon(hidden
                        ? PhosphorIcons.eye()
                        : PhosphorIcons.eyeSlash()),
                    onPressed: () => setState(() =>
                        hidden ? _shown.add(f.key) : _shown.remove(f.key)),
                  )
                : IconButton(
                    tooltip: tx('Paste'),
                    icon: Icon(PhosphorIcons.clipboardText()),
                    onPressed: () async {
                      final d = await Clipboard.getData(Clipboard.kTextPlain);
                      final t = d?.text?.trim();
                      if (t == null) return;
                      _controller(f).text = t;
                      _edited(f, t);
                    },
                  ),
          ),
        );
        if (kind == DesignKind.apple) {
          // iOS: the label and its field on one line.
          return Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 4, 0),
            child: Row(children: <Widget>[
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 140),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(label,
                        style:
                            AppType.body.copyWith(color: palette.foreground)),
                    if (f.description != null)
                      Text(f.description!,
                          style: AppType.metadata
                              .copyWith(color: palette.mutedText)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(child: field),
            ]),
          );
        }
        return Padding(
          padding: grouped
              ? const EdgeInsets.fromLTRB(16, 12, 8, 12)
              : const EdgeInsets.symmetric(vertical: AppSpace.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Text(label,
                  style: AppType.body.copyWith(
                      fontFamily: AppType.semiBold, color: palette.foreground)),
              if (f.description != null) ...<Widget>[
                const SizedBox(height: 2),
                Text(f.description!,
                    style: AppType.metadata.copyWith(color: palette.mutedText)),
              ],
              const SizedBox(height: AppSpace.sm),
              field,
            ],
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    StremioManifest? manifest;
    try {
      manifest = StremioManifest.fromJson(widget.manifest);
    } catch (_) {}
    final name = manifest?.name ?? tx('Add-on');
    final c = manifest == null ? null : classifyStremio(manifest);
    final anyway = widget.existing == null &&
        ((manifest?.resources.isNotEmpty ?? false) ||
            (manifest?.catalogs.isNotEmpty ?? false));
    final kind = AppDesign.of(context).kind;
    final note = widget.existing == null
        ? tx(
            'Fill in what this add-on asks for. Keys and passwords are kept in this device\'s secure storage.')
        : tx(
            'Change your answers and save. Keys and passwords stay in this device\'s secure storage.');
    return Scaffold(
      backgroundColor: palette.page,
      appBar: PageAppBar(
        title: widget.existing == null ? tx('Set up') : tx('Settings'),
        kicker: name,
      ),
      body: ListView(
        // A form, so on wide PC windows it stays a readable column in the
        // middle instead of stretching fields across 1440p/ultrawide.
        padding: EdgeInsets.fromLTRB(
            setupSide(context, gutter),
            AppSpace.md,
            setupSide(context, gutter),
            MediaQuery.paddingOf(context).bottom + AppSpace.xxl),
        children: <Widget>[
          if (kind == DesignKind.apple)
            // iOS: the add-on's icon and name centred over its settings.
            Column(children: <Widget>[
              AddonLogo(
                  url: manifest?.logo,
                  category: c?.primary ?? AddonCategory.plugins,
                  size: 64),
              const SizedBox(height: AppSpace.md),
              Text(name,
                  textAlign: TextAlign.center,
                  style: AppType.sectionHeader
                      .copyWith(fontSize: 22, color: palette.foreground)),
            ])
          else
            Row(children: <Widget>[
              AddonLogo(
                  url: manifest?.logo,
                  category: c?.primary ?? AddonCategory.plugins,
                  size: 48),
              const SizedBox(width: AppSpace.lg),
              Expanded(
                child: Text(
                    kind == DesignKind.disney ? name.toUpperCase() : name,
                    style: AppType.sectionHeader.copyWith(
                        color: palette.foreground,
                        letterSpacing: kind == DesignKind.disney ? 1.2 : null)),
              ),
            ]),
          if ((manifest?.description ?? '').isNotEmpty) ...<Widget>[
            const SizedBox(height: AppSpace.md),
            Text(tx(manifest!.description),
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                textAlign: kind == DesignKind.apple
                    ? TextAlign.center
                    : TextAlign.start,
                style: AppType.metadata.copyWith(color: palette.secondaryText)),
          ],
          if (kind == DesignKind.classic) ...<Widget>[
            const SizedBox(height: AppSpace.md),
            Text(note,
                style: AppType.metadata.copyWith(color: palette.mutedText)),
            KickerHeading(tx('Settings'),
                padding: const EdgeInsets.only(top: AppSpace.lg, bottom: 4)),
            for (final f in fields) _field(context, f),
          ] else ...<Widget>[
            // Each app's settings page: the fields as one group under the
            // design's heading, the note under it as the group's footer.
            const SizedBox(height: AppSpace.xl),
            SettingsGroup(
              title: tx('Settings'),
              children: <Widget>[for (final f in fields) _field(context, f)],
            ),
            Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                  kind == DesignKind.apple ? 16 : 4, 8, 4, 0),
              child: Text(note,
                  style: AppType.metadata.copyWith(color: palette.mutedText)),
            ),
          ],
          const SizedBox(height: AppSpace.xl),
          if (missing.isNotEmpty)
            Padding(
              key: const ValueKey<String>('config-missing'),
              padding: const EdgeInsets.only(bottom: AppSpace.md),
              child: Row(children: <Widget>[
                Icon(PhosphorIcons.info(),
                    size: 18, color: palette.secondaryText),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tx('Fill in {0} to continue.',
                        [missing.map((f) => f.title).join(', ')]),
                    style:
                        AppType.metadata.copyWith(color: palette.secondaryText),
                  ),
                ),
              ]),
            ),
          PillButton(
            key: const ValueKey<String>('config-install'),
            label: widget.existing == null ? tx('Install') : tx('Save'),
            icon: widget.existing == null
                ? PhosphorIcons.downloadSimple()
                : PhosphorIcons.check(),
            primary: true,
            busy: _busy,
            onPressed: _busy || missing.isNotEmpty ? null : install,
          ),
          if (widget.configurePage != null) ...<Widget>[
            const SizedBox(height: AppSpace.md),
            PillButton(
              label: tx('Use its setup page instead'),
              icon: PhosphorIcons.globe(),
              onPressed: _openPage,
            ),
          ],
          if (anyway) ...<Widget>[
            const SizedBox(height: AppSpace.md),
            PillButton(
              label: tx('Install without setup'),
              icon: PhosphorIcons.skipForward(),
              onPressed: _installAnyway,
            ),
          ],
        ],
      ),
    );
  }
}

/// The add-on's own setup page, in the app. When the page hands over the
/// configured add-on (a stremio:// link, a manifest.json link, a Stremio
/// Web install link, or a copied link) it is installed straight away.
class AddonWebSetupScreen extends StatefulWidget {
  const AddonWebSetupScreen({
    required this.page,
    required this.baseManifestUrl,
    this.name = 'Add-on',
    this.replacing,
    this.store,
    super.key,
  });

  final String page;
  final String baseManifestUrl;
  final String name;
  final String? replacing;
  final AddonStore? store;

  @override
  State<AddonWebSetupScreen> createState() => _AddonWebSetupScreenState();
}

/// Injected into the setup page: hands install links and copied manifest
/// links to the app instead of the Stremio app or the clipboard.
const String setupPageScript = r'''
(function(){
  if (window.__fqpro) return; window.__fqpro = 1;
  var hit = function(u){ return u && (/^stremio:/i.test(u) || /manifest\.json/i.test(u) || /[?&#]addon=/.test(u)); };
  var send = function(u){ try { FQProInstall.postMessage(String(u)); } catch(e) {} };
  try {
    if (navigator.clipboard && navigator.clipboard.writeText) {
      var w = navigator.clipboard.writeText.bind(navigator.clipboard);
      navigator.clipboard.writeText = function(t){ if (hit(String(t))) send(t); return w(t).catch(function(){}); };
    }
  } catch(e) {}
  var open = window.open;
  window.open = function(u){ if (hit(String(u||''))) { send(u); return null; } return open.apply(window, arguments); };
  document.addEventListener('click', function(e){
    var a = e.target && e.target.closest ? e.target.closest('a[href]') : null;
    if (a && hit(a.href)) { e.preventDefault(); e.stopPropagation(); send(a.href); }
  }, true);
  document.addEventListener('copy', function(){
    var s = String(window.getSelection() || '');
    if (hit(s)) send(s.trim());
  }, true);
})();
''';

class _AddonWebSetupScreenState extends State<AddonWebSetupScreen> {
  late final WebViewController _web;
  final _paste = TextEditingController();
  int _progress = 0;
  bool _busy = false;
  String? _handled;
  Timer? _clipboardWatch;
  String? _clipboardAtStart;

  AddonStore get _store => widget.store ?? addonStore;

  /// The PC has no embedded web view: the page opens in the browser and a
  /// copied install link is picked up from the clipboard.
  Future<void> _openInBrowser() async {
    try {
      await launchUrl(Uri.parse(widget.page),
          mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  void _startDesktopSetup() {
    _progress = 100;
    unawaited(() async {
      _clipboardAtStart =
          (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
      await _openInBrowser();
      _clipboardWatch = Timer.periodic(const Duration(seconds: 1), (_) async {
        if (!mounted || _busy) return;
        final t = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim();
        if (t == null || t.isEmpty || t == _clipboardAtStart) return;
        if (installUrlFrom(t) == null) return;
        _clipboardAtStart = t;
        _paste.text = t;
        _offer(t);
      });
    }());
  }

  @override
  void initState() {
    super.initState();
    if (isDesktop) {
      _startDesktopSetup();
      return;
    }
    _web = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..addJavaScriptChannel('FQProInstall',
          onMessageReceived: (m) => _offer(m.message))
      ..setNavigationDelegate(NavigationDelegate(
        onProgress: (p) {
          if (mounted) setState(() => _progress = p);
        },
        onPageFinished: (_) =>
            _web.runJavaScript(setupPageScript).catchError((_) {}),
        onNavigationRequest: (r) {
          final u = installUrlFrom(r.url);
          final scheme = Uri.tryParse(r.url)?.scheme ?? '';
          if (u != null &&
              (scheme == 'stremio' ||
                  r.url.contains('manifest.json') ||
                  r.url.contains('addon='))) {
            _offer(r.url);
            return NavigationDecision.prevent;
          }
          if (scheme != 'http' && scheme != 'https' && scheme != 'about') {
            return NavigationDecision.prevent;
          }
          return NavigationDecision.navigate;
        },
      ))
      ..loadRequest(Uri.parse(widget.page));
  }

  @override
  void dispose() {
    _clipboardWatch?.cancel();
    _paste.dispose();
    super.dispose();
  }

  void _offer(String raw) {
    final u = installUrlFrom(raw);
    if (u == null || u == _handled || _busy) return;
    _handled = u;
    unawaited(_install(u));
  }

  Future<void> _install(String url) async {
    setState(() => _busy = true);
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    try {
      final split = splitConfiguredUrl(normalizeUrlSafe(url));
      final a = await _store.installFromUrl(
        url,
        force: true,
        replacing: widget.replacing,
        setup: AddonSetup(
          baseManifestUrl: widget.baseManifestUrl,
          values: split.$2 ?? const <String, String>{},
          encoding: split.$3,
          viaWebPage: true,
        ),
      );
      AddonCatalogRow.clearCache();
      messenger.showSnackBar(SnackBar(
          content: Text(widget.replacing == null
              ? tx('Installed {0}.', [a.name])
              : tx('Saved {0}.', [a.name]))));
      navigator.pop(a);
    } on AddonInstallException catch (e) {
      _handled = null;
      toastVia(messenger, e.message);
    } catch (e) {
      _handled = null;
      messenger.showSnackBar(
          SnackBar(content: Text(tx('Install failed: {0}', [e]))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    return Scaffold(
      backgroundColor: palette.page,
      appBar: PageAppBar(
        title: tx('Set up'),
        kicker: widget.name,
        actions: <Widget>[
          IconButton(
            tooltip: tx('Reload'),
            icon: Icon(PhosphorIcons.arrowClockwise()),
            onPressed: () => isDesktop ? _openInBrowser() : _web.reload(),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          if (_progress < 100 || _busy)
            LinearProgressIndicator(
                value: _busy ? null : _progress / 100, minHeight: 2),
          Expanded(
              child: isDesktop
                  ? _DesktopSetupPanel(onOpen: _openInBrowser)
                  : WebViewWidget(controller: _web)),
          Material(
            color: palette.surface,
            child: Padding(
              padding: EdgeInsets.fromLTRB(gutter, AppSpace.sm, gutter,
                  MediaQuery.paddingOf(context).bottom + AppSpace.sm),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    tx('Press Install on the page and it installs here. If the page only shows a link, copy it, or paste it below.'),
                    style: AppType.metadata.copyWith(color: palette.mutedText),
                  ),
                  const SizedBox(height: AppSpace.sm),
                  Row(children: <Widget>[
                    Expanded(
                      child: TextField(
                        controller: _paste,
                        autocorrect: false,
                        keyboardType: TextInputType.url,
                        style: AppType.metadata
                            .copyWith(color: palette.foreground),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: tx('Configured manifest link'),
                          hintStyle: AppType.metadata
                              .copyWith(color: palette.mutedText),
                          filled: true,
                          fillColor: palette.idleFill,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(AppRadii.hero),
                            borderSide: BorderSide.none,
                          ),
                          suffixIcon: IconButton(
                            tooltip: tx('Paste'),
                            icon: Icon(PhosphorIcons.clipboardText()),
                            onPressed: () async {
                              final d =
                                  await Clipboard.getData(Clipboard.kTextPlain);
                              if (d?.text != null) {
                                _paste.text = d!.text!.trim();
                              }
                            },
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpace.sm),
                    IconButton.filled(
                      tooltip: tx('Install link'),
                      icon: Icon(PhosphorIcons.downloadSimple()),
                      onPressed: _busy
                          ? null
                          : () {
                              final t = _paste.text.trim();
                              if (t.isEmpty) return;
                              _handled = null;
                              final u = installUrlFrom(t) ?? t;
                              unawaited(_install(u));
                            },
                    ),
                  ]),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DesktopSetupPanel extends StatelessWidget {
  const _DesktopSetupPanel({required this.onOpen});
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(PhosphorIcons.browser(), size: 56, color: palette.mutedText),
              const SizedBox(height: AppSpace.md),
              Text(
                tx('The setup page is open in your browser. Configure the add-on there, then copy its install link: AZonne picks it up from the clipboard and installs it.'),
                textAlign: TextAlign.center,
                style: AppType.metadata.copyWith(color: palette.foreground),
              ),
              const SizedBox(height: AppSpace.md),
              FilledButton.icon(
                onPressed: onOpen,
                icon: Icon(PhosphorIcons.arrowSquareOut()),
                label: Text(tx('Open the page again')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String normalizeUrlSafe(String url) {
  try {
    return normalizeManifestUrl(url);
  } catch (_) {
    return url;
  }
}
