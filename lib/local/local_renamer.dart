// 4.8.1 S4: after a file is identified (auto ≥ the threshold, or set by
// hand) it gets a proper name, an .nfo for Kodi / Jellyfin and optionally
// MKV tags:
//   Movies:   "Title (Year).ext"
//   Episodes: "Show Title (Year) - S02E03 - Episode Title.ext"
// in the app language (English where TMDB has no translation), optionally
// sorted into "Movies\…" / "Series\…\Season 02". Sidecars (.srt, .ass,
// .sub/.idx, .nfo, -poster.jpg, …) move along. Nothing is ever
// overwritten (" (2)"); a file that is playing or locked is left for later;
// needs-review files are never renamed. Every rename goes into an undo
// journal (<userdata>\local-renames.json): undo per file, or everything
// from the last run. The catalogue entry moves with the file in one step,
// so the fingerprint, the assignment and the Play link stay.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../desktop/portable.dart';
import 'local_library.dart';
import 'local_models.dart';
import 'media_naming.dart';
import 'nfo.dart';
import 'recognition_log.dart';
import 'tmdb_lookup.dart';

/// What the renamer may do (Settings › Local files).
class RenameSettings {
  const RenameSettings({
    this.rename = true,
    this.folders = false,
    this.nfo = true,
    this.mkvTags = false,
  });

  /// "Dateien automatisch umbenennen" (default on).
  final bool rename;

  /// Sort into Movies\… and Series\…\Season NN (default off).
  final bool folders;

  /// Write a Kodi / Jellyfin .nfo (default on).
  final bool nfo;

  /// Title and ids as MKV tags with mkvpropedit (default off; in place,
  /// no remux).
  final bool mkvTags;
}

/// One rename, for undo.
class RenameEntry {
  RenameEntry({
    required this.id,
    required this.batch,
    required this.at,
    required this.from,
    required this.to,
    this.sidecars = const <(String, String)>[],
    this.label = '',
    this.undone = false,
  });

  final String id;

  /// The run it belongs to ("undo everything from the last scan").
  final String batch;
  final DateTime at;
  final String from;
  final String to;
  final List<(String, String)> sidecars;

  /// "Breaking Bad (2008) S02E03", for the list.
  final String label;
  bool undone;

  Map<String, Object?> toJson() => <String, Object?>{
        'id': id,
        'batch': batch,
        'at': at.millisecondsSinceEpoch,
        'from': from,
        'to': to,
        if (sidecars.isNotEmpty)
          'sidecars': [
            for (final s in sidecars) <String, String>{'from': s.$1, 'to': s.$2}
          ],
        if (label.isNotEmpty) 'label': label,
        if (undone) 'undone': true,
      };

  static RenameEntry? fromJson(Object? j) {
    if (j is! Map || j['from'] is! String || j['to'] is! String) return null;
    return RenameEntry(
      id: (j['id'] as String?) ?? '${j['at']}',
      batch: (j['batch'] as String?) ?? '',
      at: DateTime.fromMillisecondsSinceEpoch((j['at'] as int?) ?? 0),
      from: j['from'] as String,
      to: j['to'] as String,
      sidecars: <(String, String)>[
        for (final s in (j['sidecars'] as List?) ?? const <Object?>[])
          if (s is Map && s['from'] is String && s['to'] is String)
            (s['from'] as String, s['to'] as String),
      ],
      label: (j['label'] as String?) ?? '',
      undone: j['undone'] == true,
    );
  }
}

