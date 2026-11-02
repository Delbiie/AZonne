// 4.8.0 B3/B4: recognition settings. AI is off until a provider is set up;
// keys and sign-in tokens live only in the DPAPI store on this PC.
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../design/app_tokens.dart';
import '../../l10n/tx.dart';
import '../../mobile/widgets/page_kit.dart';
import '../../mobile/widgets/settings_kit.dart';
import '../ai/ai_provider.dart';
import '../ai/oauth.dart';
import '../ai/secret_store.dart';
import '../local_library.dart';
import '../local_renamer.dart';
import '../local_services.dart';
import '../media_naming.dart';
import '../local_settings.dart';

class LocalAiSettingsScreen extends StatefulWidget {
  const LocalAiSettingsScreen(
      {this.settings, this.secrets, this.signIn, this.makeClient, super.key});

  final LocalSettings? settings;
  final SecretStore? secrets;
  final OpenAiSignIn? signIn;

  /// Tests: the client used by "Test connection".
  final AiClient Function(AiProviderConfig, CredentialSource)? makeClient;

  @override
  State<LocalAiSettingsScreen> createState() => _LocalAiSettingsScreenState();
}

class _LocalAiSettingsScreenState extends State<LocalAiSettingsScreen> {
  late final LocalSettings s = widget.settings ?? LocalSettings.instance;
  late final SecretStore secrets = widget.secrets ?? LocalServices.secrets;
  OpenAiSignIn? get signIn => widget.signIn ?? OpenAiSignIn.instance;

  final Map<AiProviderKind, bool> _hasKey = <AiProviderKind, bool>{};
  final Map<AiProviderKind, bool> _usable = <AiProviderKind, bool>{};
  final Map<AiProviderKind, String> _test = <AiProviderKind, String>{};
  AccountStatus? _account;
  bool _signingIn = false;

  @override
  void initState() {
    super.initState();
    s.addListener(_refresh);
    unawaited(_refresh());
  }

