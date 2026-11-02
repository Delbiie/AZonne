// 4.8.0 B2: what a file is (duration, picture, audio languages) and single
// frames from it for the AI. ffprobe/ffmpeg when present (next to the exe
// in tools\, on PATH, or a path in the settings); otherwise libmpv through
// media_kit, which the app ships anyway.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'video_types.dart';

class ProbeInfo {
  const ProbeInfo(
      {this.duration,
      this.width,
      this.height,
      this.videoCodec,
      this.audioLanguages = const <String>[],
      this.container,
      this.audioCodecs = const <String>[]});
  final Duration? duration;
  final int? width;
  final int? height;
  final String? videoCodec;
  final List<String> audioLanguages;

  /// ffprobe's format_name ("matroska,webm", "avi", "mpegts" …).
  final String? container;
  final List<String> audioCodecs;

  ProbeInfo withDuration(Duration d) => ProbeInfo(
      duration: d,
      width: width,
      height: height,
      videoCodec: videoCodec,
      audioLanguages: audioLanguages,
      container: container,
      audioCodecs: audioCodecs);
}

abstract class MediaProbe {
  Future<ProbeInfo?> probe(String path);
}

abstract class FrameSource {
  /// A JPEG of about [width] px across, at [at]; null when none came.
  Future<Uint8List?> frameAt(String path, Duration at, {int width = 768});
  Future<void> close() async {}
}

/// Where a tool was looked for and found (for "Datei testen" and the log).
class ToolLookup {
  ToolLookup(this.name, this.path, this.tried);
  final String name;
  final String? path;
  final List<String> tried;
}

/// 4.8.1: finds ffmpeg/ffprobe the way Windows would: the configured dir
/// (quotes and %VARS% allowed, a full path to the exe too), tools\ next to
/// the exe, the exe's dir, the process PATH, the PATH in the registry (a
/// GUI app started before a WinGet install has a stale PATH), the WinGet
/// links folder, the common package folders, and `where.exe` last. Every
/// PATHEXT ending is tried; WinGet's links are symlinks, resolved to the
/// real exe so Process.run (no shell) starts it.
class ToolLocator {
  ToolLocator({
    Map<String, String>? env,
    bool? windows,
    String? exeDir,
    bool Function(String path)? exists,
    String Function(String path)? resolve,
    List<String> Function()? registryPath,
    String? Function(String name)? where,
  })  : env = env ?? Platform.environment,
        windows = windows ?? Platform.isWindows,
        exeDir = exeDir ?? File(Platform.resolvedExecutable).parent.path,
        _exists = exists ?? _defaultExists,
        _resolve = resolve ?? _defaultResolve,
        _registryPath = registryPath ?? _defaultRegistryPath,
        _where = where ?? _defaultWhere;

  final Map<String, String> env;
  final bool windows;
  final String exeDir;
  final bool Function(String) _exists;
  final String Function(String) _resolve;
  final List<String> Function() _registryPath;
  final String? Function(String) _where;

  String get _sep => windows ? r'\' : '/';

  String? _env(String k) {
    if (!windows) return env[k];
    for (final e in env.entries) {
      if (e.key.toUpperCase() == k.toUpperCase()) return e.value;
    }
    return null;
  }

  /// "%LOCALAPPDATA%\x" → the value; quotes and blanks trimmed.
  String expand(String s) {
    var v = s.trim();
    if (v.length >= 2 && v.startsWith('"') && v.endsWith('"')) {
      v = v.substring(1, v.length - 1).trim();
    }
    return v.replaceAllMapped(
        RegExp(r'%([^%]+)%'), (m) => _env(m.group(1)!) ?? m.group(0)!);
  }