bool _samePath(String a, String b) =>
    a.replaceAll('/', r'\').toLowerCase() ==
    b.replaceAll('/', r'\').toLowerCase();

/// The undo journal.
class RenameJournal extends ChangeNotifier {
  RenameJournal({this.path});

  /// null: `<userdata>\local-renames.json` (portable) or app support.
  final String? path;
  static const int keep = 5000;

  final List<RenameEntry> entries = <RenameEntry>[];
  Future<void>? _loading;
  Future<void> _saving = Future<void>.value();

  Future<String> _path() async {
    if (path != null) return path!;
    final root = PortableDirs.current?.root ??
        (await getApplicationSupportDirectory()).path;
    return '$root${Platform.pathSeparator}local-renames.json';
  }

  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final f = File(await _path());
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString());
        for (final e
            in (j is Map ? j['renames'] as List? : null) ?? const <Object?>[]) {
          final r = RenameEntry.fromJson(e);
          if (r != null) entries.add(r);
        }
      }
    } catch (e) {
      debugPrint('[Local] rename journal unreadable: $e');
    }
    notifyListeners();
  }

  Future<void> save() {
    final next = _saving.catchError((Object _) {}).then((_) async {
      try {
        final f = File(await _path());
        await f.parent.create(recursive: true);
        final tmp = File('${f.path}.tmp');
        await tmp.writeAsString(jsonEncode(<String, Object?>{
          'version': 1,
          'renames': [for (final e in entries) e.toJson()],
        }));
        await tmp.rename(f.path);
      } catch (e) {
        debugPrint('[Local] rename journal not saved: $e');
      }
    });
    _saving = next;
    return next;
  }

  Future<void> add(RenameEntry e) async {
    await ensureLoaded();
    entries.add(e);
    if (entries.length > keep) entries.removeRange(0, entries.length - keep);
    notifyListeners();
    await save();
  }

  /// The rename that gave [path] its name (not undone), if any.
  RenameEntry? entryFor(String path) {
    for (final e in entries.reversed) {
      if (!e.undone && _samePath(e.to, path)) return e;
    }
    return null;
  }

  /// The newest run that still has something to undo.
  String? get lastBatch {
    for (final e in entries.reversed) {
      if (!e.undone) return e.batch;
    }
    return null;
  }

  List<RenameEntry> undoable(String batch) => <RenameEntry>[
        for (final e in entries)
          if (!e.undone && e.batch == batch) e
      ];
}

/// mkvpropedit: segment title + Matroska tags, in place (no remux).
class MkvTagger {
  MkvTagger(this.exe);
  final String exe;

  static String tagsXml(LocalMatch m, String title) {
    String esc(String s) => const HtmlEscape(HtmlEscapeMode.element).convert(s);
    String simple(String n, String v) =>
        '    <Simple><Name>$n</Name><String>${esc(v)}</String></Simple>\n';
    return '<?xml version="1.0" encoding="UTF-8"?>\n<Tags>\n  <Tag>\n'
        '    <Targets><TargetTypeValue>50</TargetTypeValue></Targets>\n'
        '${simple('TITLE', title)}'
        '${simple('TMDB', '${m.isEpisode ? 'tv' : 'movie'}/${m.tmdbId}')}'
        '${m.imdbId == null ? '' : simple('IMDB', m.imdbId!)}'
        '${m.isEpisode && m.season != null ? simple('PART_NUMBER', '${m.episode}') : ''}'
        '${simple('AZONNE_CONFIDENCE', m.confidence.toStringAsFixed(2))}'
        '${simple('AZONNE_METHOD', m.method.name)}'
        '  </Tag>\n</Tags>\n';
  }

  Future<bool> tag(String path, LocalMatch m, String title) async {
    final tmp = File('${Directory.systemTemp.path}${Platform.pathSeparator}'
        'fq-tags-${DateTime.now().microsecondsSinceEpoch}.xml');
    try {
      await tmp.writeAsString(tagsXml(m, title));
      final r = await Process.run(exe, <String>[
        path,
        '--edit',
        'info',
        '--set',
        'title=$title',
        '--tags',
        'global:${tmp.path}',
      ]).timeout(const Duration(seconds: 60));
      return r.exitCode == 0 || r.exitCode == 1; // 1 = warnings
    } catch (e) {
      debugPrint('[Local] mkvpropedit failed: $e');
      return false;
    } finally {
      try {
        await tmp.delete();
      } catch (_) {}
    }
  }
}

