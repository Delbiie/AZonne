// The Android player's language rules on libmpv tracks:
//  - audio: the viewer's pick for this title, else the app language, else
//    English, else the stream's default (pickAudioTrack, shared code);
//  - subtitles: off unless the audio is neither English nor German, then
//    German, else English (decideSubtitles, shared code), from embedded
//    tracks, the source's and add-ons' subtitles, else OpenSubtitles.
import 'package:media_kit/media_kit.dart';

import '../../sources/audio_choice.dart';
import '../../sources/audio_evidence.dart';
import '../../sources/language_policy.dart';

/// A subtitle the player can load: a link, a local file or text.
class DesktopSubtitle {
  const DesktopSubtitle({
    required this.name,
    this.uri,
    this.content,
    this.language,
    this.origin = SubtitleOrigin.provider,
    this.headers = const <String, String>{},
  });
  final String name;
  final String? uri;
  final String? content;
  final String? language;
  final SubtitleOrigin origin;
  final Map<String, String> headers;

  String? get code =>
      normalizeLanguage(language) ??
      normalizeLanguage(name.split(' · ').first.split(' - ').first.trim());

  bool get forced =>
      RegExp(r'forced|erzwungen', caseSensitive: false).hasMatch(name);
  bool get hearingImpaired =>
      RegExp(r'\(HI\)|\bSDH\b|hearing', caseSensitive: false).hasMatch(name);

  SubtitleTrack toTrack() => content != null
      ? SubtitleTrack.data(content!, title: name, language: code)
      : SubtitleTrack.uri(uri!, title: name, language: code);
}

/// Real tracks only (not mpv's "auto"/"no").
List<AudioTrack> realAudio(Tracks t) =>
    t.audio.where((a) => a.id != 'auto' && a.id != 'no').toList();
List<SubtitleTrack> realSubtitles(Tracks t) =>
    t.subtitle.where((s) => s.id != 'auto' && s.id != 'no').toList();

AudioTrackInfo audioInfo(AudioTrack t) => AudioTrackInfo(
      language: t.language,
      label: t.title,
      isDefault: t.isDefault ?? false,
    );

/// What the rules decide for one state of the tracks.
class DesktopLanguagePlan {
  const DesktopLanguagePlan({
    this.audio,
    required this.audioLanguage,
    required this.decision,
    this.subtitle,
  });

  /// The audio track to select (null: keep).
  final AudioTrack? audio;
  final String? audioLanguage;
  final SubtitleDecision decision;

  /// An embedded track or one of the external subtitles; null with
  /// [decision] off means subtitles off.
  final Object? subtitle;
}

class DesktopLanguagePolicy {
  DesktopLanguagePolicy({
    required this.appLanguage,
    this.hints = const StreamLanguageHints(),
    this.titleKey,
    AudioChoiceStore? choices,
  }) : choices = choices ?? AudioChoiceStore.instance;

  final String appLanguage;
  final StreamLanguageHints hints;
  final String? titleKey;
  final AudioChoiceStore choices;

  bool userChoseAudio = false;
  bool userChoseSubtitle = false;

  /// mpv's alang, set before the stream opens.
  List<String> get audioOrder =>
      audioLanguageOrder(appLanguage, remembered: choices.remembered(titleKey));

