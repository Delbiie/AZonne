/// Where add-on playback stopped, per title, so it can carry on. Kept in a
/// small key/value store (shared preferences in the app).
abstract class ResumeKv {
  int? getInt(String key);
  Future<void> setInt(String key, int value);
  Future<void> remove(String key);
}

class AddonResume {
  AddonResume(this.kv);
  final ResumeKv kv;

  static const prefix = 'fqpro_resume_';

  /// Shorter than this in, and nothing is kept.
  static const minSeconds = 30;

  /// Within this of the end counts as finished.
  static const endSeconds = 60;

  /// One key per title or episode: the first id (tt…:s:e for episodes),
  /// or the stream URL when there are no ids.
  static String keyFor(String type, List<String> ids, String url) =>
      '$prefix$type|${ids.isNotEmpty ? ids.first : url}';

  /// Where to start, or null to start at the beginning.
  Duration? startAt(String key) {
    final s = kv.getInt(key);
    return s == null || s < minSeconds ? null : Duration(seconds: s);
  }

  /// Saves [position]; clears it near the end or very early.
  Future<void> save(String key, Duration position, Duration? duration) {
    final p = position.inSeconds;
    final d = duration?.inSeconds ?? 0;
    if (p < minSeconds || (d > 0 && d - p < endSeconds)) return kv.remove(key);
    return kv.setInt(key, p);
  }
}
