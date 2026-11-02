// 4.8.0 B2: what a local file is, cheapest evidence first:
//  1. the file and folder names (S02E03, 2x03, "Staffel 2 Folge 3", year),
//  2. a TMDB search (app language, English as fallback),
//  3. the running time against TMDB's,
//  4. only if still unsure and an AI provider is set up: frames (never in
//     the first or last 5 %), each with the candidate list, combined with
//     the file name as the prior; two agreeing frames at >= 90 % end it,
//     20 frames at most.
//  5. 4.8.1: when the name says nothing usable (garbage name, nothing on
//     TMDB, a series without season/episode, a weak guess), "open"
//     identification: the AI says what each frame is from (title, year,
//     series S/E, on-screen text, actors), the app looks that up on TMDB
//     and votes; for a series a second, constrained round picks the
//     episode from that season's episode list. Same rule for auto: >= 90 %
//     with >= 2 agreeing frames, 20 frames at most in total.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'ai/ai_provider.dart';
import 'filename_parser.dart';
import 'local_models.dart';
import 'media_naming.dart';
import 'media_probe.dart';
import 'nfo.dart';
import 'recognition_log.dart';
import 'tmdb_lookup.dart';
import 'vote_aggregator.dart';

class RecognitionResult {
  const RecognitionResult(this.match,
      {this.note, this.aiCalls = 0, this.probe, this.aiError});
  final LocalMatch? match;
  final String? note;
  final int aiCalls;
  final ProbeInfo? probe;

  /// The AI failed in a way the user has to fix (sign-in, model, limit).
  final AiError? aiError;
}

enum RecognitionStage { probing, searching, frames, episodes, finished }

/// Live progress of one file, for the UI ("Frame 3/20 – AI is checking…").
class RecognitionProgress {
  const RecognitionProgress(this.stage,
      {this.frame = 0,
      this.maxFrames = 0,
      this.guess,
      this.confidence,
      this.error});
  final RecognitionStage stage;

  /// 1-based frame being asked about; [maxFrames] the budget.
  final int frame;
  final int maxFrames;

  /// The current best guess ("Breaking Bad (2008) S02E03") and its
  /// probability.
  final String? guess;
  final double? confidence;
  final AiError? error;
}

class RecognizerSettings {
  const RecognizerSettings(
      {this.autoThreshold = 0.9, this.maxFrames = 20, this.minAgreeing = 2});
  final double autoThreshold;
  final int maxFrames;
  final int minAgreeing;
}

class CancelToken {
  bool _cancelled = false;
  bool get cancelled => _cancelled;
  void cancel() => _cancelled = true;
}

class RecognitionCancelled implements Exception {}

/// Normalised title for comparisons.
String normTitle(String s) {
  var t = s.toLowerCase();
  const map = {
    'ä': 'a', 'ö': 'o', 'ü': 'u', 'ß': 'ss', 'é': 'e', 'è': 'e', 'ê': 'e', //
    'á': 'a', 'à': 'a', 'â': 'a', 'í': 'i', 'ó': 'o', 'ñ': 'n', 'ç': 'c',
  };
  map.forEach((k, v) => t = t.replaceAll(k, v));
  t = t.replaceAll('&', ' and ').replaceAll(RegExp(r'[^a-z0-9]+'), ' ');
  t = t.trim().replaceAll(RegExp(r'\s+'), ' ');
  for (final a in const ['the ', 'der ', 'die ', 'das ', 'a ']) {
    if (t.startsWith(a)) t = t.substring(a.length);
  }
  return t;
}

/// 0..1: how alike two titles are (edit distance and shared words).
double titleSimilarity(String a, String b) {
  final x = normTitle(a), y = normTitle(b);
  if (x.isEmpty || y.isEmpty) return 0;
  if (x == y) return 1;
  final lev = 1 - _lev(x, y) / math.max(x.length, y.length);
  final wa = x.split(' ').toSet(), wb = y.split(' ').toSet();
  final jac = wa.intersection(wb).length / wa.union(wb).length;
  // "Harry Potter 2" vs "Harry Potter and the Chamber of Secrets": the
  // short one fully inside the long one counts for something.
  final contained =
      (wa.difference(wb).isEmpty || wb.difference(wa).isEmpty) ? 0.75 : 0.0;
  return [lev, jac, contained].reduce(math.max);
}

