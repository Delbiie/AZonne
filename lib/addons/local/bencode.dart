import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// What a .torrent file says, enough to stream one file of it.
class TorrentInfo {
  const TorrentInfo(this.infoHash, this.name, this.files, this.trackers);
  final String infoHash;
  final String name;

  /// (index, path, length), in torrent order (Stremio's fileIdx).
  final List<(int, String, int)> files;
  final List<String> trackers;

  /// The largest video file, or null.
  (int, String, int)? get mainVideo {
    final v = files
        .where((f) => RegExp(r'\.(mp4|mkv|webm|avi|mov|m4v|ogv|mpe?g)$',
                caseSensitive: false)
            .hasMatch(f.$2))
        .toList()
      ..sort((a, b) => b.$3.compareTo(a.$3));
    return v.isEmpty ? null : v.first;
  }
}

class _Bdec {
  _Bdec(this.b);
  final Uint8List b;
  int i = 0;
  int infoStart = -1, infoEnd = -1;

  Object? value([int depth = 0]) {
    final c = b[i];
    if (c == 0x69) {
      // i…e
      final e = b.indexOf(0x65, i);
      final v = int.parse(ascii.decode(b.sublist(i + 1, e)));
      i = e + 1;
      return v;
    }
    if (c == 0x6c) {
      i++;
      final out = <Object?>[];
      while (b[i] != 0x65) {
        out.add(value(depth + 1));
      }
      i++;
      return out;
    }
    if (c == 0x64) {
      i++;
      final out = <String, Object?>{};
      while (b[i] != 0x65) {
        final k =
            utf8.decode(value(depth + 1) as List<int>, allowMalformed: true);
        final start = i;
        out[k] = value(depth + 1);
        if (depth == 0 && k == 'info') {
          infoStart = start;
          infoEnd = i;
        }
      }
      i++;
      return out;
    }
    final colon = b.indexOf(0x3a, i);
    final n = int.parse(ascii.decode(b.sublist(i, colon)));
    final s = b.sublist(colon + 1, colon + 1 + n);
    i = colon + 1 + n;
    return s;
  }
}

String _s(Object? v) =>
    v is List<int> ? utf8.decode(v, allowMalformed: true) : '${v ?? ''}';

/// Parses a .torrent; the info-hash is the SHA-1 of the bencoded info dict.
TorrentInfo parseTorrent(List<int> bytes) {
  final d = _Bdec(Uint8List.fromList(bytes));
  final root = d.value() as Map<String, Object?>;
  if (d.infoStart < 0) throw const FormatException('no info dict');
  final hash = sha1.convert(d.b.sublist(d.infoStart, d.infoEnd)).toString();
  final info = root['info'] as Map<String, Object?>;
  final name = _s(info['name']);
  final files = <(int, String, int)>[];
  final list = info['files'];
  if (list is List) {
    for (var k = 0; k < list.length; k++) {
      final f = list[k] as Map<String, Object?>;
      final path = (f['path'] as List).map(_s).join('/');
      files.add((k, path, f['length'] as int));
    }
  } else {
    files.add((0, name, info['length'] as int? ?? 0));
  }
  final trackers = <String>{
    if (root['announce'] != null) _s(root['announce']),
    for (final tier in (root['announce-list'] as List? ?? const <Object?>[]))
      for (final t in (tier as List)) _s(t),
  }.where((t) => t.isNotEmpty).toList();
  return TorrentInfo(hash, name, files, trackers);
}
