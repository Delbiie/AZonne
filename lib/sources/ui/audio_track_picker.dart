import '../../desktop/experience/adaptive_sheet.dart';
import 'package:better_player_plus/better_player_plus.dart';
import 'package:flutter/material.dart';

import '../../design/app_design.dart';
import '../../design/design_sheets.dart';
import '../../functions/language_names.dart';
import '../../l10n/tx.dart';
import '../language_policy.dart';

/// One audio track as the picker shows it.
class AudioTrackRowData {
  const AudioTrackRowData({
    required this.title,
    this.detail,
    required this.selected,
    this.code,
    this.supported = true,
    this.format,
  });

  /// The language in the app's language ("Deutsch", "Englisch"), else the
  /// track's own label, else "Track 2".
  final String title;

  /// "Dolby Digital 5.1 · Director's commentary", plus "Can't be played on
  /// this device" for a track the phone cannot decode.
  final String? detail;
  final bool selected;
  final String? code;

  /// False: listed greyed out and not tappable.
  final bool supported;

  /// "Dolby Digital 5.1" (codec and channels), if known.
  final String? format;

  /// "Deutsch, Dolby Digital 5.1" (what a screen reader says).
  String get spoken => format == null ? title : '$title, $format';

  /// The codec as viewers know it: AC-3 is "Dolby Digital", E-AC-3 "Dolby
  /// Digital Plus" (with Atmos when its JOC flag is set), and so on.
  static String? codecName(String? mimeType, String? codecs) {
    final m = '${mimeType ?? ''} ${codecs ?? ''}'.toLowerCase();
    if (m.trim().isEmpty) return null;
    if (m.contains('joc') || m.contains('ec+3') || m.contains('atmos')) {
      return 'Dolby Atmos';
    }
    if (m.contains('eac3') || m.contains('ec-3') || m.contains('ec3')) {
      return 'Dolby Digital Plus';
    }
    if (m.contains('ac4') || m.contains('ac-4')) return 'Dolby AC-4';
    if (m.contains('ac3') || m.contains('ac-3')) return 'Dolby Digital';
    if (m.contains('truehd') || m.contains('true-hd') || m.contains('mlp')) {
      return 'Dolby TrueHD';
    }
    if (m.contains('dts')) {
      if (m.contains('dtsx') || m.contains('dts-x') || m.contains('uhd')) {
        return 'DTS:X';
      }
      if (m.contains('dts.hd') ||
          m.contains('dtshd') ||
          m.contains('dts-hd') ||
          m.contains('dtse')) {
        return 'DTS-HD';
      }
      return 'DTS';
    }
    if (m.contains('mp4a') || m.contains('aac')) return 'AAC';
    if (m.contains('opus')) return 'Opus';
    if (m.contains('flac')) return 'FLAC';
    if (m.contains('vorbis')) return 'Vorbis';
    if (m.contains('raw') || m.contains('pcm')) return 'PCM';
    if (m.contains('mpeg')) return 'MP3';
    return null;
  }

  static List<AudioTrackRowData> of(
    List<BetterPlayerAsmsAudioTrack> tracks,
    BetterPlayerAsmsAudioTrack? selected,
  ) {
    final rows = <AudioTrackRowData>[];
    final anySelected = tracks.any((t) => t.selected);
    for (var i = 0; i < tracks.length; i++) {
      final t = tracks[i];
      final code = normalizeLanguage(t.language) ?? normalizeLanguage(t.label);
      // ExoPlayer reports an untagged track as "und" (undetermined).
      final rawLanguage = t.language?.trim().toLowerCase();
      final language = languageDisplayName(code ??
          (const <String>{'und', 'mul', 'zxx', 'mis', 'unknown', ''}
                  .contains(rawLanguage)
              ? null
              : t.language));
      final label = t.label?.trim() ?? '';
      final title = language.isNotEmpty
          ? language
          : label.isNotEmpty
              ? label
              : tx('Track {0}', [i + 1]);
      final labelIsJustLanguage = label.isEmpty ||
          normalizeLanguage(label) == code &&
              label.split(RegExp(r'\s+')).length == 1;
      final format = <String>[
        if (codecName(t.mimeType, t.codecs) case final c?) c,
        if (t.channelLabel case final c?) c,
      ].join(' ');
      final detail = <String>[
        if (format.isNotEmpty) format,
        if (!labelIsJustLanguage && label != title) label,
        if (!t.supported) tx('Can\'t be played on this device'),
      ].join(' · ');
      rows.add(AudioTrackRowData(
        title: title,
        detail: detail.isEmpty ? null : detail,
        selected: identical(selected, t) ||
            (selected == null && (t.selected || (!anySelected && t.isDefault))),
        code: code,
        supported: t.supported,
        format: format.isEmpty ? null : format,
      ));
    }
    return rows;
  }
}

