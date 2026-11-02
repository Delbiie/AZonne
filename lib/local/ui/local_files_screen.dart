import '../../desktop/experience/adaptive_sheet.dart';
// 4.8.0 B4: Local files / Lokale Dateien. Watch folders, scan, the files
// with what they were recognised as, filters, and per-file actions. Pad,
// keyboard and mouse all move through ordinary focusable controls.
import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../addons/stremio_models.dart';
import '../../addons/ui/addon_player_screen.dart';
import '../../catalog/media_item.dart';
import '../../constants/api_constants.dart';
import '../../design/app_tokens.dart';
import '../../l10n/tx.dart';
import '../../mobile/playback.dart';
import '../../mobile/widgets/page_kit.dart';
import '../../mobile/widgets/settings_kit.dart';
import '../../models/movie.dart';
import '../../models/tv.dart';
import '../file_diagnostics.dart';
import '../local_library.dart';
import '../local_services.dart';
import '../local_models.dart';
import '../local_renamer.dart';
import '../local_resolver.dart';
import '../local_settings.dart';
import '../recognition_queue.dart';
import '../tmdb_lookup.dart';
import 'local_ai_settings_screen.dart';
import 'local_link_dialog.dart';
import 'recognition_status.dart';

enum LocalFilter { all, review, matched, unmatched }

bool localFilterAccepts(LocalFilter f, LocalFile file) => switch (f) {
      LocalFilter.all => file.status != MatchStatus.ignored,
      LocalFilter.review => file.status == MatchStatus.needsReview,
      LocalFilter.matched => file.status.matched,
      LocalFilter.unmatched => file.status == MatchStatus.unmatched ||
          file.status == MatchStatus.ignored,
    };

/// "S02E03", "2010", or empty.
String localMatchLabel(LocalMatch m) {
  if (m.type == 'tv' && m.season != null && m.episode != null) {
    final s = m.season!.toString().padLeft(2, '0');
    final e = m.episode!.toString().padLeft(2, '0');
    return 'S${s}E$e';
  }
  return m.year?.toString() ?? '';
}

class LocalFilesScreen extends StatefulWidget {
  const LocalFilesScreen(
      {this.library,
      this.queue,
      this.tmdb,
      this.settings,
      this.asTab = false,
      this.pickFolder,
      this.pickFiles,
      this.renamer,
      super.key});

  /// 4.8.1: null → [LocalRenamer.instance].
  final LocalRenamer? renamer;

  final LocalLibrary? library;
  final RecognitionQueue? queue;
  final TmdbLookup? tmdb;
  final LocalSettings? settings;

  /// Shown as a main-nav page (no back button).
  final bool asTab;

  /// Tests replace the Windows pickers.
  final Future<String?> Function()? pickFolder;
  final Future<List<String>> Function()? pickFiles;

  @override
  State<LocalFilesScreen> createState() => _LocalFilesScreenState();
}

class _LocalFilesScreenState extends State<LocalFilesScreen> {
  late final LocalLibrary lib = widget.library ?? LocalLibrary.instance;
  late final LocalSettings settings = widget.settings ?? LocalSettings.instance;
  RecognitionQueue? get queue => widget.queue ?? RecognitionQueue.instance;
  late final LocalRenamer? renamer = widget.renamer ?? LocalRenamer.instance;
  TmdbLookup get tmdb =>
      widget.tmdb ?? LocalResolver.instance.tmdb ?? HttpTmdbLookup();

  LocalFilter _filter = LocalFilter.all;
  final TextEditingController _search = TextEditingController();
  String _q = '';

  @override
  void initState() {
    super.initState();
    lib.addListener(_changed);
    settings.addListener(_changed);
    queue?.addListener(_changed);
    renamer?.addListener(_changed);
    renamer?.journal.addListener(_changed);
    unawaited(renamer?.journal.ensureLoaded());
    unawaited(lib.ensureLoaded().then((_) => _changed()));
  }

