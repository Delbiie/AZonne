import '../../desktop/experience/adaptive_sheet.dart';
import '../../desktop/platform.dart';
import '../../desktop/experience/desktop_experience.dart';
import 'dart:async';
import '../speed_test.dart';
import '../../l10n/tx.dart';

import 'package:flutter/material.dart';

import '../bitrate.dart';
import '../prebuffer.dart';
import '../source_candidate.dart';
import '../source_gatherer.dart';
import '../source_list.dart';
import '../source_ranking.dart';
import '../source_search.dart';
import '../stream_quality.dart';
import 'source_badges.dart';
import '../../design/app_design.dart';
import '../../design/app_tokens.dart';
import '../../design/design_sheets.dart';

export 'source_badges.dart' show demotionText;

class SourceChoice {
  const SourceChoice(this.chosen, this.ranked,
      {this.prefs = const RankingPrefs()});

  /// The settings the ranking used.
  final RankingPrefs prefs;

  /// Null: nothing playable was found.
  final RankedCandidate? chosen;
  final List<RankedCandidate> ranked;
}

/// Shows the gathered sources: the best one with a countdown to auto-play
/// and "Choose another" for the full ranked list. Results appear as each
/// source answers. Pops a [SourceChoice], or null when dismissed.
Future<SourceChoice?> showSourceChooser(
  BuildContext context, {
  required SourceGatherer gatherer,
  required RankingPrefs prefs,
  required String title,
  bool autoPlay = true,
  int countdownSeconds = 5,
  bool startInList = false,
  Set<String> exclude = const <String>{},
  Duration? runtime,
  bool upgradeLater = false,
}) =>
    showAdaptiveSheet<SourceChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      isDismissible: true,
      // Each app's audio/quality sheet: its colour, corners and handle.
      backgroundColor: SheetLook.of(context).background,
      shape: SheetLook.of(context).shape,
      showDragHandle: false,
      builder: (_) => SourceChooser(
        initial: gatherer.snapshot,
        updates: gatherer.updates,
        prefs: prefs,
        title: title,
        autoPlay: autoPlay,
        countdownSeconds: countdownSeconds,
        startInList: startInList,
        exclude: exclude,
        runtime: runtime,
        upgradeLater: upgradeLater,
        meter: NetworkMeter.instance,
        prebuffer: autoPlay ? SourcePrebuffer.instance.warm : null,
      ),
    );

class SourceChooser extends StatefulWidget {
  const SourceChooser({
    required this.initial,
    required this.prefs,
    required this.title,
    this.updates,
    this.autoPlay = true,
    this.countdownSeconds = 5,
    this.startInList = false,
    this.exclude = const <String>{},
    this.onChoice,
    this.runtime,
    this.meter,
    this.prebuffer,
    this.upgradeLater = false,
    super.key,
  });

  /// A better torrent may replace the pick later (4.5.0 item 2): a
  /// built-in stream in the right language is enough to start.
  final bool upgradeLater;

  final GatherSnapshot initial;
  final Stream<GatherSnapshot>? updates;
  final RankingPrefs prefs;
  final String title;
  final bool autoPlay;
  final int countdownSeconds;
  final bool startInList;

  /// Candidate ids already tried.
  final Set<String> exclude;

  /// Tests and embedding: called instead of popping.
  final ValueChanged<SourceChoice>? onChoice;

  /// The title's runtime, for bitrate estimates from file sizes.
  final Duration? runtime;

  /// Measured speeds: with one, auto-play picks the best stream that
  /// will not buffer. Null: the ranking's best.
  final NetworkMeter? meter;

  /// Starts loading the pick during the countdown (warms the connection,
  /// measures speed; torrents fetch metadata and the first pieces).
  final void Function(SourceCandidate c)? prebuffer;

  @override
  State<SourceChooser> createState() => SourceChooserState();
}

class SourceChooserState extends State<SourceChooser> {
  late GatherSnapshot _snap = widget.initial;
  late List<RankedCandidate> _ranked;
  late List<RankedCandidate> _playable;
  late SourceFacets _facets;
  late List<RankedCandidate> _shown;
  StreamSubscription<GatherSnapshot>? _sub;
  Timer? _timer;
  int? _remaining;
  late bool _list = widget.startInList || !widget.autoPlay;
  bool _done = false;

