// The local files library's catalogue and scanner (4.8.0, Windows): watch
// folders scanned recursively, a JSON catalogue in userdata (app support
// \databases\local_library.json), rescans on start, on demand and (when
// switched on) on folder changes.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import '../desktop/db_path.dart';
import 'local_models.dart';
import 'video_types.dart';

export 'video_types.dart';

/// The file types the library picks up (4.8.1: the full PC list).
const Set<String> localVideoExtensions = pcVideoExtensions;

/// Below this a file is taken for a sample, trailer or extra.
const int minLocalVideoBytes = 100 * 1024 * 1024;

final _extraWords = RegExp(
    r'(^|[^a-z])(sample|trailer|featurette|behind[ ._-]?the[ ._-]?scenes|'
    r'deleted[ ._-]?scenes|extras?|bonus|making[ ._-]?of)([^a-z]|$)',
    caseSensitive: false);

/// Whether [path] (of [bytes]) is left out: not a video type, a sample or
/// extra by name or folder, or smaller than [minBytes].
bool skipLocalFile(String path, int bytes,
    {int minBytes = minLocalVideoBytes}) {
  if (!isPcVideoPath(path)) return true;
  if (bytes < minBytes) return true;
  final parts = path.split(RegExp(r'[\\/]+'));
  final name = parts.last.substring(0, parts.last.lastIndexOf('.'));
  if (RegExp(r'(^|[^a-z])sample([^a-z]|$)', caseSensitive: false)
      .hasMatch(name)) {
    return true;
  }
  // Extras folders ("Featurettes", "Extras", "Sample") anywhere in the path.
  for (final f in parts.take(parts.length - 1)) {
    if (_extraWords.hasMatch(f) && f.length < 40) return true;
  }
  return false;
}

/// size + mtime + SHA-1 of the first and last 64 KiB.
Future<String> localFingerprint(File f, {int? size, int? mtimeMs}) async {
  final len = size ?? await f.length();
  final mt = mtimeMs ?? (await f.lastModified()).millisecondsSinceEpoch;
  const chunk = 64 * 1024;
  final raf = await f.open();
  try {
    final head = await raf.read(chunk);
    var tail = const <int>[];
    if (len > chunk * 2) {
      await raf.setPosition(len - chunk);
      tail = await raf.read(chunk);
    }
    final d = sha1.convert(<int>[...head, ...tail]);
    return '$len-$mt-$d';
  } finally {
    await raf.close();
  }
}

/// What one scan changed.
class LocalScanResult {
  const LocalScanResult(
      {this.added = 0, this.changed = 0, this.missing = 0, this.moved = 0});
  final int added, changed, missing, moved;
}

/// The library. [LocalLibrary.instance] on the PC; tests make their own
/// with a [storePath].
class LocalLibrary extends ChangeNotifier {
  LocalLibrary({this.storePath, this.minBytes = minLocalVideoBytes});

  static LocalLibrary instance = LocalLibrary();

  /// The JSON file; null: [localDatabasePath].
  final String? storePath;
  final int minBytes;

  final List<String> _folders = <String>[];
  final Map<String, LocalFile> _files = <String, LocalFile>{};
  bool watchFolders = false;
  bool _loaded = false;
  Future<void>? _loading;
  bool scanning = false;
  final List<StreamSubscription<FileSystemEvent>> _watchers =
      <StreamSubscription<FileSystemEvent>>[];
  Timer? _watchDebounce;
  Timer? _saveDebounce;

  /// Called with paths that need recognition (new, changed, rescan).
  void Function(List<String> paths)? onNeedsRecognition;

  /// 4.8.1: a file got an assignment that counts (auto ≥ the threshold, or
  /// set by hand): the renamer / .nfo writer takes it from here.
  void Function(String path)? onAssigned;

  /// 4.8.1: called after every scan (retries of skipped renames).
  void Function()? onScanned;

  List<String> get folders => List<String>.unmodifiable(_folders);
  List<LocalFile> get files => _files.values.toList(growable: false);
  bool get loaded => _loaded;
  LocalFile? file(String path) => _files[_key(path)];

