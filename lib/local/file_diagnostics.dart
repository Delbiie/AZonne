// 4.8.1: "Datei testen" — what happens to one file, step by step: is it a
// type the PC build opens, which ffprobe/ffmpeg were found, what the probe
// says, whether a frame comes out (fast seek, then the slow path, then
// libmpv), and whether libmpv opens it for playback.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'media_probe.dart';
import 'video_types.dart';

enum DiagState { ok, warn, fail }

class DiagStep {
  const DiagStep(this.label, this.state, this.detail);
  final String label;
  final DiagState state;
  final String detail;

  @override
  String toString() =>
      '${state == DiagState.ok ? 'OK  ' : state == DiagState.warn ? 'WARN' : 'FAIL'} $label: $detail';
}

class FileDiagnosis {
  FileDiagnosis(this.path, this.steps, {this.frame, this.probe});
  final String path;
  final List<DiagStep> steps;
  final Uint8List? frame;
  final ProbeInfo? probe;

  bool get playable => !steps.any((s) =>
      s.state == DiagState.fail &&
      (s.label.startsWith('play') || s.label == 'file'));
  bool get frameOk => frame != null;

  String get report => <String>[path, ...steps.map((s) => '$s')].join('\n');
}

String describeProbe(ProbeInfo p) {
  final d = p.duration;
  return <String>[
    if (p.container != null) p.container!,
    if (p.videoCodec != null) p.videoCodec!,
    if (p.width != null && p.height != null) '${p.width}x${p.height}',
    if (d != null) '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s',
    if (p.audioCodecs.isNotEmpty) 'audio ${p.audioCodecs.join('/')}',
    if (p.audioLanguages.isNotEmpty) p.audioLanguages.join(','),
  ].join(' · ');
}

/// Runs the checks. [ffmpeg] is the ffmpeg/ffprobe pair (null when not
/// found; [lookups] say where they were looked for); [mpv] the libmpv
/// fallback, also used for the playability check ([playCheck]).
Future<FileDiagnosis> diagnoseFile(
  String path, {
  FfmpegTools? ffmpeg,
  List<ToolLookup> lookups = const <ToolLookup>[],
  Object? mpv, // MediaProbe & FrameSource
  Future<String?> Function(String path)? playCheck,
}) async {
  final steps = <DiagStep>[];
  final f = File(path);
  if (!await f.exists()) {
    steps.add(const DiagStep('file', DiagState.fail, 'not found'));
    return FileDiagnosis(path, steps);
  }
  final size = await f.length();
  steps.add(DiagStep(
      'file', DiagState.ok, '${(size / (1024 * 1024)).toStringAsFixed(1)} MB'));
  final ext = videoExtensionOf(path);
  steps.add(isPcVideoPath(path)
      ? DiagStep('type', DiagState.ok, '.$ext')
      : DiagStep('type', DiagState.warn,
          ext.isEmpty ? 'no file extension' : '.$ext is not a video type'));
  for (final l in lookups) {
    steps.add(l.path != null
        ? DiagStep(l.name, DiagState.ok, l.path!)
        : DiagStep(l.name, DiagState.warn,
            'not found (${l.tried.length} places tried)'));
  }
  ProbeInfo? probe;
  if (ffmpeg?.ffprobe != null) {
    final sw = Stopwatch()..start();
    probe = await ffmpeg!.probe(path);
    steps.add(probe != null
        ? DiagStep('probe (ffprobe)', DiagState.ok,
            '${describeProbe(probe)} · ${sw.elapsedMilliseconds} ms')
        : DiagStep('probe (ffprobe)', DiagState.fail,
            ffmpeg.lastError ?? 'no answer'));
  }
  final mp = mpv is MediaProbe ? mpv : null;
  if ((probe == null || probe.duration == null) && mp != null) {
    final p2 = await mp.probe(path);
    if (p2 != null) probe = p2;
    steps.add(p2 != null && p2.duration != null
        ? DiagStep('probe (libmpv)', DiagState.ok, describeProbe(p2))
        : const DiagStep('probe (libmpv)', DiagState.fail, 'no duration'));
  }
  final dur = probe?.duration;
  if (probe != null && dur == null) {
    steps.add(const DiagStep('duration', DiagState.warn,
        'the file says nothing about its length; frame taken at 10 s'));
  }
  final at = dur == null
      ? const Duration(seconds: 10)
      : Duration(milliseconds: (dur.inMilliseconds * 0.3).round());
  Uint8List? frame;
  if (ffmpeg?.ffmpeg != null) {
    final sw = Stopwatch()..start();
    frame = await ffmpeg!.frameAt(path, at, width: 480);
    steps.add(frame != null
        ? DiagStep('frame (ffmpeg)', DiagState.ok,
            '${frame.length} bytes at ${at.inSeconds} s · ${sw.elapsedMilliseconds} ms')
        : DiagStep('frame (ffmpeg)', DiagState.fail,
            ffmpeg.lastError ?? 'no picture'));
  }
  final fs = mpv is FrameSource ? mpv : null;
  if (frame == null && fs != null) {
    frame = await fs.frameAt(path, at, width: 480);
    steps.add(frame != null
        ? DiagStep('frame (libmpv)', DiagState.ok, '${frame.length} bytes')
        : const DiagStep('frame (libmpv)', DiagState.fail, 'no picture'));
  }
  if (playCheck != null) {
    final err = await playCheck(path);
    steps.add(err == null
        ? DiagStep(
            'play (libmpv)', DiagState.ok, 'opens: ${playerTarget(path)}')
        : DiagStep('play (libmpv)', DiagState.fail, err));
  }
  return FileDiagnosis(path, steps, frame: frame, probe: probe);
}