enum RenameOutcome {
  renamed,

  /// The name was right already (.nfo / tags may still have been written).
  unchanged,
  off,
  notAssigned,

  /// The user undid a rename of it before.
  keepName,

  /// Playing right now: retried later.
  inUse,

  /// Windows refused (open in another program): retried later.
  locked,

  /// Not enough to build a name (no season / episode).
  noName,
  failed,
}

class LocalRenamer extends ChangeNotifier {
  LocalRenamer({
    required this.library,
    required this.journal,
    required this.settings,
    this.details,
    bool Function(String path)? inUse,
    Future<void> Function(String from, String to)? renameFile,
    this.mkv,
    DateTime Function()? now,
  })  : _inUse = inUse ?? ((_) => false),
        _rename = renameFile ?? _defaultRename,
        _now = now ?? DateTime.now {
    batch = _newBatch();
  }

  static LocalRenamer? instance;

  final LocalLibrary library;
  final RenameJournal journal;
  final RenameSettings Function() settings;
  TmdbDetails? details;
  MkvTagger? Function()? mkvFinder;
  MkvTagger? mkv;
  final bool Function(String) _inUse;
  final Future<void> Function(String, String) _rename;
  final DateTime Function() _now;

  /// The current run ("undo everything from the last scan").
  late String batch;
  final Set<String> _retry = <String>{};
  Future<void> _chain = Future<void>.value();
  int _seq = 0;

  Set<String> get pendingRetries => Set<String>.unmodifiable(_retry);

  String _newBatch() => 'run-${_now().millisecondsSinceEpoch}';

  /// A new run starts (a scan / recognition run).
  void beginBatch() => batch = _newBatch();

  static Future<void> _defaultRename(String from, String to) async {
    await File(from).rename(to);
  }

  void _log(String s) => RecognitionLog.instance.log('rename: $s');

  /// Queued one after another.
  Future<RenameOutcome> enqueue(String path) {
    final c = Completer<RenameOutcome>();
    _chain = _chain.catchError((Object _) {}).then((_) async {
      try {
        c.complete(await process(path));
      } catch (e) {
        _log('failed for "$path": $e');
        c.complete(RenameOutcome.failed);
      }
    });
    return c.future;
  }

  Future<void> idle() async {
    Future<void> last;
    do {
      last = _chain;
      await last;
    } while (!identical(last, _chain));
  }

  /// Files skipped because they were playing or locked: again.
  Future<void> retryPending() async {
    if (_retry.isEmpty) return;
    final list = List<String>.of(_retry);
    _retry.clear();
    for (final p in list) {
      unawaited(enqueue(p));
    }
    await idle();
  }

