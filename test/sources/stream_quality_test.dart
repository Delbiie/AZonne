import 'package:flixquest/sources/stream_quality.dart';
import 'package:flutter_test/flutter_test.dart';

StreamQuality q(String name, [String? title, String? file]) =>
    parseStreamQuality(name: name, title: title, fileName: file);

void main() {
  group('resolution', () {
    final cases = <String, int?>{
      'Inception.2010.2160p.UHD.BluRay.x265': 2160,
      'Movie 4K HDR': 2160,
      'Show.S01E01.1080p.WEB-DL': 1080,
      'Film [1080i] HDTV': 1080,
      'Film FHD': 1080,
      'Film.1920x1080.x264': 1080,
      'Film 720p WEBRip': 720,
      'Film.576p.PAL': 576,
      'Film.DVDRip.XviD': 480,
      'Film 480p': 480,
      'Film 360p': 360,
      'Film 1440p': 1440,
      'Just a name': null,
      'Film.2010.10bit': null,
      'Film 1080 web': 1080,
    };
    cases.forEach((text, want) {
      test(text, () => expect(q('', text).height, want));
    });
    test('the name line wins over the text', () {
      expect(q('Torrentio\n720p', 'Film 2160p upscale').height, 720);
    });
    test('the add-on name is not read as a tag', () {
      expect(
          parseStreamQuality(name: 'HD Hub 4K', addonName: 'HD Hub 4K', title: 'Film 720p')
              .height,
          720);
    });
  });

  group('HDR / DV', () {
    test('HDR10+ and DV', () {
      final r = q('', 'Film 2160p DV HDR10+ HEVC');
      expect(r.dolbyVision, isTrue);
      expect(r.hdr10Plus, isTrue);
      expect(r.hdr, isTrue);
    });
    test('DoVi and Dolby Vision spellings', () {
      expect(q('', 'Film.DoVi.2160p').dolbyVision, isTrue);
      expect(q('', 'Film Dolby Vision 2160p').dolbyVision, isTrue);
      expect(q('', 'Film DolbyVision').dolbyVision, isTrue);
    });
    test('SDR', () {
      final r = q('', 'Film 1080p BluRay x264');
      expect(r.anyHdr, isFalse);
      expect(r.tenBit, isFalse);
    });
    test('words containing dv are not DV', () {
      expect(q('', 'Adventure.Time.DVDRip').dolbyVision, isFalse);
      expect(q('', 'DVD5 film').dolbyVision, isFalse);
    });
  });

  group('codec', () {
    final cases = <String, VideoCodec>{
      'x265': VideoCodec.hevc,
      'H.265': VideoCodec.hevc,
      'HEVC 10bit': VideoCodec.hevc,
      'h264': VideoCodec.avc,
      'x264': VideoCodec.avc,
      'AVC': VideoCodec.avc,
      'AV1': VideoCodec.av1,
      'VP9': VideoCodec.vp9,
      'XviD': VideoCodec.xvid,
      'DivX': VideoCodec.xvid,
      'nothing': VideoCodec.unknown,
    };
    cases.forEach((text, want) {
      test(text, () => expect(q('', 'Film 1080p $text').codec, want));
    });
  });

  group('release source', () {
    final cases = <String, ReleaseSource>{
      'Film.2023.HDCAM.x264': ReleaseSource.cam,
      'Film 2023 CAMRip': ReleaseSource.cam,
      'Film 2023 CAM': ReleaseSource.cam,
      'Film.2023.HDTS.x264': ReleaseSource.telesync,
      'Film 2023 TS': ReleaseSource.telesync,
      'Film.2023.TELESYNC': ReleaseSource.telesync,
      'Film.2023.HDTC': ReleaseSource.telesync,
      'Film.2023.DVDSCR': ReleaseSource.screener,
      'Film.2023.1080p.WEB-DL.DDP5.1': ReleaseSource.webdl,
      'Film.2023.1080p.AMZN.WEB-DL': ReleaseSource.webdl,
      'Film.2023.1080p.WEBRip.x264': ReleaseSource.webrip,
      'Film 2023 1080p WEB': ReleaseSource.webdl,
      'Film.2023.1080p.BluRay.x264': ReleaseSource.bluray,
      'Film.2023.1080p.BRRip': ReleaseSource.bluray,
      'Film.2023.BDRip': ReleaseSource.bluray,
      'Film.2023.2160p.UHD.BluRay.REMUX': ReleaseSource.remux,
      'Film [BDRemux 1080p]': ReleaseSource.remux,
      'Show.S01E01.720p.HDTV.x264': ReleaseSource.tv,
      'Film.1999.DVDRip.XviD': ReleaseSource.dvd,
      'Film 1999': ReleaseSource.unknown,
    };
    cases.forEach((text, want) {
      test(text, () => expect(q('', text).source, want));
    });
    test('a .ts file extension is not telesync', () {
      expect(parseStreamQuality(fileName: 'Film.2020.1080p.BluRay.ts').source,
          ReleaseSource.bluray);
      expect(parseStreamQuality(fileName: 'recording.ts').source,
          ReleaseSource.unknown);
    });
    test('"Mad Max" is not a streaming-service tag', () {
      expect(q('', 'Mad.Max.Fury.Road.2015.1080p.BluRay').source,
          ReleaseSource.bluray);
      expect(q('', 'Mad Max 1979').source, ReleaseSource.unknown);
    });
    test('CAM and TS are theatrical', () {
      expect(ReleaseSource.cam.isTheatrical, isTrue);
      expect(ReleaseSource.telesync.isTheatrical, isTrue);
      expect(ReleaseSource.webdl.isTheatrical, isFalse);
    });
  });

  group('size', () {
    const gib = 1024 * 1024 * 1024;
    test('Torrentio 💾', () {
      expect(q('', 'Film\n👤 12 💾 8.91 GB ⚙️ 1337x').sizeBytes, (8.91 * gib).round());
    });
    test('comma decimal and MB', () {
      expect(q('', 'Film 1,4 GB').sizeBytes, (1.4 * gib).round());
      expect(q('', 'Film 700 MB').sizeBytes, 700 * 1024 * 1024);
      expect(q('', 'Film 66.25 GiB').sizeBytes, (66.25 * gib).round());
      expect(q('', 'Film 1.2 TB').sizeBytes, (1.2 * gib * 1024).round());
    });
    test('videoSize wins', () {
      expect(parseStreamQuality(title: 'Film 2 GB', videoSize: 123456789).sizeBytes,
          123456789);
    });
    test('"2,91Gb" in a filename is not read as the size of the stream text', () {
      expect(parseStreamQuality(title: 'Film', fileName: 'Film.2,91Gb.avi').sizeBytes,
          isNull);
    });
  });

  group('seeders', () {
    final cases = <String, int?>{
      '👤 293 💾 8.91 GB': 293,
      '👥 118 seeders': 118,
      'Seeders: 45': 45,
      'Seeds 7': 7,
      '1,204 seeders': 1204,
      '🌱 12': 12,
      'S: 9 L: 2': 9,
      '👤 1.2k': 1200,
      'no count': null,
    };
    cases.forEach((text, want) {
      test(text, () => expect(q('', 'Film 1080p\n$text').seeders, want));
    });
    test('field wins', () {
      expect(parseStreamQuality(title: '👤 3', seeders: 40).seeders, 40);
    });
  });

  group('debrid', () {
    test('Torrentio cached: [RD+]', () {
      final r = q('[RD+] Torrentio\n1080p', 'Film.1080p.WEB-DL\n👤 50 💾 2 GB');
      expect(r.debrid, DebridCache.cached);
      expect(r.debridService, 'RD');
    });
    test('Torrentio not cached: [RD download]', () {
      final r = q('[RD download] Torrentio\n4k', 'Film.2160p');
      expect(r.debrid, DebridCache.uncached);
    });
    test('Comet / MediaFusion style ⚡ and ⏳', () {
      expect(q('[TB⚡] Comet 1080p').debrid, DebridCache.cached);
      expect(q('[RD⚡] MediaFusion 4K').debrid, DebridCache.cached);
      expect(q('[AD⏳] Comet 1080p').debrid, DebridCache.uncached);
      expect(q('⚡ Instant 1080p').debrid, DebridCache.cached);
      expect(q('⏳ 1080p').debrid, DebridCache.uncached);
    });
    test('AIOStreams "Real-Debrid cached" wording', () {
      final r = q('AIOStreams 1080p', 'Real-Debrid ✅ cached\nFilm 1080p');
      expect(r.debrid, DebridCache.cached);
    });
    test('plain torrent has no debrid', () {
      expect(q('Torrentio\n1080p', 'Film 1080p\n👤 5').debrid, DebridCache.none);
    });
  });

  group('languages', () {
    test('flags', () {
      expect(q('', 'Film\n🇬🇧 / 🇮🇹 / 🇪🇸').languages, <String>{'en', 'it', 'es'});
    });
    test('words and codes', () {
      expect(q('', 'Film.2020.iTALiAN.1080p').languages, contains('it'));
      expect(q('', 'Film 2020 ITA ENG 1080p').languages, containsAll(<String>['it', 'en']));
      expect(q('', 'Film.2020.FRENCH.1080p').languages, contains('fr'));
      expect(q('', 'Film [ES-EN] 4K').languages, containsAll(<String>['es', 'en']));
      expect(q('', 'Film EN/ITA/FR/ES/DE OPUS').languages,
          containsAll(<String>['en', 'it', 'fr', 'es', 'de']));
    });
    test('names in titles are not languages', () {
      expect(q('', 'Ben-Hur 1959 1080p BluRay').languages, isEmpty);
      expect(q('', 'Per un pugno di dollari').languages, isEmpty);
      expect(q('', 'Mal 2020').languages, isEmpty);
    });
    test('a language field counts', () {
      expect(parseStreamQuality(title: 'Film', language: 'es-MX').languages, <String>{'es'});
    });
    test('multi audio', () {
      expect(q('', 'Film MULTi 1080p').multiAudio, isTrue);
      expect(q('', 'Film Dual Audio').multiAudio, isTrue);
    });
  });

  group('other', () {
    test('3D', () => expect(q('', 'Film 3D SBS 1080p').threeD, isTrue));
    test('audio', () {
      expect(q('', 'Film TrueHD Atmos 7.1').audio, 'Atmos');
      expect(q('', 'Film DTS-HD MA 5.1').audio, 'DTS-HD');
      expect(q('', 'Film DDP5.1').audio, 'DD+');
      expect(q('', 'Film AAC').audio, 'AAC');
    });
    test('placeholder rows', () {
      expect(q('Jackettio', 'ℹ Kindly configure this addon to access streams.').isPlaceholder, isTrue);
      expect(q('MediaFusion', 'Invalid API key').isPlaceholder, isTrue);
      expect(q('Torrentio\n1080p', 'Error 2020 1080p BluRay').isPlaceholder, isFalse);
    });
    test('summary', () {
      expect(q('', 'Film 2160p DV HDR10+ HEVC REMUX 25.2 GB').summary(),
          '4K · DV · HDR10+ · HEVC · REMUX · 25.2 GB');
    });
    test('heightFromLabel', () {
      expect(heightFromLabel('1080p'), 1080);
      expect(heightFromLabel('720'), 720);
      expect(heightFromLabel('4K'), 2160);
      expect(heightFromLabel('auto'), isNull);
      expect(heightFromLabel(null), isNull);
    });
  });
}
