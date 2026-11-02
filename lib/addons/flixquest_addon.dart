// AZonne's own add-on format: things the Stremio protocol has no word
// for. See README_ADDONS.md for the schema. Parsing is lenient; bad values
// are dropped, never thrown, except a missing marker or id.

String? _str(Object? v) {
  if (v == null) return null;
  final s = v.toString().trim();
  return s.isEmpty ? null : s;
}

double? _num(Object? v) =>
    v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '');

List<String> _strList(Object? v) => v is List
    ? v.map(_str).whereType<String>().toList(growable: false)
    : const <String>[];

Map<String, dynamic> _map(Object? v) =>
    v is Map ? Map<String, dynamic>.from(v) : const <String, dynamic>{};

/// `#RGB`, `#RRGGBB` or `#AARRGGBB` (also without `#`, or `0x`) to ARGB.
int? parseHexColor(Object? value) {
  var s = _str(value);
  if (s == null) return null;
  s = s.toLowerCase();
  if (s.startsWith('#')) s = s.substring(1);
  if (s.startsWith('0x')) s = s.substring(2);
  if (!RegExp(r'^[0-9a-f]+$').hasMatch(s)) return null;
  if (s.length == 3) s = s.split('').map((c) => '$c$c').join();
  if (s.length == 6) s = 'ff$s';
  if (s.length != 8) return null;
  return int.parse(s, radix: 16);
}

class AZonneAddonFormatException implements Exception {
  AZonneAddonFormatException(this.message);
  final String message;
  @override
  String toString() => 'AZonneAddonFormatException: $message';
}

class AddonCardStyle {
  const AddonCardStyle({
    this.radius,
    this.borderColor,
    this.borderWidth,
    this.showTitles,
  });

  factory AddonCardStyle.fromJson(Object? json) {
    final m = _map(json);
    final r = _num(m['radius']);
    final w = _num(m['borderWidth']);
    return AddonCardStyle(
      radius: r?.clamp(0, 40).toDouble(),
      borderColor: parseHexColor(m['border']),
      borderWidth: w?.clamp(0, 6).toDouble(),
      showTitles: m['showTitles'] is bool ? m['showTitles'] as bool : null,
    );
  }

  final double? radius;
  final int? borderColor;
  final double? borderWidth;
  final bool? showTitles;

  /// [this] with gaps filled from [other].
  AddonCardStyle fallback(AddonCardStyle other) => AddonCardStyle(
        radius: radius ?? other.radius,
        borderColor: borderColor ?? other.borderColor,
        borderWidth: borderWidth ?? other.borderWidth,
        showTitles: showTitles ?? other.showTitles,
      );
}

class AddonTheme {
  const AddonTheme({
    this.mode,
    this.accent,
    this.background,
    this.surface,
    this.text,
    this.fontFamily,
    this.card = const AddonCardStyle(),
  });

  static const modes = <String>{'dark', 'light', 'amoled'};
  static const fonts = <String>{
    'sans-serif',
    'serif',
    'monospace',
    'sans-serif-condensed',
    'cursive',
    'Figtree',
  };

  factory AddonTheme.fromJson(Object? json) {
    final m = _map(json);
    final mode = _str(m['mode'])?.toLowerCase();
    final font = _str(m['fontFamily']);
    return AddonTheme(
      mode: modes.contains(mode) ? mode : null,
      accent: parseHexColor(m['accent']),
      background: parseHexColor(m['background']),
      surface: parseHexColor(m['surface']),
      text: parseHexColor(m['text']),
      fontFamily: fonts.contains(font) ? font : null,
      card: AddonCardStyle.fromJson(m['cardStyle']),
    );
  }

  final String? mode;
  final int? accent;
  final int? background;
  final int? surface;
  final int? text;
  final String? fontFamily;
  final AddonCardStyle card;

  bool get isEmpty =>
      mode == null &&
      accent == null &&
      background == null &&
      surface == null &&
      text == null &&
      fontFamily == null &&
      card.radius == null &&
      card.borderColor == null &&
      card.borderWidth == null &&
      card.showTitles == null;