  Future<RenameOutcome> process(String path) async {
    final f = library.file(path);
    if (f == null || f.missing || !f.assigned) return RenameOutcome.notAssigned;
    final s = settings();
    if (!s.rename && !s.nfo && !s.mkvTags) return RenameOutcome.off;
    final m = f.match!;
    if (_inUse(f.path)) {
      _retry.add(f.path);
      _log('"${f.fileName}" is playing: later');
      return RenameOutcome.inUse;
    }
    TitleDetails? d;
    try {
      d = await details
          ?.details(m.type, m.tmdbId, season: m.season, episode: m.episode)
          .timeout(const Duration(seconds: 20));
    } catch (_) {}
    final n = NamingInput(
      isEpisode: m.isEpisode,
      title: d?.title ?? m.title,
      year: d?.year ?? m.year,
      season: m.season,
      episode: m.episode,
      episodeTitle: d?.episodeTitle ?? m.episodeTitle,
    );
    var outcome = RenameOutcome.unchanged;
    var current = f.path;
    if (s.rename && !f.keepName) {
      final target = targetPath(current, n,
          folders: s.folders, root: library.watchRootOf(current));
      if (target == null) {
        outcome = RenameOutcome.noName;
      } else if (target != current) {
        final r = await _move(f, target, n);
        if (r == null) {
          return _retry.contains(current)
              ? RenameOutcome.locked
              : RenameOutcome.failed;
        }
        current = r;
        outcome = RenameOutcome.renamed;
      }
    } else if (f.keepName) {
      outcome = RenameOutcome.keepName;
    }
    final now = library.file(current) ?? f;
    if (s.nfo) await _writeNfo(now, n, d);
    if (s.mkvTags &&
        extensionOf(current).toLowerCase() == '.mkv' &&
        !_inUse(current)) {
      final t = mkv ?? mkvFinder?.call();
      if (t != null) {
        final title = n.isEpisode
            ? episodeBaseName(
                n.title, n.year, n.season!, n.episode!, n.episodeTitle)
            : movieBaseName(n.title, n.year);
        if (await t.tag(current, m, title)) {
          // The file changed on purpose: keep the catalogue in step so the
          // next scan does not take it for a new file.
          await library.refreshStat(current);
          _log('MKV tags set on "${baseNameOf(current)}"');
        }
      }
    }
    notifyListeners();
    return outcome;
  }

  Future<bool> _exists(String p) async {
    try {
      return await File(p).exists() || await Directory(p).exists();
    } catch (_) {
      return true;
    }
  }

  /// Renames the video and its sidecars; the new path, or null (locked:
  /// queued for a retry; or failed).
  Future<String?> _move(LocalFile f, String target, NamingInput n) async {
    final from = f.path;
    String to;
    if (_samePath(from, target)) {
      to = target; // only the case differs
    } else {
      to = await freePath(
          target, (p) async => await _exists(p) || library.file(p) != null);
    }
    final dir = dirNameOf(to);
    try {
      if (!await Directory(dir).exists()) {
        await Directory(dir).create(recursive: true);
      }
    } catch (e) {
      _log('cannot create "$dir": $e');
      return null;
    }
    try {
      await _rename(from, to);
    } on FileSystemException catch (e) {
      _retry.add(from);
      _log(
          '"${baseNameOf(from)}" is locked (${e.osError?.message ?? e.message}): '
          'later');
      return null;
    }
    final moved = await _moveSidecars(from, to);
    library.movePath(from, to);
    final m = f.match!;
    await journal.add(RenameEntry(
      id: '${_now().microsecondsSinceEpoch}-${_seq++}',
      batch: batch,
      at: _now(),
      from: from,
      to: to,
      sidecars: moved,
      label: m.isEpisode ? '${m.title} ${m.episodeCode}' : m.title,
    ));
    _log(
        '"$from" → "$to"${moved.isEmpty ? '' : ' (+${moved.length} sidecar(s))'}');
    return to;
  }

  String _stem(String path) {
    final ext = extensionOf(path);
    return baseNameOf(path).substring(0, baseNameOf(path).length - ext.length);
  }

