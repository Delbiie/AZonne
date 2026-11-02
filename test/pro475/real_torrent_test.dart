// 4.7.5 RT: real torrents through the real engine (libfqtorrent.so for this
// computer, dart:ffi + HTTP like the app), fetched the way the app gets
// them: a (fake, local) Stremio add-on answers /stream with Torrentio-style
// entries (👤 seeders, 💾 size, flags, behaviorHints), the app's client
// parses them, ranks them, and a TorrentSession pre-flights (failsafe, live
// rate, warm-up judge, prebuffer plan) and buffers them. Nothing is mocked
// between the add-on answer and the localhost stream the player opens.
//
// Pieces come from HTTP web seeds (hash-checked like any peer's):
//  * FQT_RT=1   local torrents, web seeds throttled to a scripted profile
//               (slow ramp-up, dead swarm, fast start + upgrade, failsafe).
//  * FQT_LIVE=1 also Sintel, Big Buck Bunny and Tears of Steel (Blender
//               Foundation, CC-BY) from webtorrent.io's public torrents.
//
//   native/fqtorrent/build.sh host
//   FQT_RT=1 FQT_LIVE=1 flutter test test/pro475/real_torrent_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flixquest/addons/stremio_client.dart';
import 'package:flixquest/sources/audio_evidence.dart';
import 'package:flixquest/sources/language_policy.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/torrent_upgrade.dart';
import 'package:flixquest/torrent/torrent_engine.dart';
import 'package:flixquest/torrent/torrent_runtime.dart';
import 'package:flixquest/torrent/torrent_session.dart';
import 'package:flixquest/torrent/warmup.dart';
import 'package:flutter_test/flutter_test.dart';

import '../torrent/torrent_test_support.dart';

const mb = 1024 * 1024;

/// Bytes/s over time: (until second, rate) steps, the last one forever.
class Profile {
  const Profile(this.steps);
  final List<(double, double)> steps;
  static const fast = Profile([(0, 0)]); // 0: unthrottled
  bool get unthrottled => steps.length == 1 && steps.first.$2 == 0;

  /// Bytes allowed in the first [t] seconds.
  double allowed(double t) {
    var sum = 0.0, from = 0.0;
    for (var i = 0; i < steps.length; i++) {
      final (until, rate) = steps[i];
      final last = i == steps.length - 1;
      final end = last ? t : math.min(t, until);
      if (end > from) sum += (end - from) * rate;
      if (!last && t <= until) return sum;
      from = until;
    }
    return sum;
  }
}