  AddonTheme fallback(AddonTheme o) => AddonTheme(
        mode: mode ?? o.mode,
        accent: accent ?? o.accent,
        background: background ?? o.background,
        surface: surface ?? o.surface,
        text: text ?? o.text,
        fontFamily: fontFamily ?? o.fontFamily,
        card: card.fallback(o.card),
      );
}

class AddonSounds {
  const AddonSounds({this.intro, this.tap, this.navigate, this.volume});

  factory AddonSounds.fromJson(Object? json) {
    final m = _map(json);
    String? url(String k) {
      final u = _str(m[k]);
      if (u == null) return null;
      // Sounds bundled with the app: `asset:addons/sounds/x.wav`.
      if (u.startsWith('asset:addons/') && !u.contains('..')) return u;
      final scheme = Uri.tryParse(u)?.scheme;
      return scheme == 'http' || scheme == 'https' ? u : null;
    }

    final v = _num(m['volume']);
    return AddonSounds(
      intro: url('intro'),
      tap: url('tap'),
      navigate: url('navigate'),
      volume: v?.clamp(0, 1).toDouble(),
    );
  }

  final String? intro;
  final String? tap;
  final String? navigate;
  final double? volume;

  bool get isEmpty => intro == null && tap == null && navigate == null;

  AddonSounds fallback(AddonSounds o) => AddonSounds(
        intro: intro ?? o.intro,
        tap: tap ?? o.tap,
        navigate: navigate ?? o.navigate,
        volume: volume ?? o.volume,
      );
}

/// Built-in home rows, in AZonne's default order. `addon_rows` marks where
/// add-on catalog rows go when a layout doesn't place them.
abstract final class HomeRowIds {
  static const hero = 'hero';
  static const ads = 'ads';
  static const continueWatching = 'continue_watching';
  static const topTen = 'top_10';
  static const trending = 'trending';
  static const addonRows = 'addon_rows';
  static const myList = 'my_list';
  static const newReleases = 'new_releases';
  static const popular = 'popular';
  static const serviceShelves = 'service_shelves';
  static const streamingServices = 'streaming_services';
  static const topRated = 'top_rated';
  static const upcoming = 'upcoming';
  static const categories = 'categories';

  static const defaults = <String>[
    hero,
    continueWatching,
    topTen,
    trending,
    addonRows,
    myList,
    newReleases,
    popular,
    serviceShelves,
    streamingServices,
    topRated,
    upcoming,
    categories,
  ];

  static String addonRow(String addonId, String type, String catalogId) =>
      'addon:$addonId/$type/$catalogId';
}

/// Built-in features a layout may hide.
abstract final class HiddenFeatures {
  static const liveTvChip = 'live_tv_chip';
  static const categoriesChip = 'categories_chip';
  static const downloadsButton = 'downloads_button';
  static const all = <String>{liveTvChip, categoriesChip, downloadsButton};
}

class AddonLayout {
  const AddonLayout({
    this.order = const <String>[],
    this.hide = const <String>{},
    this.hideFeatures = const <String>{},
    this.strict,
  });

  factory AddonLayout.fromJson(Object? json) {
    final m = _map(json);
    return AddonLayout(
      order: _strList(m['home']),
      hide: _strList(m['hide']).toSet(),
      hideFeatures: _strList(m['hideFeatures']).toSet(),
      strict: m['strict'] is bool ? m['strict'] as bool : null,
    );
  }

  final List<String> order;
  final Set<String> hide;
  final Set<String> hideFeatures;
  final bool? strict;

  bool get isEmpty =>
      order.isEmpty && hide.isEmpty && hideFeatures.isEmpty && strict == null;

  /// Order from the first layout that has one; hides are unioned.
  AddonLayout fallback(AddonLayout o) => AddonLayout(
        order: order.isNotEmpty ? order : o.order,
        hide: <String>{...hide, ...o.hide},
        hideFeatures: <String>{...hideFeatures, ...o.hideFeatures},
        strict: strict ?? o.strict,
      );