  @override
  void dispose() {
    lib.removeListener(_changed);
    settings.removeListener(_changed);
    queue?.removeListener(_changed);
    renamer?.removeListener(_changed);
    renamer?.journal.removeListener(_changed);
    _search.dispose();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _toast(String s) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
        ?.showSnackBar(SnackBar(content: Text(s)));
  }

  Future<void> _addFolder() async {
    final dir = widget.pickFolder != null
        ? await widget.pickFolder!()
        : await FilePicker.platform
            .getDirectoryPath(dialogTitle: tx('Add a folder'));
    if (dir == null || dir.isEmpty) return;
    await lib.addFolder(dir);
    await _scan();
  }

  Future<void> _addFiles() async {
    List<String> paths;
    if (widget.pickFiles != null) {
      paths = await widget.pickFiles!();
    } else {
      final r = await FilePicker.platform.pickFiles(
          dialogTitle: tx('Add files'),
          allowMultiple: true,
          type: FileType.custom,
          allowedExtensions: <String>[...localVideoExtensions]);
      paths = <String>[
        for (final f in r?.files ?? const <PlatformFile>[])
          if (f.path != null) f.path!
      ];
    }
    if (paths.isEmpty) return;
    final added = await lib.addFiles(paths);
    _toast(tx('{0} files added', ['${added.length}']));
  }

  Future<void> _scan() async {
    final r = await lib.scan();
    _toast(tx('Scan finished: {0} new, {1} changed, {2} missing',
        ['${r.added}', '${r.changed}', '${r.missing}']));
  }

  Future<void> _removeFolder(String dir) async {
    final ok = await _confirm(
        tx('Remove folder?'),
        tx('Its files leave the library. Nothing is deleted from the disk.'),
        tx('Remove'));
    if (ok) await lib.removeFolder(dir);
  }