int _lev(String a, String b) {
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final c = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      cur[j] = math.min(math.min(cur[j - 1] + 1, prev[j] + 1), prev[j - 1] + c);
    }
    prev = cur;
  }
  return prev[b.length];
}

/// Does [actual] fit TMDB's [runtimeMinutes]? ±8 % or ±6 min.
bool? durationFits(Duration? actual, int? runtimeMinutes) {
  if (actual == null || runtimeMinutes == null || runtimeMinutes <= 0) {
    return null;
  }
  final a = actual.inSeconds / 60;
  final tol = math.max(6, runtimeMinutes * 0.08);
  return (a - runtimeMinutes).abs() <= tol;
}

class _Scored {
  _Scored(this.c, this.score, this.sim, this.yearOk);
  final TmdbCandidate c;
  final double score;
  final double sim;
  final bool? yearOk;
}

class Recognizer {
  Recognizer(
      {required this.tmdb,
      this.probe,
      this.frames,
      this.ai,
      this.settings = const RecognizerSettings(),
      this.beforeAiCall,
      Future<String?> Function(String path)? readText})
      : readText = readText ?? _readIfThere;

  final TmdbLookup tmdb;

  /// 4.8.1: reads an .nfo (null: not there / unreadable).
  final Future<String?> Function(String path) readText;

  static Future<String?> _readIfThere(String path) async {
    try {
      final f = File(path);
      if (!await f.exists()) return null;
      if (await f.length() > 512 * 1024) return null;
      return _decode(await f.readAsBytes());
    } catch (_) {
      return null;
    }
  }

  static String _decode(List<int> bytes) {
    try {
      return const Utf8Decoder().convert(bytes);
    } catch (_) {
      return latin1.decode(bytes);
    }
  }

  /// 4.8.1: ids in an .nfo next to the file (ours, Kodi's, Jellyfin's;
  /// for episodes the series ids may sit in a tvshow.nfo up to two folders
  /// up) are taken as they are: 100 %, no AI, no guessing.
  Future<LocalMatch?> matchFromNfo(LocalFile f, ParsedName parsed) async {
    final ext = extensionOf(f.path);
    final dir = dirNameOf(f.path);
    final sep = separatorOf(f.path);
    final stem = baseNameOf(f.path)
        .substring(0, baseNameOf(f.path).length - ext.length);
    final own = await readText('$dir$sep$stem.nfo');
    var nfo = own == null ? null : NfoData.parse(own);
    final isEpisode = (nfo?.isEpisode ?? false) || parsed.isEpisode;
    final season = nfo?.season ?? parsed.season;
    final episode = nfo?.episode ?? parsed.episode;
    NfoData? show;
    if (isEpisode) {
      if (season == null || episode == null) return null;
      if (nfo == null || !nfo.hasIds) {
        var d = dir;
        for (var i = 0; i < 3 && d.isNotEmpty; i++) {
          final t = await readText('$d${sep}tvshow.nfo');
          final p = t == null ? null : NfoData.parse(t);
          if (p != null && p.hasIds) {
            show = p;
            break;
          }
          final up = dirNameOf(d);
          if (up == d) break;
          d = up;
        }
        if (show == null) return null;
        nfo = (nfo ?? const NfoData(isEpisode: true))
            .withSeriesIds(show.tmdbId, show.imdbId);
      }
    } else if (nfo == null || !nfo.hasIds) {
      return null;
    }
    final type = isEpisode ? 'tv' : 'movie';
    var id = nfo.tmdbId;
    if (id == null && nfo.imdbId != null) {
      final r = await _safe(() => tmdb.findByImdb(nfo!.imdbId!));
      if (r != null && r.$1 == type) id = r.$2;
    }
    if (id == null) return null;
    var title = isEpisode
        ? (nfo.showTitle ?? show?.title ?? parsed.title)
        : (nfo.title ?? parsed.title);
    String? epTitle = isEpisode ? nfo.title : null;
    if (isEpisode && epTitle == null) {
      final eps = await _safe(() => tmdb.season(id!, season!));
      epTitle = eps?.where((e) => e.episode == episode).firstOrNull?.name;
    }
    if (title.isEmpty) title = stem;
    log('"${baseNameOf(f.path)}": ids from an .nfo '
        '(${type == 'tv' ? 'tv' : 'movie'}/$id${nfo.imdbId == null ? '' : ', ${nfo.imdbId}'}): '
        '100 %, no AI');
    return LocalMatch(
      tmdbId: id,
      type: type,
      imdbId: nfo.imdbId,
      season: isEpisode ? season : null,
      episode: isEpisode ? episode : null,
      title: title,
      episodeTitle: epTitle,
      year: nfo.year ?? show?.year ?? parsed.year,
      confidence: 1.0,
      method: MatchMethod.nfo,
    );
  }
  final MediaProbe? probe;
  final FrameSource? frames;