  /// Moves "`<old stem><tail>`" next to [from] to "`<new stem><tail>`" next to
  /// [to]; an existing target is left alone (never overwritten).
  Future<List<(String, String)>> _moveSidecars(String from, String to) async {
    final out = <(String, String)>[];
    final oldStem = _stem(from), newStem = _stem(to);
    final sep = separatorOf(to);
    try {
      final entries = await Directory(dirNameOf(from)).list().toList();
      // Other videos in the folder whose name starts with ours
      // ("Film.mkv" and "Film.Part2.mkv"): their sidecars stay theirs.
      final others = <String>[
        for (final e in entries)
          if (e is File &&
              !_samePath(e.path, from) &&
              !_samePath(e.path, to) &&
              localVideoExtensions.contains(
                  extensionOf(e.path).replaceFirst('.', '').toLowerCase()))
            _stem(e.path).toLowerCase()
      ];
      for (final e in entries) {
        if (e is! File) continue;
        final name = baseNameOf(e.path);
        if (_samePath(e.path, from) || _samePath(e.path, to)) continue;
        final tail = sidecarTail(name, oldStem);
        if (tail == null) continue;
        final low = name.toLowerCase();
        if (others.any((o) =>
            o.length > oldStem.length &&
            o.startsWith(oldStem.toLowerCase()) &&
            sidecarTail(low, o) != null)) {
          continue;
        }
        final dest = '${dirNameOf(to)}$sep$newStem$tail';
        if (!_samePath(dest, e.path) && await _exists(dest)) {
          _log('sidecar "$name" not moved: "$dest" exists');
          continue;
        }
        try {
          await _rename(e.path, dest);
          out.add((e.path, dest));
        } catch (x) {
          _log('sidecar "$name" not moved: $x');
        }
      }
    } catch (_) {}
    return out;
  }

  Future<void> _writeNfo(LocalFile f, NamingInput n, TitleDetails? d) async {
    final m = f.match!;
    final path =
        '${dirNameOf(f.path)}${separatorOf(f.path)}${_stem(f.path)}.nfo';
    final data = NfoData(
      isEpisode: m.isEpisode,
      tmdbId: m.tmdbId,
      imdbId: d?.imdbId ?? m.imdbId,
      title: m.isEpisode ? n.episodeTitle : n.title,
      showTitle: m.isEpisode ? n.title : null,
      year: n.year,
      season: m.season,
      episode: m.episode,
      plot: m.isEpisode ? d?.episodeOverview : d?.overview,
      confidence: m.confidence,
      method: m.method.name,
      ours: true,
    );
    final xml = data.toXml();
    try {
      final file = File(path);
      if (await file.exists()) {
        final old = await file.readAsString();
        if (old == xml) return;
        // Somebody else's .nfo (Kodi, tinyMediaManager, …) stays as it is.
        if (!(NfoData.parse(old)?.ours ?? false)) {
          _log('"${baseNameOf(path)}" is not ours: left alone');
          return;
        }
      }
      final tmp = File('$path.tmp');
      await tmp.writeAsString(xml);
      await tmp.rename(path);
    } catch (e) {
      _log('.nfo not written for "${f.fileName}": $e');
    }
  }

  /// Undoes [e]: the file (and the sidecars that moved, the .nfo included)
  /// get their old names back, the catalogue follows, and the file keeps
  /// that name from now on. False when it cannot be done safely (the file
  /// moved on, the old name is taken, it is playing or locked).
  Future<bool> undo(RenameEntry e) async {
    if (e.undone) return false;
    if (!await File(e.to).exists()) return false;
    if (!_samePath(e.from, e.to) && await _exists(e.from)) return false;
    if (_inUse(e.to)) return false;
    try {
      final dir = dirNameOf(e.from);
      if (!await Directory(dir).exists()) {
        await Directory(dir).create(recursive: true);
      }
      await _rename(e.to, e.from);
    } catch (x) {
      _log('undo of "${baseNameOf(e.to)}" failed: $x');
      return false;
    }
    // Everything with the new stem goes back (the .nfo written after the
    // rename too); nothing is overwritten.
    await _moveSidecars(e.to, e.from);
    library.movePath(e.to, e.from);
    final f = library.file(e.from);
    if (f != null) {
      f.keepName = true;
      library.changed();
    }
    e.undone = true;
    journal.notifyListeners();
    await journal.save();
    _log('undone: "${e.to}" → "${e.from}"');
    notifyListeners();
    return true;
  }

  /// Undoes every rename of [batchId] (newest first); how many worked.
  Future<int> undoBatch(String batchId) async {
    var n = 0;
    for (final e in journal.undoable(batchId).reversed) {
      if (await undo(e)) n++;
    }
    return n;
  }
}