/// A web seed per torrent folder, each with its own throttle.
class Seeds {
  Seeds(this.dir);
  final Directory dir;
  final profiles = <String, Profile>{};
  final _start = <String, DateTime>{};
  final _sent = <String, int>{};
  final torrents = <String, List<int>>{};
  final payloadRequests = <String>[];
  late HttpServer server;
  int get port => server.port;

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(_handle);
  }

  Future<void> _handle(HttpRequest req) async {
    final path = Uri.decodeComponent(req.uri.path);
    final res = req.response;
    try {
      if (torrents.containsKey(path)) {
        res.headers.contentType = ContentType('application', 'x-bittorrent');
        res.add(torrents[path]!);
        await res.close();
        return;
      }
      final rel = path.replaceFirst('/files/', '');
      final f = File('${dir.path}/$rel');
      if (!path.startsWith('/files/') || !f.existsSync()) {
        res.statusCode = 404;
        await res.close();
        return;
      }
      payloadRequests.add(rel);
      final key = rel.split('/').first;
      final prof = profiles[key] ?? Profile.fast;
      final len = f.lengthSync();
      var start = 0, end = len - 1;
      final range = req.headers.value('range');
      if (range != null) {
        final m = RegExp(r'bytes=(\d*)-(\d*)').firstMatch(range)!;
        if (m.group(1)!.isNotEmpty) start = int.parse(m.group(1)!);
        if (m.group(2)!.isNotEmpty) end = int.parse(m.group(2)!);
        res.statusCode = 206;
        res.headers.set('content-range', 'bytes $start-$end/$len');
      }
      res.headers.set('accept-ranges', 'bytes');
      res.contentLength = end - start + 1;
      if (prof.unthrottled) {
        await res.addStream(f.openRead(start, end + 1));
        await res.close();
        return;
      }
      final t0 = _start.putIfAbsent(key, DateTime.now);
      final raf = await f.open();
      try {
        await raf.setPosition(start);
        var pos = start;
        while (pos <= end) {
          final n = math.min(16 * 1024, end - pos + 1);
          while (true) {
            final t = DateTime.now().difference(t0).inMilliseconds / 1000;
            if ((_sent[key] ?? 0) + n <= prof.allowed(t)) break;
            await Future<void>.delayed(const Duration(milliseconds: 40));
          }
          _sent[key] = (_sent[key] ?? 0) + n;
          res.add(await raf.read(n));
          await res.flush();
          pos += n;
        }
      } finally {
        await raf.close();
      }
      await res.close();
    } catch (_) {
      // The engine hung up (cancelled request): fine.
    }
  }

  /// A torrent of the files under dir/[name] (multi-file, BEP 19 web seed).
  String addTorrent(String name, {Profile profile = Profile.fast}) {
    profiles[name] = profile;
    final root = Directory('${dir.path}/$name');
    final files = root.listSync(recursive: true).whereType<File>().toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    const pieceLength = 256 * 1024;
    final all = BytesBuilder(copy: false);
    final list = <Object?>[];
    for (final f in files) {
      final b = f.readAsBytesSync();
      all.add(b);
      list.add(<String, Object?>{
        'length': b.length,
        'path': f.path.substring(root.path.length + 1).split('/'),
      });
    }
    final bytes = all.takeBytes();
    final pieces = BytesBuilder();
    for (var i = 0; i < bytes.length; i += pieceLength) {
      pieces.add(sha1
          .convert(bytes.sublist(i, math.min(bytes.length, i + pieceLength)))
          .bytes);
    }
    final info = <String, Object?>{
      'files': list,
      'name': name,
      'piece length': pieceLength,
      'pieces': pieces.takeBytes(),
    };
    final ih = sha1.convert(bencode(info)).toString();
    torrents['/t/$name.torrent'] = bencode(<String, Object?>{
      'info': info,
      'url-list': 'http://127.0.0.1:$port/files/',
    });
    return ih;
  }

  String torrentUrl(String name) => 'http://127.0.0.1:$port/t/$name.torrent';
}

/// A Stremio add-on on localhost: manifest + /stream/{type}/{id}.json.
class FakeAddon {
  final streams = <String, List<Map<String, Object?>>>{};
  final requests = <String>[];
  late HttpServer server;
  String get base => 'http://127.0.0.1:${server.port}';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      requests.add(req.uri.path);
      final res = req.response..headers.contentType = ContentType.json;
      final p = Uri.decodeComponent(req.uri.path);
      if (p.endsWith('/manifest.json')) {
        res.write(jsonEncode(<String, Object?>{
          'id': 'org.fq.fake.torrentio',
          'name': 'Torrentio (fake)',
          'version': '1.0.0',
          'resources': ['stream'],
          'types': ['movie', 'series'],
          'idPrefixes': ['tt'],
        }));
      } else {
        final m = RegExp(r'/stream/(\w+)/(.+)\.json$').firstMatch(p);
        res.write(jsonEncode(<String, Object?>{
          'streams': m == null ? const [] : streams['${m[1]}/${m[2]}'] ?? [],
        }));
      }
      await res.close();
    });
  }
}

