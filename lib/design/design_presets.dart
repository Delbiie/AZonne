import 'app_design.dart';

/// The design presets as AZonne add-ons: the layout, the colours and the
/// home order each preset goes with. The same entries are in the built-in
/// catalog (assets/addons/flixquest_catalog.json), so they show in Discover
/// and the Add-on Browser too; a test keeps the two the same.
abstract final class DesignPresets {
  static String addonId(AppDesign d) => 'pro.flixquest.design.${d.id}';
  static String keyOf(AppDesign d) => 'flixquest:${addonId(d)}';

  static Set<String> get keys => <String>{
        for (final d in AppDesign.presets)
          if (!d.isClassic) keyOf(d),
      };

  static const Map<String, Map<String, Object>> _themes =
      <String, Map<String, Object>>{
    'netflix': <String, Object>{
      'mode': 'dark',
      'accent': '#E50914',
      'background': '#141414',
      'surface': '#2F2F2F',
      'text': '#FFFFFF',
    },
    'prime': <String, Object>{
      'mode': 'dark',
      'accent': '#1A98FF',
      'background': '#0F171E',
      'surface': '#1B2530',
      'text': '#FFFFFF',
    },
    'apple': <String, Object>{
      'mode': 'dark',
      'accent': '#FFFFFF',
      'background': '#000000',
      'surface': '#1C1C1E',
      'text': '#FFFFFF',
    },
    'disney': <String, Object>{
      'mode': 'dark',
      'accent': '#0072D2',
      'background': '#1A1D29',
      'surface': '#252833',
      'text': '#F9F9F9',
    },
  };

  static const Map<String, Map<String, Object>> _layouts =
      <String, Map<String, Object>>{
    'netflix': <String, Object>{
      'home': <String>[
        'hero',
        'continue_watching',
        'trending',
        'top_10',
        'my_list',
        '*',
      ],
      'hide': <String>['streaming_services'],
    },
    'prime': <String, Object>{
      'home': <String>[
        'hero',
        'continue_watching',
        'streaming_services',
        'top_10',
        '*',
      ],
    },
    'apple': <String, Object>{
      'home': <String>['hero', 'continue_watching', 'top_10', '*'],
    },
    'disney': <String, Object>{
      'home': <String>[
        'hero',
        'continue_watching',
        'streaming_services',
        '*',
      ],
    },
  };

  /// [d] as a AZonne add-on; null for the classic look (no add-on).
  static Map<String, dynamic>? addonJson(AppDesign d) {
    if (d.isClassic) return null;
    return <String, dynamic>{
      'flixquest': 1,
      'id': addonId(d),
      'name': d.label,
      'version': '1.0.0',
      'author': 'AZonne',
      'description': d.description,
      'design': <String, dynamic>{'preset': d.id},
      'theme': _themes[d.id],
      'layout': _layouts[d.id],
    };
  }
}
