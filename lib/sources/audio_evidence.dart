// 4.7.5 L1: the file's own audio tracks are the best language evidence.
// Release names lie or say nothing ("Film.2019.1080p.mkv" with German and
// English inside, a "GERMAN" tag on an English-only file). Once a source
// has played, the player reports its real tracks; they are kept here per
// torrent file and win over the parsed name from then on (ranking, the
// upgrade language rule and the flags in the source picker).
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'language_policy.dart';
import 'source_candidate.dart';

/// The key a candidate's evidence is kept under: the torrent file
/// (`bt:<infohash>:<fileIdx>`, the same file from any add-on), the stream
/// URL for Debrid/Usenet/direct links, or null when neither is known.
String? audioEvidenceKey(SourceCandidate c) {
  final s = c.stream;
  if (s == null) return null;
  final hash = s.infoHash?.toLowerCase();
  if (hash != null && hash.isNotEmpty) {
    return 'bt:$hash:${s.fileIdx ?? -1}';
  }
  final url = s.url;
  if (url != null && url.isNotEmpty) {
    // TorBox links rotate; the NZB/torrent behind them is the stable part
    // when the candidate keeps it.
    final stable = c.nzbUrl;
    final digest = sha256.convert(utf8.encode(stable ?? url));
    return 'stream:${digest.toString().substring(0, 16)}';
  }
  return null;
}

/// The languages [tracks] prove: the ISO codes of the playable tracks.
/// Null when they prove nothing (no track, or no track names a language;
/// "und" is not a language).
Set<String>? languagesOfTracks(List<AudioTrackInfo> tracks) {
  final out = <String>{};
  for (final t in tracks) {
    if (!t.supported) continue;
    final c = t.code;
    if (c != null && c != 'und' && c.length == 2) out.add(c);
  }
  return out.isEmpty ? null : out;
}

class AudioEvidence {
  AudioEvidence._();
  static AudioEvidence instance = AudioEvidence._();

  /// A store that never touches SharedPreferences (tests).
  @visibleForTesting
  factory AudioEvidence.memory() => AudioEvidence._().._loaded = true;

  /// A store backed by SharedPreferences, not yet loaded (tests).
  @visibleForTesting
  factory AudioEvidence.fresh() => AudioEvidence._();

  static const prefsKey = 'fqpro_audio_evidence_v1';

  /// At most this many files are kept (oldest dropped).
  static const maxFiles = 500;

  final Map<String, Set<String>> _byKey = <String, Set<String>>{};
  bool _loaded = false;
  Future<void>? _loading;

  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loading ??= () async {
      try {
        final p = await SharedPreferences.getInstance();
        final raw = p.getString(prefsKey);
        if (raw != null) {
          final m = jsonDecode(raw);
          if (m is Map) {
            for (final e in m.entries) {
              final v = e.value;
              if (v is List) {
                _byKey.putIfAbsent(
                    '${e.key}', () => v.whereType<String>().toSet());
              }
            }
          }
        }
      } catch (_) {}
      _loaded = true;
    }();
  }

  /// The proven languages of [key], or null (not played yet).
  Set<String>? of(String? key) => key == null ? null : _byKey[key];

  /// The proven languages of [c], or null.
  Set<String>? ofCandidate(SourceCandidate c) => of(audioEvidenceKey(c));

  /// Keeps what [tracks] prove for [key]; true when that changed anything.
  bool record(String? key, List<AudioTrackInfo> tracks) {
    if (key == null) return false;
    final langs = languagesOfTracks(tracks);
    if (langs == null) return false;
    final old = _byKey.remove(key);
    _byKey[key] = langs; // most recent last
    while (_byKey.length > maxFiles) {
      _byKey.remove(_byKey.keys.first);
    }
    final changed = old == null || !setEquals(old, langs);
    if (changed) {
      debugPrint('[Language] $key plays ${langs.join(',')}'
          '${old == null ? '' : ' (was ${old.join(',')})'}');
      if (_loaded) _save();
    }
    return changed;
  }

  Future<void> _save() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(
          prefsKey,
          jsonEncode(<String, Object>{
            for (final e in _byKey.entries) e.key: e.value.toList(),
          }));
    } catch (_) {}
  }

  @visibleForTesting
  void clear() => _byKey.clear();
}
