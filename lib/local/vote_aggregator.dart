// Frame-by-frame evidence from the AI, combined with the file name as the
// prior (Bayes with a noisy-channel vote model): each frame's answer moves
// the belief towards what it saw, by how sure it was; frames that disagree
// pull the leader down.

/// One hypothesis: a movie, or an episode of a series.
class Target {
  const Target(this.tmdbId, this.type, {this.season, this.episode});
  final int tmdbId;
  final String type;
  final int? season;
  final int? episode;

  String get key => type == 'tv'
      ? 'tv:$tmdbId:${season ?? '-'}:${episode ?? '-'}'
      : 'movie:$tmdbId';

  @override
  bool operator ==(Object other) => other is Target && other.key == key;
  @override
  int get hashCode => key.hashCode;
  @override
  String toString() => key;
}

/// What one frame's answer said. [target] null: the model could not tell.
class FrameVote {
  const FrameVote(this.target, this.confidence);
  final Target? target;

  /// 0..1 as the model reported it.
  final double confidence;
}

class VoteAggregator {
  /// [prior]: hypothesis → weight (normalised here). An "other" bucket
  /// takes [otherPrior] for answers outside the list.
  VoteAggregator(Map<Target, double> prior,
      {this.otherPrior = 0.05, this.autoThreshold = 0.9, this.minAgreeing = 2})
      : _p = <Target, double>{} {
    final sum = prior.values.fold<double>(0, (a, b) => a + b);
    for (final e in prior.entries) {
      _p[e.key] = sum <= 0 ? 1 / prior.length : e.value / sum;
    }
    // Room for the unknown: scale the list down by the other share.
    for (final k in _p.keys.toList()) {
      _p[k] = _p[k]! * (1 - otherPrior);
    }
    _other = otherPrior;
  }

  final Map<Target, double> _p;
  late double _other;
  final double otherPrior;
  final double autoThreshold;
  final int minAgreeing;
  final List<FrameVote> votes = <FrameVote>[];

  /// How often the vote names the truth for a model confidence [c].
  static double accuracy(double c) => 0.35 + 0.6 * c.clamp(0.0, 1.0);

  void add(FrameVote v) {
    votes.add(v);
    final t = v.target;
    if (t == null || v.confidence <= 0) return; // no information
    if (!_p.containsKey(t)) {
      // A new hypothesis the list did not have: it splits the other share.
      _p[t] = _other * 0.5;
      _other *= 0.5;
    }
    final q = accuracy(v.confidence);
    final m = _p.length; // wrong answers spread over the rest (+ other)
    final miss = (1 - q) / m;
    var total = 0.0;
    for (final k in _p.keys.toList()) {
      final l = k == t ? q : miss;
      _p[k] = _p[k]! * l;
      total += _p[k]!;
    }
    _other *= miss;
    total += _other;
    if (total <= 0) return;
    for (final k in _p.keys.toList()) {
      _p[k] = _p[k]! / total;
    }
    _other /= total;
  }

  Target? get leader {
    Target? best;
    var bp = -1.0;
    for (final e in _p.entries) {
      if (e.value > bp) {
        bp = e.value;
        best = e.key;
      }
    }
    return best;
  }

  double probability(Target t) => _p[t] ?? 0;
  double get confidence => leader == null ? 0 : _p[leader]!;

  /// Frames that named the leader.
  int get agreeing {
    final l = leader;
    return votes.where((v) => v.target == l && v.confidence > 0).length;
  }

  /// Sure enough to stop asking.
  bool get settled => confidence >= autoThreshold && agreeing >= minAgreeing;
}

/// The frame positions to sample, as fractions of the running time: never
/// in the first or last 5 % (logos, recaps, credits), spread so every
/// prefix covers the film evenly (golden-ratio sequence).
List<double> framePositions(int count, {double margin = 0.05}) {
  const phi = 0.6180339887498949;
  final out = <double>[];
  var x = 0.5;
  for (var i = 0; i < count; i++) {
    out.add(margin + x * (1 - 2 * margin));
    x = (x + phi) % 1.0;
  }
  return out;
}