  static String _key(String p) =>
      Platform.isWindows ? p.replaceAll('/', r'\').toLowerCase() : p;

  Future<String> _path() async =>
      storePath ?? await localDatabasePath('local_library.json');

  Future<void> ensureLoaded() => _loading ??= _load();

  Future<void> _load() async {
    try {
      final f = File(await _path());
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString());
        if (j is Map) {
          _folders
            ..clear()
            ..addAll(<String>[
              for (final x in (j['folders'] as List?) ?? const <Object?>[])
                if (x is String) x,
            ]);
          watchFolders = j['watch'] == true;
          for (final x in (j['files'] as List?) ?? const <Object?>[]) {
            final lf = LocalFile.fromJson(x);
            if (lf != null) _files[_key(lf.path)] = lf;
          }
        }
      }
    } catch (e) {
      debugPrint('[Local] catalogue unreadable: $e');
    }
    _loaded = true;
    notifyListeners();
  }

  /// Writes the catalogue (atomically: temp file, then rename).
  /// Saves run one after another: two at once would race on the same
  /// temp file (the second rename then fails).
  Future<void> save() {
    _saveDebounce?.cancel();
    final next = _saveChain.catchError((Object _) {}).then((_) => _save());
    _saveChain = next;
    return next;
  }

  Future<void> _saveChain = Future<void>.value();

  Future<void> _save() async {
    final path = await _path();
    final tmp = File('$path.tmp');
    await tmp.parent.create(recursive: true);
    await tmp.writeAsString(jsonEncode(<String, Object?>{
      'version': 1,
      'folders': _folders,
      'watch': watchFolders,
      'files': <Object?>[for (final f in _files.values) f.toJson()],
    }));
    if (!tmp.parent.existsSync()) return; // folder removed meanwhile
    await tmp.rename(path);
  }

  /// A save a moment later (many small changes in a row).
  void saveSoon() {
    _saveDebounce?.cancel();
    _saveDebounce =
        Timer(const Duration(milliseconds: 600), () => unawaited(save()));
  }

  /// Something changed: listeners now, disk soon.
  void changed() {
    notifyListeners();
    saveSoon();
  }

  Future<void> addFolder(String dir) async {
    await ensureLoaded();
    final k = _key(dir);
    if (_folders.any((f) => _key(f) == k)) return;
    _folders.add(dir);
    changed();
    _restartWatchers();
  }

  /// The folder goes; its files leave the catalogue (none are deleted),
  /// except ones added on their own.
  Future<void> removeFolder(String dir) async {
    await ensureLoaded();
    final k = _key(dir);
    _folders.removeWhere((f) => _key(f) == k);
    _files.removeWhere((key, f) => !f.manualAdd && _under(key, k));
    changed();
    _restartWatchers();
  }

  static bool _under(String fileKey, String folderKey) {
    final sep = Platform.isWindows ? r'\' : '/';
    final base = folderKey.endsWith(sep) ? folderKey : '$folderKey$sep';
    return fileKey.startsWith(base);
  }

  /// Adds single files (the file picker); returns the ones taken.
  Future<List<String>> addFiles(Iterable<String> paths) async {
    await ensureLoaded();
    final taken = <String>[];
    for (final p in paths) {
      final f = File(p);
      if (!await f.exists()) continue;
      if (!isPcVideoPath(p)) continue;
      final st = await f.stat();
      final existing = _files[_key(p)];
      if (existing != null) {
        existing.manualAdd = true;
        existing.missing = false;
      } else {
        _files[_key(p)] = LocalFile(
            path: p,
            size: st.size,
            mtimeMs: st.modified.millisecondsSinceEpoch,
            manualAdd: true,
            fingerprint: await _safeFingerprint(f, st));
      }
      taken.add(p);
    }
    if (taken.isNotEmpty) {
      changed();
      onNeedsRecognition?.call(taken);
    }
    return taken;
  }

  Future<String?> _safeFingerprint(File f, FileStat st) async {
    try {
      return await localFingerprint(f,
          size: st.size, mtimeMs: st.modified.millisecondsSinceEpoch);
    } catch (_) {
      return null;
    }
  }

  /// Scans every watch folder. New and changed files are queued for
  /// recognition; vanished ones are marked missing (kept, with their
  /// assignment, until removed); a moved file keeps its assignment.
  Future<LocalScanResult> scan() async {
    await ensureLoaded();
    if (scanning) return const LocalScanResult();
    scanning = true;
    notifyListeners();
    var added = 0, changedN = 0, missing = 0, moved = 0;
    final seen = <String>{};
    final fresh = <String>[];
    try {
      for (final folder in List<String>.of(_folders)) {
        final dir = Directory(folder);
        if (!await dir.exists()) continue; // an unplugged drive
        await for (final e in dir
            .list(recursive: true, followLinks: false)
            .handleError((Object _) {})) {
          if (e is! File) continue;
          FileStat st;
          try {
            st = await e.stat();
          } catch (_) {
            continue;
          }
          if (skipLocalFile(e.path, st.size, minBytes: minBytes)) continue;
          final k = _key(e.path);
          seen.add(k);
          final mt = st.modified.millisecondsSinceEpoch;
          final have = _files[k];
          if (have != null) {
            have.missing = false;
            if (have.size != st.size || have.mtimeMs != mt) {
              have
                ..size = st.size
                ..mtimeMs = mt
                ..fingerprint = await _safeFingerprint(e, st)
                ..durationMs = null;
              if (have.status != MatchStatus.manual &&
                  have.status != MatchStatus.ignored) {
                have
                  ..status = MatchStatus.unmatched
                  ..match = null;
                fresh.add(e.path);
              }
              changedN++;
            } else if (have.status == MatchStatus.unmatched &&
                have.note == null) {
              fresh.add(e.path);
            }
            continue;
          }
          final fp = await _safeFingerprint(e, st);
          // A file with this fingerprint that is gone (earlier, or in this
          // very scan) was moved here: it keeps its assignment.
          MapEntry<String, LocalFile>? old;
          if (fp != null) {
            for (final x in _files.entries) {
              if (x.value.fingerprint != fp || seen.contains(x.key)) continue;
              if (x.value.missing || !await File(x.value.path).exists()) {
                old = x;
                break;
              }
            }
          }
          if (old != null) {
            _files.remove(old.key);
            final o = old.value;
            _files[k] = LocalFile(
              path: e.path,
              size: st.size,
              mtimeMs: mt,
              fingerprint: fp,
              durationMs: o.durationMs,
              width: o.width,
              height: o.height,
              videoCodec: o.videoCodec,
              audioLanguages: o.audioLanguages,
              match: o.match,
              status: o.status,
              aiCalls: o.aiCalls,
              note: o.note,
              keepName: o.keepName,
              added: o.added,
            );
            moved++;
            continue;
          }
          _files[k] = LocalFile(
              path: e.path, size: st.size, mtimeMs: mt, fingerprint: fp);
          fresh.add(e.path);
          added++;
        }
      }
      for (final entry in _files.entries) {
        if (seen.contains(entry.key)) continue;
        final f = entry.value;
        final wasMissing = f.missing;
        f.missing = !await File(f.path).exists();
        if (f.missing && !wasMissing) missing++;
      }
    } finally {
      scanning = false;
    }
    changed();
    if (fresh.isNotEmpty) onNeedsRecognition?.call(fresh);
    onScanned?.call();
    return LocalScanResult(
        added: added, changed: changedN, missing: missing, moved: moved);
  }

  /// Folder change notifications → a rescan a few seconds later.
  void setWatch(bool on) {
    watchFolders = on;
    changed();
    _restartWatchers();
  }

  void _restartWatchers() {
    for (final w in _watchers) {
      unawaited(w.cancel());
    }
    _watchers.clear();
    if (!watchFolders) return;
    for (final folder in _folders) {
      try {
        final dir = Directory(folder);
        if (!dir.existsSync()) continue;
        _watchers.add(dir.watch(recursive: true).listen((_) {
          _watchDebounce?.cancel();
          _watchDebounce =
              Timer(const Duration(seconds: 4), () => unawaited(scan()));
        }, onError: (Object _) {}));
      } catch (_) {}
    }
  }

  /// Start-up: load, rescan, watch.
  Future<void> start() async {
    await ensureLoaded();
    _restartWatchers();
    unawaited(scan());
  }

  /// What the probe found (duration, picture, audio languages).
  void updateProbe(String path,
      {int? durationMs,
      int? width,
      int? height,
      String? videoCodec,
      List<String>? audioLanguages}) {
    final f = file(path);
    if (f == null) return;
    f
      ..durationMs = durationMs ?? f.durationMs
      ..width = width ?? f.width
      ..height = height ?? f.height
      ..videoCodec = videoCodec ?? f.videoCodec
      ..audioLanguages = audioLanguages ?? f.audioLanguages;
    changed();
  }

  // ---- assignments

  /// The user's choice; recognition leaves it alone from now on.
  void assignManual(String path, LocalMatch match) {
    final f = file(path);
    if (f == null) return;
    f
      ..match = match.copyWith(confidence: 1, method: MatchMethod.manual)
      ..status = MatchStatus.manual
      ..note = null;
    changed();
    onAssigned?.call(f.path);
  }

  /// 4.8.1: [from] was renamed / moved to [to] on disk: the entry moves
  /// with everything known about it, in one step (no re-recognition: the
  /// fingerprint stays). False when [from] is unknown or [to] is taken.
  bool movePath(String from, String to) {
    final k = _key(from);
    final f = _files[k];
    if (f == null) return false;
    final nk = _key(to);
    if (nk != k && _files.containsKey(nk)) return false;
    _files.remove(k);
    _files[nk] = f.movedTo(to);
    changed();
    return true;
  }

  /// 4.8.1: the file was changed in place on purpose (mkvpropedit tags):
  /// new size / modified time / fingerprint, the assignment stays.
  Future<void> refreshStat(String path) async {
    final f = file(path);
    if (f == null) return;
    try {
      final file = File(path);
      final st = await file.stat();
      f
        ..size = st.size
        ..mtimeMs = st.modified.millisecondsSinceEpoch
        ..fingerprint = await _safeFingerprint(file, st) ?? f.fingerprint;
      changed();
    } catch (_) {}
  }

  /// The watch folder [path] is in (null: added on its own / elsewhere).
  String? watchRootOf(String path) {
    final k = _key(path);
    String? best;
    for (final d in _folders) {
      if (_under(k, _key(d)) && (best == null || d.length > best.length)) {
        best = d;
      }
    }
    return best;
  }

  /// Forget a manual link so recognition may run again (explicit user
  /// action: "Recognise again").
  void clearAssignment(String path) {
    final f = file(path);
    if (f == null) return;
    f
      ..match = null
      ..status = MatchStatus.unmatched
      ..note = null;
    changed();
  }

  void setIgnored(String path, bool ignored) {
    final f = file(path);
    if (f == null) return;
    f.status = ignored
        ? MatchStatus.ignored
        : (f.match == null ? MatchStatus.unmatched : MatchStatus.needsReview);
    changed();
  }

  /// Recognition's answer: never over a manual or ignored file.
  bool applyRecognition(String path, LocalMatch? match,
      {required double autoThreshold, String? note, int aiCalls = 0}) {
    final f = file(path);
    if (f == null) return false;
    f.aiCalls += aiCalls;
    if (f.status == MatchStatus.manual || f.status == MatchStatus.ignored) {
      changed();
      return false;
    }
    f
      ..match = match
      ..note = note
      ..status = match == null
          ? MatchStatus.unmatched
          : (match.confidence >= autoThreshold
              ? MatchStatus.auto
              : MatchStatus.needsReview);
    changed();
    if (f.status == MatchStatus.auto) onAssigned?.call(f.path);
    return true;
  }

  /// Leaves the catalogue only; the file stays on disk.
  void removeFromCatalogue(String path) {
    _files.remove(_key(path));
    changed();
  }

  /// Deletes the file from disk (the UI asks separately first), then
  /// drops it from the catalogue.
  Future<void> deleteFromDisk(String path) async {
    final f = File(path);
    if (await f.exists()) await f.delete();
    removeFromCatalogue(path);
  }

  /// Marks [path] missing (a play found it gone).
  void markMissing(String path) {
    final f = file(path);
    if (f == null || f.missing) return;
    f.missing = true;
    changed();
  }

  // ---- lookups for playback and badges

  /// The file for a movie or an episode, if one is assigned and present:
  /// by TMDB id or IMDb id (either is enough), for an episode also season
  /// and episode. The best resolution wins when there are several.
  LocalFile? fileFor(
      {int? tmdbId,
      String? imdbId,
      required String type,
      int? season,
      int? episode}) {
    if (tmdbId == null && (imdbId == null || imdbId.isEmpty)) return null;
    final t = type == 'series' || type == 'tv' ? 'tv' : 'movie';
    LocalFile? best;
    for (final f in _files.values) {
      final m = f.match;
      if (!f.assigned || f.missing || m == null) continue;
      if (m.type != t) continue;
      final byTmdb = tmdbId != null && m.tmdbId == tmdbId;
      final byImdb = imdbId != null && m.imdbId != null && m.imdbId == imdbId;
      if (!byTmdb && !byImdb) continue;
      if (t == 'tv' && (m.season != season || m.episode != episode)) continue;
      if (best == null || (f.height ?? 0) > (best.height ?? 0)) best = f;
    }
    return best;
  }

  /// Every assigned file of a title (badges and the episode list).
  List<LocalFile> filesForTitle(int? tmdbId, String type, {String? imdbId}) {
    final t = type == 'series' || type == 'tv' ? 'tv' : 'movie';
    return <LocalFile>[
      for (final f in _files.values)
        if (f.assigned &&
            f.match!.type == t &&
            ((tmdbId != null && f.match!.tmdbId == tmdbId) ||
                (imdbId != null && f.match!.imdbId == imdbId)))
          f,
    ];
  }

  /// Assigned files, newest first (the "On this PC" row): one per series.
  List<LocalFile> homeRow({int limit = 30}) {
    final out = <LocalFile>[];
    final series = <int>{};
    final all = _files.values.where((f) => f.assigned && !f.missing).toList()
      ..sort((a, b) => b.added.compareTo(a.added));
    for (final f in all) {
      final m = f.match!;
      if (m.isEpisode && !series.add(m.tmdbId)) continue;
      out.add(f);
      if (out.length >= limit) break;
    }
    return out;
  }

  @override
  void dispose() {
    for (final w in _watchers) {
      unawaited(w.cancel());
    }
    _watchDebounce?.cancel();
    _saveDebounce?.cancel();
    super.dispose();
  }
}