  /// null or empty: AI is off.
  final AiClient? ai;
  final RecognizerSettings settings;

  /// Rate limit hook: awaited before every AI call.
  final Future<void> Function()? beforeAiCall;

  /// Live progress (frame i/n, best guess, errors).
  void Function(RecognitionProgress p)? onProgress;

  /// Why the AI is off, when it is (shown in the note: "AI off: …").
  String? aiOffReason;

  void Function(String line) log = RecognitionLog.instance.log;

  bool get aiOn =>
      ai != null &&
      frames != null &&
      (ai is! AiRouter || (ai as AiRouter).available);

  void _emit(RecognitionProgress p) {
    try {
      onProgress?.call(p);
    } catch (_) {}
  }

  /// Where to take frame [i] from: fractions of the running time, or (no
  /// running time known) fixed seconds that suit episodes and films alike;
  /// a position past the end simply yields no frame.
  static Duration framePosition(Duration? duration, double fraction, int i) {
    if (duration != null && duration > Duration.zero) {
      return Duration(
          milliseconds: (duration.inMilliseconds * fraction).round());
    }
    const secs = <int>[
      95,
      240,
      420,
      160,
      330,
      600,
      60,
      900,
      480,
      1200,
      280,
      1500,
      720,
      200,
      1800,
      380,
      1050,
      130,
      2400,
      540
    ];
    return Duration(seconds: secs[i % secs.length]);
  }

  /// AI-decided confidence: never auto with fewer than the agreeing frames
  /// the rule asks for.
  double _aiConfidence(VoteAggregator agg) {
    final c = agg.confidence;
    if (agg.agreeing < settings.minAgreeing) {
      return math.min(c, settings.autoThreshold - 0.01);
    }
    return c;
  }