/// A Torrentio-style entry.
Map<String, Object?> torrentio({
  required String name,
  required String infoHash,
  required int seeders,
  required int size,
  required String flags,
  int? fileIdx,
  String? filename,
  String? torrentUrl,
  String quality = '1080p',
  List<String> sources = const [],
}) =>
    <String, Object?>{
      'name': 'Torrentio\n$quality',
      'title': '$name\n👤 $seeders 💾 ${(size / mb).toStringAsFixed(1)} MB '
          '⚙️ FakeTracker\n$flags',
      'infoHash': infoHash,
      if (fileIdx != null) 'fileIdx': fileIdx,
      'sources': sources,
      'behaviorHints': <String, Object?>{
        'bingeGroup': 'torrentio|$quality',
        if (filename != null) 'filename': filename,
        if (torrentUrl != null) 'torrentUrl': torrentUrl,
        'videoSize': size,
      },
    };

/// A test clip; [lang] tags the audio track (ISO 639-2).
Future<File> clip(String path,
    {int seconds = 60, String kbps = '1500k', String lang = 'ger'}) async {
  File(path).parent.createSync(recursive: true);
  final r = await Process.run('ffmpeg', <String>[
    '-loglevel',
    'error',
    '-f',
    'lavfi',
    '-i',
    'testsrc2=size=640x360:rate=24',
    '-f',
    'lavfi',
    '-i',
    'sine=frequency=440',
    '-t',
    '$seconds',
    '-c:v',
    'libx264',
    '-preset',
    'ultrafast',
    '-b:v',
    kbps,
    '-minrate',
    kbps,
    '-maxrate',
    kbps,
    '-bufsize',
    '1M',
    '-x264-params',
    'nal-hrd=cbr',
    '-c:a',
    'aac',
    '-metadata:s:a:0',
    'language=$lang',
    '-movflags',
    '+faststart',
    '-y',
    path,
  ]);
  if (r.exitCode != 0) throw StateError('ffmpeg: ${r.stderr}');
  return File(path);
}

/// ffprobe through the engine's localhost stream: codecs, duration, the
/// audio tracks' languages.
Future<({String summary, List<AudioTrackInfo> audio})> probe(String url) async {
  final r = await Process.run('ffprobe', <String>[
    '-v',
    'error',
    '-show_entries',
    'format=duration:stream=codec_type,codec_name,width,height:stream_tags=language',
    '-of',
    'json',
    url,
  ]).timeout(const Duration(minutes: 3));
  final j = jsonDecode(r.stdout as String) as Map<String, dynamic>;
  final streams = (j['streams'] as List).cast<Map<String, dynamic>>();
  final audio = <AudioTrackInfo>[
    for (final s in streams)
      if (s['codec_type'] == 'audio')
        AudioTrackInfo(language: (s['tags'] as Map?)?['language'] as String?),
  ];
  final summary = [
    for (final s in streams)
      '${s['codec_type']}:${s['codec_name']}'
          '${s['width'] != null ? ' ${s['width']}x${s['height']}' : ''}'
          '${(s['tags'] as Map?)?['language'] != null ? ' [${(s['tags'] as Map)['language']}]' : ''}',
    'duration ${(j['format'] as Map)['duration']}',
  ].join(', ');
  return (summary: summary, audio: audio);
}

/// ffmpeg decodes [seconds] of real frames from [from] through [url].
Future<bool> decodes(String url, {int from = 0, int seconds = 5}) async {
  final r = await Process.run('ffmpeg', <String>[
    '-v',
    'error',
    '-ss',
    '$from',
    '-i',
    url,
    '-t',
    '$seconds',
    '-f',
    'null',
    '-',
  ]).timeout(const Duration(minutes: 3));
  return r.exitCode == 0;
}

final _log = <String>[];
void say(String s) {
  final t = DateTime.now().toIso8601String().substring(11, 19);
  _log.add('$t $s');
  // ignore: avoid_print
  print('[RT $t] $s');
}