  Future<bool> _confirm(String title, String body, String action,
      {bool danger = false, Key? actionKey}) async {
    final r = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: <Widget>[
          TextButton(
              autofocus: true,
              onPressed: () => Navigator.of(c).pop(false),
              child: Text(tx('Cancel'))),
          FilledButton(
            key: actionKey,
            style: danger
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(c).colorScheme.error,
                    foregroundColor: Theme.of(c).colorScheme.onError)
                : null,
            onPressed: () => Navigator.of(c).pop(true),
            child: Text(action),
          ),
        ],
      ),
    );
    return r == true;
  }

  List<LocalFile> get _visible {
    final q = _q.trim().toLowerCase();
    final list =
        lib.files.where((f) => localFilterAccepts(_filter, f)).where((f) {
      if (q.isEmpty) return true;
      return f.path.toLowerCase().contains(q) ||
          (f.match?.title.toLowerCase().contains(q) ?? false) ||
          (f.match?.episodeTitle?.toLowerCase().contains(q) ?? false);
    }).toList();
    list.sort((a, b) {
      final ta = a.match?.title ?? a.fileName,
          tb = b.match?.title ?? b.fileName;
      final c = ta.toLowerCase().compareTo(tb.toLowerCase());
      if (c != 0) return c;
      final sa = (a.match?.season ?? 0) * 1000 + (a.match?.episode ?? 0);
      final sb = (b.match?.season ?? 0) * 1000 + (b.match?.episode ?? 0);
      return sa.compareTo(sb);
    });
    return list;
  }

  // ---- per file

  Future<void> _open(LocalFile f) async {
    final action = await showAdaptiveSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (c) =>
          _FileSheet(file: f, renamed: renamer?.journal.entryFor(f.path)),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'play':
        await _play(f);
      case 'link':
        final m = await showLocalLinkDialog(context, f, tmdb: tmdb);
        if (m != null) lib.assignManual(f.path, m);
      case 'confirm':
        final m = f.match;
        if (m != null) lib.assignManual(f.path, m);
      case 'rerun':
        _recognize(<String>[f.path]);
      case 'ai':
        _recognize(<String>[f.path], ai: true);
      case 'diagnose':
        await showFileDiagnosis(context, f.path);
      case 'undo-rename':
        final e = renamer?.journal.entryFor(f.path);
        if (e == null) return;
        final ok = await renamer!.undo(e);
        _toast(ok
            ? tx('Old name restored')
            : tx(
                'Could not restore the old name (file in use, moved, or the old name is taken)'));
      case 'ignore':
        lib.setIgnored(f.path, f.status != MatchStatus.ignored);
      case 'remove':
        lib.removeFromCatalogue(f.path);
        _toast(tx('Removed from the library. The file is still on the disk.'));
      case 'delete':
        final ok = await _confirm(
          tx('Delete the file from the disk?'),
          '${f.path}\n\n${tx('This deletes the file itself. It cannot be undone.')}',
          tx('Delete file'),
          danger: true,
          actionKey: const ValueKey<String>('local-delete-confirm'),
        );
        if (!ok) return;
        try {
          await lib.deleteFromDisk(f.path);
          _toast(tx('File deleted'));
        } catch (e) {
          _toast(tx('Could not delete the file'));
        }
    }
  }

  void _openAiSettings() =>
      Navigator.of(context).push<void>(MaterialPageRoute<void>(
          builder: (_) => LocalAiSettingsScreen(settings: settings)));

  /// "Recognise again" / "Mit KI erkennen": forget the old result and
  /// queue the files; [ai] also clears a remembered AI error so the run
  /// asks the AI again.
  void _recognize(List<String> paths, {bool ai = false}) {
    final rq = queue;
    if (rq == null) {
      _toast(tx('Recognition is not running'));
      return;
    }
    for (final p in paths) {
      final f = lib.file(p);
      if (f == null) continue;
      if (f.status == MatchStatus.manual || f.status == MatchStatus.ignored) {
        lib.clearAssignment(p);
      }
      f.note = null;
    }
    if (ai) rq.clearAiError();
    rq
      ..forget(paths)
      ..enqueue(paths);
  }

  Future<void> _play(LocalFile f) async {
    final m = f.match;
    if (m != null && m.type == 'movie' && f.assigned) {
      // Through the normal play path: the resolver picks this file and
      // progress is kept for the movie.
      return MobilePlayback.play(
          context,
          MediaItem.fromMovie(Movie(
              id: m.tmdbId,
              title: m.title,
              originalTitle: m.title,
              posterPath: m.posterPath,
              releaseDate: m.year?.toString())));
    }
    if (m != null && m.type == 'tv' && f.assigned) {
      return MobilePlayback.openDetails(
          context,
          MediaItem.fromSeries(
              TV(id: m.tmdbId, name: m.title, posterPath: m.posterPath)));
    }
    final title = m?.title ?? f.fileName;
    await Navigator.of(context).push<void>(MaterialPageRoute<void>(
      builder: (_) => AddonPlayerScreen(
        stream: StremioStream(
            url: Uri.file(f.path).toString(), name: title, fileName: f.path),
        urlOverride: f.path,
        title: title,
        resumeKey: 'file:${f.path}',
      ),
    ));
  }

  // ---- build

  @override
  Widget build(BuildContext context) {
    final gutter = AppSpace.gutter(context);
    final q = queue;
    final visible = _visible;
    final aiCands = LocalServices.aiCandidates(lib.files);
    final lastBatch = renamer?.journal.lastBatch;
    final undoBatch = lastBatch == null
        ? const <RenameEntry>[]
        : renamer!.journal.undoable(lastBatch);
    final counts = <LocalFilter, int>{
      for (final f in LocalFilter.values)
        f: lib.files.where((x) => localFilterAccepts(f, x)).length,
    };
    final header = <Widget>[
      SettingsGroup(title: tx('Watch folders'), children: <Widget>[
        for (final d in lib.folders)
          ListRow(
            key: ValueKey<String>('local-folder-$d'),
            icon: PhosphorIcons.folderSimple(),
            label: d,
            trailing: IconButton(
              key: ValueKey<String>('local-folder-remove-$d'),
              tooltip: tx('Remove folder'),
              icon: Icon(PhosphorIcons.x()),
              onPressed: () => _removeFolder(d),
            ),
          ),
        ListRow(
          key: const ValueKey<String>('local-add-folder'),
          icon: PhosphorIcons.folderPlus(),
          label: tx('Add a folder'),
          showsNext: false,
          onTap: _addFolder,
        ),
        ListRow(
          key: const ValueKey<String>('local-add-files'),
          icon: PhosphorIcons.filePlus(),
          label: tx('Add files'),
          showsNext: false,
          onTap: _addFiles,
        ),
        ListRow(
          key: const ValueKey<String>('local-scan'),
          icon: PhosphorIcons.arrowsClockwise(),
          label: lib.scanning ? tx('Scanning…') : tx('Scan now'),
          showsNext: false,
          onTap: lib.scanning ? null : _scan,
        ),
        SwitchRow(
          icon: PhosphorIcons.eye(),
          label: tx('Watch the folders for changes'),
          subtitle: tx('New files are picked up without a rescan'),
          value: lib.watchFolders,
          onChanged: lib.setWatch,
        ),
        ListRow(
          key: const ValueKey<String>('local-ai-settings'),
          icon: PhosphorIcons.sparkle(),
          label: tx('Recognition with AI'),
          subtitle: tx('Providers, keys, sign-in, frames'),
          onTap: _openAiSettings,
        ),
      ]),
      if (q != null)
        RecognitionStatusPanel(
          queue: q,
          padding: EdgeInsets.symmetric(horizontal: gutter, vertical: 8),
          onSettings: _openAiSettings,
        ),
      if (undoBatch.isNotEmpty)
        Padding(
          padding: EdgeInsets.fromLTRB(gutter, 0, gutter, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const ValueKey<String>('local-undo-batch'),
              icon: Icon(PhosphorIcons.arrowCounterClockwise()),
              label: Text(tx('Undo the {0} renames of the last run',
                  ['${undoBatch.length}'])),
              onPressed: () async {
                final r = renamer;
                final b = r?.journal.lastBatch;
                if (r == null || b == null) return;
                final n = await r.undoBatch(b);
                _toast(tx('{0} old names restored', ['$n']));
              },
            ),
          ),
        ),
      if (aiCands.isNotEmpty)
        Padding(
          padding: EdgeInsets.symmetric(horizontal: gutter),
          child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const ValueKey<String>('local-ai-all'),
              icon: Icon(PhosphorIcons.sparkle()),
              label: Text(tx('Recognise {0} unmatched or unsure files with AI',
                  ['${aiCands.length}'])),
              onPressed: () => _recognize(aiCands, ai: true),
            ),
          ),
        ),
      Padding(
        padding: EdgeInsets.fromLTRB(gutter, 8, gutter, 4),
        child: Wrap(spacing: 8, runSpacing: 8, children: <Widget>[
          for (final f in LocalFilter.values)
            ChoiceChip(
              key: ValueKey<String>('local-filter-${f.name}'),
              label: Text('${_filterLabel(f)} (${counts[f]})'),
              selected: _filter == f,
              onSelected: (_) => setState(() => _filter = f),
            ),
        ]),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(gutter, 4, gutter, 8),
        child: Row(children: <Widget>[
          Expanded(
            child: TextField(
              key: const ValueKey<String>('local-search'),
              controller: _search,
              decoration: InputDecoration(
                isDense: true,
                prefixIcon: Icon(PhosphorIcons.magnifyingGlass()),
                hintText: tx('Search local files'),
              ),
              onChanged: (v) => setState(() => _q = v),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            key: const ValueKey<String>('local-view-toggle'),
            tooltip: settings.grid ? tx('List') : tx('Grid'),
            icon: Icon(settings.grid
                ? PhosphorIcons.list()
                : PhosphorIcons.squaresFour()),
            onPressed: () {
              settings.grid = !settings.grid;
              settings.changed();
            },
          ),
        ]),
      ),
    ];
    final Widget items;
    if (visible.isEmpty) {
      items = SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Center(
            child: Text(
              lib.files.isEmpty
                  ? tx(
                      'No local files yet. Add a folder with your movies and series.')
                  : tx('Nothing matches this filter.'),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    } else if (settings.grid) {
      items = SliverPadding(
        padding: EdgeInsets.symmetric(horizontal: gutter),
        sliver: SliverGrid(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 170,
              childAspectRatio: .52,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12),
          delegate: SliverChildBuilderDelegate(
            (c, i) => _GridTile(file: visible[i], onTap: _open),
            childCount: visible.length,
          ),
        ),
      );
    } else {
      items = SliverList(
        delegate: SliverChildBuilderDelegate(
          (c, i) => _ListTile(file: visible[i], onTap: _open),
          childCount: visible.length,
        ),
      );
    }
    return Scaffold(
      key: const ValueKey<String>('local-files-screen'),
      appBar: PageAppBar(title: tx('Local files')),
      body: CustomScrollView(
        slivers: <Widget>[
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(gutter, AppSpace.lg, gutter, 0),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: header),
            ),
          ),
          items,
          SliverToBoxAdapter(
              child: SizedBox(
                  height:
                      AppSpace.xxxl + MediaQuery.paddingOf(context).bottom)),
        ],
      ),
    );
  }

  String _filterLabel(LocalFilter f) => switch (f) {
        LocalFilter.all => tx('All'),
        LocalFilter.review => tx('Needs review'),
        LocalFilter.matched => tx('Matched'),
        LocalFilter.unmatched => tx('Unmatched'),
      };
}

