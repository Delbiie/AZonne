import 'dart:async';

import 'package:flutter/material.dart';

import '../addons/addon_aggregate.dart';
import '../addons/addon_media.dart';
import '../addons/addon_runtime.dart';
import '../addons/stremio_models.dart';
import '../catalog/media_item.dart';
import '../catalog/play_queue.dart';
import '../design/toast.dart';
import '../l10n/tx.dart';
import '../services/app_navigator.dart';
import '../sources/addon_smart_play.dart';
import 'playback.dart';

/// Plays a playlist or catalog: the tapped title now, the rest queued, each
/// resolved to TMDB (IMDb, Kitsu/AniList/MAL mappings, else title and year;
/// cached) and smart-picked. Titles TMDB doesn't know play from the add-ons'
/// own streams; with none, they're skipped with a note.
abstract final class QueuePlayback {
  static BuildContext? _base;

  /// Titles skipped in a row; past [_maxSkips] the queue stops instead of
  /// running through a whole playlist of unplayable titles.
  static int _skips = 0;
  static const _maxSkips = 5;

  /// Where the next player opens from: the screen Play all was pressed on,
  /// else (it was closed while a queued title played, e.g. from the mini
  /// player) the app's root navigator.
  static BuildContext? get _launchContext {
    final b = _base;
    if (b != null && b.mounted) return b;
    return AppNavigator.navigatorKey.currentContext;
  }

  /// Logged with every queue decision, for bug reports.
  static void _log(String m) => debugPrint('[PlayQueue] $m');

  /// "Play all": [items] in order from [startAt].
  static Future<void> playAll(
    BuildContext context,
    String name,
    List<MediaItem> items, {
    int startAt = 0,
  }) {
    if (items.isEmpty) return Future<void>.value();
    PlayQueue.instance.start(name, items, startAt: startAt);
    _base = context;
    _skips = 0;
    _log('start "$name" items=${items.length} at=$startAt');
    return _launchCurrent();
  }

  /// A card's Play: that title now, the ones after it queued.
  static Future<void> playFrom(BuildContext context, String name,
          List<MediaItem> items, int index) =>
      playAll(context, name, items, startAt: index);

  /// After the player for a queued title has closed at its end: the next.
  static void continueAfterPlayer() {
    _skips = 0; // a title just played
    final next = PlayQueue.instance.advance();
    _log('advance -> ${next?.title ?? 'end'}');
    if (next == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_launchCurrent());
    });
  }

  static Future<void> _launchCurrent() async {
    try {
      await _launch();
    } catch (e, s) {
      // A failed lookup or player start must not leave an uncaught error
      // behind a post-frame callback; the entry is skipped instead.
      _log('launch failed: $e\n$s');
      final entry = PlayQueue.instance.current;
      if (entry != null) _skip(entry);
    }
  }

  static Future<void> _launch() async {
    final queue = PlayQueue.instance;
    final entry = queue.current;
    final base = _launchContext;
    if (entry == null || base == null || !base.mounted) {
      _log('launch stopped (entry=${entry != null} base=${base?.mounted})');
      if (entry != null) queue.clear();
      return;
    }
    if (entry.native == null && !entry.unmatched) {
      MediaItem? native;
      try {
        native = await nativeItemFor(entry.item);
      } catch (_) {
        native = null;
      }
      entry.native = native;
      entry.unmatched = native == null;
      _log('resolve "${entry.title}" -> '
          '${native == null ? 'unmatched' : '${native.kind.name}:${native.id}'}');
    }
    if (!base.mounted || queue.current != entry) return;
    queue.markLaunched();
    final native = entry.native;
    if (native != null) {
      _skips = 0;
      await MobilePlayback.play(base, native);
      return;
    }
    final meta = entry.item.addonMeta;
    if (meta is StremioMeta) {
      final type = meta.type.isEmpty ? 'movie' : meta.type;
      final id = await _firstVideoId(type, meta);
      _log('addon streams for "${entry.title}" id=$id');
      if (!base.mounted || queue.current != entry) return;
      await smartPlayAddonTitle(
        base,
        type: type,
        ids: <String>[id],
        title: meta.name,
        onNoStream: () => _skip(entry),
      );
      return;
    }
    _skip(entry);
  }

  /// What to ask the add-ons' streams for: the meta's default video, else
  /// for a series its first regular episode (the full meta is fetched when
  /// the catalog entry had no videos), else the title itself.
  static Future<String> _firstVideoId(String type, StremioMeta meta) async {
    if (meta.defaultVideoId != null) return meta.defaultVideoId!;
    if (type != 'series' && type != 'anime') return meta.id;
    var full = meta;
    if (full.videos.isEmpty) {
      full = await fetchMeta(addonStore, type, meta.id)
              .timeout(const Duration(seconds: 8), onTimeout: () => null)
              .catchError((Object _) => null) ??
          meta;
    }
    if (full.defaultVideoId != null) return full.defaultVideoId!;
    final seasons = full.seasons.where((s) => s > 0).toList();
    if (seasons.isNotEmpty) {
      final eps = full.episodesOf(seasons.first);
      if (eps.isNotEmpty) return eps.first.id;
    }
    if (full.videos.isNotEmpty) return full.videos.first.id;
    // Stremio's own conventions: tt…:S:E, kitsu:…:E.
    if (meta.id.startsWith('kitsu:')) return '${meta.id}:1';
    return '${meta.id}:1:1';
  }

  static void _skip(QueueEntry entry) {
    _log('skip "${entry.title}" (no TMDB match, no add-on stream)');
    final base = _launchContext;
    if (base != null && base.mounted) {
      showToast(base,
          tx('Skipped "{0}": no playable source.', <Object?>[entry.title]),
          icon: Icons.skip_next_rounded);
    }
    if (PlayQueue.instance.current != entry) return;
    if (++_skips >= _maxSkips) {
      _log('stop: $_skips titles in a row had no source');
      PlayQueue.instance.clear();
      return;
    }
    if (PlayQueue.instance.advance() != null) unawaited(_launchCurrent());
  }
}
