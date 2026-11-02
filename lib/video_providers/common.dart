class RegularVideoLinks {
  String? url;
  String? quality;
  String? server;
  bool? isM3U8;
  bool? isDash;
  Map<String, String>? headers;
  String? sizeToken;

  /// Audio languages the server names for this link ("de", "German",
  /// "Deutsch", ...), as sent; empty when it says nothing.
  List<String> audioLanguages = const <String>[];

  RegularVideoLinks({
    this.url,
    this.quality = 'unknown quality',
    this.server,
    this.isM3U8,
    this.isDash,
    this.headers,
    this.sizeToken,
    this.audioLanguages = const <String>[],
  });

  RegularVideoLinks.fromJson(Map<String, dynamic> json) {
    url = json['url'];
    server = json['server']?.toString();
    if (json.containsKey('quality')) {
      quality = json['quality'];
    } else {
      quality = 'unknown quality';
    }
    isM3U8 = json['isM3U8'];
    isDash = json['isDASH'];
    sizeToken = json['sizeToken']?.toString();
    audioLanguages = audioLanguagesFromJson(json);
    final rawHeaders = json['headers'];
    if (rawHeaders is Map) {
      headers = {
        for (final entry in rawHeaders.entries)
          if (entry.value is String)
            entry.key.toString(): entry.value as String,
      };
    }
  }
}

/// The audio languages a scraper link names: `audio`/`audioLanguages`/
/// `languages` (list or "de,en"), `lang`/`language`/`audioLang`.
List<String> audioLanguagesFromJson(Map<String, dynamic> json) {
  final out = <String>[];
  for (final k in const <String>[
    'audioLanguages',
    'audio_languages',
    'audioLangs',
    'languages',
    'audioLang',
    'audioLanguage',
    'lang',
    'language',
  ]) {
    final v = json[k];
    if (v is List) {
      for (final e in v) {
        if (e is String && e.trim().isNotEmpty) out.add(e.trim());
        if (e is Map) {
          final l = e['language'] ?? e['lang'] ?? e['code'] ?? e['label'];
          if (l is String && l.trim().isNotEmpty) out.add(l.trim());
        }
      }
    } else if (v is String && v.trim().isNotEmpty) {
      out.addAll(v.split(RegExp(r'[,/|+]')).map((e) => e.trim()).where(
            (e) => e.isNotEmpty,
          ));
    }
  }
  return out;
}

/// The normalized result returned by every in-app stream provider.
///
/// Keeping this independent of a specific provider lets the player use direct
/// sources (such as VixSrc) and scraper API sources through the same contract.
class ProviderLoadResult {
  const ProviderLoadResult({
    this.videoLinks,
    this.subtitleLinks,
    this.success = false,
    this.errorMessage,
    this.audioLanguages = const <String>[],
  });

  /// Audio languages in the stream as the provider found them (HLS
  /// `#EXT-X-MEDIA:TYPE=AUDIO` LANGUAGE/NAME, scraper tags); empty when
  /// unknown.
  final List<String> audioLanguages;
  final List<RegularVideoLinks>? videoLinks;
  final List<RegularSubtitleLinks>? subtitleLinks;
  final bool success;
  final String? errorMessage;
}

class RegularSubtitleLinks {
  String? url;
  String? language;
  Map<String, String>? headers;

  RegularSubtitleLinks({this.language, this.url, this.headers});

  RegularSubtitleLinks.fromJson(Map<String, dynamic> json) {
    url = json['url'] ?? json['file'];
    language = json['lang'] ?? json['label'];
    final rawHeaders = json['headers'];
    if (rawHeaders is Map) {
      headers = {
        for (final entry in rawHeaders.entries)
          if (entry.value is String)
            entry.key.toString(): entry.value as String,
      };
    }
  }
}

/// Dramacool/Viewasian provider

/// Dramacool/Viewasian search
class DCVASearch {
  int? currentPage;
  bool? hasNextPage;
  List<DCVASearchEntry>? results;

  DCVASearch.fromJson(Map<String, dynamic> json) {
    currentPage = json['currentPage'];
    hasNextPage = json['hasNextPage'];
    if (json['results'] != null) {
      results = [];
      json['results'].forEach((v) {
        results!.add(DCVASearchEntry.fromJson(v));
      });
    }
  }
}

class DCVASearchEntry {
  DCVASearchEntry({
    required this.id,
    required this.title,
  });

  String? id;
  String? title;

  DCVASearchEntry.fromJson(Map<String, dynamic> json) {
    id = json['id'];
    title = json['title'];
  }
}

class DCVAInfo {
  String? id;
  String? title;
  String? releaseDate;
  String? message;
  List<DCVAInfoEntries>? episodes;

  DCVAInfo.fromJson(Map<String, dynamic> json) {
    id = json['id'];
    title = json['title'];
    releaseDate = json['releaseDate'];
    if (json.containsKey('message')) {
      message = json['message'];
    }
    if (json['episodes'] != null) {
      episodes = [];
      json['episodes'].forEach((v) {
        episodes!.add(DCVAInfoEntries.fromJson(v));
      });
    }
  }
}

class DCVAInfoEntries {
  String? id;
  String? title;
  String? url;
  String? subType;
  String? episode;

  DCVAInfoEntries.fromJson(Map<String, dynamic> json) {
    id = json['id'];
    title = json['title'];
    url = json['url'];
    episode = json['episode'].toString();
    subType = json['subType'];
  }
}

class DCVAStreamSources {
  DCVAStreamSources(
      {required this.videoLinks,
      required this.videoSubtitles,
      required this.messageExists});

  List<DCVAVideoLinks>? videoLinks;
  List<DCVASubLinks>? videoSubtitles;

  bool? messageExists;

  DCVAStreamSources.fromJson(Map<String, dynamic> json) {
    if (json.containsKey('sources') && json['sources'] != null) {
      videoLinks = [];
      json['sources'].forEach((v) {
        videoLinks!.add(DCVAVideoLinks.fromJson(v));
      });
    }
    if (json.containsKey('subtitles') && json['subtitles'] != null) {
      videoSubtitles = [];
      json['subtitles'].forEach((v) {
        videoSubtitles!.add(DCVASubLinks.fromJson(v));
      });
    }
    if (json.containsKey('message')) {
      messageExists = true;
    }
  }
}

class DCVAVideoLinks extends RegularVideoLinks {
  DCVAVideoLinks.fromJson(super.json) : super.fromJson();
}

class DCVASubLinks extends RegularSubtitleLinks {
  DCVASubLinks.fromJson(super.json) : super.fromJson();
}
