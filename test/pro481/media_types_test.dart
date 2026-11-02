// 4.8.1 S1: every video type the PC build opens: the shared list, local
// paths and file:// URIs, ffmpeg/ffprobe discovery (WinGet links, PATHEXT,
// registry PATH, where.exe) and — with real files made by ffmpeg on the
// box — probe and frame grab for each container/codec.
import 'dart:io';

import 'package:flixquest/addons/ui/addon_player_screen.dart'
    show videoFormatFor;
import 'package:better_player_plus/better_player_plus.dart';
import 'package:flixquest/desktop/drop_intake.dart' show videoExtensions;
import 'package:flixquest/local/file_diagnostics.dart';
import 'package:flixquest/local/local_library.dart';
import 'package:flixquest/local/media_probe.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('video types', () {
    const wanted = <String>[
      'mkv', 'mp4', 'm4v', 'mov', 'avi', 'wmv', 'asf', 'flv', 'webm', 'ts', //
      'm2ts', 'mts', 'mpg', 'mpeg', 'vob', 'ogv', '3gp', 'divx', 'xvid',
      'rmvb',
    ];
    test('the shared list has every requested container', () {
      for (final e in wanted) {
        expect(pcVideoExtensions, contains(e), reason: e);
        expect(localVideoExtensions, contains(e), reason: e);
        expect(videoExtensions, contains('.$e'), reason: e);
      }
    });

    test('scanner takes every type, upper case too', () {
      for (final e in wanted) {
        expect(
            skipLocalFile(
                r'D:\Filme\Movie 2020.' + e.toUpperCase(), 200 * 1024 * 1024),
            isFalse,
            reason: e);
      }
      expect(skipLocalFile(r'D:\Filme\notes.txt', 200 * 1024 * 1024), isTrue);
      expect(skipLocalFile(r'D:\a.b\noext', 200 * 1024 * 1024), isTrue);
    });

    test('extension of Windows and POSIX paths', () {
      expect(videoExtensionOf(r'C:\Users\x\Desktop\ddqwdwq.webm'), 'webm');
      expect(videoExtensionOf(r'C:\a.folder\file'), '');
      expect(videoExtensionOf('/home/x/Show.S01E02.M2TS'), 'm2ts');
      expect(videoExtensionOf('.hidden'), '');
    });

    test('file:// URIs with spaces, umlauts, # and % become the path', () {
      const path = r'C:\Users\frrod\Desktop\Fïlm #1 – 50% [Ü].mkv';
      final uri = Uri.file(path, windows: true).toString();
      expect(uri, isNot(contains(' ')));
      expect(localMediaTarget(uri), path);
      expect(localMediaTarget(path), path);
      expect(
          localMediaTarget(r'\\?\C:\very\long\a.mkv'), r'C:\very\long\a.mkv');
      expect(
          localMediaTarget(r'\\?\UNC\nas\share\a.mkv'), r'\\nas\share\a.mkv');
      const unc = r'\\nas\Filme\Ä b#.avi';
      expect(localMediaTarget(Uri.file(unc, windows: true).toString()), unc);
    });

    test('local vs remote urls; the player never sees a file:// URI', () {
      expect(isLocalMediaUrl(r'C:\a b\c.mkv'), isTrue);
      expect(isLocalMediaUrl('C:/a/c.mkv'), isTrue);
      expect(isLocalMediaUrl(r'\\nas\x.mkv'), isTrue);
      expect(isLocalMediaUrl('file:///C:/x.mkv'), isTrue);
      expect(isLocalMediaUrl('http://127.0.0.1:8080/x.mkv'), isFalse);
      expect(isLocalMediaUrl('https://cdn/x.m3u8'), isFalse);
      expect(
          playerTarget('https://cdn/x.mkv?a=%20'), 'https://cdn/x.mkv?a=%20');
      expect(playerTarget('file:///C:/A%20%231.mkv'), r'C:\A #1.mkv');
    });

    test('a local file is never HLS by a word in its name', () {
      expect(videoFormatFor(r'C:\x\my.m3u8.rip.mkv'),
          BetterPlayerVideoFormat.other);
      expect(videoFormatFor(r'C:\x\list.m3u8'), BetterPlayerVideoFormat.hls);
      expect(videoFormatFor('https://cdn/a.m3u8'), BetterPlayerVideoFormat.hls);
    });
  });

  group('ToolLocator', () {
    ToolLocator win(Set<String> files,
            {Map<String, String> env = const <String, String>{},
            List<String> reg = const <String>[],
            String? where,
            Map<String, String> links = const <String, String>{}}) =>
        ToolLocator(
          env: env,
          windows: true,
          exeDir: r'C:\Program Files\AZonne',
          exists: (p) => files.contains(p.toLowerCase()),
          resolve: (p) => links[p.toLowerCase()] ?? p,
          registryPath: () => reg,
          where: (_) => where,
        );

    test('WinGet links folder although PATH is stale, symlink resolved', () {
      const link =
          r'c:\users\frrod\appdata\local\microsoft\winget\links\ffmpeg.exe';
      const target =
          r'C:\Users\frrod\AppData\Local\Microsoft\WinGet\Packages\Gyan.FFmpeg\ffmpeg-8.0-full_build\bin\ffmpeg.exe';
      final l = win({
        link
      }, env: {
        r'LOCALAPPDATA': r'C:\Users\frrod\AppData\Local',
        'PATH': r'C:\Windows'
      }, links: {
        link: target
      });
      final r = l.lookup('ffmpeg');
      expect(r.path, target);
      expect(r.tried.first, r'C:\Program Files\AZonne\tools\ffmpeg.exe');
    });

    test('PATH entries with quotes and %VARS%, case-insensitive env', () {
      final l = win({
        r'c:\users\x\tools\ffprobe.exe'
      }, env: {
        'Path': r'C:\Windows;"%USERPROFILE%\tools\";',
        'UserProfile': r'C:\Users\x',
      });
      expect(l.lookup('ffprobe').path, r'C:\Users\x\tools\ffprobe.exe');
    });

    test('registry PATH (HKCU/HKLM) when the process PATH lacks it', () {
      final l = win({r'd:\ff\bin\ffmpeg.exe'},
          env: {'PATH': r'C:\Windows'}, reg: [r'%SystemRoot%', r'D:\ff\bin']);
      expect(l.lookup('ffmpeg').path, r'D:\ff\bin\ffmpeg.exe');
    });

    test('PATHEXT: .exe first, scripts never (no shell)', () {
      final l = win({r'c:\t\ffmpeg.cmd', r'c:\t\ffmpeg.com'},
          env: {'PATH': r'C:\t', 'PATHEXT': '.CMD;.BAT;.COM;.EXE'});
      expect(l.lookup('ffmpeg').path, r'C:\t\ffmpeg.com');
      final only = win({r'c:\t\ffmpeg.cmd'},
          env: {'PATH': r'C:\t', 'PATHEXT': '.CMD;.EXE'});
      expect(only.lookup('ffmpeg').path, isNull);
    });

    test('configured: a folder, its bin\\, or the exe itself', () {
      expect(
          win({r'e:\tools\ffmpeg\bin\ffmpeg.exe'})
              .lookup('ffmpeg', configured: r' "E:\tools\ffmpeg\" ')
              .path,
          r'E:\tools\ffmpeg\bin\ffmpeg.exe');
      expect(
          win({r'e:\x\ffmpeg.exe'})
              .lookup('ffmpeg', configured: r'E:\x\ffmpeg.exe')
              .path,
          r'E:\x\ffmpeg.exe');
    });

    test('where.exe last; nothing → null with what was tried', () {
      final l = win({r'f:\odd\ffmpeg.exe'}, where: r'F:\odd\ffmpeg.exe');
      expect(l.lookup('ffmpeg').path, r'F:\odd\ffmpeg.exe');
      final none = win(<String>{});
      final r = none.lookup('ffprobe');
      expect(r.path, isNull);
      expect(r.tried, contains('where.exe ffprobe'));
      expect(r.tried.any((t) => t.contains(r'WinGet\Links')), isFalse,
          reason: 'no LOCALAPPDATA given');
    });

    test('real symlinks on this box resolve to the target', () async {
      if (Platform.isWindows) return;
      final d = await Directory.systemTemp.createTemp('fq_tool');
      final real = File('${d.path}/real-ffmpeg')..writeAsStringSync('x');
      Link('${d.path}/ffmpeg').createSync(real.path);
      Link('${d.path}/ffprobe').createSync('${d.path}/missing');
      final l = ToolLocator(
          env: {'PATH': d.path},
          windows: false,
          exeDir: '/nonexistent',
          registryPath: () => const <String>[],
          where: (_) => null);
      expect(l.lookup('ffmpeg').path, real.resolveSymbolicLinksSync());
      expect(l.lookup('ffprobe').path, isNull, reason: 'dangling link');
      await d.delete(recursive: true);
    });
  });

  group('ffprobe JSON', () {
    test('-progress output → the length', () {
      expect(
          parseProgressDuration(
              'frame=1\nout_time_us=0\nout_time_us=6007000\nprogress=end\n'),
          const Duration(microseconds: 6007000));
      expect(parseProgressDuration('out_time_us=N/A\n'), isNull);
    });

    test('WebM without a format duration: DURATION tag; audio codecs', () {
      final p = parseFfprobe('''
{"streams":[{"codec_type":"video","codec_name":"vp9","width":1920,"height":1080,
 "tags":{"DURATION":"00:10:34.033000000"}},
 {"codec_type":"audio","codec_name":"opus","tags":{"language":"ger"}}],
 "format":{"format_name":"matroska,webm"}}''')!;
      expect(p.duration, const Duration(milliseconds: 634033));
      expect(p.container, 'matroska,webm');
      expect(p.audioCodecs, ['opus']);
      expect(p.videoCodec, 'vp9');
    });
  });

  group('real files (ffmpeg on this box)', () {
    final ff = FfmpegTools.find();
    final have = ff?.ffmpeg != null && ff?.ffprobe != null;
    late Directory dir;
    // name, ffmpeg args, expected video codec, expected audio codec
    final cases = <(String, List<String>, String, String)>[
      (
        'Fïlm #1 – 50% [Ü] h264.mkv',
        ['-c:v', 'libx264', '-preset', 'ultrafast', '-c:a', 'ac3'],
        'h264',
        'ac3'
      ),
      (
        'hevc eac3.mp4',
        [
          '-c:v',
          'libx265',
          '-preset',
          'ultrafast',
          '-x265-params',
          'log-level=error',
          '-c:a',
          'eac3'
        ],
        'hevc',
        'eac3'
      ),
      (
        'a.m4v',
        ['-c:v', 'libx264', '-preset', 'ultrafast', '-c:a', 'aac'],
        'h264',
        'aac'
      ),
      (
        'a.mov',
        ['-c:v', 'libx264', '-preset', 'ultrafast', '-c:a', 'aac'],
        'h264',
        'aac'
      ),
      ('xvid.avi', ['-c:v', 'libxvid', '-c:a', 'ac3'], 'mpeg4', 'ac3'),
      (
        'a.divx',
        ['-f', 'avi', '-c:v', 'mpeg4', '-vtag', 'DIVX', '-c:a', 'ac3'],
        'mpeg4',
        'ac3'
      ),
      (
        'a.xvid',
        ['-f', 'avi', '-c:v', 'libxvid', '-c:a', 'ac3'],
        'mpeg4',
        'ac3'
      ),
      ('a.wmv', ['-c:v', 'wmv2', '-c:a', 'wmav2'], 'wmv2', 'wmav2'),
      ('a.asf', ['-c:v', 'wmv2', '-c:a', 'wmav2'], 'wmv2', 'wmav2'),
      ('a.flv', ['-c:v', 'flv1', '-c:a', 'aac'], 'flv1', 'aac'),
      (
        'vp9 opus.webm',
        [
          '-c:v',
          'libvpx-vp9',
          '-deadline',
          'realtime',
          '-cpu-used',
          '8',
          '-c:a',
          'libopus'
        ],
        'vp9',
        'opus'
      ),
      (
        'vp8 no cues.webm',
        [
          '-c:v',
          'libvpx',
          '-deadline',
          'realtime',
          '-c:a',
          'libopus',
          '-live',
          '1'
        ],
        'vp8',
        'opus'
      ),
      ('mpeg2.ts', ['-c:v', 'mpeg2video', '-c:a', 'ac3'], 'mpeg2video', 'ac3'),
      (
        'a.m2ts',
        [
          '-f',
          'mpegts',
          '-mpegts_m2ts_mode',
          '1',
          '-c:v',
          'libx264',
          '-preset',
          'ultrafast',
          '-g',
          '25',
          '-c:a',
          'ac3'
        ],
        'h264',
        'ac3'
      ),
      (
        'a.mts',
        [
          '-f',
          'mpegts',
          '-mpegts_m2ts_mode',
          '1',
          '-c:v',
          'libx264',
          '-preset',
          'ultrafast',
          '-g',
          '25',
          '-c:a',
          'ac3'
        ],
        'h264',
        'ac3'
      ),
      (
        'a.mpg',
        ['-f', 'mpeg', '-c:v', 'mpeg2video', '-c:a', 'mp2'],
        'mpeg2video',
        'mp2'
      ),
      (
        'a.mpeg',
        ['-f', 'mpeg', '-c:v', 'mpeg1video', '-c:a', 'mp2'],
        'mpeg1video',
        'mp2'
      ),
      (
        'a.vob',
        ['-f', 'vob', '-c:v', 'mpeg2video', '-c:a', 'ac3'],
        'mpeg2video',
        'ac3'
      ),
      ('a.ogv', ['-c:v', 'libtheora', '-c:a', 'libvorbis'], 'theora', 'vorbis'),
      (
        'a.3gp',
        [
          '-c:v',
          'libx264',
          '-preset',
          'ultrafast',
          '-c:a',
          'aac',
          '-ac',
          '1',
          '-ar',
          '8000',
          '-b:a',
          '12k'
        ],
        'h264',
        'aac'
      ),
      ('a.rmvb', ['-f', 'rm', '-c:v', 'rv20', '-c:a', 'ac3'], 'rv20', 'ac3'),
      (
        'av1 flac.mkv',
        [
          '-c:v',
          'libsvtav1',
          '-preset',
          '12',
          '-svtav1-params',
          'verbosity=0',
          '-c:a',
          'flac'
        ],
        'av1',
        'flac'
      ),
      (
        'dts.mkv',
        [
          '-c:v',
          'libx264',
          '-preset',
          'ultrafast',
          '-c:a',
          'dca',
          '-strict',
          '-2'
        ],
        'h264',
        'dts'
      ),
      (
        'truehd.mkv',
        [
          '-c:v',
          'libx264',
          '-preset',
          'ultrafast',
          '-c:a',
          'truehd',
          '-strict',
          '-2'
        ],
        'h264',
        'truehd'
      ),
    ];
    final made = <String>{};

    setUpAll(() async {
      if (!have) return;
      dir = await Directory.systemTemp.createTemp('fq_media');
      for (final c in cases) {
        final r = await Process.run(ff!.ffmpeg!, <String>[
          '-nostdin', '-v', 'error', '-y', //
          '-f', 'lavfi', '-i', 'testsrc2=size=320x180:rate=25:duration=6',
          '-f', 'lavfi', '-i',
          'sine=frequency=440:duration=6:sample_rate=48000',
          ...c.$2, '${dir.path}/${c.$1}',
        ]);
        if (r.exitCode == 0) made.add(c.$1);
      }
    });
    tearDownAll(() async {
      if (have) await dir.delete(recursive: true);
    });

    for (final c in cases) {
      test('${c.$1}: probe + frame', () async {
        if (!have || !made.contains(c.$1)) {
          markTestSkipped('ffmpeg encoder missing on this box');
          return;
        }
        final path = '${dir.path}/${c.$1}';
        expect(isPcVideoPath(path), isTrue);
        final p = await ff!.probe(path);
        expect(p, isNotNull, reason: ff.lastError);
        expect(p!.videoCodec, c.$3);
        expect(p.audioCodecs, contains(c.$4));
        expect(p.duration?.inMilliseconds, inInclusiveRange(5000, 7000),
            reason: 'live WebM: from the duration scan');
        expect(p.width, 320);
        final jpg = await ff.frameAt(path, const Duration(seconds: 3));
        expect(jpg, isNotNull, reason: ff.lastError);
        expect(jpg!.sublist(0, 2), [0xFF, 0xD8]);
      });
    }

    test('Datei testen: report for a good file and a missing one', () async {
      if (!have || !made.contains('vp8 no cues.webm')) {
        markTestSkipped('no ffmpeg');
        return;
      }
      final d = await diagnoseFile('${dir.path}/vp8 no cues.webm',
          ffmpeg: ff,
          lookups: [ToolLookup('ffmpeg', ff!.ffmpeg, const [])],
          playCheck: (_) async => null);
      expect(d.frameOk, isTrue, reason: d.report);
      expect(d.playable, isTrue);
      expect(d.report, contains('vp8'));
      final m = await diagnoseFile('${dir.path}/gone.mkv', ffmpeg: ff);
      expect(m.steps.single.state, DiagState.fail);
      final bad = File('${dir.path}/broken.mkv')..writeAsStringSync('nope');
      final b = await diagnoseFile(bad.path,
          ffmpeg: ff, playCheck: (_) async => 'libmpv found no duration');
      expect(b.frameOk, isFalse);
      expect(b.playable, isFalse);
      expect(b.report, contains('FAIL probe (ffprobe)'));
    });
  });
}
