import 'dart:async';

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/toast.dart';
import '../../l10n/tx.dart';
import '../../mobile/widgets/page_kit.dart';
import '../../mobile/widgets/settings_kit.dart';
import '../debrid/debrid_service.dart';
import '../debrid/debrid_store.dart';
import '../source_search.dart';

/// Service picker + TorBox API key row (Save / Clear / Test connection).
class DebridServiceRows extends StatefulWidget {
  const DebridServiceRows({this.store, super.key});

  final DebridStore? store;

  @override
  State<DebridServiceRows> createState() => _DebridServiceRowsState();
}

class _DebridServiceRowsState extends State<DebridServiceRows> {
  late final DebridStore _store = widget.store ?? DebridStore.instance;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    unawaited(_store.ensureLoaded().then((_) {
      if (mounted) setState(() => _loaded = true);
    }));
  }

  String _accountText(DebridAccountInfo a) => <String>[
        if (a.email.isNotEmpty) a.email,
        a.planLabel,
        a.supportsUsenet ? tx('Usenet included') : tx('No Usenet'),
      ].join(' · ');

  Future<void> _changed() async {
    // Cached searches were made with another Debrid setup.
    SourceSearchCache.instance.clear();
    if (mounted) setState(() {});
  }

  Future<void> _editKey() async {
    final ctrl = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('TorBox API key'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(tx('Find it at torbox.app → Settings → API key.')),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              obscureText: true,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                hintText: _store.hasApiKey
                    ? tx('Saved – enter a new key to replace it')
                    : tx('Paste your API key'),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          if (_store.hasApiKey)
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('\u0000clear'),
              child: Text(tx('Remove')),
            ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(tx('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: Text(tx('Save')),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (result == null) return;
    if (result == '\u0000clear') {
      await _store.clearTorBoxKey();
      await _changed();
      return;
    }
    if (result.trim().isEmpty) return;
    await _store.saveTorBoxKey(result);
    await _changed();
    await _test();
  }

  Future<void> _test() async {
    final provider = _store.activeProvider();
    if (provider == null) {
      if (mounted) showToast(context, tx('TorBox is not configured'));
      return;
    }
    try {
      final a = await provider.verifyAccount();
      _store.setLastAccount(a);
      if (!mounted) return;
      setState(() {});
      showToast(context, tx('TorBox connected: {0}', [_accountText(a)]));
    } catch (e) {
      _store.setLastAccount(null);
      if (!mounted) return;
      setState(() {});
      showToast(context, tx('TorBox connection failed: {0}', ['$e']));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    final account = _store.lastAccount;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        ChoiceRow<DebridProviderId>(
          key: const ValueKey<String>('pref-debrid-service'),
          icon: PhosphorIcons.cloudArrowDown(),
          label: tx('Debrid service'),
          value: _store.providerId,
          options: <DebridProviderId, String>{
            DebridProviderId.none: tx('None'),
            DebridProviderId.torbox: 'TorBox',
          },
          onChanged: (v) async {
            await _store.setProviderId(v);
            await _changed();
          },
        ),
        if (_store.providerId == DebridProviderId.torbox) ...<Widget>[
          ListRow(
            key: const ValueKey<String>('pref-torbox-key'),
            icon: PhosphorIcons.key(),
            label: tx('TorBox API key'),
            subtitle: _store.hasApiKey
                ? (account == null ? tx('Saved') : _accountText(account))
                : tx('Not set – cached torrents play as direct links once set'),
            value: _store.hasApiKey ? tx('Change') : tx('Set'),
            onTap: _editKey,
          ),
          if (_store.hasApiKey)
            ListRow(
              key: const ValueKey<String>('pref-torbox-test'),
              icon: PhosphorIcons.plugsConnected(),
              label: tx('Test connection'),
              value: tx('Test now'),
              onTap: _test,
            ),
        ],
      ],
    );
  }
}