/// A coloured percentage, "Manual", "Ignored" or "Missing".
class LocalConfidenceBadge extends StatelessWidget {
  const LocalConfidenceBadge(this.file, {super.key});
  final LocalFile file;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final (String text, Color bg) = file.missing
        ? (tx('Missing'), scheme.error)
        : switch (file.status) {
            MatchStatus.manual => (tx('Manual'), Colors.blueGrey),
            MatchStatus.ignored => (tx('Ignored'), Colors.grey),
            MatchStatus.unmatched => (tx('Unmatched'), Colors.grey.shade700),
            MatchStatus.auto => (
                '${((file.match?.confidence ?? 0) * 100).round()} %',
                Colors.green.shade700
              ),
            MatchStatus.needsReview => (
                '${((file.match?.confidence ?? 0) * 100).round()} % · ${tx('Review')}',
                Colors.orange.shade800
              ),
          };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(text,
          style: const TextStyle(
              color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600)),
    );
  }
}

class _Poster extends StatelessWidget {
  const _Poster(this.path, {this.width = 46});
  final String? path;
  final double width;

  @override
  Widget build(BuildContext context) {
    final p = path;
    final fallback = Container(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Icon(PhosphorIcons.filmStrip()),
    );
    return AspectRatio(
      aspectRatio: 2 / 3,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: p == null || p.isEmpty
            ? fallback
            : Image.network('${TMDB_BASE_IMAGE_URL}w185$p',
                fit: BoxFit.cover, errorBuilder: (_, __, ___) => fallback),
      ),
    );
  }
}