  Future<RecognitionResult> recognize(LocalFile f,
      {CancelToken? cancel}) async {
    void check() {
      if (cancel?.cancelled == true) throw RecognitionCancelled();
    }

    final fileName = f.path.split(RegExp(r'[\\/]')).last;
    final parsed = parseMediaName(f.path);
    _emit(const RecognitionProgress(RecognitionStage.probing));
    ProbeInfo? info;
    var duration = f.duration;
    if (duration == null && probe != null) {
      info = await probe!.probe(f.path);
      duration = info?.duration;
    }
    check();

    // ---- 0 (4.8.1): an .nfo with ids settles it
    final fromNfo = await matchFromNfo(f, parsed);
    if (fromNfo != null) {
      _emit(RecognitionProgress(RecognitionStage.finished,
          guess: fromNfo.title, confidence: 1.0));
      return RecognitionResult(fromNfo, probe: info);
    }
    log('file "$fileName": name title="${parsed.title}" year=${parsed.year} '
        'S=${parsed.season} E=${parsed.episode}, duration '
        '${duration == null ? 'unknown' : '${duration.inSeconds} s'}, '
        'AI ${aiOn ? 'on (${ai!.name})' : 'off${aiOffReason == null ? '' : ': $aiOffReason'}'}');

    // ---- 1-3: the name, TMDB, the running time
    _emit(const RecognitionProgress(RecognitionStage.searching));
    var scored = <_Scored>[];
    var usedType = parsed.isEpisode ? 'tv' : 'movie';
    if (parsed.title.isNotEmpty) {
      scored = await _search(usedType, parsed);
      if (scored.isEmpty && !parsed.isEpisode) {
        // "Show Name.mkv" without numbers: maybe a series.
        scored = await _search('tv', parsed);
        usedType = 'tv';
      }
    }
    check();
    String? nameNote = parsed.title.isEmpty
        ? 'no title in the name'
        : (scored.isEmpty ? 'nothing on TMDB' : null);

    LocalMatch? match;
    var conf = 0.0;
    final episodes = <TmdbEpisode>[];
    if (scored.isNotEmpty) {
      final top = scored.first;
      final second = scored.length > 1 ? scored[1] : null;
      final unique = second == null || second.score < top.score * 0.6;
      conf = 0.55 * top.sim;
      if (unique) conf += 0.10;
      String? epName;
      bool? fits;
      if (usedType == 'movie') {
        if (top.yearOk == true) conf += 0.15;
        if (top.yearOk == false) conf -= 0.15;
        fits = durationFits(
            duration, await _safe<int?>(() => tmdb.movieRuntime(top.c.id)));
      } else if (parsed.season != null && parsed.episode != null) {
        episodes.addAll(
            await _safe(() => tmdb.season(top.c.id, parsed.season!)) ??
                const <TmdbEpisode>[]);
        final ep =
            episodes.where((e) => e.episode == parsed.episode).firstOrNull;
        if (ep != null) {
          conf += 0.15;
          epName = ep.name;
          fits = durationFits(
              duration,
              ep.runtimeMinutes ??
                  await _safe<int?>(() => tmdb.seriesEpisodeRuntime(top.c.id)));
        } else if (episodes.isNotEmpty) {
          conf -= 0.2; // that episode does not exist
        }
      } else {
        conf = math.min(conf, 0.6); // a series, but which episode?
      }
      if (fits == true) conf += 0.12;
      if (fits == false) conf -= 0.2;
      // Without a running time to back it, the name alone stays below auto.
      conf = conf.clamp(0.0, fits == true ? 0.92 : 0.85);
      match = LocalMatch(
        tmdbId: top.c.id,
        type: usedType,
        season: usedType == 'tv' ? parsed.season : null,
        episode: usedType == 'tv' ? parsed.episode : null,
        title: top.c.title,
        episodeTitle: epName,
        year: top.c.year,
        posterPath: top.c.posterPath,
        confidence: conf,
        method: fits == true ? MatchMethod.duration : MatchMethod.filename,
      );
    }
    check();

    var aiCalls = 0;
    String? note;
    AiError? fatal;
    var errorsInRow = 0;

    if (conf >= settings.autoThreshold || !aiOn) {
      if (!aiOn && conf < settings.autoThreshold && aiOffReason != null) {
        note =
            [if (nameNote != null) nameNote, 'AI off: $aiOffReason'].join('; ');
      } else {
        note = nameNote;
      }
      log('file "$fileName": ${match == null ? 'no match' : 'name match "${match.title}" ${(conf * 100).round()} %'}'
          '${note == null ? '' : ' ($note)'}');
      return _finish(match, note: note, aiCalls: 0, info: info);
    }

    // ---- 4/5: frames. One budget for every round.
    final positions = framePositions(settings.maxFrames);
    var next = 0;
    var framesRead = 0;
    var framesTried = 0;

    /// The next frame, or null when the budget is spent.
    Future<(Uint8List, int)?> nextFrame() async {
      while (next < positions.length) {
        final i = next++;
        check();
        framesTried++;
        final jpeg = await frames!
            .frameAt(f.path, framePosition(duration, positions[i], i));
        if (jpeg == null) continue;
        framesRead++;
        return (jpeg, i + 1);
      }
      return null;
    }

    /// One AI call with the error policy: a fatal error stops the file,
    /// three failures in a row too.
    Future<T?> askAi<T>(Future<T> Function() call, int frame) async {
      check();
      await beforeAiCall?.call();
      check();
      aiCalls++;
      try {
        final v = await call();
        errorsInRow = 0;
        return v;
      } on AiError catch (e) {
        errorsInRow++;
        note = 'AI: ${e.message}';
        _emit(RecognitionProgress(RecognitionStage.frames,
            frame: frame, maxFrames: positions.length, error: e));
        if (e.fatal) fatal = e;
        if (e.fatal || errorsInRow >= 3 || (aiCalls == 1 && !e.retryable)) {
          fatal ??= e;
          next = positions.length; // stop
        }
        return null;
      }
    }

    String label(LocalMatch m) {
      final b = StringBuffer(m.title);
      if (m.year != null) b.write(' (${m.year})');
      if (m.type == 'tv' && m.season != null) {
        b.write(' S${m.season.toString().padLeft(2, '0')}');
        if (m.episode != null) {
          b.write('E${m.episode.toString().padLeft(2, '0')}');
        }
      }
      return b.toString();
    }

    // -- 4: the name's candidates (when there are any).
    final cands = <AiCandidate>[];
    final prior = <Target, double>{};
    if (match != null && usedType == 'movie') {
      for (final s in scored.take(5)) {
        final t = Target(s.c.id, 'movie');
        cands.add(AiCandidate(t, s.c.title, year: s.c.year));
        prior[t] =
            s == scored.first ? math.max(conf, 0.2) : s.score * 0.3 + 0.02;
      }
    } else if (match != null && episodes.isNotEmpty) {
      for (final e in episodes.take(40)) {
        final t =
            Target(match.tmdbId, 'tv', season: e.season, episode: e.episode);
        cands.add(AiCandidate(t, match.title, episodeName: e.name));
        prior[t] = e.episode == parsed.episode
            ? math.max(conf, 0.2)
            : (1 - conf) / episodes.length;
      }
    }
    var settled = false;
    if (cands.isNotEmpty) {
      final agg = VoteAggregator(prior,
          autoThreshold: settings.autoThreshold,
          minAgreeing: settings.minAgreeing);
      var nulls = 0;
      while (!agg.settled) {
        final fr = await nextFrame();
        if (fr == null) break;
        _emit(RecognitionProgress(RecognitionStage.frames,
            frame: fr.$2,
            maxFrames: positions.length,
            guess: match == null ? null : label(match),
            confidence: conf));
        final v = await askAi(
            () => ai!.identify(fr.$1, cands, fileName: fileName), fr.$2);
        if (v == null) continue;
        agg.add(v);
        if (v.target == null || !prior.containsKey(v.target)) nulls++;
        // The frames keep saying "none of these": the name led us astray;
        // leave the rest of the budget to open identification.
        if (nulls >= 3 && agg.agreeing == 0) break;
      }
      final lead = agg.leader;
      if (lead != null && agg.votes.isNotEmpty && prior.containsKey(lead)) {
        final c = cands.firstWhere((x) => x.target == lead);
        final same = lead.tmdbId == match!.tmdbId;
        conf = _aiConfidence(agg);
        match = LocalMatch(
          tmdbId: lead.tmdbId,
          type: lead.type,
          season: lead.season,
          episode: lead.episode,
          title: c.title,
          episodeTitle: c.episodeName,
          year: c.year ?? (same ? match.year : null),
          posterPath: same
              ? match.posterPath
              : scored
                  .where((s) => s.c.id == lead.tmdbId)
                  .firstOrNull
                  ?.c
                  .posterPath,
          confidence: conf,
          method: MatchMethod.ai,
        );
        settled = agg.settled;
      }
      log('file "$fileName": candidate round ${agg.votes.length} answers, '
          'leader ${agg.leader} ${(agg.confidence * 100).round()} % '
          '(${agg.agreeing} agreeing)${settled ? ', settled' : ''}');
    }

    // -- 5: open identification.
    final weak = match == null ||
        conf < 0.6 ||
        (match.type == 'tv' && (match.season == null || match.episode == null));
    if (!settled && weak && fatal == null && next < positions.length) {
      final open = await _openRound(
        fileName: fileName,
        parsed: parsed,
        duration: duration,
        info: info,
        prior: match,
        priorConf: conf,
        nextFrame: nextFrame,
        askAi: askAi,
        maxFrames: positions.length,
      );
      if (open != null &&
          (match == null ||
              open.confidence >= conf ||
              open.tmdbId != match.tmdbId && open.confidence > 0.5)) {
        match = open;
        conf = open.confidence;
      }
    }
    if (aiCalls == 0 && framesTried > 0 && framesRead == 0) {
      note =
          'no frame could be read (ffmpeg${frames is FfmpegTools && (frames as FfmpegTools).lastError != null ? ': ${(frames as FfmpegTools).lastError}' : ''})';
    }
    note ??= match == null ? (nameNote ?? 'the AI could not tell') : null;
    final fe = fatal;
    if (fe != null) {
      note = 'AI error: ${fe.message}';
    }
    log('file "$fileName": result ${match == null ? 'none' : '"${label(match)}" ${(conf * 100).round()} % ${match.method.name}'}'
        ', $aiCalls AI calls, $framesRead/$framesTried frames read'
        '${note == null ? '' : ' ($note)'}');
    _emit(RecognitionProgress(RecognitionStage.finished,
        guess: match == null ? null : label(match),
        confidence: match?.confidence,
        error: fatal));
    return _finish(match,
        note: note, aiCalls: aiCalls, info: info, aiError: fatal);
  }

