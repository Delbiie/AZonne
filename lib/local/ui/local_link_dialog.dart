// 4.8.0 B4: link a local file to a TMDB movie or episode by hand. A manual
// link is never overwritten by recognition.
import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/tx.dart';
import '../filename_parser.dart';
import '../local_models.dart';
import '../tmdb_lookup.dart';

/// Returns the chosen match, or null when cancelled.
Future<LocalMatch?> showLocalLinkDialog(BuildContext context, LocalFile file,
    {required TmdbLookup tmdb}) {
  return showDialog<LocalMatch>(
    context: context,
    builder: (_) => LocalLinkDialog(file: file, tmdb: tmdb),
  );
}

class LocalLinkDialog extends StatefulWidget {
  const LocalLinkDialog({required this.file, required this.tmdb, super.key});
  final LocalFile file;
  final TmdbLookup tmdb;

  @override
  State<LocalLinkDialog> createState() => _LocalLinkDialogState();
}

class _LocalLinkDialogState extends State<LocalLinkDialog> {
  late final TextEditingController _query;
  late String _type;
  List<TmdbCandidate> _results = const <TmdbCandidate>[];
  TmdbCandidate? _picked;
  int _season = 1;
  int? _episode;
  List<TmdbEpisode> _episodes = const <TmdbEpisode>[];
  bool _busy = false;
  String? _error;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    final m = widget.file.match;
    final parsed = parseMediaName(widget.file.path);
    _type = m?.type ?? (parsed.isEpisode ? 'tv' : 'movie');
    _season = m?.season ?? parsed.season ?? 1;
    _episode = m?.episode ?? parsed.episode;
    _query = TextEditingController(text: m?.title ?? parsed.title);
    unawaited(_search());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _query.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await widget.tmdb.search(_type, q);
      if (!mounted) return;
      setState(() {
        _results = r.take(12).toList();
        final keep = widget.file.match;
        _picked = keep == null
            ? null
            : r.where((c) => c.id == keep.tmdbId).firstOrNull;
      });
      if (_picked != null && _type == 'tv') await _loadSeason();
    } catch (e) {
      if (mounted) setState(() => _error = tx('Search failed'));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadSeason() async {
    final p = _picked;
    if (p == null) return;
    try {
      final eps = await widget.tmdb.season(p.id, _season);
      if (!mounted) return;
      setState(() {
        _episodes = eps;
        if (!eps.any((e) => e.episode == _episode)) {
          _episode = eps.isEmpty ? null : eps.first.episode;
        }
      });
    } catch (_) {
      if (mounted) setState(() => _episodes = const <TmdbEpisode>[]);
    }
  }

  Future<void> _save() async {
    final p = _picked;
    if (p == null) return;
    if (_type == 'tv' && _episode == null) return;
    setState(() => _busy = true);
    String? imdb;
    try {
      imdb = await widget.tmdb.imdbId(_type, p.id);
    } catch (_) {}
    final ep = _episodes.where((e) => e.episode == _episode).firstOrNull;
    if (!mounted) return;
    Navigator.of(context).pop(LocalMatch(
      tmdbId: p.id,
      type: _type,
      imdbId: imdb,
      season: _type == 'tv' ? _season : null,
      episode: _type == 'tv' ? _episode : null,
      title: p.title,
      episodeTitle: ep?.name,
      year: p.year,
      posterPath: p.posterPath,
      confidence: 1,
      method: MatchMethod.manual,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final tv = _type == 'tv';
    return AlertDialog(
      key: const ValueKey<String>('local-link-dialog'),
      title: Text(tx('Link to TMDB')),
      content: SizedBox(
        width: 520,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Text(widget.file.fileName,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: <ButtonSegment<String>>[
                ButtonSegment<String>(value: 'movie', label: Text(tx('Movie'))),
                ButtonSegment<String>(value: 'tv', label: Text(tx('Series'))),
              ],
              selected: <String>{_type},
              onSelectionChanged: (s) {
                setState(() {
                  _type = s.first;
                  _picked = null;
                  _episodes = const <TmdbEpisode>[];
                });
                unawaited(_search());
              },
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey<String>('local-link-query'),
              controller: _query,
              autofocus: true,
              decoration: InputDecoration(
                labelText: tx('Title'),
                suffixIcon: IconButton(
                  tooltip: tx('Search'),
                  icon: const Icon(Icons.search),
                  onPressed: _search,
                ),
              ),
              onSubmitted: (_) => _search(),
              onChanged: (_) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 500), _search);
              },
            ),
            const SizedBox(height: 8),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            Flexible(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: ListView(
                  shrinkWrap: true,
                  children: <Widget>[
                    for (final c in _results)
                      ListTile(
                        key: ValueKey<String>('local-link-result-${c.id}'),
                        dense: true,
                        selected: _picked?.id == c.id,
                        title: Text(c.title),
                        subtitle: c.year == null ? null : Text('${c.year}'),
                        trailing: _picked?.id == c.id
                            ? const Icon(Icons.check)
                            : null,
                        onTap: () {
                          setState(() => _picked = c);
                          if (tv) unawaited(_loadSeason());
                        },
                      ),
                    if (!_busy && _results.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(tx('Nothing found')),
                      ),
                  ],
                ),
              ),
            ),
            if (tv && _picked != null) ...<Widget>[
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Text(tx('Season')),
                  const SizedBox(width: 8),
                  DropdownButton<int>(
                    key: const ValueKey<String>('local-link-season'),
                    value: _season,
                    items: <DropdownMenuItem<int>>[
                      for (var s = 0; s <= 60; s++)
                        DropdownMenuItem<int>(value: s, child: Text('$s')),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _season = v);
                      unawaited(_loadSeason());
                    },
                  ),
                  const SizedBox(width: 16),
                  Text(tx('Episode')),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButton<int>(
                      key: const ValueKey<String>('local-link-episode'),
                      isExpanded: true,
                      value: _episodes.any((e) => e.episode == _episode)
                          ? _episode
                          : null,
                      items: <DropdownMenuItem<int>>[
                        for (final e in _episodes)
                          DropdownMenuItem<int>(
                              value: e.episode,
                              child: Text('${e.episode}. ${e.name}',
                                  overflow: TextOverflow.ellipsis)),
                      ],
                      onChanged: (v) => setState(() => _episode = v),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tx('Cancel'))),
        FilledButton(
          key: const ValueKey<String>('local-link-save'),
          onPressed: _picked == null || _busy || (tv && _episode == null)
              ? null
              : _save,
          child: Text(tx('Save')),
        ),
      ],
    );
  }
}