String _subtitle(LocalFile f) {
  final m = f.match;
  final parts = <String>[
    if (m != null) localMatchLabel(m),
    if (m?.episodeTitle != null) m!.episodeTitle!,
    if (f.resolutionLabel != null) f.resolutionLabel!,
    if (f.audioLanguages.isNotEmpty) f.audioLanguages.join('/'),
  ]..removeWhere((s) => s.isEmpty);
  return parts.join(' · ');
}

class _ListTile extends StatelessWidget {
  const _ListTile({required this.file, required this.onTap});
  final LocalFile file;
  final void Function(LocalFile) onTap;

  @override
  Widget build(BuildContext context) {
    final m = file.match;
    return ListTile(
      key: ValueKey<String>('local-file-${file.path}'),
      leading: SizedBox(width: 40, child: _Poster(m?.posterPath)),
      title: Text(m?.title ?? file.fileName,
          maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
          [_subtitle(file), if (m != null) file.fileName]
              .where((s) => s.isNotEmpty)
              .join('\n'),
          maxLines: 2,
          overflow: TextOverflow.ellipsis),
      trailing: LocalConfidenceBadge(file),
      onTap: () => onTap(file),
    );
  }
}

class _GridTile extends StatelessWidget {
  const _GridTile({required this.file, required this.onTap});
  final LocalFile file;
  final void Function(LocalFile) onTap;