  Future<RecognitionResult> _finish(LocalMatch? match,
      {String? note,
      required int aiCalls,
      ProbeInfo? info,
      AiError? aiError}) async {
    var m = match;
    if (m != null && m.imdbId == null) {
      final imdb = await _safe<String?>(() => tmdb.imdbId(m!.type, m.tmdbId));
      if (imdb != null) m = m.copyWith(imdbId: imdb);
    }
    return RecognitionResult(m,
        note: note, aiCalls: aiCalls, probe: info, aiError: aiError);
  }

  /// The open round: what each frame is from, looked up on TMDB, voted on;
  /// a series then gets its episode from a constrained round.
  Future<LocalMatch?> _openRound({
    required String fileName,
    required ParsedName parsed,
    required Duration? duration,
    required ProbeInfo? info,
    required LocalMatch? prior,
    required double priorConf,
    required Future<(Uint8List, int)?> Function() nextFrame,
    required Future<T?> Function<T>(Future<T> Function() call, int frame) askAi,
    required int maxFrames,
  }) async {
    final hint = StringBuffer();
    if (parsed.title.isNotEmpty) {
      hint.write('The name suggests "${parsed.title}"'
          '${parsed.year == null ? '' : ' (${parsed.year})'}'
          '${parsed.season == null ? '' : ' season ${parsed.season}'}'
          '${parsed.episode == null ? '' : ' episode ${parsed.episode}'}'
          ' (may be wrong). ');
    }
    if (duration != null) {
      hint.write('Running time ${(duration.inSeconds / 60).round()} min. ');
    }
    final langs = info?.audioLanguages ?? const <String>[];
    if (langs.isNotEmpty) hint.write('Audio languages: ${langs.join(', ')}. ');

    final agg = VoteAggregator(
        prior == null
            ? <Target, double>{}
            : <Target, double>{
                Target(prior.tmdbId, prior.type): math.max(priorConf, 0.05)
              },
        otherPrior: prior == null ? 0.05 : 0.5,
        autoThreshold: settings.autoThreshold,
        minAgreeing: settings.minAgreeing);
    final found = <Target, TmdbCandidate>{};
    final seasonVotes = <int, Map<int, double>>{}; // show → season → weight
    final episodeVotes = <int, Map<String, double>>{}; // show → "s:e"
    final lookups = <String, (TmdbCandidate, double)?>{};
    String? bestLabel;

    while (true) {
      final lead = agg.leader;
      final leadIsShow = lead != null &&
          lead.type == 'tv' &&
          agg.agreeing >= settings.minAgreeing;
      if (agg.settled || leadIsShow) break;
      final fr = await nextFrame();
      if (fr == null) break;
      _emit(RecognitionProgress(RecognitionStage.frames,
          frame: fr.$2,
          maxFrames: maxFrames,
          guess: bestLabel,
          confidence: agg.votes.isEmpty ? null : agg.confidence));
      final g = await askAi(
          () => ai!
              .identifyOpen(fr.$1, fileName: fileName, hint: hint.toString()),
          fr.$2);
      if (g == null) continue;
      if (!g.hasTitle) {
        agg.add(const FrameVote(null, 0));
        continue;
      }
      final key = '${g.type}|${normTitle(g.title!)}|${g.year}';
      final hit = lookups.containsKey(key)
          ? lookups[key]
          : (lookups[key] = await _lookupGuess(g));
      if (hit == null) {
        log('file "$fileName": AI said "${g.label}" (${(g.confidence * 100).round()} %), not found on TMDB');
        agg.add(const FrameVote(null, 0));
        continue;
      }
      final (c, sim) = hit;
      final t = Target(c.id, c.type);
      found[t] = c;
      if (c.type == 'tv') {
        if (g.season != null) {
          final m = seasonVotes.putIfAbsent(c.id, () => <int, double>{});
          m[g.season!] = (m[g.season!] ?? 0) + g.confidence;
          if (g.episode != null) {
            final e = episodeVotes.putIfAbsent(c.id, () => <String, double>{});
            final k = '${g.season}:${g.episode}';
            e[k] = (e[k] ?? 0) + g.confidence;
          }
        }
      }
      agg.add(FrameVote(t, g.confidence * (0.6 + 0.4 * sim)));
      final l = agg.leader;
      final lc = l == null ? null : found[l];
      if (lc != null) {
        bestLabel = '${lc.title}${lc.year == null ? '' : ' (${lc.year})'}';
      }
      log('file "$fileName": frame ${fr.$2}: AI "${g.label}" '
          '${(g.confidence * 100).round()} %'
          '${g.onScreenText == null ? '' : ', text "${shortBody(g.onScreenText!, 60)}"'}'
          '${g.actors.isEmpty ? '' : ', actors ${g.actors.take(4).join(', ')}'}'
          ' → TMDB ${c.type} ${c.id} "${c.title}" (sim ${sim.toStringAsFixed(2)}); '
          'leader ${agg.leader} ${(agg.confidence * 100).round()} %');
    }
    final lead = agg.leader;
    if (lead == null || agg.votes.every((v) => v.target == null)) return null;
    final c = found[lead] ??
        (prior != null && prior.tmdbId == lead.tmdbId
            ? TmdbCandidate(
                id: prior.tmdbId,
                type: prior.type,
                title: prior.title,
                year: prior.year,
                posterPath: prior.posterPath)
            : null);
    if (c == null) return null;
    final showConf = _aiConfidence(agg);
    if (c.type == 'movie') {
      return LocalMatch(
        tmdbId: c.id,
        type: 'movie',
        title: c.title,
        year: c.year,
        posterPath: c.posterPath,
        confidence: showConf,
        method: MatchMethod.ai,
      );
    }

    // -- the episode: a constrained round over the season's episodes.
    int? season = parsed.season;
    final sv = seasonVotes[c.id];
    if (sv != null && sv.isNotEmpty) {
      final best = sv.entries.reduce((a, b) => a.value >= b.value ? a : b);
      if (season == null || best.value >= 1.5) season = best.key;
    }
    final seasonsToTry = <int>[if (season != null) season];
    if (seasonsToTry.isEmpty) {
      final count = await _safe<int?>(() => tmdb.seasonCount(c.id));
      for (var s = 1; s <= math.min(count ?? 1, 3); s++) {
        seasonsToTry.add(s);
      }
    }
    final eps = <TmdbEpisode>[];
    for (final s in seasonsToTry) {
      eps.addAll(
          await _safe(() => tmdb.season(c.id, s)) ?? const <TmdbEpisode>[]);
    }
    final showOnly = LocalMatch(
      tmdbId: c.id,
      type: 'tv',
      season: season,
      title: c.title,
      year: c.year,
      posterPath: c.posterPath,
      // Without the episode it is never more than a guess.
      confidence: math.min(showConf, 0.6),
      method: MatchMethod.ai,
    );
    if (eps.isEmpty) return showOnly;
    final typical = await _safe<int?>(() => tmdb.seriesEpisodeRuntime(c.id));
    final cands = <AiCandidate>[];
    final prior2 = <Target, double>{};
    final ev = episodeVotes[c.id] ?? const <String, double>{};
    for (final e in eps.take(60)) {
      final t = Target(c.id, 'tv', season: e.season, episode: e.episode);
      cands.add(AiCandidate(t, c.title, episodeName: e.name));
      var w = 1.0;
      w += 3 * (ev['${e.season}:${e.episode}'] ?? 0);
      if (parsed.episode == e.episode &&
          (parsed.season ?? season) == e.season) {
        w += 2;
      }
      final fits = durationFits(duration, e.runtimeMinutes ?? typical);
      if (fits == false) w *= 0.4;
      prior2[t] = w;
    }
    final agg2 = VoteAggregator(prior2,
        autoThreshold: settings.autoThreshold,
        minAgreeing: settings.minAgreeing);
    while (!agg2.settled) {
      final fr = await nextFrame();
      if (fr == null) break;
      _emit(RecognitionProgress(RecognitionStage.episodes,
          frame: fr.$2,
          maxFrames: maxFrames,
          guess:
              '${c.title}${season == null ? '' : ' S${season.toString().padLeft(2, '0')}'}',
          confidence: showConf));
      final v = await askAi(
          () => ai!.identify(fr.$1, cands, fileName: fileName), fr.$2);
      if (v == null) continue;
      agg2.add(v);
    }
    final l2 = agg2.leader;
    log('file "$fileName": episode round over ${cands.length} episodes: '
        '${agg2.votes.length} answers, leader $l2 '
        '${(agg2.confidence * 100).round()} % (${agg2.agreeing} agreeing)');
    if (l2 == null || !prior2.containsKey(l2)) return showOnly;
    if (agg2.votes.where((v) => v.target != null).isEmpty) {
      // No frame told the episode: the open answers' S/E alone.
      if (ev.isEmpty) return showOnly;
    }
    final ep =
        eps.firstWhere((e) => e.season == l2.season && e.episode == l2.episode);
    final epConf = agg2.votes.isEmpty
        ? math.min(agg2.confidence, 0.6)
        : _aiConfidence(agg2);
    return LocalMatch(
      tmdbId: c.id,
      type: 'tv',
      season: ep.season,
      episode: ep.episode,
      title: c.title,
      episodeTitle: ep.name,
      year: c.year,
      posterPath: c.posterPath,
      confidence: (showConf * epConf).clamp(0.0, 1.0),
      method: MatchMethod.ai,
    );
  }