  List<RankedCandidate> _rank(GatherSnapshot s) => rankCandidates(
      s.candidates.where((c) => !widget.exclude.contains(c.id)), widget.prefs);

  RankedCandidate? get best {
    final m = widget.meter;
    return m == null
        ? bestCandidate(_ranked)
        : smartBest(_ranked,
            meter: m, runtime: widget.runtime, prefs: widget.prefs);
  }

  SourceFilter _filter = const SourceFilter();
  SourceFilter get filter => _filter;
  String? _prebuffered;
  int? get remaining => _remaining;

  /// What ended the wait (tests and timing).
  SearchReason? get decidedBy => _decidedBy;
  SearchReason? _decidedBy;
  bool get listMode => _list;

  void _recomputeDerived({required bool rankChanged}) {
    if (rankChanged) {
      _ranked = _rank(_snap);
      _playable = _ranked.where((r) => r.candidate.playable).toList();
      _facets = SourceFacets(_playable);
    }
    _shown = applySourceFilter(_playable, _filter,
        runtime: widget.runtime, autoPickId: best?.candidate.id);
  }

  void _setFilter(SourceFilter f) {
    setState(() {
      _filter = f;
      _recomputeDerived(rankChanged: false);
    });
  }

  @override
  void initState() {
    super.initState();
    _recomputeDerived(rankChanged: true);
    SpeedTestService.instance.busy();
    _sub = widget.updates?.listen((s) {
      if (!mounted) return;
      setState(() {
        _snap = s;
        _recomputeDerived(rankChanged: true);
      });
      _maybeCountdown();
      // Still counting down and a better pick came in: warm that one.
      final warm = widget.prebuffer, b = best;
      if (_timer != null && warm != null && b != null) {
        if (_prebuffered != b.candidate.id) {
          _prebuffered = b.candidate.id;
          warm(b.candidate);
        }
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeCountdown());
  }

  void _maybeCountdown() {
    if (!mounted || _done || _list || !widget.autoPlay) return;
    if (_timer != null) return;
    final reason = decideSearch(_snap, best, widget.prefs,
        upgradeLater: widget.upgradeLater);
    if (reason == SearchReason.wait) return;
    _decidedBy = reason;
    if (_snap.complete && _ranked.where((r) => r.candidate.playable).isEmpty) {
      _finish(null);
      return;
    }
    if (best == null) {
      setState(() => _list = true);
      return;
    }
    if (widget.countdownSeconds <= 0) {
      _finish(best);
      return;
    }
    final pick = best!.candidate;
    final warm = widget.prebuffer;
    if (warm != null && _prebuffered != pick.id) {
      _prebuffered = pick.id;
      warm(pick);
    }
    setState(() => _remaining = widget.countdownSeconds);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      final r = (_remaining ?? 1) - 1;
      if (r <= 0) {
        t.cancel();
        _finish(best);
      } else {
        setState(() => _remaining = r);
      }
    });
  }

  void _finish(RankedCandidate? chosen) {
    if (_done) return;
    _done = true;
    _timer?.cancel();
    final choice = SourceChoice(chosen, _ranked, prefs: widget.prefs);
    final cb = widget.onChoice;
    if (cb != null) {
      cb(choice);
    } else {
      Navigator.of(context).pop(choice);
    }
  }

  void _openList() {
    _timer?.cancel();
    setState(() {
      _list = true;
      _remaining = null;
    });
  }

