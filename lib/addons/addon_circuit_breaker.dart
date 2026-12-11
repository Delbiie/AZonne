/// Per-add-on circuit breaker so repeatedly failing or timing-out add-ons stop
/// stalling searches and recover via exponential backoff + half-open probes.
class AddonCircuitBreaker {
  AddonCircuitBreaker({DateTime Function()? clock})
      : _now = clock ?? DateTime.now;

  static final AddonCircuitBreaker instance = AddonCircuitBreaker();

  /// Consecutive failures before opening the circuit.
  static const int failureThreshold = 2;

  /// Cooldown durations on 1st, 2nd, and 3rd+ consecutive opens.
  static const List<Duration> cooldownSchedule = <Duration>[
    Duration(minutes: 2),
    Duration(minutes: 5),
    Duration(minutes: 15),
  ];

  /// Bounded timeout used when probing a half-open add-on.
  static const Duration halfOpenTimeout = Duration(seconds: 3);

  final DateTime Function() _now;
  final Map<String, _BreakerEntry> _entries = <String, _BreakerEntry>{};

  void recordSuccess(String addonKey) {
    _entries.remove(addonKey);
  }

  void recordFailure(String addonKey) {
    final prev = _entries[addonKey] ?? const _BreakerEntry();
    final failures = prev.consecutiveFailures + 1;
    if (failures < failureThreshold && prev.openCount == 0) {
      _entries[addonKey] = _BreakerEntry(consecutiveFailures: failures);
      return;
    }
    final nextOpenCount = prev.openCount + 1;
    final idx = (nextOpenCount - 1).clamp(0, cooldownSchedule.length - 1);
    final openUntil = _now().add(cooldownSchedule[idx]);
    _entries[addonKey] = _BreakerEntry(
      consecutiveFailures: failures,
      openCount: nextOpenCount,
      openUntil: openUntil,
    );
  }

  /// True while the add-on is in its cooldown window and should be skipped.
  bool isOpen(String addonKey) {
    final e = _entries[addonKey];
    if (e == null || e.openUntil == null) return false;
    return _now().isBefore(e.openUntil!);
  }

  /// True after cooldown expires until the next probe succeeds or fails.
  bool isHalfOpen(String addonKey) {
    final e = _entries[addonKey];
    if (e == null || e.openUntil == null) return false;
    return !_now().isBefore(e.openUntil!);
  }

  /// Number of consecutive failures recorded (useful for queue prioritization).
  int failureCount(String addonKey) =>
      _entries[addonKey]?.consecutiveFailures ?? 0;

  /// Returns a tighter probe timeout when half-open, else [baseTimeout].
  Duration effectiveTimeout(String addonKey, Duration baseTimeout) {
    if (isHalfOpen(addonKey) && halfOpenTimeout < baseTimeout) {
      return halfOpenTimeout;
    }
    return baseTimeout;
  }

  void clear() => _entries.clear();
}

class _BreakerEntry {
  const _BreakerEntry({
    this.consecutiveFailures = 0,
    this.openCount = 0,
    this.openUntil,
  });

  final int consecutiveFailures;
  final int openCount;
  final DateTime? openUntil;
}