  /// An AI answer → the TMDB entry it means (and how alike the titles are).
  Future<(TmdbCandidate, double)?> _lookupGuess(OpenGuess g) async {
    final types = switch (g.type) {
      'tv' => const ['tv', 'movie'],
      'movie' => const ['movie', 'tv'],
      _ => const ['movie', 'tv'],
    };
    (TmdbCandidate, double)? best;
    var bestScore = 0.0;
    for (final type in types) {
      final list =
          await _safe(() => tmdb.search(type, g.title!, year: g.year)) ??
              const <TmdbCandidate>[];
      for (final c in list.take(8)) {
        final sim = math.max(
            titleSimilarity(g.title!, c.title),
            c.originalTitle == null
                ? 0.0
                : titleSimilarity(g.title!, c.originalTitle!));
        final yearOk = g.year == null || c.year == null
            ? null
            : (c.year! - g.year!).abs() <= 1;
        var score = sim;
        if (yearOk == true) score += 0.15;
        if (yearOk == false) score -= 0.25;
        if (type == g.type) score += 0.05;
        score += 0.02 * math.min(c.popularity, 100) / 100;
        if (score > bestScore) {
          bestScore = score;
          best = (c, sim);
        }
      }
      // The type the model named found a good one: no need for the other.
      if (best != null && bestScore >= 0.9 && type == types.first) break;
    }
    if (best == null || best.$2 < 0.55) return null;
    return best;
  }

  Future<List<_Scored>> _search(String type, ParsedName p) async {
    final list = await _safe(() => tmdb.search(type, p.title, year: p.year)) ??
        const <TmdbCandidate>[];
    final out = <_Scored>[];
    final maxPop = list.fold<double>(1, (a, c) => math.max(a, c.popularity));
    for (final c in list.take(10)) {
      final sim = math.max(
          titleSimilarity(p.title, c.title),
          c.originalTitle == null
              ? 0.0
              : titleSimilarity(p.title, c.originalTitle!));
      final yearOk = p.year == null || c.year == null
          ? null
          : (c.year! - p.year!).abs() <= 1;
      var score = sim * sim;
      if (yearOk == true) score *= 1.5;
      if (yearOk == false) score *= 0.3;
      score += 0.05 * (c.popularity / maxPop);
      out.add(_Scored(c, score, sim, yearOk));
    }
    out.sort((a, b) => b.score.compareTo(a.score));
    return out;
  }

  static Future<T?> _safe<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (_) {
      return null;
    }
  }
}