  List<String> get _exts {
    if (!windows) return const <String>[''];
    final pe = (_env('PATHEXT') ?? '.COM;.EXE;.BAT;.CMD')
        .split(';')
        .map((e) => e.trim().toLowerCase())
        .where((e) => e.startsWith('.'))
        .toList();
    // Only real executables: Process.run without a shell cannot start a
    // .bat/.cmd, so .exe goes first and scripts are left out.
    return <String>[
      '.exe',
      for (final e in pe)
        if (e != '.exe' &&
            e != '.bat' &&
            e != '.cmd' &&
            e != '.js' &&
            e != '.vbs' &&
            e != '.ps1' &&
            e != '.wsf' &&
            e != '.vbe' &&
            e != '.jse' &&
            e != '.msc')
          e,
    ];
  }

  List<String> _split(String? path) => (path ?? '')
      .split(windows ? ';' : ':')
      .map(expand)
      .where((d) => d.isNotEmpty)
      .toList();

  /// The folders searched, in order (deduplicated, case-insensitive on
  /// Windows).
  List<String> dirs({String? configured}) {
    final out = <String>[];
    final seen = <String>{};
    void add(String? d) {
      if (d == null) return;
      var v = expand(d);
      while (v.length > 3 && (v.endsWith(r'\') || v.endsWith('/'))) {
        v = v.substring(0, v.length - 1);
      }
      if (v.isEmpty) return;
      if (seen.add(windows ? v.toLowerCase() : v)) out.add(v);
    }

    if (configured != null && configured.trim().isNotEmpty) {
      var c = expand(configured);
      while (c.length > 3 && (c.endsWith(r'\') || c.endsWith('/'))) {
        c = c.substring(0, c.length - 1);
      }
      add(c);
      add('$c${_sep}bin');
    }
    add('$exeDir${_sep}tools');
    add('$exeDir${_sep}tools${_sep}bin');
    add(exeDir);
    for (final d in _split(_env('PATH'))) {
      add(d);
    }
    if (windows) {
      try {
        for (final d in _registryPath()) {
          add(d);
        }
      } catch (_) {}
      final lad = _env('LOCALAPPDATA');
      if (lad != null) add('$lad${_sep}Microsoft${_sep}WinGet${_sep}Links');
      final pf = _env('ProgramFiles');
      if (pf != null) {
        add('$pf${_sep}WinGet${_sep}Links');
        add('$pf${_sep}ffmpeg${_sep}bin');
        // 4.8.1: mkvpropedit (optional MKV tags) from MKVToolNix.
        add('$pf${_sep}MKVToolNix');
      }
      final up = _env('USERPROFILE');
      if (up != null) add('$up${_sep}scoop${_sep}shims');
      final pd = _env('ProgramData');
      if (pd != null) add('$pd${_sep}chocolatey${_sep}bin');
      add(r'C:\ffmpeg\bin');
    }
    return out;
  }

  ToolLookup lookup(String name, {String? configured}) {
    final tried = <String>[];
    String? hit(String candidate) {
      tried.add(candidate);
      if (!_exists(candidate)) return null;
      try {
        return _resolve(candidate);
      } catch (_) {
        return candidate;
      }
    }

    // A full path to the exe in the setting.
    if (configured != null && configured.trim().isNotEmpty) {
      final c = expand(configured);
      final low = c.toLowerCase();
      if (low.endsWith('$name.exe') || low.endsWith('$_sep$name')) {
        final h = hit(c);
        if (h != null) return ToolLookup(name, h, tried);
      }
    }
    for (final d in dirs(configured: configured)) {
      for (final e in _exts) {
        final h = hit('$d$_sep$name$e');
        if (h != null) return ToolLookup(name, h, tried);
      }
    }
    if (windows) {
      tried.add('where.exe $name');
      try {
        final w = _where(name);
        if (w != null && _exists(w)) {
          return ToolLookup(name, _resolve(w), tried);
        }
      } catch (_) {}
    }
    return ToolLookup(name, null, tried);
  }

  static bool _defaultExists(String p) {
    try {
      if (File(p).existsSync()) return true;
      // A dangling link is no tool; a link to a file counts.
      final l = Link(p);
      if (l.existsSync()) {
        return File(l.resolveSymbolicLinksSync()).existsSync();
      }
    } catch (_) {}
    return false;
  }

  static String _defaultResolve(String p) {
    try {
      final t = File(p).resolveSymbolicLinksSync();
      if (t.isNotEmpty && File(t).existsSync()) {
        // Never hand on the \\?\ form; CreateProcess and mpv want plain.
        return t.startsWith(r'\\?\') && !t.startsWith(r'\\?\UNC\')
            ? t.substring(4)
            : t;
      }
    } catch (_) {}
    return p;
  }

  static List<String> _defaultRegistryPath() {
    if (!Platform.isWindows) return const <String>[];
    final out = <String>[];
    for (final key in const <String>[
      r'HKCU\Environment',
      r'HKLM\SYSTEM\CurrentControlSet\Control\Session Manager\Environment',
    ]) {
      try {
        final r = Process.runSync('reg', <String>['query', key, '/v', 'Path'],
            runInShell: false);
        if (r.exitCode != 0) continue;
        for (final line in '${r.stdout}'.split(RegExp(r'\r?\n'))) {
          final m = RegExp(r'^\s*Path\s+REG_(?:EXPAND_)?SZ\s+(.*)$',
                  caseSensitive: false)
              .firstMatch(line);
          if (m != null) out.addAll(m.group(1)!.split(';'));
        }
      } catch (_) {}
    }
    return out;
  }

  static String? _defaultWhere(String name) {
    if (!Platform.isWindows) return null;
    try {
      final r = Process.runSync('where.exe', <String>[name], runInShell: false);
      if (r.exitCode != 0) return null;
      for (final l in '${r.stdout}'.split(RegExp(r'\r?\n'))) {
        final t = l.trim();
        if (t.toLowerCase().endsWith('.exe')) return t;
      }
    } catch (_) {}
    return null;
  }
}

/// Finds ffmpeg/ffprobe (see [ToolLocator]); null when nowhere.
String? findTool(String name, {String? configured}) =>
    ToolLocator().lookup(name, configured: configured).path;

/// "00:10:34.000000000" (Matroska DURATION tags) → a [Duration].
Duration? _hms(Object? v) {
  if (v is! String) return null;
  final m =
      RegExp(r'^(\d+):(\d{1,2}):(\d{1,2}(?:\.\d+)?)$').firstMatch(v.trim());
  if (m == null) return null;
  final secs = int.parse(m.group(1)!) * 3600 +
      int.parse(m.group(2)!) * 60 +
      double.parse(m.group(3)!);
  return Duration(milliseconds: (secs * 1000).round());
}

Duration? _secs(Object? v) {
  final d = double.tryParse('$v');
  if (d == null || d.isNaN || d <= 0) return null;
  return Duration(milliseconds: (d * 1000).round());
}

/// The last positive `out_time_us=` (or `out_time_ms=`, also µs) of
/// ffmpeg `-progress` output.
Duration? parseProgressDuration(String out) {
  int? best;
  for (final m in RegExp(r'^out_time_(?:us|ms)=(\d+)\s*$', multiLine: true)
      .allMatches(out)) {
    final v = int.parse(m.group(1)!);
    if (v > 0 && (best == null || v > best)) best = v;
  }
  return best == null ? null : Duration(microseconds: best);
}

/// ffprobe -show_format -show_streams JSON → [ProbeInfo]. 4.8.1: the
/// duration also from the streams (WebM/MKV without a format duration
/// carry it in a DURATION tag), the container and the audio codecs.
ProbeInfo? parseFfprobe(String json) {
  Object? j;
  try {
    j = jsonDecode(json);
  } catch (_) {
    return null;
  }
  if (j is! Map) return null;
  Duration? dur;
  String? container;
  final f = j['format'];
  if (f is Map) {
    dur = _secs(f['duration']);
    final fn = f['format_name'];
    if (fn is String && fn.isNotEmpty) container = fn;
    if (dur == null) {
      final t = f['tags'];
      if (t is Map) dur = _hms(t['DURATION'] ?? t['duration']);
    }
  }
  int? w, h;
  String? codec;
  final langs = <String>[];
  final acodecs = <String>[];
  Duration? streamDur;
  for (final s in (j['streams'] as List?) ?? const <Object?>[]) {
    if (s is! Map) continue;
    final t = s['tags'];
    final sd = _secs(s['duration']) ??
        (t is Map ? _hms(t['DURATION'] ?? t['DURATION-eng']) : null);
    if (sd != null && (streamDur == null || sd > streamDur)) streamDur = sd;
    if (s['codec_type'] == 'video' && w == null) {
      final disp = s['disposition'];
      if (disp is Map && disp['attached_pic'] == 1) continue; // cover art
      w = (s['width'] as num?)?.toInt();
      h = (s['height'] as num?)?.toInt();
      codec = s['codec_name'] as String?;
    } else if (s['codec_type'] == 'audio') {
      final c = s['codec_name'];
      if (c is String && c.isNotEmpty && !acodecs.contains(c)) acodecs.add(c);
      final l = t is Map ? (t['language'] ?? t['LANGUAGE']) : null;
      if (l is String && l.isNotEmpty && l != 'und' && !langs.contains(l)) {
        langs.add(l);
      }
    }
  }
  return ProbeInfo(
      duration: dur ?? streamDur,
      width: w,
      height: h,
      videoCodec: codec,
      audioLanguages: langs,
      container: container,
      audioCodecs: acodecs);
}

/// The ffmpeg arguments for one JPEG frame at [secs]. [fastSeek]: -ss
/// before -i (quick, uses the index); otherwise after it (decodes up to
/// the spot: slow, but works on WebM/AVI/MPEG files without an index).
List<String> ffmpegFrameArgs(String path, String secs,
        {int width = 768, bool fastSeek = true}) =>
    <String>[
      '-nostdin', '-hide_banner', '-v', 'error', //
      if (fastSeek) ...<String>['-ss', secs],
      '-i', path,
      if (!fastSeek) ...<String>['-ss', secs],
      '-map', '0:v:0', '-an', '-sn', '-dn',
      '-frames:v', '1',
      '-vf', "scale='min($width,iw)':-2,format=yuvj420p",
      '-q:v', '4', '-f', 'image2pipe', '-c:v', 'mjpeg', 'pipe:1',
    ];

class FfmpegTools implements MediaProbe, FrameSource {
  FfmpegTools({required this.ffprobe, required this.ffmpeg});
  final String? ffprobe;
  final String? ffmpeg;

  /// The last failure (exit code + stderr, truncated) for the diagnostics.
  String? lastError;

  static FfmpegTools? find({String? dir, ToolLocator? locator}) {
    final l = locator ?? ToolLocator();
    final p = l.lookup('ffprobe', configured: dir).path;
    final m = l.lookup('ffmpeg', configured: dir).path;
    if (p == null && m == null) return null;
    return FfmpegTools(ffprobe: p, ffmpeg: m);
  }

  static String _short(Object? s) {
    final t = '$s'.trim();
    return t.length > 300 ? '${t.substring(0, 300)}…' : t;
  }

  @override
  Future<ProbeInfo?> probe(String path) async {
    if (ffprobe == null) return null;
    try {
      final r = await Process.run(
        ffprobe!,
        <String>[
          '-v', 'error', '-hide_banner', '-print_format', 'json', //
          '-show_format', '-show_streams', path,
        ],
        runInShell: false,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(const Duration(seconds: 30));
      if (r.exitCode != 0) {
        lastError = 'ffprobe exit ${r.exitCode}: ${_short(r.stderr)}';
        return null;
      }
      final p = parseFfprobe('${r.stdout}');
      if (p != null && p.duration == null && ffmpeg != null) {
        // Live-muxed WebM/MKV, raw MPEG streams: no duration anywhere in
        // the headers. Remux the video track to nothing (disk speed, no
        // decoding) and read how far it got.
        final d = await scanDuration(path);
        if (d != null) return p.withDuration(d);
      }
      return p;
    } catch (e) {
      lastError = 'ffprobe: ${_short(e)}';
      return null;
    }
  }

  /// The real length of a file whose headers carry none: `-c copy -f null`
  /// with `-progress` and the last `out_time_us`.
  Future<Duration?> scanDuration(String path,
      {Duration timeout = const Duration(seconds: 120)}) async {
    if (ffmpeg == null) return null;
    try {
      final r = await Process.run(
        ffmpeg!,
        <String>[
          '-nostdin', '-v', 'error', '-nostats', '-i', path, //
          '-map', '0:v:0', '-c', 'copy', '-f', 'null',
          '-progress', 'pipe:1', '-',
        ],
        runInShell: false,
        stdoutEncoding: utf8,
        stderrEncoding: utf8,
      ).timeout(timeout);
      return parseProgressDuration('${r.stdout}');
    } catch (e) {
      lastError = 'ffmpeg duration scan: ${_short(e)}';
      return null;
    }
  }

  Future<Uint8List?> _grab(List<String> args, Duration timeout) async {
    final p = await Process.start(ffmpeg!, args, runInShell: false);
    final out = BytesBuilder(copy: false);
    final err = StringBuffer();
    final done = p.stdout.forEach(out.add);
    final errDone = p.stderr
        .transform(const Utf8Decoder(allowMalformed: true))
        .forEach((s) {
      if (err.length < 2000) err.write(s);
    });
    final code = await p.exitCode.timeout(timeout, onTimeout: () {
      p.kill();
      return -1;
    });
    try {
      await done.timeout(const Duration(seconds: 2));
      await errDone.timeout(const Duration(seconds: 2));
    } catch (_) {}
    final b = out.takeBytes();
    if (code == 0 && b.length > 1000) return b;
    lastError = code == -1
        ? 'ffmpeg timed out after ${timeout.inSeconds} s'
        : 'ffmpeg exit $code (${b.length} bytes): ${_short(err)}';
    return null;
  }

  @override
  Future<Uint8List?> frameAt(String path, Duration at,
      {int width = 768}) async {
    if (ffmpeg == null) return null;
    final secs = (at.inMilliseconds / 1000).toStringAsFixed(3);
    try {
      final fast = await _grab(ffmpegFrameArgs(path, secs, width: width),
          const Duration(seconds: 40));
      if (fast != null) return fast;
      // No index (WebM without cues, old AVI, MPEG-PS): decode to the spot.
      return await _grab(
          ffmpegFrameArgs(path, secs, width: width, fastSeek: false),
          const Duration(seconds: 90));
    } catch (e) {
      lastError = 'ffmpeg: ${_short(e)}';
      return null;
    }
  }

  @override
  Future<void> close() async {}
}

/// Any image → a JPEG about [width] wide (in an isolate).
Future<Uint8List?> scaleJpeg(Uint8List bytes, {int width = 768}) =>
    compute(_scale, (bytes, width));

Uint8List? _scale((Uint8List, int) a) {
  final im = img.decodeImage(a.$1);
  if (im == null) return null;
  final out = im.width > a.$2 ? img.copyResize(im, width: a.$2) : im;
  return Uint8List.fromList(img.encodeJpg(out, quality: 80));
}

/// libmpv (media_kit) as the fallback: a hidden, muted player that seeks
/// and takes a screenshot. One player is reused for one file at a time.
class MediaKitTools implements MediaProbe, FrameSource {
  Player? _player;
  // Keeps libmpv decoding video (a screenshot needs a video output).
  // ignore: unused_field
  VideoController? _video;
  String? _open;

  Future<Player> _openFile(String path) async {
    var p = _player;
    if (p == null) {
      p = _player = Player(
          configuration: const PlayerConfiguration(
              muted: true,
              title: 'AZonne scan',
              logLevel: MPVLogLevel.error));
      _video = VideoController(p,
          configuration: const VideoControllerConfiguration(
              enableHardwareAcceleration: false));
      final n = p.platform;
      if (n is NativePlayer) {
        await n.setProperty('aid', 'no');
        await n.setProperty('sid', 'no');
        await n.setProperty('hr-seek', 'yes');
      }
    }
    if (_open != path) {
      await p.open(Media(playerTarget(path)), play: false);
      _open = path;
      await p.stream.duration
          .firstWhere((d) => d > Duration.zero)
          .timeout(const Duration(seconds: 15), onTimeout: () => Duration.zero);
    }
    return p;
  }

  /// Whether libmpv opens [path] for playback: null when it does (a
  /// duration and a picture size came), else what went wrong.
  Future<String?> playCheck(String path) async {
    String? err;
    StreamSubscription<String>? sub;
    try {
      _open = null;
      final p = _player;
      if (p != null) sub = p.stream.error.listen((e) => err ??= e);
      final q = await _openFile(path);
      sub ??= q.stream.error.listen((e) => err ??= e);
      if (q.state.duration <= Duration.zero) {
        return err ?? 'libmpv found no duration (15 s)';
      }
      if ((q.state.width ?? 0) <= 0) {
        await q.stream.width
            .firstWhere((w) => w != null && w > 0)
            .timeout(const Duration(seconds: 5), onTimeout: () => null);
      }
      if ((q.state.width ?? 0) <= 0) return err ?? 'libmpv shows no picture';
      return null;
    } catch (e) {
      return err ?? '$e';
    } finally {
      await sub?.cancel();
    }
  }

  @override
  Future<ProbeInfo?> probe(String path) async {
    try {
      final p = await _openFile(path);
      final st = p.state;
      if (st.width == null) {
        await p.stream.width
            .firstWhere((w) => w != null && w > 0)
            .timeout(const Duration(seconds: 5), onTimeout: () => null);
      }
      String? codec;
      final n = p.platform;
      if (n is NativePlayer) {
        try {
          codec = await n.getProperty('video-format');
        } catch (_) {}
      }
      final langs = <String>{
        for (final t in p.state.tracks.audio)
          if (t.language != null && t.language!.isNotEmpty) t.language!,
      }.toList();
      return ProbeInfo(
          duration: p.state.duration > Duration.zero ? p.state.duration : null,
          width: p.state.width,
          height: p.state.height,
          videoCodec: codec == null || codec.isEmpty ? null : codec,
          audioLanguages: langs);
    } catch (e) {
      debugPrint('[Local] probe failed: $e');
      return null;
    }
  }

  @override
  Future<Uint8List?> frameAt(String path, Duration at,
      {int width = 768}) async {
    try {
      final p = await _openFile(path);
      await p.seek(at);
      await Future<void>.delayed(const Duration(milliseconds: 700));
      final shot = await p.screenshot(format: 'image/jpeg');
      if (shot == null || shot.isEmpty) return null;
      return scaleJpeg(shot, width: width);
    } catch (e) {
      debugPrint('[Local] frame failed: $e');
      return null;
    }
  }

  @override
  Future<void> close() async {
    _open = null;
    _video = null;
    final p = _player;
    _player = null;
    await p?.dispose();
  }
}

/// ffmpeg first, media_kit for what ffmpeg cannot do.
class ChainedMediaTools implements MediaProbe, FrameSource {
  ChainedMediaTools(this.parts);
  final List<Object> parts; // MediaProbe and/or FrameSource

  @override
  Future<ProbeInfo?> probe(String path) async {
    for (final p in parts.whereType<MediaProbe>()) {
      final r = await p.probe(path);
      if (r != null && r.duration != null) return r;
    }
    return null;
  }

  @override
  Future<Uint8List?> frameAt(String path, Duration at,
      {int width = 768}) async {
    for (final f in parts.whereType<FrameSource>()) {
      final r = await f.frameAt(path, at, width: width);
      if (r != null) return r;
    }
    return null;
  }

  @override
  Future<void> close() async {
    for (final f in parts.whereType<FrameSource>()) {
      await f.close();
    }
  }
}