/// Logs the session's progress (phase, warm-up stage, peers, rate).
StreamSubscription<TorrentProgress> watch(TorrentSession s, String tag,
    {Set<WarmupStage>? stages, List<TorrentPhase>? phases}) {
  var lastLog = DateTime(0);
  return s.progress.listen((p) {
    if (p.warmup != null) stages?.add(p.warmup!);
    if (phases != null && (phases.isEmpty || phases.last != p.phase)) {
      phases.add(p.phase);
    }
    final now = DateTime.now();
    if (now.difference(lastLog) < const Duration(seconds: 5) &&
        p.phase != TorrentPhase.ready &&
        p.phase != TorrentPhase.stalled) {
      return;
    }
    lastLog = now;
    final st = p.status;
    say('$tag ${p.phase.name}${p.warmup != null ? '/${p.warmup!.name}' : ''}'
        ' ${p.waited.inSeconds}s'
        ' peers ${st?.peers ?? 0} ${((st?.downSpeed ?? 0) / 1024).round()} KB/s'
        '${p.rate > 0 ? ' median ${(p.rate / 1024).round()} KB/s' : ''}'
        '${p.have > 0 ? ' have ${(p.have / mb).toStringAsFixed(1)} MB' : ''}'
        '${p.plan != null ? ' need ${(p.plan!.requiredBytes / mb).toStringAsFixed(1)} MB' : ''}'
        '${p.message != null ? ' "${p.message}"' : ''}');
  });
}

