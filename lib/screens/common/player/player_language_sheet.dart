import 'dart:async';

import 'package:better_player_plus/better_player_plus.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../../functions/language_names.dart';
import '../../../l10n/tx.dart';
import '../../../sources/language_alternatives.dart';
import '../../../sources/ui/audio_track_picker.dart';
import 'player_sheet_ui.dart';

/// AZonne 4.5.1 item 3: the player's own Language button and sheet.
///
/// Before, the audio choice sat inside the Subtitles sheet and appeared only
/// when the stream had already reported two or more tracks (so on most
/// single-track or late-reporting streams there was nothing to see). Now:
///  - the stream's audio tracks, kept up to date as the player reports them
///    (with a spinner while it is still reading them, and the one track
///    named when there is just one);
///  - the best source found for each other audio language, playable from
///    the current position;
///  - every source, for anything else.
/// A pick applies at once and is remembered for the title by the player's
/// language policy (AudioChoiceStore).
class PlayerLanguageSheet extends StatefulWidget {
  const PlayerLanguageSheet({
    required this.controller,
    required this.onClose,
    this.alternatives = const <LanguageAlternative>[],
    this.onAlternative,
    this.onAllSources,
    this.trackWait = const Duration(seconds: 6),
    super.key,
  });

  final BetterPlayerController controller;
  final VoidCallback onClose;
  final List<LanguageAlternative> alternatives;
  final void Function(LanguageAlternative alternative)? onAlternative;
  final VoidCallback? onAllSources;

  /// How long "reading audio tracks" shows before the stream counts as
  /// having no track list.
  final Duration trackWait;

  @override
  State<PlayerLanguageSheet> createState() => _PlayerLanguageSheetState();
}

class _PlayerLanguageSheetState extends State<PlayerLanguageSheet> {
  Timer? _wait;
  bool _waited = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addEventsListener(_onEvent);
    _wait = Timer(widget.trackWait, () {
      if (mounted) setState(() => _waited = true);
    });
  }

  @override
  void dispose() {
    _wait?.cancel();
    widget.controller.removeEventsListener(_onEvent);
    super.dispose();
  }

  void _onEvent(BetterPlayerEvent e) {
    switch (e.betterPlayerEventType) {
      case BetterPlayerEventType.audioTracksChanged:
      case BetterPlayerEventType.changedAudioTrack:
      case BetterPlayerEventType.initialized:
        if (mounted) setState(() {});
      default:
    }
  }

  Widget _heading(BuildContext context, String text) => Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(10, 12, 10, 8),
        child: Text(
          text,
          style: TextStyle(
            color: BetterPlayerPanelColors.of(context).foreground,
            fontFamily: 'FigtreeBold',
            fontSize: 16,
          ),
        ),
      );

  Widget _note(BuildContext context, String text, {Widget? leading}) => Padding(
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
        child: Row(children: <Widget>[
          if (leading != null) ...<Widget>[leading, const SizedBox(width: 12)],
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                color: BetterPlayerPanelColors.of(context)
                    .foreground
                    .withValues(alpha: .7),
                fontSize: 14,
              ),
            ),
          ),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final tracks = widget.controller.betterPlayerAsmsAudioTracks ??
        const <BetterPlayerAsmsAudioTrack>[];
    final rows = AudioTrackRowData.of(
        tracks, widget.controller.betterPlayerAsmsAudioTrack);
    final children = <Widget>[
      _heading(context, tx('Audio tracks in this file')),
      if (tracks.isEmpty && !_waited)
        _note(
          context,
          tx('Reading the audio tracks…'),
          leading: const SizedBox.square(
            key: ValueKey<String>('language-tracks-loading'),
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        )
      else if (tracks.isEmpty)
        _note(context,
            tx('This stream does not list its audio tracks; it plays its own default.'))
      else ...<Widget>[
        AudioTrackPicker(
          key: const ValueKey<String>('language-audio-picker'),
          showTitle: false,
          tracks: rows,
          onSelect: (i) {
            // Switches in place: the player keeps its position and buffer
            // (a track override, not a reload).
            if (tracks.length > 1 &&
                tracks[i].supported &&
                !identical(
                    tracks[i], widget.controller.betterPlayerAsmsAudioTrack)) {
              widget.controller.setAudioTrack(tracks[i], byUser: true);
            }
            widget.onClose();
          },
        ),
        if (tracks.length == 1)
          _note(context, tx('This stream has only one audio track.')),
        if (tracks.any((t) => !t.supported))
          _note(context,
              tx('Greyed-out tracks use a format this device cannot decode.')),
      ],
      if (widget.alternatives.isNotEmpty) ...<Widget>[
        _heading(context, tx('Other language sources')),
        for (final a in widget.alternatives)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: PlayerChoiceCard(
              key: ValueKey<String>('language-alt-${a.language}'),
              title: languageDisplayName(a.language),
              subtitle: '${a.candidate.quality.summary()} · '
                  '${a.candidate.originName}',
              trailing: Icon(PhosphorIcons.arrowsClockwise(), size: 20),
              onTap: widget.onAlternative == null
                  ? null
                  : () {
                      widget.onClose();
                      widget.onAlternative!(a);
                    },
            ),
          ),
      ],
    ];
    // A landscape phone is short: open nearly full height there, so the
    // tracks and the other languages both show without dragging.
    final short = MediaQuery.sizeOf(context).height < 500;
    return DraggableScrollableSheet(
      initialChildSize: short ? .95 : .7,
      minChildSize: .4,
      maxChildSize: .95,
      expand: false,
      snap: true,
      builder: (context, scrollController) => PlayerSheetScaffold(
        title: tx('Language'),
        subtitle: tx('Audio language for this title, remembered'),
        actions: <Widget>[
          PlayerSheetAction(
            icon: PhosphorIcons.x(),
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
            onPressed: widget.onClose,
          ),
        ],
        footer: widget.onAllSources == null
            ? null
            : Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                child: OutlinedButton.icon(
                  key: const ValueKey<String>('language-all-sources'),
                  onPressed: () {
                    widget.onClose();
                    widget.onAllSources!();
                  },
                  icon: Icon(PhosphorIcons.listBullets(), size: 18),
                  label: Text(tx('All sources')),
                ),
              ),
        child: ListView(
          key: const ValueKey<String>('player-language-sheet'),
          controller: scrollController,
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 24),
          children: children,
        ),
      ),
    );
  }
}
