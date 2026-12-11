import 'dart:async';

import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../design/toast.dart';
import '../../l10n/tx.dart';
import '../../mobile/widgets/page_kit.dart';
import '../../mobile/widgets/settings_kit.dart';
import '../source_search.dart';
import '../usenet/newznab_client.dart';
import '../usenet/usenet_store.dart';

/// NZB indexer rows: on/off, API key (Save / Remove / Test) and the base URL.
class UsenetIndexerRows extends StatefulWidget {
  const UsenetIndexerRows({this.store, super.key});

  final UsenetStore? store;

  @override
  State<UsenetIndexerRows> createState() => _UsenetIndexerRowsState();
}

class _UsenetIndexerRowsState extends State<UsenetIndexerRows> {
  late final UsenetStore _store = widget.store ?? UsenetStore.instance;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    unawaited(_store.ensureLoaded().then((_) {
      if (mounted) setState(() => _loaded = true);
    }));
  }

  Future<void> _changed() async {
    SourceSearchCache.instance.clear();
    if (mounted) setState(() {});
  }

  Future<void> _editKey() async {
    final ctrl = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tx('{0} API key', [UsenetIndexerSettings.name])),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(tx(
              'Find it on the indexer under Profile → API key. The key stays on this PC.',
            )),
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
      await _store.clearApiKey();
      await _changed();
      return;
    }
    if (result.trim().isEmpty) return;
    await _store.saveApiKey(result);
    await _changed();
    await _test();
  }

  Future<void> _test() async {
    final settings = _store.settings;
    if (settings == null) {
      if (mounted) showToast(context, tx('No API key set'));
      return;
    }
    try {
      await NewznabClient(indexer: settings.indexer).verify();
      if (mounted) {
        showToast(context,
            tx('{0} connected', [UsenetIndexerSettings.name]));
      }
    } catch (e) {
      if (mounted) {
        showToast(context,
            tx('{0} connection failed: {1}',
                [UsenetIndexerSettings.name, '$e']));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        SwitchRow(
          key: const ValueKey<String>('pref-usenet-indexer'),
          icon: PhosphorIcons.newspaper(),
          label: tx('Search {0} for NZBs',
              [UsenetIndexerSettings.name]),
          subtitle: tx(
            'Many German releases; played through your Debrid service (Usenet)',
          ),
          value: _store.enabled,
          onChanged: (v) async {
            await _store.setEnabled(v);
            await _changed();
          },
        ),
        if (_store.enabled) ...<Widget>[
          ListRow(
            key: const ValueKey<String>('pref-usenet-key'),
            icon: PhosphorIcons.key(),
            label: tx('{0} API key', [UsenetIndexerSettings.name]),
            subtitle: _store.hasApiKey
                ? tx('Saved')
                : tx('Not set – Usenet results need it'),
            value: _store.hasApiKey ? tx('Change') : tx('Set'),
            onTap: _editKey,
          ),
          if (_store.hasApiKey)
            ListRow(
              key: const ValueKey<String>('pref-usenet-test'),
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