  bool hides(String feature) => hideFeatures.contains(feature);

  /// Puts [available] row ids (in default order) in this layout's order.
  ///
  /// - Hidden ids go; `addon:<id>` in [hide] or [order] matches all of that
  ///   add-on's rows.
  /// - Ids named in [order] come in that order; `*` marks where everything
  ///   else goes. Without `*`, everything else follows, unless [strict].
  List<String> apply(List<String> available) {
    bool matches(String pattern, String id) =>
        pattern == id ||
        (pattern == HomeRowIds.addonRows && id.startsWith('addon:')) ||
        (pattern.startsWith('addon:') && id.startsWith('$pattern/'));
    final visible = available
        .where((id) => !hide.any((h) => matches(h, id)))
        .toList(growable: false);
    if (order.isEmpty) return visible;
    final placed = <String>[];
    final used = <String>{};
    var star = -1;
    for (final entry in order) {
      if (entry == '*') {
        star = placed.length;
        continue;
      }
      for (final id in visible) {
        if (!used.contains(id) && matches(entry, id)) {
          placed.add(id);
          used.add(id);
        }
      }
    }
    final rest = visible.where((id) => !used.contains(id)).toList();
    if (star >= 0) {
      placed.insertAll(star, rest);
    } else if (strict != true) {
      placed.addAll(rest);
    }
    return placed;
  }
}

class AZonneAddon {
  const AZonneAddon({
    required this.id,
    required this.name,
    required this.version,
    this.description = '',
    this.author,
    this.logo,
    this.theme = const AddonTheme(),
    this.sounds = const AddonSounds(),
    this.layout = const AddonLayout(),
    this.stremioAddons = const <String>[],
    this.design,
    this.raw = const <String, dynamic>{},
  });

  /// True when [json] looks like a AZonne add-on rather than a Stremio
  /// manifest.
  static bool looksLike(Object? json) =>
      json is Map && json.containsKey('flixquest');

  factory AZonneAddon.fromJson(Object? json) {
    if (json is! Map) {
      throw AZonneAddonFormatException('add-on is not a JSON object');
    }
    final m = Map<String, dynamic>.from(json);
    if (!m.containsKey('flixquest')) {
      throw AZonneAddonFormatException('missing "flixquest" version marker');
    }
    final version = _num(m['flixquest']);
    if (version == null || version < 1 || version >= 2) {
      throw AZonneAddonFormatException(
          'unsupported flixquest format ${m['flixquest']}');
    }
    final id = _str(m['id']);
    if (id == null) throw AZonneAddonFormatException('add-on has no id');
    return AZonneAddon(
      id: id,
      name: _str(m['name']) ?? id,
      version: _str(m['version']) ?? '1.0.0',
      description: _str(m['description']) ?? '',
      author: _str(m['author']),
      logo: _str(m['logo']),
      theme: AddonTheme.fromJson(m['theme']),
      sounds: AddonSounds.fromJson(m['sounds']),
      layout: AddonLayout.fromJson(m['layout']),
      stremioAddons: _strList(m['stremioAddons']),
      design: m['design'] is Map
          ? Map<String, dynamic>.from(m['design'] as Map)
          : m['design'] is String
              ? <String, dynamic>{'preset': m['design']}
              : null,
      raw: m,
    );
  }

  final String id;
  final String name;
  final String version;
  final String description;
  final String? author;
  final String? logo;
  final AddonTheme theme;
  final AddonSounds sounds;
  final AddonLayout layout;

  /// Stremio manifest URLs this add-on asks to install alongside it.
  final List<String> stremioAddons;

  /// A whole-app layout: `{"preset": "netflix", …overrides}` (AppDesign).
  final Map<String, dynamic>? design;
  final Map<String, dynamic> raw;

  List<String> get provides => <String>[
        if (!theme.isEmpty) 'theme',
        if (!sounds.isEmpty) 'sounds',
        if (!layout.isEmpty) 'layout',
        if (stremioAddons.isNotEmpty) 'bundle',
        if (design != null) 'layout design',
      ];
}
