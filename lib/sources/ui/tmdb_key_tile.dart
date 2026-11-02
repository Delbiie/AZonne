import 'package:flutter/material.dart';
import '../../l10n/tx.dart';
import 'package:http/http.dart' as http;
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../mobile/widgets/page_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../constants/api_constants.dart';
import '../../services/tmdb_key_store.dart';

/// Settings row for using one's own TMDB key instead of the built-in one.
class TmdbKeyTile extends StatefulWidget {
  const TmdbKeyTile({this.client, super.key});

  /// Injected in tests; a fresh client otherwise.
  final http.Client? client;

  @override
  State<TmdbKeyTile> createState() => _TmdbKeyTileState();
}

class _TmdbKeyTileState extends State<TmdbKeyTile> {
  String get _subtitle {
    final own = userTmdbApiKey;
    if (own == null)
      return TMDB_API_KEY.isEmpty
          ? 'Nicht eingerichtet – Home, Neuheiten und Suche benötigen einen TMDB-Zugang.'
          : 'Lokale Metadaten-Konfiguration aktiv';
    final tail = own.length > 4 ? own.substring(own.length - 4) : own;
    return tx('Using your key (…{0})', [tail]);
  }

  Future<void> _edit() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => _TmdbKeyDialog(client: widget.client),
    );
    if (saved == true && mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => ListRow(
        icon: PhosphorIcons.key(),
        label: tx('TMDB API key'),
        subtitle: _subtitle,
        onTap: _edit,
      );
}

class _TmdbKeyDialog extends StatefulWidget {
  const _TmdbKeyDialog({this.client});
  final http.Client? client;

  @override
  State<_TmdbKeyDialog> createState() => _TmdbKeyDialogState();
}

class _TmdbKeyDialogState extends State<_TmdbKeyDialog> {
  late final _controller = TextEditingController(text: userTmdbApiKey ?? '');
  String? _error;
  bool _checking = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final key = _controller.text.trim();
    final navigator = Navigator.of(context);
    final prefs = await SharedPreferences.getInstance();
    if (key.isEmpty) {
      await TmdbKeyStore.setUserKey(prefs, null);
      navigator.pop(true);
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
    });
    final ok = await TmdbKeyStore.validate(key, client: widget.client);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _checking = false;
        _error = tx('TMDB did not accept this key');
      });
      return;
    }
    await TmdbKeyStore.setUserKey(prefs, key);
    navigator.pop(true);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(tx('TMDB API key')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            const Text(
                'Trage deinen TMDB-API-Schlüssel (v3) ein. Ein leeres Feld verwendet die lokale Konfiguration, falls vorhanden.'),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('tmdb-key-field'),
              controller: _controller,
              autocorrect: false,
              obscureText: true,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: tx('API key (v3)'),
                errorText: _error,
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tx('Cancel')),
          ),
          FilledButton(
            onPressed: _checking ? null : _save,
            child: Text(_checking ? tx('Checking…') : tx('Save')),
          ),
        ],
      );
}
