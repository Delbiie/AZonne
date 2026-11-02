// The quality parser against real /stream answers fetched live from
// Torrentio, Comet, TorrentsDB, Peerflix and Hydra Torrents on 2026-10-17
// (test/fixtures/sources/live_streams.json; refreshed by the live-tagged
// stream_quality_live_test.dart). Each add-on also states some facts in
// its own structured way (Torrentio's name line and bingeGroup, Comet's
// "📹 hevc • DV" line and videoSize, Peerflix's quality/seed/sizebytes
// fields); the parser has to read the same facts from the free text.
import 'dart:convert';
import 'dart:io';

import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/stream_quality.dart';
import 'package:flutter_test/flutter_test.dart';

class Row {
  Row(this.addon, this.id, this.json)
      : stream = StremioStream.fromJson(json, addonName: addon);
  final String addon;
  final String id;
  final Map<String, dynamic> json;
  final StremioStream stream;
}

List<Row> loadRows() {
  final raw = jsonDecode(
          File('test/fixtures/sources/live_streams.json').readAsStringSync())
      as Map<String, dynamic>;
  final rows = <Row>[];
  (raw['addons'] as Map<String, dynamic>).forEach((addon, per) {
    (per as Map<String, dynamic>).forEach((id, list) {
      for (final s in list as List) {
        rows.add(Row(addon, id, Map<String, dynamic>.from(s as Map)));
      }
    });
  });
  return rows;
}

StreamQuality full(StremioStream s) => parseStreamQuality(
      name: s.name,
      title: s.title,
      description: s.description,
      fileName: s.fileName,
      bingeGroup: s.bingeGroup,
      videoSize: s.videoSize,
      seeders: s.seeders,
      language: s.language,
      addonName: s.addonName,
    );

/// Only the free text: the release name and filename, none of the add-on's
/// structured hints.
StreamQuality textOnly(StremioStream s) => parseStreamQuality(
      title: s.title,
      description: s.description,
      fileName: s.fileName,
    );

final _resWord = RegExp(r'^(4k|2160p|1440p|1080p|720p|576p|480p|360p|240p)$',
    caseSensitive: false);

int? heightOracle(Row r) {
  String? token;
  switch (r.addon) {
    case 'Torrentio':
    case 'TorrentsDB':
      final lines = (r.stream.name ?? '').split('\n');
      if (lines.length > 1) token = lines[1].split(RegExp(r'\s')).first;
    case 'Comet':
      token = (r.stream.name ?? '').split(' ').last;
    case 'Peerflix':
      token = r.json['quality']?.toString();
    case 'Hydra Torrents':
      final m = RegExp(r'(2160p|1080p|720p|480p|4k)', caseSensitive: false)
          .firstMatch(r.stream.bingeGroup ?? '');
      token = m?.group(1);
  }
  if (token == null || !_resWord.hasMatch(token)) return null;
  final t = token.toLowerCase();
  return t == '4k' ? 2160 : int.parse(t.substring(0, t.length - 1));
}

