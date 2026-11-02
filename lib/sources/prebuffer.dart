import 'dart:async';

import 'package:http/http.dart' as http;

import '../torrent/torrent_runtime.dart';
import 'bitrate.dart';
import 'playback_prefs.dart';
import 'source_candidate.dart';

/// Starts loading the auto-play pick during the countdown. Direct links:
/// the first 1 MiB over a kept-alive connection (DNS, TLS and the CDN warm
/// up and the speed goes into [NetworkMeter]). Torrents: the engine adds
/// the torrent so metadata and the first pieces arrive before Play; the
/// player's session then reuses it (the engine keys torrents by hash).
class SourcePrebuffer {
  SourcePrebuffer({http.Client? client, NetworkMeter? meter})
      : _client = client ?? http.Client(),
        _meter = meter ?? NetworkMeter.instance;

  static SourcePrebuffer instance = SourcePrebuffer();

  final http.Client _client;
  final NetworkMeter _meter;
  final Set<String> _warmed = <String>{};

  /// Bytes read per warm-up.
  static const probeBytes = 1 << 20;

  bool warmed(SourceCandidate c) => _warmed.contains(c.id);

  /// Engine ids of the torrents warmed here, by candidate id.
  final Map<String, Future<String?>> _torrents = <String, Future<String?>>{};
  final Map<String, Timer> _forget = <String, Timer>{};

  /// [runtime]/[prefs]: the player's own (tests); default the app's.
  void warm(SourceCandidate c,
      {TorrentRuntime? runtime, PlaybackPrefs? prefs}) {
    if (!_warmed.add(c.id)) return;
    final s = c.stream;
    if (c.isTorrent && s != null) {
      final rt = runtime ?? TorrentRuntime.instance;
      final p = prefs ?? PlaybackPrefs.instance;
      final f = _torrents[c.id] = () async {
        if (await rt.blockedReason(p) != null) return null;
        return rt.prewarm(s, p);
      }()
          .catchError((Object _) => null);
      // Warmed again once the engine dropped it.
      _forget.remove(c.id)?.cancel();
      _forget[c.id] = Timer(TorrentRuntime.prewarmFor, () {
        _forget.remove(c.id);
        if (_torrents[c.id] == f) {
          _torrents.remove(c.id);
          _warmed.remove(c.id);
        }
      });
      return;
    }
    unawaited(_warm(c).catchError((Object _) {}));
  }

  /// 4.7.5 G: the warmed torrent of [c] leaves the engine now (the player
  /// closed before it was needed); one a session plays stays.
  Future<void> release(SourceCandidate c,
      {TorrentRuntime? runtime, PlaybackPrefs? prefs}) async {
    final f = _torrents.remove(c.id);
    _forget.remove(c.id)?.cancel();
    _warmed.remove(c.id);
    if (f == null) return;
    final id = await f;
    if (id == null) return;
    await (runtime ?? TorrentRuntime.instance)
        .dropPrewarm(id, prefs ?? PlaybackPrefs.instance);
  }

  Future<void> _warm(SourceCandidate c) async {
    final s = c.stream;
    final url = s?.url;
    if (url == null || !url.startsWith('http')) return;
    if (url.contains('.m3u8') || url.contains('.mpd')) return;
    await measure(url, headers: s!.headers);
  }

  /// Reads up to [probeBytes] of [url]; records the speed.
  Future<int> measure(String url, {Map<String, String>? headers}) async {
    final req = http.Request('GET', Uri.parse(url))
      ..headers.addAll(<String, String>{
        ...?headers,
        'Range': 'bytes=0-${probeBytes - 1}',
      });
    final sw = Stopwatch()..start();
    final res = await _client.send(req).timeout(const Duration(seconds: 8));
    var n = 0;
    final firstByte = sw.elapsed;
    await for (final chunk in res.stream.timeout(const Duration(seconds: 8))) {
      n += chunk.length;
      if (n >= probeBytes) break;
    }
    sw.stop();
    // Time to the first byte is latency, not bandwidth.
    _meter.recordDirect(n, sw.elapsed - firstByte);
    return n;
  }
}
