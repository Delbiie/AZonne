// What the PC app does with something dropped on the window, pasted with
// Ctrl+V or passed on the command line: a video file plays in the player, a
// magnet link or a .torrent file plays through the torrent engine. Nothing
// is searched for or fetched from the web: only what the user hands over.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../local/video_types.dart';

/// With the dot (4.8.1: the full PC list, plus HLS playlists).
final Set<String> videoExtensions = <String>{
  for (final e in pcVideoExtensions) '.$e',
  '.m3u8',
};

enum IntakeKind { video, magnet }

class Intake {
  const Intake.video(this.target, this.title) : kind = IntakeKind.video;
  const Intake.magnet(this.target, this.title) : kind = IntakeKind.magnet;
  final IntakeKind kind;

  /// A file path for [IntakeKind.video], a magnet URI for [IntakeKind.magnet].
  final String target;
  final String title;

  @override
  String toString() => 'Intake($kind, $title, $target)';
}

/// A magnet URI with a BitTorrent info hash, or null.
String? magnetIn(String text) {
  final m = RegExp(r'magnet:\?[^\s"<>]+', caseSensitive: false)
      .firstMatch(text.trim());
  if (m == null) return null;
  final uri = m.group(0)!;
  return infoHashOf(uri) == null ? null : uri;
}

/// The 40-hex info hash of [magnet] (base32 hashes are converted), or null.
String? infoHashOf(String magnet) {
  final m = RegExp(r'xt=urn:btih:([A-Za-z0-9]+)', caseSensitive: false)
      .firstMatch(magnet);
  if (m == null) return null;
  final h = m.group(1)!;
  if (RegExp(r'^[0-9a-fA-F]{40}$').hasMatch(h)) return h.toLowerCase();
  if (RegExp(r'^[A-Za-z2-7]{32}$').hasMatch(h)) return _base32ToHex(h);
  return null;
}

String _base32ToHex(String s) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  var bits = 0, value = 0;
  final out = StringBuffer();
  for (final c in s.toUpperCase().split('')) {
    value = (value << 5) | alphabet.indexOf(c);
    bits += 5;
    while (bits >= 8) {
      bits -= 8;
      out.write(((value >> bits) & 0xff).toRadixString(16).padLeft(2, '0'));
    }
  }
  return out.toString();
}

/// The display name (dn=) of [magnet], or a short hash.
String magnetTitle(String magnet) {
  final m = RegExp(r'[?&]dn=([^&]+)').firstMatch(magnet);
  if (m != null) {
    try {
      return Uri.decodeQueryComponent(m.group(1)!);
    } catch (_) {}
  }
  final h = infoHashOf(magnet);
  return h == null ? 'Torrent' : 'Torrent ${h.substring(0, 8)}';
}

/// The magnet link for a .torrent file's bytes (info hash, name, trackers).
String? magnetFromTorrent(Uint8List bytes) {
  try {
    final r = _Bencode(bytes);
    final root = r.read();
    if (root is! Map<String, Object?>) return null;
    final span = r.infoSpan;
    if (span == null) return null;
    final hash = sha1.convert(bytes.sublist(span.$1, span.$2)).toString();
    final info = root['info'];
    final name = info is Map<String, Object?> && info['name'] is Uint8List
        ? utf8.decode(info['name'] as Uint8List, allowMalformed: true)
        : null;
    final trackers = <String>{
      if (root['announce'] is Uint8List)
        utf8.decode(root['announce'] as Uint8List, allowMalformed: true),
      if (root['announce-list'] is List)
        for (final tier in root['announce-list'] as List)
          if (tier is List)
            for (final t in tier)
              if (t is Uint8List) utf8.decode(t, allowMalformed: true),
    };
    final b = StringBuffer('magnet:?xt=urn:btih:$hash');
    if (name != null) b.write('&dn=${Uri.encodeQueryComponent(name)}');
    for (final t in trackers) {
      b.write('&tr=${Uri.encodeQueryComponent(t)}');
    }
    return b.toString();
  } catch (_) {
    return null;
  }
}

class _Bencode {
  _Bencode(this.b);
  final Uint8List b;
  int i = 0;
  int depth = 0;
  (int, int)? infoSpan;

  Object? read() {
    final c = b[i];
    if (c == 0x64) {
      // d...e
      i++;
      depth++;
      final m = <String, Object?>{};
      while (b[i] != 0x65) {
        final k = utf8.decode(read() as Uint8List, allowMalformed: true);
        final start = i;
        m[k] = read();
        if (depth == 1 && k == 'info') infoSpan = (start, i);
      }
      i++;
      depth--;
      return m;
    }
    if (c == 0x6c) {
      i++;
      final l = <Object?>[];
      while (b[i] != 0x65) {
        l.add(read());
      }
      i++;
      return l;
    }
    if (c == 0x69) {
      final end = b.indexOf(0x65, i);
      final v = int.parse(ascii.decode(b.sublist(i + 1, end)));
      i = end + 1;
      return v;
    }
    final colon = b.indexOf(0x3a, i);
    final len = int.parse(ascii.decode(b.sublist(i, colon)));
    final s = Uint8List.sublistView(b, colon + 1, colon + 1 + len);
    if (s.length != len) throw const FormatException('short string');
    i = colon + 1 + len;
    return s;
  }
}

/// What to do with dropped or passed [paths] (first usable one wins).
Future<Intake?> intakeFromPaths(Iterable<String> paths) async {
  for (final raw in paths) {
    final m = magnetIn(raw);
    if (m != null) return Intake.magnet(m, magnetTitle(m));
    final path = raw.startsWith('file://') ? Uri.parse(raw).toFilePath() : raw;
    final ext = p.extension(path).toLowerCase();
    if (ext == '.torrent') {
      final f = File(path);
      if (!await f.exists()) continue;
      final magnet = magnetFromTorrent(await f.readAsBytes());
      if (magnet != null) return Intake.magnet(magnet, magnetTitle(magnet));
    } else if (ext == '.magnet' || ext == '.txt') {
      final f = File(path);
      if (!await f.exists() || await f.length() > 64 * 1024) continue;
      final m2 = magnetIn(await f.readAsString());
      if (m2 != null) return Intake.magnet(m2, magnetTitle(m2));
    } else if (videoExtensions.contains(ext) && await File(path).exists()) {
      return Intake.video(path, p.basenameWithoutExtension(path));
    }
  }
  return null;
}