/// The audio track list, drawn like each app's own audio menu: Netflix's
/// tick before the row, Prime Video's blue tick and fill, iOS's inset
/// group with a checkmark after it, Disney+'s white tick and capitals.
class AudioTrackPicker extends StatelessWidget {
  const AudioTrackPicker({
    required this.tracks,
    required this.onSelect,
    this.showTitle = true,
    super.key,
  });

  final List<AudioTrackRowData> tracks;
  final ValueChanged<int> onSelect;
  final bool showTitle;

  @override
  Widget build(BuildContext context) {
    final look = SheetLook.of(context);
    final theme = Theme.of(context);
    final ink = look.kind == DesignKind.classic
        ? theme.colorScheme.onSurface
        : Colors.white;
    final dim = ink.withValues(alpha: .62);
    final rows = <Widget>[
      for (var i = 0; i < tracks.length; i++)
        _row(context, look, ink, dim, i, tracks[i]),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        if (showTitle)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
            child: Text(
              look.title(tx('Audio')),
              key: const ValueKey<String>('audio-title'),
              textAlign:
                  look.centeredTitle ? TextAlign.center : TextAlign.start,
              style: look.titleStyle(context),
            ),
          ),
        if (look.insetGroups)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: ColoredBox(
                color: look.group,
                child: Column(children: <Widget>[
                  for (var i = 0; i < rows.length; i++) ...<Widget>[
                    if (i > 0)
                      const Padding(
                        padding: EdgeInsetsDirectional.only(start: 16),
                        child: Divider(height: .5, thickness: .5),
                      ),
                    rows[i],
                  ],
                ]),
              ),
            ),
          )
        else
          ...rows,
      ],
    );
  }

  Widget _row(BuildContext context, SheetLook look, Color ink, Color dim, int i,
      AudioTrackRowData t) {
    final selected = t.selected;
    final off = !t.supported;
    final titleStyle = TextStyle(
      color: off
          ? ink.withValues(alpha: .38)
          : selected
              ? ink
              : ink.withValues(alpha: .86),
      fontSize: look.kind == DesignKind.disney ? 14 : 16,
      letterSpacing: look.kind == DesignKind.disney ? .6 : 0,
      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
    );
    final tick = Icon(Icons.check_rounded,
        size: 20,
        color: selected ? look.accent : Colors.transparent,
        semanticLabel: selected ? tx('Selected') : null);
    return Semantics(
      label: t.spoken,
      selected: selected,
      enabled: !off,
      button: true,
      excludeSemantics: true,
      child: Material(
        color: selected ? look.selectedFill : Colors.transparent,
        child: InkWell(
          key: ValueKey<String>('audio-track-$i'),
          onTap: off ? null : () => onSelect(i),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              child: Row(children: <Widget>[
                if (look.tickLeading) ...<Widget>[
                  tick,
                  const SizedBox(width: 14)
                ],
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                          look.kind == DesignKind.disney
                              ? t.title.toUpperCase()
                              : t.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: titleStyle),
                      if (t.detail case final d?)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(d,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: off ? dim.withValues(alpha: .4) : dim,
                                  fontSize: 12.5)),
                        ),
                    ],
                  ),
                ),
                if (!look.tickLeading) ...<Widget>[
                  const SizedBox(width: 12),
                  tick
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The audio sheet on its own (the overlay's audio entry when a stream has
/// several tracks).
Future<void> showAudioTrackSheet(
    BuildContext context, BetterPlayerController controller) {
  final look = SheetLook.of(context);
  return showAdaptiveSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: look.background,
    shape: look.shape,
    builder: (sheet) {
      final tracks = controller.betterPlayerAsmsAudioTracks ??
          const <BetterPlayerAsmsAudioTrack>[];
      return SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              if (look.grabber)
                look.grabberBar()
              else
                const SizedBox(height: 12),
              AudioTrackPicker(
                tracks: AudioTrackRowData.of(
                    tracks, controller.betterPlayerAsmsAudioTrack),
                onSelect: (i) {
                  if (tracks[i].supported &&
                      !identical(
                          tracks[i], controller.betterPlayerAsmsAudioTrack)) {
                    controller.setAudioTrack(tracks[i], byUser: true);
                  }
                  Navigator.of(sheet).pop();
                },
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      );
    },
  );
}