  @override
  Widget build(BuildContext context) {
    final m = file.match;
    return InkWell(
      key: ValueKey<String>('local-file-${file.path}'),
      borderRadius: BorderRadius.circular(8),
      onTap: () => onTap(file),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Stack(children: <Widget>[
              _Poster(m?.posterPath, width: 160),
              Positioned(left: 4, top: 4, child: LocalConfidenceBadge(file)),
            ]),
            const SizedBox(height: 6),
            Text(m?.title ?? file.fileName,
                maxLines: 2, overflow: TextOverflow.ellipsis),
            Text(_subtitle(file),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}

class _FileSheet extends StatelessWidget {
  const _FileSheet({required this.file, this.renamed});
  final LocalFile file;

  /// 4.8.1: the rename that gave it its name (undo).
  final RenameEntry? renamed;

  @override
  Widget build(BuildContext context) {
    final f = file;
    final m = f.match;
    void go(String a) => Navigator.of(context).pop(a);
    Widget row(String key, IconData icon, String label,
            {bool danger = false, bool autofocus = false}) =>
        ListTile(
          key: ValueKey<String>('local-action-$key'),
          autofocus: autofocus,
          leading: Icon(icon,
              color: danger ? Theme.of(context).colorScheme.error : null),
          title: Text(label,
              style: danger
                  ? TextStyle(color: Theme.of(context).colorScheme.error)
                  : null),
          onTap: () => go(key),
        );
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(m?.title ?? f.fileName,
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(f.path, style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 6),
                  Row(children: <Widget>[
                    LocalConfidenceBadge(f),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(_subtitle(f),
                            style: Theme.of(context).textTheme.bodySmall)),
                  ]),
                  if (m != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                          '${tx('Recognised by')}: ${switch (m.method) {
                            MatchMethod.filename => tx('file name'),
                            MatchMethod.duration =>
                              tx('file name and running time'),
                            MatchMethod.ai => tx('AI frames'),
                            MatchMethod.manual => tx('you'),
                            MatchMethod.nfo => tx('.nfo file'),
                          }} · ${(m.confidence * 100).round()} %${f.aiCalls > 0 ? ' · ${tx('{0} AI requests', [
                                  '${f.aiCalls}'
                                ])}' : ''}',
                          style: Theme.of(context).textTheme.bodySmall),
                    ),
                  if (f.note != null && f.note!.isNotEmpty)
                    Text(f.note!, style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
            const Divider(height: 1),
            if (!f.missing)
              row('play', PhosphorIcons.play(), tx('Play'), autofocus: true),
            if (m != null && f.status == MatchStatus.needsReview)
              row('confirm', PhosphorIcons.check(), tx('Confirm this match')),
            row('link', PhosphorIcons.pencilSimple(),
                m == null ? tx('Link to TMDB…') : tx('Edit match…')),
            row('rerun', PhosphorIcons.arrowsClockwise(),
                tx('Recognise again')),
            if (!f.missing && f.status != MatchStatus.manual)
              row('ai', PhosphorIcons.sparkle(), tx('Recognise with AI')),
            if (!f.missing)
              row('diagnose', PhosphorIcons.stethoscope(), tx('Test file')),
            if (!f.missing && renamed != null)
              row(
                  'undo-rename',
                  PhosphorIcons.arrowCounterClockwise(),
                  tx('Undo rename (back to "{0}")', [
                    renamed!.from.split(RegExp(r'[\\/]')).last,
                  ])),
            row(
                'ignore',
                PhosphorIcons.eyeSlash(),
                f.status == MatchStatus.ignored
                    ? tx('Stop ignoring')
                    : tx('Ignore this file')),
            row('remove', PhosphorIcons.minusCircle(),
                tx('Remove from the library')),
            if (!f.missing)
              row('delete', PhosphorIcons.trash(), tx('Delete from disk…'),
                  danger: true),
          ],
        ),
      ),
    );
  }
}