void main() {
  final lib = hostEngineLibrary();
  final rt = Platform.environment['FQT_RT'] != null ||
      Platform.environment['FQT_LIVE'] != null;
  final live = Platform.environment['FQT_LIVE'] != null;
  final skip = lib == null
      ? 'run native/fqtorrent/build.sh host first'
      : !rt
          ? 'real torrents: set FQT_RT=1 (local) / FQT_LIVE=1 (internet)'
          : null;

  late Directory tmp;
  late Seeds seeds;
  late FakeAddon addon;
  late TorrentEngine engine;
  final client = StremioClient(timeout: const Duration(seconds: 10));
  const de = RankingPrefs(
      capabilities: DeviceCapabilities(maxHeight: 2160, hevc: true),
      preferredLanguages: ['de', 'en'],
      originalLanguage: 'en');

  setUpAll(() async {
    if (skip != null) return;
    tmp = Directory.systemTemp.createTempSync('fq-rt');
    seeds = Seeds(Directory('${tmp.path}/media')..createSync());
    await seeds.start();
    addon = FakeAddon();
    await addon.start();
    engine = TorrentEngine(FfiTorrentNative(lib));
    await engine.ensureStarted(TorrentEngineConfig(
      cacheDir: '${tmp.path}/cache',
      // UDP (DHT, trackers) is closed on the test box; web seeds only.
      noDht: !live,
      noDefaultTrackers: !live,
    ));
    AudioEvidence.instance = AudioEvidence.memory();
  });

  tearDownAll(() async {
    if (skip != null) return;
    engine.stop();
    await seeds.server.close(force: true);
    await addon.server.close(force: true);
    client.close();
    tmp.deleteSync(recursive: true);
    File('${Directory.systemTemp.path}/fq-rt-log.txt')
        .writeAsStringSync('${_log.join('\n')}\n');
  });

  /// The app's path: add-on answer -> StremioStream -> ranked candidates.
  Future<List<RankedCandidate>> fetch(String type, String id) async {
    final list = await client.streams(addon.base, type, id,
        addonName: 'Torrentio (fake)', preferLanguage: 'de');
    var i = 0;
    return rankCandidates(
        [for (final s in list) SourceCandidate.addon(s, order: i++)], de);
  }

  TorrentSession sessionFor(SourceCandidate c) =>
      TorrentSession(engine, TorrentRuntime.requestFor(c.stream!));

  test('slow ramp-up: no data for 20 s, then rising -> NOT skipped, plays',
      () async {
    // 120 s at 1.5 Mbit/s (~190 KB/s needed). The 4.7.1 probe (5-10 s,
    // >= 1.3x) would have skipped it after 10 s.
    await clip(
        '${seeds.dir.path}/Ramp.2024.GERMAN.720p.WEB/Ramp.2024.GERMAN.720p.WEB.mp4',
        seconds: 120);
    final ih = seeds.addTorrent('Ramp.2024.GERMAN.720p.WEB',
        profile: const Profile([
          (20, 0), // nothing: "Finding peers…"
          (35, 60 * 1024),
          (50, 150 * 1024),
          (0, 320 * 1024),
        ]));
    addon.streams['movie/tt9000001'] = [
      torrentio(
          name: 'Ramp.2024.GERMAN.720p.WEB',
          infoHash: ih,
          seeders: 12,
          size: 22 * mb,
          flags: '🇩🇪',
          quality: '720p',
          fileIdx: 0,
          filename: 'Ramp.2024.GERMAN.720p.WEB.mp4',
          torrentUrl: seeds.torrentUrl('Ramp.2024.GERMAN.720p.WEB')),
    ];
    final ranked = await fetch('movie', 'tt9000001');
    final c = ranked.first.candidate;
    expect(c.quality.languages, contains('de'));
    final s = sessionFor(c);
    final stages = <WarmupStage>{};
    final phases = <TorrentPhase>[];
    final sub = watch(s, 'ramp', stages: stages, phases: phases);
    final t0 = DateTime.now();
    final url = await s.start(
        preflight: const TorrentPreflight(
            runtime: Duration(seconds: 120), height: 720));
    final took = DateTime.now().difference(t0);
    say('ramp ready after ${took.inSeconds} s, median ${(s.medianRate / 1024).round()} KB/s, '
        'plan ${s.plan?.requiredSeconds.toStringAsFixed(0)} s');
    expect(phases, isNot(contains(TorrentPhase.stalled)));
    expect(stages, contains(WarmupStage.findingPeers));
    expect(stages, contains(WarmupStage.gainingSpeed));
    expect(took, greaterThan(const Duration(seconds: 20)));
    final p = await probe(url);
    say('ramp ffprobe: ${p.summary}');
    expect(p.summary, contains('h264'));
    expect(await decodes(url, seconds: 3), isTrue);
    await sub.cancel();
    await s.stop();
  }, skip: skip, timeout: const Timeout(Duration(minutes: 5)));

  test('dead swarm: 0 peers, 0 bytes -> stall only after 60 s', () async {
    await clip(
        '${seeds.dir.path}/Dead.2024.German.1080p/Dead.2024.German.1080p.mp4',
        seconds: 30);
    final ih = seeds.addTorrent('Dead.2024.German.1080p',
        profile: const Profile([(0, 0.0001)]));
    addon.streams['movie/tt9000002'] = [
      torrentio(
          name: 'Dead.2024.German.1080p.BluRay',
          infoHash: ih,
          seeders: 80,
          size: 6 * mb,
          flags: '🇩🇪',
          torrentUrl: seeds.torrentUrl('Dead.2024.German.1080p')),
    ];
    final c = (await fetch('movie', 'tt9000002')).first.candidate;
    final s = sessionFor(c);
    final sub = watch(s, 'dead');
    final t0 = DateTime.now();
    Object? err;
    try {
      await s.start(
          preflight: const TorrentPreflight(
              runtime: Duration(seconds: 30), height: 360));
    } catch (e) {
      err = e;
    }
    final took = DateTime.now().difference(t0);
    say('dead: $err after ${took.inSeconds} s');
    expect(err, isA<TorrentStallException>());
    expect(took, greaterThanOrEqualTo(const Duration(seconds: 58)));
    await sub.cancel();
    await s.stop();
  }, skip: skip, timeout: const Timeout(Duration(minutes: 4)));

  test('failsafe: sample + archive + exe only -> rejected before payload',
      () async {
    const name = 'Fake.2024.GERMAN.1080p.WEB';
    await clip('${seeds.dir.path}/$name/Sample/fake-sample.mkv', seconds: 8);
    File('${seeds.dir.path}/$name/$name.rar')
        .writeAsBytesSync(List<int>.filled(3 * mb, 7));
    File('${seeds.dir.path}/$name/Setup.exe')
        .writeAsBytesSync(List<int>.filled(300 * 1024, 1));
    final ih = seeds.addTorrent(name);
    addon.streams['movie/tt9000003'] = [
      torrentio(
          name: name,
          infoHash: ih,
          seeders: 300,
          size: 2100 * mb,
          flags: '🇩🇪',
          fileIdx: 1,
          torrentUrl: seeds.torrentUrl(name)),
    ];
    final c = (await fetch('movie', 'tt9000003')).first.candidate;
    final s = sessionFor(c);
    final before = seeds.payloadRequests.length;
    Object? err;
    try {
      await s.start(
          preflight: const TorrentPreflight(
              runtime: Duration(minutes: 100), height: 1080));
    } catch (e) {
      err = e;
    }
    say('failsafe: $err; ${s.fileVerdict?.checks.map((x) => '${x.file.path}: ${x.rejection?.name ?? 'ok'}').join(', ')}');
    expect(err, isA<TorrentRejectedException>());
    final payload = seeds.payloadRequests
        .skip(before)
        .where((r) => r.startsWith(name))
        .toList();
    say('failsafe: payload requests to the web seed: ${payload.length}');
    expect(payload, isEmpty);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 2)));

  test('season pack: the wanted episode, a wrong fileIdx hint overruled',
      () async {
    const name = 'Show.S01.GERMAN.DL.720p.WEB';
    for (final e in [1, 2, 3]) {
      await clip('${seeds.dir.path}/$name/Show.S01E0$e.GERMAN.DL.720p.WEB.mkv',
          seconds: 20 + e);
    }
    await clip('${seeds.dir.path}/$name/Sample/show.s01e02.sample.mkv',
        seconds: 5);
    final ih = seeds.addTorrent(name);
    addon.streams['series/tt9000004:1:2'] = [
      torrentio(
          name: '$name\nShow.S01E02.GERMAN.DL.720p.WEB.mkv',
          infoHash: ih,
          seeders: 40,
          size: 5 * mb,
          flags: '🇩🇪 / 🇬🇧',
          quality: '720p',
          fileIdx: 3, // the sample folder (sorted: S01E01..03, Sample)
          torrentUrl: seeds.torrentUrl(name)),
    ];
    final c = (await fetch('series', 'tt9000004:1:2')).first.candidate;
    expect(c.quality.languages, containsAll(<String>['de', 'en']));
    final s = sessionFor(c);
    final url = await s.start(
        preflight: const TorrentPreflight(
            runtime: Duration(seconds: 22),
            height: 720,
            season: 1,
            episode: 2));
    say('pack: ${s.fileVerdict}');
    expect(s.fileVerdict!.file!.path,
        endsWith('Show.S01E02.GERMAN.DL.720p.WEB.mkv'));
    expect(s.fileVerdict!.hintRejected, isTrue);
    final want =
        File('${seeds.dir.path}/$name/Show.S01E02.GERMAN.DL.720p.WEB.mkv')
            .readAsBytesSync();
    final got = await rangeGet(url);
    expect(sha1.convert(got.body), sha1.convert(want));
    final p = await probe(url);
    say('pack ffprobe: ${p.summary}');
    await s.stop();
  }, skip: skip, timeout: const Timeout(Duration(minutes: 3)));

  test('fast start on the lighter German source, then the upgrade gate opens',
      () async {
    // A: 1080p, starts slowly (0.3x for 15 s) then 2x; B: 720p, fast.
    const a = 'Up.2024.GERMAN.1080p.BluRay', b = 'Up.2024.GERMAN.720p.WEB';
    await clip('${seeds.dir.path}/$a/$a.mp4', seconds: 180, kbps: '2000k');
    await clip('${seeds.dir.path}/$b/$b.mp4', seconds: 180, kbps: '600k');
    const need = 2000 * 1000 / 8; // ~250 KB/s
    final iha = seeds.addTorrent(a,
        profile: const Profile([(15, need * .3), (0, need * 2.2)]));
    final ihb = seeds.addTorrent(b);
    addon.streams['movie/tt9000005'] = [
      torrentio(
          name: b,
          infoHash: ihb,
          seeders: 25,
          size: 13 * mb,
          flags: '🇩🇪',
          quality: '720p',
          torrentUrl: seeds.torrentUrl(b)),
      torrentio(
          name: a,
          infoHash: iha,
          seeders: 90,
          size: 43 * mb,
          flags: '🇩🇪',
          torrentUrl: seeds.torrentUrl(a)),
    ];
    final ranked = await fetch('movie', 'tt9000005');
    expect(ranked.first.candidate.quality.height, 1080);
    const runtime = Duration(seconds: 180);
    final sa = sessionFor(ranked.first.candidate);
    final subA = watch(sa, 'A 1080p');
    Object? err;
    try {
      await sa.start(
          preflight: const TorrentPreflight(
              runtime: runtime,
              height: 1080,
              fastStartAfter: Duration(seconds: 20)));
    } catch (e) {
      err = e;
    }
    say('A: $err');
    expect(err, isA<TorrentSlowStartException>());
    // The lighter one, same language, plays at once.
    final light = ranked[1].candidate;
    expect(primaryLanguageOf(light, de), 'de');
    final sb = sessionFor(light);
    final urlB = await sb.start(
        preflight: const TorrentPreflight(runtime: runtime, height: 720));
    final startedAt = DateTime.now();
    say('B playing: ${await probe(urlB).then((p) => p.summary)}');
    // A keeps downloading; the planned gate decides when to switch.
    final pick = pickUpgrade(ranked, ranked[1], de);
    expect(pick?.candidate.id, ranked.first.candidate.id);
    final gate = UpgradeGate(planned: true);
    UpgradeVerdict v = UpgradeVerdict.wait;
    Duration pos = Duration.zero;
    while (v == UpgradeVerdict.wait) {
      await Future<void>.delayed(const Duration(seconds: 2));
      pos = DateTime.now().difference(startedAt);
      final st0 = sa.status!;
      final off = byteOffsetOf(pos, runtime, st0.fileSize);
      final st = await engine.status(sa.id!, at: off);
      v = gate.feed(
          UpgradeSample(
              at: DateTime.now(),
              aheadBytes: st.aheadBytes,
              bytesPerSecond: st.downSpeed,
              fileSize: st.fileSize),
          runtime,
          position: pos);
      if (pos.inSeconds % 10 < 2) {
        say('gate at ${pos.inSeconds}s: ahead '
            '${UpgradeGate.aheadSeconds(UpgradeSample(at: DateTime.now(), aheadBytes: st.aheadBytes, bytesPerSecond: 0, fileSize: st.fileSize), runtime).toStringAsFixed(0)} s, '
            '${(st.downSpeed / 1024).round()} KB/s -> ${v.name}');
      }
      if (pos > const Duration(minutes: 3)) break;
    }
    say('upgrade gate: ${v.name} at play position ${pos.inSeconds} s');
    expect(v, UpgradeVerdict.ready);
    final urlA = sa.streamUrlNow;
    final off = byteOffsetOf(pos, runtime, sa.status!.fileSize);
    final r = await rangeGet(urlA, 'bytes=$off-${off + 262143}');
    expect(r.status, 206);
    expect(await decodes(urlA, from: pos.inSeconds, seconds: 3), isTrue);
    await subA.cancel();
    await sa.stop();
    await sb.stop();
  }, skip: skip, timeout: const Timeout(Duration(minutes: 6)));

  // ---- internet: the real Blender torrents ----
  final liveSkip = skip ?? (live ? null : 'set FQT_LIVE=1 (internet)');
  const trackers = [
    'tracker:udp://tracker.opentrackr.org:1337/announce',
    'tracker:wss://tracker.openwebtorrent.com',
    'tracker:wss://tracker.btorrent.xyz',
  ];
  final blender = <(String, String, String, int, int, Duration, String)>[
    // name claim, infohash, file, fileIdx, size, runtime, flags
    (
      'Sintel.2010.GERMAN.DL.1080p.WEB.x264', // claims German: it is not
      '08ada5a7a6183aae1e09d831df6748d566095a10',
      'Sintel.mp4', 5, 129241752, const Duration(seconds: 888), '🇩🇪 / 🇬🇧'
    ),
    (
      'Big.Buck.Bunny.2008.1080p.WEB',
      'dd8255ecdc7ca55fb0bbf81323d87062db1f6d1c',
      'Big Buck Bunny.mp4',
      1,
      276134947,
      const Duration(seconds: 596),
      '🇬🇧'
    ),
    (
      'Tears.of.Steel.2012.1080p.WEB.webm',
      '209c8226b299b308beaf2b9cd3fb49212dbd13ec',
      'Tears of Steel.webm',
      8,
      571346576,
      const Duration(seconds: 734),
      '🇬🇧'
    ),
  ];

  test('Sintel, Big Buck Bunny, Tears of Steel: add-on -> engine -> stream',
      () async {
    addon.streams['movie/tt1727587'] = [
      for (final (n, ih, f, idx, size, _, flags) in blender)
        torrentio(
            name: n,
            infoHash: ih,
            seeders: 60,
            size: size,
            flags: flags,
            fileIdx: idx,
            filename: f,
            sources: trackers,
            torrentUrl:
                'https://webtorrent.io/torrents/${f.contains('Sintel') ? 'sintel' : f.contains('Bunny') ? 'big-buck-bunny' : 'tears-of-steel'}.torrent'),
    ];
    final ranked = await fetch('movie', 'tt1727587');
    say('ranked (de, en): ${ranked.map((r) => '${r.candidate.label} ${r.candidate.quality.languages}').join(' | ')}');
    expect(ranked.first.candidate.stream!.infoHash, blender.first.$2,
        reason: 'the one claiming German first');
    for (final r in ranked) {
      final c = r.candidate;
      final b = blender.firstWhere((x) => x.$2 == c.stream!.infoHash);
      final s = sessionFor(c);
      final sub = watch(s, b.$3);
      final t0 = DateTime.now();
      final url = await s.start(
          preflight: TorrentPreflight(runtime: b.$6, height: 1080));
      final took = DateTime.now().difference(t0);
      final st = s.status!;
      say('${b.$3}: ready in ${(took.inMilliseconds / 1000).toStringAsFixed(1)} s, '
          'file #${s.fileVerdict!.index} ${s.fileVerdict!.file!.path} '
          '${(st.fileSize / mb).toStringAsFixed(1)} MB, '
          'median ${(s.medianRate / mb).toStringAsFixed(2)} MB/s, '
          'plan ${s.plan?.requiredSeconds.toStringAsFixed(0)} s '
          '(${((s.plan?.requiredBytes ?? 0) / mb).toStringAsFixed(1)} MB), '
          'median ${(s.medianRate / 1024).round()} KB/s');
      expect(s.fileVerdict!.file!.path, endsWith(b.$3));
      final first = await rangeGet(url, 'bytes=0-65535');
      expect(first.status, 206);
      final p = await probe(url);
      say('${b.$3} ffprobe: ${p.summary}');
      final seekTo = b.$6.inSeconds * 4 ~/ 10;
      final t1 = DateTime.now();
      expect(await decodes(url, from: seekTo, seconds: 5), isTrue);
      say('${b.$3}: decoded 5 s at ${seekTo}s (seek) in '
          '${DateTime.now().difference(t1).inMilliseconds} ms');
      // L1: the file's real audio tracks become the evidence.
      AudioEvidence.instance.record(audioEvidenceKey(c), p.audio);
      say('${b.$3}: evidence ${AudioEvidence.instance.ofCandidate(c)}');
      await sub.cancel();
      await s.stop();
    }
    // Sintel claimed German; its only audio track is not: re-ranked.
    final again = rankCandidates([for (final r in ranked) r.candidate], de);
    say('re-ranked with evidence: ${again.map((r) => r.candidate.label).join(' | ')}');
    final sintel = ranked
        .firstWhere((r) => r.candidate.stream!.infoHash == blender.first.$2)
        .candidate;
    expect(AudioEvidence.instance.ofCandidate(sintel), isNot(contains('de')));
    expect(candidateLanguages(sintel, 'en'), isNot(contains('de')));
  }, skip: liveSkip, timeout: const Timeout(Duration(minutes: 15)));
}
