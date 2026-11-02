// 4.7.0: content text (TMDB titles, overviews, seasons, episodes) always in
// the CURRENT app language, in both directions, without a restart.
//
// Root cause of "English app, German hero overview" (Winston, 4.7.0): the
// requests did read the app language, but every screen fetched once and
// kept the result for the session (Home's feed, hero list and category
// rows, New & Hot, search suggestions, details, seasons, episodes, people,
// collections, the Android home widgets for 6 h). Switching the language
// only rebuilt the widgets around the old data. Titles and overviews stored
// with a title (My List, synced bookmarks, add-on items) kept the language
// they were saved in.
//
// Now:
// * [ContentLanguage.app] follows the setting (set by SettingsProvider), so
//   anything can read the current language at request time and listen for
//   a change;
// * screens that keep fetched content mix in [FollowsContentLanguage] and
//   fetch again on a change;
// * [LocalizedTexts] holds titles/overviews per `language|kind|id` (memory
//   only; nothing leaks across languages) and fetches a title's text in the
//   current language by TMDB id when what's at hand isn't known to be in it;
// * [LocalizedItemText] shows an item's title and overview through it.
import 'package:flutter/scheduler.dart';
import 'dart:async';
import 'dart:collection';

import 'package:flutter/widgets.dart';
import 'package:provider/provider.dart';

import '../api/endpoints.dart';
import '../catalog/media_item.dart';
import '../functions/network.dart';
import '../functions/tmdb_localize.dart';
import '../provider/app_dependency_provider.dart';
import '../provider/settings_provider.dart';

abstract final class ContentLanguage {
  /// The app language code ('en', 'de', ...), kept in step with the setting.
  static final ValueNotifier<String> app = ValueNotifier<String>('en');

  /// The TMDB language right now: en-US, de-DE, ...
  static String get tmdb => tmdbLanguage(app.value);

  /// The TMDB language for [appLanguage] as a cache key part.
  static String keyOf(String appLanguage) => tmdbLanguage(appLanguage);
}

/// For a State that keeps fetched content: [onContentLanguageChanged] runs
/// once per change of the app language while it is mounted.
mixin FollowsContentLanguage<T extends StatefulWidget> on State<T> {
  String _contentLanguage = 'en';

  /// The app language the content on show was fetched in.
  String get contentLanguage => _contentLanguage;

  /// Fetch again (and drop what was fetched in the old language).
  void onContentLanguageChanged();

  void _languageChanged() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      // Changed while a frame is built: fetch once it's done.
      SchedulerBinding.instance.addPostFrameCallback((_) => _languageChanged());
      return;
    }
    final now = ContentLanguage.app.value;
    if (!mounted || now == _contentLanguage) return;
    _contentLanguage = now;
    onContentLanguageChanged();
  }

  @override
  void initState() {
    super.initState();
    _contentLanguage = ContentLanguage.app.value;
    ContentLanguage.app.addListener(_languageChanged);
  }

  @override
  void dispose() {
    ContentLanguage.app.removeListener(_languageChanged);
    super.dispose();
  }
}

/// A title's name and overview in one language.
@immutable
class LocalizedText {
  const LocalizedText({required this.title, required this.overview});
  final String title;
  final String overview;
}

typedef LocalizedTextFetch = Future<LocalizedText?> Function(
    MediaKind kind, int id, String tmdbLanguage);

/// Titles and overviews per language, from catalogue answers and, for items
/// whose text isn't known to be in the current language, from TMDB by id.
class LocalizedTexts {
  LocalizedTexts({this.fetch, this.limit = 3000});

  static LocalizedTexts instance = LocalizedTexts();

  /// How a title's text is fetched; set by [LocalizedItemText] from the
  /// app's providers when null (tests set their own).
  LocalizedTextFetch? fetch;
  final int limit;

  final LinkedHashMap<String, LocalizedText> _known =
      LinkedHashMap<String, LocalizedText>();
  final Map<String, Future<LocalizedText?>> _pending =
      <String, Future<LocalizedText?>>{};

  static String keyFor(String tmdbLanguage, MediaKind kind, int id) =>
      '${tmdbLanguage.toLowerCase()}|${kind.name}|$id';

  int get length => _known.length;

  void clear() {
    _known.clear();
    _pending.clear();
  }

  /// [items] as fetched from TMDB in [appLanguage] (a catalogue row).
  void remember(Iterable<MediaItem> items, String appLanguage) {
    final lang = ContentLanguage.keyOf(appLanguage);
    for (final item in items) {
      if (!item.hasTmdbId || item.id <= 0) continue;
      final key = keyFor(lang, item.kind, item.id);
      final prev = _known[key];
      // An empty overview in a non-English language is worth a details
      // request (per-field English fallback); keep a better one.
      if (prev != null && prev.overview.isNotEmpty && item.overview.isEmpty) {
        continue;
      }
      _put(key, LocalizedText(title: item.title, overview: item.overview));
    }
  }