/// 4.8.1 "Datei testen": runs [LocalServices.diagnoser] and shows each
/// step, the frame it got and a button to copy the report.
Future<void> showFileDiagnosis(BuildContext context, String path) =>
    showDialog<void>(
        context: context, builder: (_) => _DiagnosisDialog(path: path));

class _DiagnosisDialog extends StatefulWidget {
  const _DiagnosisDialog({required this.path});
  final String path;
  @override
  State<_DiagnosisDialog> createState() => _DiagnosisDialogState();
}

class _DiagnosisDialogState extends State<_DiagnosisDialog> {
  FileDiagnosis? _d;
  Object? _error;

  @override
  void initState() {
    super.initState();
    LocalServices.diagnoser(widget.path).then((d) {
      if (mounted) setState(() => _d = d);
    }, onError: (Object e) {
      if (mounted) setState(() => _error = e);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final d = _d;
    Widget body;
    if (_error != null) {
      body = Text('$_error', style: TextStyle(color: scheme.error));
    } else if (d == null) {
      body = Row(children: <Widget>[
        const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2)),
        const SizedBox(width: 12),
        Expanded(child: Text(tx('Testing the file…'))),
      ]);
    } else {
      body = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            d.playable
                ? (d.frameOk
                    ? tx('The file plays and frames can be read.')
                    : tx(
                        'The file plays, but no frame could be read for recognition.'))
                : tx('The player could not open this file.'),
            key: const ValueKey<String>('diag-summary'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 8),
          for (final s in d.steps)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(
                    switch (s.state) {
                      DiagState.ok => Icons.check_circle,
                      DiagState.warn => Icons.warning_amber,
                      DiagState.fail => Icons.error,
                    },
                    size: 18,
                    color: switch (s.state) {
                      DiagState.ok => Colors.green,
                      DiagState.warn => Colors.orange,
                      DiagState.fail => scheme.error,
                    },
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                      child: SelectableText('${s.label}: ${s.detail}',
                          style: Theme.of(context).textTheme.bodySmall)),
                ],
              ),
            ),
          if (d.frame != null) ...<Widget>[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: Image.memory(d.frame!,
                  key: const ValueKey<String>('diag-frame'),
                  height: 160,
                  fit: BoxFit.contain,
                  gaplessPlayback: true,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink()),
            ),
          ],
        ],
      );
    }
    return AlertDialog(
      title: Text(tx('Test file')),
      content: SizedBox(width: 560, child: SingleChildScrollView(child: body)),
      actions: <Widget>[
        if (d != null)
          TextButton(
            key: const ValueKey<String>('diag-copy'),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: d.report));
              if (context.mounted) {
                ScaffoldMessenger.maybeOf(context)?.showSnackBar(
                    SnackBar(content: Text(tx('Report copied'))));
              }
            },
            child: Text(tx('Copy report')),
          ),
        FilledButton(
            autofocus: true,
            onPressed: () => Navigator.of(context).pop(),
            child: Text(tx('Close'))),
      ],
    );
  }
}
