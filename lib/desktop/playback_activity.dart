import 'package:flutter/foundation.dart';

/// Whether a video is playing right now.
///
/// Background work that is neither urgent nor visible - a cloud-folder sync,
/// a bandwidth measurement, a housekeeping pull - steps aside while this is
/// true. Each of those jobs briefly encodes documents, reads SQLite or fills
/// the connection; done during playback they show up as a stutter in the
/// picture, which is exactly the kind of "sometimes it lags" nobody can
/// attribute afterwards.
///
/// Counted rather than a flag: the full player and the PC mini window can
/// overlap while one hands over to the other, and a player closed twice must
/// not clear the state while the other still plays.
class PlaybackActivity {
  PlaybackActivity._();

  static int _active = 0;

  /// The number of players that consider themselves playing.
  static int get activePlayers => _active;

  static bool get playing => _active > 0;

  /// A player started. Pair every call with [leave].
  static void enter() => _active++;

  /// A player stopped (closed, disposed, or collapsed into nothing).
  static void leave() {
    if (_active > 0) _active--;
  }

  /// For tests: forget every player.
  @visibleForTesting
  static void reset() => _active = 0;
}