  void _put(String key, LocalizedText value) {
    _known.remove(key);
    _known[key] = value;
    while (_known.length > limit) {
      _known.remove(_known.keys.first);
    }
  }

  /// What's known for [item] in [appLanguage], without a request.
  LocalizedText? peek(MediaItem item, String appLanguage) => item.hasTmdbId
      ? _known[keyFor(ContentLanguage.keyOf(appLanguage), item.kind, item.id)]
      : null;

  /// Whether [text] is complete enough to show without asking TMDB.
  static bool complete(LocalizedText? text, String appLanguage) =>
      text != null &&
      (text.overview.trim().isNotEmpty ||
          isEnglish(ContentLanguage.keyOf(appLanguage)));

  /// [item]'s text in [appLanguage]: known, or fetched by TMDB id (one
  /// request per title and language at a time). Null for items without a
  /// TMDB id or when the request fails.
  Future<LocalizedText?> resolve(MediaItem item, String appLanguage) {
    if (!item.hasTmdbId || item.id <= 0) return Future.value(null);
    final lang = ContentLanguage.keyOf(appLanguage);
    final key = keyFor(lang, item.kind, item.id);
    final hit = _known[key];
    if (complete(hit, appLanguage)) return Future.value(hit);
    final f = fetch;
    if (f == null) return Future.value(hit);
    return _pending.putIfAbsent(key, () async {
      try {
        final got = await f(item.kind, item.id, lang);
        if (got != null) {
          _put(
              key,
              LocalizedText(
                title: got.title.trim().isNotEmpty
                    ? got.title
                    : (hit?.title ?? ''),
                overview: got.overview,
              ));
        }
        return _known[key] ?? hit;
      } catch (_) {
        return hit;
      } finally {
        unawaited(Future<void>.microtask(() => _pending.remove(key)));
      }
    });
  }
}

/// TMDB details in [tmdbLanguage] (English per field where untranslated).
LocalizedTextFetch tmdbTextFetch(
        {required bool proxyEnabled, required String proxyUrl}) =>
    (kind, id, tmdbLanguage) async {
      if (kind == MediaKind.movie) {
        final d = await fetchMovieDetails(
            Endpoints.movieDetailsUrl(id, tmdbLanguage),
            proxyEnabled,
            proxyUrl);
        return LocalizedText(
            title: d.title ?? '', overview: (d.overview ?? '').trim());
      }
      final d = await fetchTVDetails(
          Endpoints.tvDetailsUrl(id, tmdbLanguage), proxyEnabled, proxyUrl);
      return LocalizedText(
          title: d.name ?? '', overview: (d.overview ?? '').trim());
    };

/// An item's title and overview in the current app language.
///
/// Text known to be in the app language (from a catalogue row fetched in
/// it) shows at once; anything else (My List, Continue Watching, synced or
/// add-on items, rows from before a language switch) is fetched again by
/// TMDB id, and the item's own overview is never shown in the meantime
/// unless the app is English and the item has no TMDB id.
class LocalizedItemText extends StatefulWidget {
  const LocalizedItemText({
    super.key,
    required this.item,
    required this.builder,
    this.texts,
  });

  final MediaItem item;
  final Widget Function(BuildContext context, String title, String overview)
      builder;
  final LocalizedTexts? texts;

  @override
  State<LocalizedItemText> createState() => _LocalizedItemTextState();
}

class _LocalizedItemTextState extends State<LocalizedItemText> {
  LocalizedTexts get _texts => widget.texts ?? LocalizedTexts.instance;
  LocalizedText? _resolved;
  String? _for;

  String _lang(BuildContext context) {
    // Watch the setting so a switch rebuilds; fall back to the notifier.
    try {
      return context.select<SettingsProvider, String>((s) => s.appLanguage);
    } catch (_) {
      return ContentLanguage.app.value;
    }
  }

  void _ensureFetch(BuildContext context) {
    if (_texts.fetch != null) return;
    try {
      final s = context.read<SettingsProvider>();
      final d = context.read<AppDependencyProvider>();
      _texts.fetch = (kind, id, lang) => tmdbTextFetch(
              proxyEnabled: s.enableProxy, proxyUrl: d.tmdbProxy)(
          kind, id, lang);
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final lang = _lang(context);
    final item = widget.item;
    final want = '$lang|${item.kind.name}|${item.id}';
    final known = _texts.peek(item, lang);
    if (_for != want) {
      _for = want;
      _resolved = null;
      if (item.hasTmdbId && !LocalizedTexts.complete(known, lang)) {
        _ensureFetch(context);
        _texts.resolve(item, lang).then((t) {
          if (!mounted || _for != want) return;
          setState(() => _resolved = t);
        });
      }
    }
    final t = _resolved ?? known;
    final String title;
    final String overview;
    if (!item.hasTmdbId) {
      // Add-on items: the add-on's own text is all there is.
      title = item.title;
      overview = item.overview;
    } else {
      title = (t?.title.trim().isNotEmpty ?? false) ? t!.title : item.title;
      overview = t?.overview ?? '';
    }
    return widget.builder(context, title, overview);
  }
}