  @override
  void dispose() {
    s.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _refresh() async {
    for (final c in s.providers) {
      final k = await secrets.read(c.keyName);
      _hasKey[c.kind] = k != null && k.isNotEmpty;
      _usable[c.kind] = await s.usable(c, secrets, signIn: signIn);
    }
    final si = signIn;
    _account = si == null ? null : await si.status();
    if (mounted) setState(() {});
  }

  void _toast(String t) => ScaffoldMessenger.maybeOf(context)
      ?.showSnackBar(SnackBar(content: Text(t)));

  Future<String?> _ask(String title, String initial,
      {bool secret = false, String? hint}) {
    final ctl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: TextField(
          key: const ValueKey<String>('local-ai-input'),
          controller: ctl,
          autofocus: true,
          obscureText: secret,
          enableSuggestions: !secret,
          autocorrect: false,
          decoration: InputDecoration(hintText: hint),
          onSubmitted: (v) => Navigator.of(c).pop(v),
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.of(c).pop(),
              child: Text(tx('Cancel'))),
          FilledButton(
              key: const ValueKey<String>('local-ai-input-save'),
              onPressed: () => Navigator.of(c).pop(ctl.text),
              child: Text(tx('Save'))),
        ],
      ),
    );
  }

  Future<void> _editKey(AiProviderConfig c) async {
    final v = await _ask(tx('API key for {0}', [AiDefaults.label(c.kind)]), '',
        secret: true,
        hint: _hasKey[c.kind] == true
            ? tx('Saved. Enter a new key to replace it.')
            : null);
    if (v == null || v.trim().isEmpty) return;
    await secrets.write(c.keyName, v.trim());
    if (!c.enabled) c.enabled = true;
    s.changed();
    await _refresh();
  }

  Future<void> _removeKey(AiProviderConfig c) async {
    await secrets.write(c.keyName, null);
    await _refresh();
  }

  Future<void> _testConnection(AiProviderConfig c) async {
    setState(() => _test[c.kind] = tx('Testing…'));
    final cred = s.credentialFor(c, secrets, signIn: signIn);
    final client = widget.makeClient?.call(c, cred) ?? HttpAiClient(c, cred);
    AiTestResult r;
    try {
      r = await client.test();
    } catch (e) {
      r = AiTestResult(false, '$e');
    }
    if (!mounted) return;
    setState(() => _test[c.kind] = r.ok
        ? tx('Connection works')
        : '${tx('Connection failed')}: ${r.message}');
  }

  /// 4.8.1: the provider's /models list (ChatGPT: only entries with
  /// visibility "list") to pick from; typing a model stays possible.
  Future<void> _pickModel(AiProviderConfig c) async {
    setState(() => _test[c.kind] = tx('Loading models…'));
    final cred = s.credentialFor(c, secrets, signIn: signIn);
    final client = widget.makeClient?.call(c, cred) ?? HttpAiClient(c, cred);
    List<AiModelInfo> list;
    try {
      list = await client.models();
    } on AiError catch (e) {
      if (!mounted) return;
      setState(() => _test[c.kind] =
          '${tx('Could not load the models')}: ${e.status != null ? 'HTTP ${e.status}: ' : ''}${e.message}');
      return;
    } catch (e) {
      if (!mounted) return;
      setState(() => _test[c.kind] = '${tx('Could not load the models')}: $e');
      return;
    }
    if (!mounted) return;
    setState(() => _test.remove(c.kind));
    if (list.isEmpty) {
      _toast(tx('The provider listed no models'));
      return;
    }
    final picked = await showDialog<String>(
      context: context,
      builder: (d) => SimpleDialog(
        key: const ValueKey<String>('local-ai-model-picker'),
        title: Text(tx('Choose a model')),
        children: <Widget>[
          for (final m in list)
            SimpleDialogOption(
              key: ValueKey<String>('local-ai-model-option-${m.id}'),
              onPressed: () => Navigator.of(d).pop(m.id),
              child: Row(children: <Widget>[
                Expanded(
                    child:
                        Text(m.label == m.id ? m.id : '${m.label} (${m.id})')),
                if (m.id == c.model) Icon(PhosphorIcons.check(), size: 18),
              ]),
            ),
        ],
      ),
    );
    if (picked == null) return;
    c.model = picked;
    s.changed();
  }

  Future<void> _signIn() async {
    final si = signIn;
    if (si == null) return;
    setState(() => _signingIn = true);
    try {
      await si.signIn();
      s.config(AiProviderKind.openai)
        ..authMode = AiAuthMode.oauth
        ..enabled = true;
      s.changed();
      _toast(tx('Signed in'));
    } on OAuthError catch (e) {
      _toast(e.code == 'browser_unavailable'
          ? tx('The browser could not be opened')
          : e.code == 'timeout'
              ? tx('Sign-in timed out')
              : '${tx('Sign-in failed')}: ${e.code}');
    } catch (e) {
      _toast('${tx('Sign-in failed')}: $e');
    } finally {
      if (mounted) setState(() => _signingIn = false);
      await _refresh();
    }
  }

  Future<void> _signOut() async {
    final si = signIn;
    if (si == null) return;
    final revoked = await si.signOut();
    _toast(revoked
        ? tx('Signed out')
        : tx(
            'Signed out on this PC. The server did not confirm the revocation.'));
    await _refresh();
  }

  String _status(AiProviderConfig c) {
    if (!c.enabled) return tx('Off');
    if (_usable[c.kind] == true) return tx('Ready');
    if (c.kind == AiProviderKind.openai && c.authMode == AiAuthMode.oauth) {
      return tx('Not signed in');
    }
    if (c.kind == AiProviderKind.compatible) {
      return tx('Base URL and model needed');
    }
    return tx('No API key');
  }

  Widget _provider(AiProviderConfig c, int index) {
    final kind = c.kind;
    final openai = kind == AiProviderKind.openai;
    final oauth = openai && c.authMode == AiAuthMode.oauth;
    final acct = _account;
    return SettingsGroup(
      key: ValueKey<String>('local-ai-provider-${kind.name}'),
      title: '${index + 1}. ${AiDefaults.label(kind)}',
      children: <Widget>[
        SwitchRow(
          icon: PhosphorIcons.power(),
          label: tx('Use this provider'),
          subtitle: _status(c),
          value: c.enabled,
          onChanged: (v) {
            c.enabled = v;
            s.changed();
          },
        ),
        Row(children: <Widget>[
          const Spacer(),
          IconButton(
            key: ValueKey<String>('local-ai-up-${kind.name}'),
            tooltip: tx('Earlier'),
            icon: Icon(PhosphorIcons.arrowUp()),
            onPressed: index == 0 ? null : () => s.move(kind, -1),
          ),
          IconButton(
            key: ValueKey<String>('local-ai-down-${kind.name}'),
            tooltip: tx('Later'),
            icon: Icon(PhosphorIcons.arrowDown()),
            onPressed:
                index == s.providers.length - 1 ? null : () => s.move(kind, 1),
          ),
        ]),
        if (openai)
          ChoiceRow<AiAuthMode>(
            icon: PhosphorIcons.key(),
            label: tx('Sign-in method'),
            value: c.authMode,
            options: <AiAuthMode, String>{
              AiAuthMode.apiKey: tx('Use API key'),
              AiAuthMode.oauth: tx('Sign in with browser'),
            },
            onChanged: (v) {
              c.authMode = v;
              s.changed();
            },
          ),
        if (oauth) ...<Widget>[
          ListRow(
            key: const ValueKey<String>('local-ai-account'),
            icon: PhosphorIcons.userCircle(),
            label: acct?.signedIn == true
                ? tx('Signed in as {0}', [acct?.email ?? 'ChatGPT'])
                : tx('Not signed in'),
            subtitle: acct?.signedIn == true && acct?.planUsage == false
                ? tx(
                    'Your ChatGPT plan did not grant API use. Requests may fail.')
                : tx(
                    'Uses your ChatGPT plan. Tokens are encrypted on this PC.'),
            showsNext: false,
          ),
          if (acct?.signedIn == true) ...<Widget>[
            ListRow(
              key: const ValueKey<String>('local-ai-usage'),
              icon: PhosphorIcons.chartBar(),
              label: tx('Show usage'),
              onTap: () => launchUrl(
                  Uri.parse('https://chatgpt.com/settings/usage'),
                  mode: LaunchMode.externalApplication),
            ),
            ListRow(
              key: const ValueKey<String>('local-ai-signout'),
              icon: PhosphorIcons.signOut(),
              label: tx('Sign out'),
              destructive: true,
              showsNext: false,
              onTap: _signOut,
            ),
          ] else
            ListRow(
              key: const ValueKey<String>('local-ai-signin'),
              icon: PhosphorIcons.signIn(),
              label: _signingIn
                  ? tx('Waiting for the browser…')
                  : tx('Sign in with browser'),
              showsNext: false,
              onTap: _signingIn ? null : _signIn,
            ),
        ],
        if (kind == AiProviderKind.anthropic)
          ListRow(
            key: const ValueKey<String>('local-ai-anthropic-signin'),
            icon: PhosphorIcons.signIn(),
            label: tx('Sign in with browser'),
            subtitle: tx(
                'Not available: Anthropic does not allow other apps to offer a Claude login. Use an API key from console.anthropic.com.'),
            showsNext: false,
          ),
        if (!oauth)
          ListRow(
            key: ValueKey<String>('local-ai-key-${kind.name}'),
            icon: PhosphorIcons.password(),
            label: kind == AiProviderKind.compatible
                ? tx('API key (optional)')
                : tx('API key'),
            value: _hasKey[kind] == true ? '••••••••' : tx('Not set'),
            onTap: () => _editKey(c),
          ),
        if (!oauth && _hasKey[kind] == true)
          ListRow(
            key: ValueKey<String>('local-ai-key-remove-${kind.name}'),
            icon: PhosphorIcons.trash(),
            label: tx('Remove API key'),
            destructive: true,
            showsNext: false,
            onTap: () => _removeKey(c),
          ),
        ListRow(
          key: ValueKey<String>('local-ai-model-${kind.name}'),
          icon: PhosphorIcons.cpu(),
          label: tx('Model'),
          value: c.model,
          onTap: () async {
            final v =
                await _ask(tx('Model'), c.model, hint: AiDefaults.model(kind));
            if (v == null) return;
            c.model = v.trim().isEmpty ? AiDefaults.model(kind) : v.trim();
            s.changed();
          },
        ),
        ListRow(
          key: ValueKey<String>('local-ai-models-${kind.name}'),
          icon: PhosphorIcons.listBullets(),
          label: tx("Choose from the provider's models"),
          onTap: _usable[kind] == true ? () => _pickModel(c) : null,
        ),
        ListRow(
          key: ValueKey<String>('local-ai-base-${kind.name}'),
          icon: PhosphorIcons.globe(),
          label: tx('Base URL'),
          value: c.baseUrl,
          onTap: () async {
            final v = await _ask(tx('Base URL'), c.baseUrl,
                hint: AiDefaults.base(kind));
            if (v == null) return;
            c.baseUrl = v.trim().isEmpty ? AiDefaults.base(kind) : v.trim();
            s.changed();
          },
        ),
        ListRow(
          key: ValueKey<String>('local-ai-test-${kind.name}'),
          icon: PhosphorIcons.plugsConnected(),
          label: tx('Test connection'),
          subtitle: _test[kind],
          showsNext: false,
          onTap: () => _testConnection(c),
        ),
      ],
    );
  }

  /// 4.8.1 S4: names, folders, .nfo and MKV tags for identified files.
  Widget _naming(LocalSettings s) {
    final pv = namingPreview(folders: s.renameFolders);
    return SettingsGroup(
        key: const ValueKey<String>('local-naming'),
        title: tx('Names and metadata'),
        children: <Widget>[
          SwitchRow(
            key: const ValueKey<String>('local-rename-files'),
            icon: PhosphorIcons.textAa(),
            label: tx('Rename files automatically'),
            subtitle: tx(
                'After a file is identified (automatically or by you). Never overwrites; undo is possible.'),
            value: s.renameFiles,
            onChanged: (v) {
              s.renameFiles = v;
              s.changed();
            },
          ),
          if (s.renameFiles)
            SwitchRow(
              key: const ValueKey<String>('local-rename-folders'),
              icon: PhosphorIcons.folders(),
              label: tx('Sort into "Movies" and "Series" folders'),
              value: s.renameFolders,
              onChanged: (v) {
                s.renameFolders = v;
                s.changed();
              },
            ),
          if (s.renameFiles)
            Padding(
              key: const ValueKey<String>('local-naming-preview'),
              padding: const EdgeInsets.symmetric(
                  horizontal: AppSpace.lg, vertical: AppSpace.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(tx('Example'),
                      style: Theme.of(context).textTheme.labelMedium),
                  const SizedBox(height: 4),
                  SelectableText(pv.movie,
                      style: Theme.of(context).textTheme.bodySmall),
                  SelectableText(pv.episode,
                      style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
          SwitchRow(
            key: const ValueKey<String>('local-write-nfo'),
            icon: PhosphorIcons.fileText(),
            label: tx('Write .nfo for Kodi / Jellyfin'),
            subtitle: tx(
                'TMDB and IMDb ids, title, year, plot; an existing .nfo of another program stays untouched.'),
            value: s.writeNfo,
            onChanged: (v) {
              s.writeNfo = v;
              s.changed();
            },
          ),
          SwitchRow(
            key: const ValueKey<String>('local-mkv-tags'),
            icon: PhosphorIcons.tag(),
            label: tx('Write MKV tags (mkvpropedit)'),
            subtitle: tx(
                'Title and ids inside .mkv files, without remuxing. Needs MKVToolNix.'),
            value: s.mkvTags,
            onChanged: (v) {
              s.mkvTags = v;
              s.changed();
            },
          ),
          ListRow(
            key: const ValueKey<String>('local-rename-all'),
            icon: PhosphorIcons.arrowsClockwise(),
            label: tx('Apply to all identified files now'),
            showsNext: false,
            onTap: () {
              final r = LocalRenamer.instance;
              if (r == null) return;
              r.beginBatch();
              var n = 0;
              for (final f in LocalLibrary.instance.files) {
                if (f.assigned && !f.missing) {
                  unawaited(r.enqueue(f.path));
                  n++;
                }
              }
              ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(
                  content: Text(tx('{0} files queued', ['$n']))));
            },
          ),
        ]);
  }

  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    final est = estimatedCallsPerFile(s.maxFrames);
    final anyReady = _usable.values.any((v) => v);
    return Scaffold(
      key: const ValueKey<String>('local-ai-settings-screen'),
      appBar: PageAppBar(title: tx('Recognition with AI')),
      body: ListView(
        padding: EdgeInsets.fromLTRB(gutter, AppSpace.lg, gutter,
            AppSpace.xxxl + MediaQuery.paddingOf(context).bottom),
        children: <Widget>[
          SettingsGroup(title: tx('Recognition'), children: <Widget>[
            SwitchRow(
              icon: PhosphorIcons.sparkle(),
              label: tx('Use AI for unclear files'),
              subtitle: anyReady
                  ? tx(
                      'Only when the file name and running time are not enough')
                  : tx('Off until a provider below is set up'),
              value: s.aiEnabled,
              onChanged: (v) {
                s.aiEnabled = v;
                s.changed();
              },
            ),
            ChoiceRow<int>(
              icon: PhosphorIcons.images(),
              label: tx('Frames per file at most'),
              value: s.maxFrames,
              options: const <int, String>{5: '5', 10: '10', 20: '20'},
              onChanged: (v) {
                s.maxFrames = v;
                s.changed();
              },
            ),
            ListRow(
              key: const ValueKey<String>('local-ai-estimate'),
              icon: PhosphorIcons.calculator(),
              label: tx('AI requests per unclear file'),
              value: tx(
                  'about {0}, at most {1}', ['${est.typical}', '${est.max}']),
              showsNext: false,
            ),
            ChoiceRow<double>(
              icon: PhosphorIcons.target(),
              label: tx('Assign automatically from'),
              value: s.autoThreshold,
              options: <double, String>{
                0.8: '80 %',
                0.9: '90 %',
                0.95: '95 %',
              },
              onChanged: (v) {
                s.autoThreshold = v;
                s.changed();
              },
            ),
            ListRow(
              key: const ValueKey<String>('local-ai-ffmpeg'),
              icon: PhosphorIcons.wrench(),
              label: tx('ffmpeg folder (optional)'),
              value: s.ffmpegDir.isEmpty ? tx('Automatic') : s.ffmpegDir,
              subtitle: tx(
                  'Faster and more exact frames. Without it the built-in player is used.'),
              onTap: () async {
                final d = await FilePicker.platform
                    .getDirectoryPath(dialogTitle: tx('ffmpeg folder'));
                if (d == null) return;
                s.ffmpegDir = d;
                s.changed();
              },
            ),
            if (s.ffmpegDir.isNotEmpty)
              ListRow(
                icon: PhosphorIcons.x(),
                label: tx('Find ffmpeg automatically'),
                showsNext: false,
                onTap: () {
                  s.ffmpegDir = '';
                  s.changed();
                },
              ),
            SwitchRow(
              icon: PhosphorIcons.house(),
              label: tx('Show "On this PC" on Home'),
              value: s.homeRow,
              onChanged: (v) {
                s.homeRow = v;
                s.changed();
              },
            ),
          ]),
          _naming(s),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              tx('Providers are tried in this order; if one fails the next is used. Keys and tokens stay encrypted on this PC and are never synced.'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          for (var i = 0; i < s.providers.length; i++)
            _provider(s.providers[i], i),
        ],
      ),
    );
  }
}