  @override
  void dispose() {
    SpeedTestService.instance.idle();
    _timer?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  Widget _play(RankedCandidate? b, bool searching) => DesignPlayButton(
        key: const ValueKey<String>('play-now'),
        onPressed: b == null ? null : () => _finish(b),
        progress: _remaining == null
            ? null
            : 1 - (_remaining! - 1) / widget.countdownSeconds,
        label: _remaining == null
            ? (searching ? tx('Play now') : tx('Play'))
            : tx('Playing in {0}', [_remaining]),
      );

  Widget _another() => DesignSecondaryButton(
        key: const ValueKey<String>('choose-another'),
        label: tx('Choose another'),
        onPressed: _openList,
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final look = SheetLook.of(context);
    final jobs = _snap.jobs;
    final searching = !_snap.complete;
    final align = look.centeredTitle ? TextAlign.center : TextAlign.start;
    final header = <Widget>[
      if (look.grabber) look.grabberBar(),
      Padding(
        padding: EdgeInsets.fromLTRB(20, look.grabber ? 8 : 18, 20, 4),
        child: Text(look.title(widget.title),
            key: const ValueKey<String>('source-title'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: align,
            style: look.titleStyle(context)),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Text(
          searching
              ? tx('Searching {0} of {1} sources · {2} streams found',
                  [_snap.finishedJobs, jobs.length, _snap.candidates.length])
              : streamsSummary(_snap.candidates.length,
                  jobs.where((j) => j.count > 0).length, jobs.length),
          key: const ValueKey<String>('source-progress'),
          textAlign: align,
          style: theme.textTheme.bodySmall,
        ),
      ),
      if (searching)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: LinearProgressIndicator(
              minHeight: 2,
              color: look.accent,
              backgroundColor: look.accent.withValues(alpha: .2)),
        ),
    ];

    if (!_list) {
      final b = best;
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            ...header,
            const SizedBox(height: 12),
            if (b != null)
              _Grouped(
                look: look,
                children: <Widget>[
                  SourceTile(
                      ranked: b,
                      highlight: true,
                      runtime: widget.runtime,
                      onTap: () => _finish(b)),
                ],
              )
            else
              Padding(
                padding: const EdgeInsets.all(24),
                child: Center(
                    child: CircularProgressIndicator(color: look.accent)),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              // iOS stacks the actions, the main one first; the others put
              // them side by side, the main one at the end.
              child: look.insetGroups
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        _play(b, searching),
                        const SizedBox(height: 10),
                        _another(),
                      ],
                    )
                  : Row(
                      children: <Widget>[
                        Expanded(child: _another()),
                        const SizedBox(width: 12),
                        Expanded(child: _play(b, searching)),
                      ],
                    ),
            ),
          ],
        ),
      );
    }

    final playable = _playable;
    final hidden = _ranked.length - playable.length;
    final meter = widget.meter;
    final bestId = best?.candidate.id;
    final shown = _shown;
    return AdaptiveSheetBody(
      expand: false,
      initialChildSize: .75,
      maxChildSize: .95,
      builder: (context, scroll) => CustomScrollView(
        controller: scroll,
        slivers: <Widget>[
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                ...header,
                if (playable.length > 1)
                  _SourceFilterBar(
                    facets: _facets,
                    filter: _filter,
                    onChanged: _setFilter,
                  ),
                if (!searching && best == null && playable.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
                    child: Text(tx(
                        'Nothing fits your source settings for auto-play. Pick one:')),
                  ),
                const SizedBox(height: 4),
              ],
            ),
          ),
          if (shown.isNotEmpty)
            SliverPadding(
              padding: look.insetGroups
                  ? const EdgeInsets.symmetric(horizontal: 16)
                  : EdgeInsets.zero,
              sliver: SliverList.builder(
                itemCount: shown.length,
                itemBuilder: (context, index) {
                  final r = shown[index];
                  final tile = SourceTile(
                    ranked: r,
                    highlight: r.candidate.id == bestId,
                    runtime: widget.runtime,
                    fits: meter == null
                        ? null
                        : fitsThroughput(r.candidate, meter,
                            runtime: widget.runtime),
                    onTap: () => _finish(r),
                  );
                  if (!look.insetGroups) return tile;
                  final isFirst = index == 0;
                  final isLast = index == shown.length - 1;
                  final radius = BorderRadius.vertical(
                    top: isFirst ? const Radius.circular(12) : Radius.zero,
                    bottom: isLast ? const Radius.circular(12) : Radius.zero,
                  );
                  return ClipRRect(
                    borderRadius: radius,
                    child: ColoredBox(
                      color: look.group,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          if (!isFirst)
                            const Padding(
                              padding: EdgeInsetsDirectional.only(start: 86),
                              child: Divider(height: .5, thickness: .5),
                            ),
                          tile,
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (shown.isEmpty && playable.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(children: <Widget>[
                      Text(tx('No source matches these filters.')),
                      TextButton(
                        key: const ValueKey<String>('src-clear-empty'),
                        onPressed: () => _setFilter(_filter.cleared()),
                        child: Text(tx('Clear filters')),
                      ),
                    ]),
                  ),
                if (!searching && playable.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(tx('No playable streams were found.')),
                  ),
                if (hidden > 0)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                    child: Text(
                        tx('{0} more can\'t play in the app (YouTube, external links or add-on notices).',
                            [hidden]),
                        style: theme.textTheme.bodySmall),
                  ),
                for (final j in jobs.where((j) =>
                    j.state == JobState.failed || j.state == JobState.timedOut))
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.error_outline_rounded, size: 20),
                    title: Text(j.job.name),
                    subtitle: Text(j.error ?? tx('Failed'),
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                  ),
                SizedBox(height: MediaQuery.paddingOf(context).bottom + 24),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Sort menu and filter chips over the list; only values present show.
class _SourceFilterBar extends StatelessWidget {
  const _SourceFilterBar(
      {required this.facets, required this.filter, required this.onChanged});
  final SourceFacets facets;
  final SourceFilter filter;
  final ValueChanged<SourceFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final chips = <Widget>[];
    final tv = isDesktop && DesktopExperience.of(context).isTv;
    final density = tv ? VisualDensity.standard : VisualDensity.compact;
    final look = SheetLook.of(context);
    final scheme = Theme.of(context).colorScheme;
    // Each app's pill: Netflix grey, Prime Video blue when on, iOS
    // capsules, Disney+ outlines; the classic look keeps the M3 colours.
    final (Color fill, Color on, Color onInk, Color ink, BorderSide side) =
        switch (look.kind) {
      DesignKind.netflix => (
          const Color(0xFF2B2B2B),
          Colors.white,
          Colors.black,
          Colors.white,
          BorderSide.none
        ),
      DesignKind.prime => (
          const Color(0xFF263545),
          look.accent,
          Colors.white,
          Colors.white,
          BorderSide.none
        ),
      DesignKind.apple => (
          look.group,
          Colors.white,
          Colors.black,
          Colors.white,
          BorderSide.none
        ),
      DesignKind.disney => (
          const Color(0x00000000),
          Colors.white,
          Colors.black,
          Colors.white,
          const BorderSide(color: Color(0x80FFFFFF))
        ),
      DesignKind.classic => (
          scheme.surfaceContainerHighest,
          scheme.primaryContainer,
          scheme.onPrimaryContainer,
          scheme.onSurface,
          BorderSide.none
        ),
    };
    void group<K>(
        Map<K, int> m,
        Set<K> selected,
        String prefix,
        String Function(K) key,
        String Function(K) label,
        SourceFilter Function(Set<K>) set) {
      if (m.length < 2) return;
      for (final e in m.entries) {
        chips.add(Padding(
          padding: const EdgeInsets.only(right: 6),
          child: FilterChip(
            key: ValueKey<String>('src-$prefix-${key(e.key)}'),
            label: Text('${label(e.key)}  ${e.value}'),
            selected: selected.contains(e.key),
            showCheckmark: false,
            backgroundColor: fill,
            selectedColor: on,
            side: side,
            shape: StadiumBorder(side: side),
            labelStyle: TextStyle(
                fontFamily: AppType.semiBold,
                fontSize: tv ? 19 : 13,
                color: selected.contains(e.key) ? onInk : ink),
            visualDensity: density,
            padding: EdgeInsets.symmetric(vertical: tv ? 10 : 0),
            onSelected: (_) => onChanged(set(toggled(selected, e.key))),
          ),
        ));
      }
      chips.add(const SizedBox(width: 8));
    }

    group<SourceType>(facets.types, filter.types, 'type', (k) => k.name,
        (k) => k.label, (s) => filter.copyWith(types: s));
    group<ResBucket>(facets.res, filter.res, 'res', (k) => k.name,
        (k) => k.label, (s) => filter.copyWith(res: s));
    group<HdrKind>(facets.hdr, filter.hdr, 'hdr', (k) => k.name, (k) => k.label,
        (s) => filter.copyWith(hdr: s));
    group<VideoCodec>(facets.codecs, filter.codecs, 'codec', (k) => k.name,
        codecLabel, (s) => filter.copyWith(codecs: s));
    group<String>(facets.audio, filter.audio, 'audio', (k) => k, (k) => k,
        (s) => filter.copyWith(audio: s));
    group<String>(facets.languages, filter.languages, 'lang', (k) => k,
        (k) => languageLabel(k), (s) => filter.copyWith(languages: s));
    group<String>(facets.addons, filter.addons, 'addon', (k) => k, (k) => k,
        (s) => filter.copyWith(addons: s));
    final items = <Widget>[
      PopupMenuButton<SourceSort>(
        key: const ValueKey<String>('src-sort'),
        tooltip: tx('Sort'),
        initialValue: filter.sort,
        onSelected: (s) => onChanged(filter.copyWith(sort: s)),
        itemBuilder: (_) => <PopupMenuEntry<SourceSort>>[
          for (final s in SourceSort.values)
            PopupMenuItem<SourceSort>(
              key: ValueKey<String>('src-sort-${s.name}'),
              value: s,
              height: tv ? 64 : kMinInteractiveDimension,
              child: Text(s.label, style: TextStyle(fontSize: tv ? 20 : null)),
            ),
        ],
        child: Chip(
          avatar: Icon(Icons.sort_rounded, size: tv ? 24 : 16, color: ink),
          label: Text(filter.sort.label),
          backgroundColor: fill,
          side: side,
          shape: StadiumBorder(side: side),
          labelStyle: TextStyle(
              fontFamily: AppType.semiBold, fontSize: tv ? 19 : 13, color: ink),
          visualDensity: density,
          padding: EdgeInsets.symmetric(vertical: tv ? 10 : 0),
        ),
      ),
      const SizedBox(width: 10),
      if (filter.activeCount > 0) ...<Widget>[
        ActionChip(
          key: const ValueKey<String>('src-clear'),
          avatar: const Icon(Icons.close_rounded, size: 16),
          label: Text(tx('Clear')),
          visualDensity: density,
          labelStyle: TextStyle(fontSize: tv ? 19 : null),
          padding: EdgeInsets.symmetric(vertical: tv ? 10 : 0),
          onPressed: () => onChanged(filter.cleared()),
        ),
        const SizedBox(width: 10),
      ],
      ...chips,
    ];
    if (isDesktop && !tv) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 4,
            children: items),
      );
    }
    return SizedBox(
      height: tv ? 80 : 48,
      child: ListView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          children: items),
    );
  }
}

/// Rows on the sheet: iOS sets them in a rounded inset group with
/// hairlines; the other apps list them edge to edge.
class _Grouped extends StatelessWidget {
  const _Grouped({required this.look, required this.children});

  final SheetLook look;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (!look.insetGroups) return Column(children: children);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: ColoredBox(
          color: look.group,
          child: Column(
            children: <Widget>[
              for (var i = 0; i < children.length; i++) ...<Widget>[
                if (i > 0)
                  const Padding(
                    padding: EdgeInsetsDirectional.only(start: 86),
                    child: Divider(height: .5, thickness: .5),
                  ),
                children[i],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// "12 streams from 3 of 4 sources"; just "12 streams" when no source jobs
/// ran (add-on and direct streams), and "1 stream" for one.
String streamsSummary(int streams, int answered, int sources) {
  if (sources == 0) {
    return streams == 1 ? tx('1 stream') : tx('{0} streams', [streams]);
  }
  return streams == 1
      ? tx('1 stream from {0} of {1} sources', [answered, sources])
      : tx('{0} streams from {1} of {2} sources', [streams, answered, sources]);
}
