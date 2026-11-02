import 'package:flutter/foundation.dart';

import 'media_item.dart';

/// One title in a [PlayQueue]: the playlist's own item, and the TMDB title
/// it resolved to (null until resolved, or when TMDB doesn't know it).
class QueueEntry {
  QueueEntry(this.item) : key = '${item.stableId}#${_seq++}';
  static int _seq = 0;

  final MediaItem item;

  /// Unique within a queue, so the same title may be queued twice.
  final String key;
  MediaItem? native;

  /// Resolution ran and found no TMDB title.
  bool unmatched = false;

  String get title => item.title;
}

/// "Play all" from an add-on playlist or catalog: the title playing now and
/// the ones after it, in an order the viewer can change from the player.
class PlayQueue extends ChangeNotifier {
  PlayQueue();

  static final PlayQueue instance = PlayQueue();

  String? _name;
  final List<QueueEntry> _entries = <QueueEntry>[];
  int _current = -1;
  DateTime? _launchedAt;

  /// The playlist the queue came from, for the "Up next" header.
  String? get name => _name;
  bool get isActive => _current >= 0 && _current < _entries.length;
  QueueEntry? get current => isActive ? _entries[_current] : null;

  /// What plays after the current title, in order.
  List<QueueEntry> get upNext => isActive
      ? List<QueueEntry>.unmodifiable(_entries.sublist(_current + 1))
      : const <QueueEntry>[];
  bool get hasNext => isActive && _current < _entries.length - 1;
  QueueEntry? get next => hasNext ? _entries[_current + 1] : null;

  /// Starts a queue of [items] at [startAt]; any earlier queue ends.
  void start(String name, List<MediaItem> items, {int startAt = 0}) {
    _entries
      ..clear()
      ..addAll(items.map(QueueEntry.new));
    _name = name;
    _current = items.isEmpty ? -1 : startAt.clamp(0, items.length - 1);
    _launchedAt = null;
    notifyListeners();
  }

  /// Moves on to the next title and returns it, or ends the queue.
  QueueEntry? advance() {
    if (!hasNext) {
      clear();
      return null;
    }
    _current++;
    _launchedAt = null;
    notifyListeners();
    return _entries[_current];
  }

  /// Takes the [upNextIndex]th coming title out of the queue.
  void remove(int upNextIndex) {
    final i = _current + 1 + upNextIndex;
    if (!isActive || i >= _entries.length) return;
    _entries.removeAt(i);
    notifyListeners();
  }

  /// Reorders the coming titles; indices as [ReorderableListView] gives
  /// them (newIndex counted before the removal).
  void move(int oldIndex, int newIndex) {
    if (!isActive) return;
    final base = _current + 1;
    final len = _entries.length - base;
    if (oldIndex < 0 || oldIndex >= len) return;
    if (newIndex > oldIndex) newIndex--;
    newIndex = newIndex.clamp(0, len - 1);
    if (newIndex == oldIndex) return;
    final e = _entries.removeAt(base + oldIndex);
    _entries.insert(base + newIndex, e);
    notifyListeners();
  }

  /// Puts the [upNextIndex]th coming title first, to be played next.
  void playNextFirst(int upNextIndex) => move(upNextIndex, 0);

  /// Marks the current title as being opened, so the player that comes up
  /// in the next few minutes knows it plays from this queue.
  void markLaunched() => _launchedAt = DateTime.now();

  /// The entry a player for [tmdbId] (or an add-on stream, [tmdbId] null)
  /// is playing, if it was started from this queue.
  QueueEntry? claim({int? tmdbId, DateTime? now}) {
    final e = current;
    if (e == null) return null;
    final native = e.native;
    if (tmdbId != null && native != null && native.id == tmdbId) return e;
    final at = _launchedAt;
    if (tmdbId == null &&
        native == null &&
        at != null &&
        (now ?? DateTime.now()).difference(at) < const Duration(minutes: 3)) {
      return e;
    }
    return null;
  }

  void clear() {
    if (_entries.isEmpty && _current < 0) return;
    _entries.clear();
    _current = -1;
    _name = null;
    _launchedAt = null;
    notifyListeners();
  }
}