  /// The plan for [tracks] (current selection [current]) and the
  /// [external] subtitles on offer.
  DesktopLanguagePlan plan(
    Tracks tracks,
    Track current,
    List<DesktopSubtitle> external,
  ) {
    final audio = realAudio(tracks);
    final infos = audio.map(audioInfo).toList();
    AudioEvidence.instance.record(hints.evidenceKey, infos);
    var selected = audio.indexWhere((a) => a.id == current.audio.id);
    AudioTrack? pickTrack;
    if (!userChoseAudio && audio.isNotEmpty) {
      final pick = pickAudioTrack(
        infos,
        appLanguage,
        remembered: choices.remembered(titleKey),
      );
      if (pick != null && pick != selected) {
        pickTrack = audio[pick];
        selected = pick;
      }
    }
    final lang = detectAudioLanguage(
      tracks: infos,
      selectedTrack: selected < 0 ? null : selected,
      hints: hints,
      appLanguage: appLanguage,
    );
    final embedded = realSubtitles(tracks)
        // External ones mpv lists again after loading them.
        .where((s) => !external.any((e) => e.name == s.title))
        .toList();
    final offers = <SubtitleOffer>[
      for (var i = 0; i < embedded.length; i++)
        SubtitleOffer(
          language: embedded[i].language ?? embedded[i].title,
          origin: SubtitleOrigin.embedded,
          id: 'e$i',
          forced: RegExp(
            'forced',
            caseSensitive: false,
          ).hasMatch(embedded[i].title ?? ''),
        ),
      for (var i = 0; i < external.length; i++)
        SubtitleOffer(
          language: external[i].code,
          origin: external[i].origin,
          id: 'x$i',
          forced: external[i].forced,
          hearingImpaired: external[i].hearingImpaired,
        ),
    ];
    final decision = decideSubtitles(
      audioLanguage: lang,
      appLanguage: appLanguage,
      offers: offers,
    );
    Object? sub;
    final id = decision.pick?.id as String?;
    if (id != null) {
      final i = int.parse(id.substring(1));
      sub = id.startsWith('e') ? embedded[i] : external[i];
    }
    return DesktopLanguagePlan(
      audio: pickTrack,
      audioLanguage: lang,
      decision: decision,
      subtitle: sub,
    );
  }

  /// The viewer picked [track]: remembered for the title, and subtitles
  /// follow unless chosen by hand.
  Future<void> userPickedAudio(AudioTrack track) async {
    userChoseAudio = true;
    await choices.remember(
      titleKey,
      normalizeLanguage(track.language) ?? normalizeLanguage(track.title),
    );
  }
}

/// " · Dolby Digital 5.1"-style detail of an audio track for the Language
/// panel, from mpv's codec and channel info ("unknown6" -> 5.1).
String audioTrackDetail({String? codec, int? channelCount, String? channels}) {
  const names = <String, String>{
    'ac3': 'Dolby Digital',
    'eac3': 'Dolby Digital Plus',
    'truehd': 'Dolby TrueHD',
    'mlp': 'Dolby TrueHD',
    'dts': 'DTS',
    'dca': 'DTS',
    'aac': 'AAC',
    'opus': 'Opus',
    'vorbis': 'Vorbis',
    'flac': 'FLAC',
    'mp3': 'MP3',
    'mp2': 'MP2',
    'alac': 'ALAC',
  };
  final c = codec?.toLowerCase().trim();
  final codecName = c == null || c.isEmpty
      ? null
      : (names[c] ?? (c.startsWith('pcm') ? 'PCM' : c.toUpperCase()));
  int? n = channelCount;
  String? layout;
  final ch = channels?.trim();
  if (ch != null && ch.isNotEmpty) {
    final unknown = RegExp(r'^unknown(\d+)$').firstMatch(ch);
    if (unknown != null) {
      n ??= int.tryParse(unknown.group(1)!);
    } else {
      layout = ch.replaceAll(RegExp(r'\(.*\)'), '');
    }
  }
  if (layout == 'mono') layout = 'Mono';
  if (layout == 'stereo') layout = 'Stereo';
  if (layout == null && n != null) {
    layout = n == 1
        ? 'Mono'
        : n == 2
            ? 'Stereo'
            : n == 6
                ? '5.1'
                : n == 8
                    ? '7.1'
                    : '$n ch';
  }
  final parts = [if (codecName != null) codecName, if (layout != null) layout];
  return parts.isEmpty ? '' : ' · ${parts.join(' ')}';
}
