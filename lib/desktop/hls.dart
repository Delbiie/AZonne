// A small HLS playlist reader for the PC downloader.
class HlsVariant {
  HlsVariant(this.uri, {this.bandwidth = 0, this.height = 0, this.audioGroup});
  final Uri uri;
  final int bandwidth;
  final int height;
  final String? audioGroup;
}

class HlsAudio {
  HlsAudio(this.uri,
      {required this.group, this.language, this.isDefault = false});
  final Uri uri;
  final String group;
  final String? language;
  final bool isDefault;
}

class HlsKey {
  const HlsKey(this.method, this.uri, this.iv);
  final String method; // NONE, AES-128, SAMPLE-AES
  final Uri? uri;
  final List<int>? iv;
}

class HlsSegment {
  HlsSegment(this.uri, this.duration, this.sequence, {this.key, this.map});
  final Uri uri;
  final double duration;
  final int sequence;
  final HlsKey? key;
  final Uri? map;
}

class HlsMaster {
  HlsMaster(this.variants, this.audio);
  final List<HlsVariant> variants;
  final List<HlsAudio> audio;

  /// The best variant up to [maxHeight] (all when null or none fit).
  HlsVariant? pick({int? maxHeight}) {
    if (variants.isEmpty) return null;
    final fit = maxHeight == null
        ? variants
        : variants
            .where((v) => v.height == 0 || v.height <= maxHeight)
            .toList();
    final list = fit.isEmpty ? variants : fit;
    list.sort((a, b) {
      final h = a.height.compareTo(b.height);
      return h != 0 ? h : a.bandwidth.compareTo(b.bandwidth);
    });
    return list.last;
  }

  /// The audio rendition for [variant], preferring [languages] in order.
  HlsAudio? audioFor(HlsVariant variant, {List<String> languages = const []}) {
    final g = variant.audioGroup;
    if (g == null) return null;
    final group = audio.where((a) => a.group == g).toList();
    if (group.isEmpty) return null;
    for (final l in languages) {
      for (final a in group) {
        if ((a.language ?? '').toLowerCase().startsWith(l.toLowerCase())) {
          return a;
        }
      }
    }
    return group.firstWhere((a) => a.isDefault, orElse: () => group.first);
  }
}

class HlsMedia {
  HlsMedia(this.segments);
  final List<HlsSegment> segments;
  bool get isFragmentedMp4 => segments.any((s) => s.map != null);
}

bool isHlsText(String body) => body.trimLeft().startsWith('#EXTM3U');
bool isMasterPlaylist(String body) => body.contains('#EXT-X-STREAM-INF');

Map<String, String> _attrs(String s) {
  final out = <String, String>{};
  final re = RegExp(r'([A-Z0-9-]+)=("([^"]*)"|[^,]*)');
  for (final m in re.allMatches(s)) {
    out[m.group(1)!] = m.group(3) ?? m.group(2)!;
  }
  return out;
}

HlsMaster parseMaster(String body, Uri base) {
  final lines = body.split(RegExp(r'\r?\n')).map((l) => l.trim()).toList();
  final variants = <HlsVariant>[];
  final audio = <HlsAudio>[];
  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    if (l.startsWith('#EXT-X-STREAM-INF:')) {
      final a = _attrs(l.substring(18));
      var j = i + 1;
      while (
          j < lines.length && (lines[j].isEmpty || lines[j].startsWith('#'))) {
        j++;
      }
      if (j >= lines.length) break;
      final res = a['RESOLUTION'];
      final h = res == null ? 0 : int.tryParse(res.split('x').last) ?? 0;
      variants.add(HlsVariant(base.resolve(lines[j]),
          bandwidth: int.tryParse(a['BANDWIDTH'] ?? '') ?? 0,
          height: h,
          audioGroup: a['AUDIO']));
      i = j;
    } else if (l.startsWith('#EXT-X-MEDIA:')) {
      final a = _attrs(l.substring(13));
      if (a['TYPE'] == 'AUDIO' && a['URI'] != null) {
        audio.add(HlsAudio(base.resolve(a['URI']!),
            group: a['GROUP-ID'] ?? '',
            language: a['LANGUAGE'],
            isDefault: a['DEFAULT'] == 'YES'));
      }
    }
  }
  return HlsMaster(variants, audio);
}

List<int> _hexIv(String hex) {
  var h = hex.toLowerCase().replaceFirst('0x', '');
  h = h.padLeft(32, '0');
  return [
    for (var i = 0; i < 32; i += 2) int.parse(h.substring(i, i + 2), radix: 16)
  ];
}

/// The IV HLS implies when a key has none: the sequence number, big endian.
List<int> sequenceIv(int seq) {
  final iv = List<int>.filled(16, 0);
  var v = seq;
  for (var i = 15; i >= 8 && v > 0; i--) {
    iv[i] = v & 0xff;
    v >>= 8;
  }
  return iv;
}

HlsMedia parseMedia(String body, Uri base) {
  final lines = body.split(RegExp(r'\r?\n')).map((l) => l.trim()).toList();
  final segs = <HlsSegment>[];
  var seq = 0;
  double dur = 0;
  HlsKey? key;
  Uri? map;
  for (final l in lines) {
    if (l.isEmpty) continue;
    if (l.startsWith('#EXT-X-MEDIA-SEQUENCE:')) {
      seq = int.tryParse(l.substring(22)) ?? 0;
    } else if (l.startsWith('#EXTINF:')) {
      dur = double.tryParse(l.substring(8).split(',').first) ?? 0;
    } else if (l.startsWith('#EXT-X-KEY:')) {
      final a = _attrs(l.substring(11));
      final m = a['METHOD'] ?? 'NONE';
      key = m == 'NONE'
          ? null
          : HlsKey(m, a['URI'] == null ? null : base.resolve(a['URI']!),
              a['IV'] == null ? null : _hexIv(a['IV']!));
    } else if (l.startsWith('#EXT-X-MAP:')) {
      final a = _attrs(l.substring(11));
      if (a['URI'] != null) map = base.resolve(a['URI']!);
    } else if (!l.startsWith('#')) {
      segs.add(HlsSegment(base.resolve(l), dur, seq, key: key, map: map));
      seq++;
      dur = 0;
    }
  }
  return HlsMedia(segs);
}