void main() {
  final rows = loadRows();

  test('the fixture is real and large', () {
    expect(rows.length, greaterThan(1000));
    final addons = rows.map((r) => r.addon).toSet();
    expect(addons, containsAll(<String>['Torrentio', 'Comet', 'TorrentsDB', 'Peerflix', 'Hydra Torrents']));
  });

  test('resolution matches what each add-on states', () {
    var checked = 0, agree = 0, textChecked = 0, textAgree = 0;
    final misses = <String>[];
    for (final r in rows) {
      final want = heightOracle(r);
      if (want == null) continue;
      checked++;
      if (full(r.stream).height == want) {
        agree++;
      } else {
        misses.add('FULL ${r.addon}: want $want got ${full(r.stream).height} :: ${r.stream.name} | ${r.stream.title ?? r.stream.description} | ${r.stream.fileName}');
      }
      final t = textOnly(r.stream).height;
      if (t != null) {
        textChecked++;
        if (t == want) {
          textAgree++;
        } else {
          misses.add('TEXT ${r.addon}: want $want got $t :: ${(r.stream.title ?? r.stream.description)?.split('\n').first} | ${r.stream.fileName}');
        }
      }
    }
    printOnFailure(misses.take(60).join('\n'));
    // ignore: avoid_print
    print('resolution: full $agree/$checked, text-only $textAgree/$textChecked');
    expect(checked, greaterThan(700));
    expect(agree / checked, greaterThanOrEqualTo(.995));
    // Release names sometimes disagree with the add-on's own verdict (an
    // upscaled "4K" tag on a 1080p file); allow a little.
    expect(textAgree / textChecked, greaterThanOrEqualTo(.97));
  });

  test('HDR and Dolby Vision match Torrentio and Comet tags', () {
    var checked = 0, agree = 0;
    final misses = <String>[];
    for (final r in rows) {
      Set<String>? tags;
      if (r.addon == 'Torrentio') {
        final lines = (r.stream.name ?? '').split('\n');
        if (lines.length > 1) tags = lines[1].split(RegExp(r'[ |]+')).toSet();
      } else if (r.addon == 'Comet') {
        final line = (r.stream.description ?? '')
            .split('\n')
            .firstWhere((l) => l.startsWith('📹'), orElse: () => '');
        if (line.isNotEmpty) tags = line.split(RegExp(r'[ •|]+')).toSet();
      }
      if (tags == null) continue;
      final q = textOnly(r.stream);
      final wantDv = tags.contains('DV');
      final wantHdr = tags.contains('HDR') || tags.contains('HDR10+') || tags.contains('HDR10');
      final wantPlus = tags.contains('HDR10+');
      checked++;
      if (q.dolbyVision == wantDv && q.anyHdr == (wantHdr || wantDv) && (!wantPlus || q.hdr10Plus)) {
        agree++;
      } else {
        misses.add('${r.addon} tags=$tags dv=${q.dolbyVision} hdr=${q.hdr} plus=${q.hdr10Plus} :: ${(r.stream.title ?? r.stream.description)?.split('\n').first} | ${r.stream.fileName}');
      }
    }
    printOnFailure(misses.take(40).join('\n'));
    // ignore: avoid_print
    print('hdr/dv: $agree/$checked');
    expect(checked, greaterThan(300));
    expect(agree / checked, greaterThanOrEqualTo(.97));
  });

  test('codec matches Comet and Torrentio tags', () {
    var checked = 0, agree = 0;
    final misses = <String>[];
    VideoCodec? tagCodec(String text) {
      final t = text.toLowerCase();
      if (RegExp(r'\b(hevc|h265|x265)\b').hasMatch(t)) return VideoCodec.hevc;
      if (RegExp(r'\b(avc|h264|x264)\b').hasMatch(t)) return VideoCodec.avc;
      if (RegExp(r'\bav1\b').hasMatch(t)) return VideoCodec.av1;
      if (RegExp(r'\bxvid\b').hasMatch(t)) return VideoCodec.xvid;
      return null;
    }

    for (final r in rows) {
      VideoCodec? want;
      if (r.addon == 'Comet') {
        final line = (r.stream.description ?? '')
            .split('\n')
            .firstWhere((l) => l.startsWith('📹'), orElse: () => '');
        want = tagCodec(line.split('|').first);
      } else if (r.addon == 'Torrentio') {
        want = tagCodec((r.stream.bingeGroup ?? '').replaceAll('|', ' '));
      }
      if (want == null) continue;
      checked++;
      final got = textOnly(r.stream).codec;
      if (got == want) {
        agree++;
      } else {
        misses.add('${r.addon} want $want got $got :: ${(r.stream.title ?? r.stream.description)?.split('\n').first} | ${r.stream.fileName}');
      }
    }
    printOnFailure(misses.take(40).join('\n'));
    // ignore: avoid_print
    print('codec: $agree/$checked');
    expect(checked, greaterThan(200));
    expect(agree / checked, greaterThanOrEqualTo(.95));
  });

  test('release source matches Torrentio and Comet tags', () {
    var checked = 0, agree = 0;
    final misses = <String>[];
    ReleaseSource? fromTag(String t) {
      final s = t.toLowerCase();
      if (s.contains('remux')) return ReleaseSource.remux;
      if (s.contains('bluray') || s.contains('bdrip') || s.contains('brrip')) {
        return ReleaseSource.bluray;
      }
      if (s.contains('web-dl') || s == 'web') return ReleaseSource.webdl;
      if (s.contains('webrip')) return ReleaseSource.webrip;
      if (s.contains('hdtv')) return ReleaseSource.tv;
      if (s.contains('dvdrip') || s == 'dvd') return ReleaseSource.dvd;
      if (s == 'cam') return ReleaseSource.cam;
      if (s == 'telesync' || s == 'ts' || s == 'tc') return ReleaseSource.telesync;
      if (s == 'scr' || s == 'screener') return ReleaseSource.screener;
      return null;
    }

    for (final r in rows) {
      ReleaseSource? want;
      if (r.addon == 'Torrentio') {
        final parts = (r.stream.bingeGroup ?? '').split('|');
        if (parts.length > 2) want = fromTag(parts[2]);
        // "torrentio|BDRip|xvid": the quality slot holds the source.
        if (want == null && parts.length > 1) want = fromTag(parts[1]);
      } else if (r.addon == 'Comet') {
        final line = (r.stream.description ?? '')
            .split('\n')
            .firstWhere((l) => l.startsWith('⭐'), orElse: () => '');
        if (line.isNotEmpty) {
          want = fromTag(line.substring(1).split('|').first.trim());
        }
      }
      if (want == null) continue;
      checked++;
      final got = textOnly(r.stream).source;
      if (got == want) {
        agree++;
      } else {
        misses.add('${r.addon} want $want got $got :: ${(r.stream.title ?? r.stream.description)?.split('\n').first} | ${r.stream.fileName} | ${r.stream.bingeGroup}');
      }
    }
    printOnFailure(misses.take(60).join('\n'));
    // ignore: avoid_print
    print('source: $agree/$checked');
    expect(checked, greaterThan(300));
    expect(agree / checked, greaterThanOrEqualTo(.93));
  });

  test('size in the text matches videoSize / sizebytes', () {
    var checked = 0, agree = 0;
    final misses = <String>[];
    for (final r in rows) {
      final want = r.stream.videoSize;
      if (want == null || want < 1 << 20) continue;
      final got = textOnly(r.stream).sizeBytes;
      if (got == null) continue;
      checked++;
      if ((got - want).abs() / want < .03) {
        agree++;
      } else {
        misses.add('${r.addon} want $want got $got :: ${r.stream.title ?? r.stream.description}');
      }
    }
    printOnFailure(misses.take(30).join('\n'));
    // ignore: avoid_print
    print('size: $agree/$checked');
    expect(checked, greaterThan(200));
    expect(agree / checked, greaterThanOrEqualTo(.98));
  });

  test('seeders in the text match Peerflix seed field', () {
    var checked = 0, agree = 0;
    for (final r in rows.where((r) => r.addon == 'Peerflix')) {
      final want = r.stream.seeders;
      if (want == null) continue;
      checked++;
      if (textOnly(r.stream).seeders == want) agree++;
    }
    expect(checked, greaterThan(50));
    expect(agree, checked);
    // And Torrentio/TorrentsDB/Hydra rows all carry 👤 counts.
    for (final r in rows.where((r) => r.addon == 'Torrentio')) {
      expect(full(r.stream).seeders, isNotNull, reason: r.stream.title);
    }
  });

  test('Torrentio flag lines become languages', () {
    var checked = 0;
    for (final r in rows.where((r) => r.addon == 'Torrentio')) {
      final title = r.stream.title ?? '';
      if (!title.contains('🇬🇧') && !title.contains('🇮🇹')) continue;
      checked++;
      final q = full(r.stream);
      // 4.5.1: a row of more than 6 flags lists subtitles, not audio.
      final flags = RegExp('[\u{1F1E6}-\u{1F1FF}]{2}', unicode: true)
          .allMatches(title)
          .map((m) => m.group(0))
          .toSet()
          .length;
      if (flags > 6) {
        if (!RegExp('german|deutsch|GER', caseSensitive: false)
            .hasMatch(title.split('\n').first)) {
          expect(q.languages, isNot(contains('de')), reason: title);
        }
        continue;
      }
      if (title.contains('🇬🇧')) expect(q.languages, contains('en'));
      if (title.contains('🇮🇹')) expect(q.languages, contains('it'));
    }
    expect(checked, greaterThan(50));
  });

  test('placeholders are recognised', () {
    final rows2 = rows.where((r) => r.addon == 'Jackettio');
    for (final r in rows2) {
      expect(full(r.stream).isPlaceholder, isTrue, reason: r.stream.title);
    }
    // No real stream is mistaken for one.
    final real = rows.where((r) => r.addon != 'Jackettio' && r.stream.infoHash != null);
    expect(real.where((r) => full(r.stream).isPlaceholder), isEmpty);
  });
}
