// Setting up configurable Stremio add-ons the way the Stremio add-on SDK's
// own landing page does: the manifest's `config` array becomes a form, and
// the answers go into the add-on's URL as an encoded JSON path segment
// before `/manifest.json`.
//
// SDK reference (src/landingTemplate.js):
//   const config = Object.fromEntries(new FormData(mainForm))
//   'stremio://' + host + '/' + encodeURIComponent(JSON.stringify(config))
//     + '/manifest.json'
// so a ticked checkbox is "on", an unticked one is left out, and every
// other field is its text, empty included.

import 'dart:convert';

import 'stremio_client.dart';

enum ConfigFieldType { text, number, password, checkbox, select }

class ConfigOption {
  const ConfigOption(this.value, this.label);
  final String value;
  final String label;
}

class AddonConfigField {
  const AddonConfigField({
    required this.key,
    required this.type,
    required this.title,
    this.description,
    this.defaultValue,
    this.required = false,
    this.options = const <ConfigOption>[],
    this.placeholder,
  });

  /// Lenient: unknown types read as text, `required` may be "true", select
  /// `options` may be a list or a `{value: label}` map. Null without a key.
  static AddonConfigField? fromJson(Object? json) {
    if (json is! Map) return null;
    final key = json['key']?.toString().trim() ?? '';
    if (key.isEmpty) return null;
    final type = switch (json['type']?.toString().toLowerCase()) {
      'number' => ConfigFieldType.number,
      'password' => ConfigFieldType.password,
      'checkbox' => ConfigFieldType.checkbox,
      'select' => ConfigFieldType.select,
      _ => ConfigFieldType.text,
    };
    final raw = json['options'];
    final options = <ConfigOption>[
      if (raw is List)
        for (final o in raw)
          if (o is Map && o['value'] != null)
            ConfigOption(
                '${o['value']}', '${o['label'] ?? o['name'] ?? o['value']}')
          else if (o != null)
            ConfigOption('$o', '$o'),
      if (raw is Map)
        for (final e in raw.entries) ConfigOption('${e.key}', '${e.value}'),
    ];
    final req = json['required'];
    final def = json['default'];
    return AddonConfigField(
      key: key,
      type: type,
      title: (json['title'] ?? json['name'] ?? key).toString(),
      description: json['description']?.toString(),
      defaultValue: def?.toString(),
      required: req == true || req?.toString().toLowerCase() == 'true',
      options: options,
      placeholder: json['placeholder']?.toString(),
    );
  }

  final String key;
  final ConfigFieldType type;
  final String title;
  final String? description;
  final String? defaultValue;
  final bool required;
  final List<ConfigOption> options;
  final String? placeholder;

  /// Passwords, and fields that look like keys or tokens, go to secure
  /// storage.
  bool get secret =>
      type == ConfigFieldType.password ||
      (type == ConfigFieldType.text &&
          _secretName.hasMatch('$key $title'.toLowerCase()));

  static final RegExp _secretName =
      RegExp(r'api[\s_-]?key|apikey|token|secret|password|passwd|\bpin\b');

  /// The value the SDK form starts with.
  String initialValue() {
    switch (type) {
      case ConfigFieldType.checkbox:
        final d = defaultValue?.toLowerCase();
        return d == 'checked' || d == 'true' || d == 'on' ? 'on' : '';
      case ConfigFieldType.select:
        if (defaultValue != null &&
            options.any((o) => o.value == defaultValue)) {
          return defaultValue!;
        }
        return options.isEmpty ? (defaultValue ?? '') : options.first.value;
      default:
        return defaultValue ?? '';
    }
  }
}

List<AddonConfigField> configFieldsOf(Map<String, dynamic> manifest) {
  final raw = manifest['config'];
  if (raw is! List) return const <AddonConfigField>[];
  return raw
      .map(AddonConfigField.fromJson)
      .whereType<AddonConfigField>()
      .toList(growable: false);
}

Map<String, String> initialConfigValues(List<AddonConfigField> fields) => {
      for (final f in fields) f.key: f.initialValue(),
    };

/// Missing required answers and numbers that aren't, by field key.
Map<String, String> validateConfig(
  List<AddonConfigField> fields,
  Map<String, String> values,
) {
  final errors = <String, String>{};
  for (final f in fields) {
    final v = (values[f.key] ?? '').trim();
    if (f.required && v.isEmpty) {
      errors[f.key] =
          f.type == ConfigFieldType.checkbox ? 'Must be ticked' : 'Required';
    } else if (f.type == ConfigFieldType.number &&
        v.isNotEmpty &&
        num.tryParse(v) == null) {
      errors[f.key] = 'Must be a number';
    }
  }
  return errors;
}

/// What the SDK form would submit: ticked boxes as "on", unticked left out.
Map<String, String> sdkConfigPayload(
  List<AddonConfigField> fields,
  Map<String, String> values,
) =>
    <String, String>{
      for (final f in fields)
        if (f.type != ConfigFieldType.checkbox)
          f.key: values[f.key] ?? ''
        else if ((values[f.key] ?? '').isNotEmpty)
          f.key: 'on',
    };

/// JavaScript's `encodeURIComponent`: everything but `A-Z a-z 0-9 - _ . ! ~
/// * ' ( )` percent-encoded as UTF-8.
String jsEncodeUriComponent(String s) {
  const keep =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*\'()';
  final out = StringBuffer();
  for (final b in utf8.encode(s)) {
    final c = String.fromCharCode(b);
    if (b < 128 && keep.contains(c)) {
      out.write(c);
    } else {
      out.write('%${b.toRadixString(16).toUpperCase().padLeft(2, '0')}');
    }
  }
  return out.toString();
}

enum ConfigEncoding { uriJson, base64Json }

/// The configured manifest URL: [manifestUrl]'s base, then the config
/// segment, then `/manifest.json`.
String buildConfiguredManifestUrl(
  String manifestUrl,
  Map<String, String> payload, {
  ConfigEncoding encoding = ConfigEncoding.uriJson,
}) {
  final base = addonBaseUrl(splitConfiguredUrl(manifestUrl).$1);
  final json = jsonEncode(payload);
  final segment = switch (encoding) {
    ConfigEncoding.uriJson => jsEncodeUriComponent(json),
    ConfigEncoding.base64Json =>
      base64Url.encode(utf8.encode(json)).replaceAll('=', ''),
  };
  return '$base/$segment/manifest.json';
}

/// Splits a configured manifest URL into the add-on's own manifest URL and
/// the config it carries, when the segment before `/manifest.json` is
/// URI-encoded or base64 JSON. Otherwise the URL as given and null.
(String, Map<String, String>?, ConfigEncoding) splitConfiguredUrl(
    String manifestUrl) {
  final uri = Uri.tryParse(manifestUrl);
  if (uri == null) return (manifestUrl, null, ConfigEncoding.uriJson);
  final segs = uri.pathSegments;
  if (segs.length < 2 || segs.last != 'manifest.json') {
    return (manifestUrl, null, ConfigEncoding.uriJson);
  }
  final seg = segs[segs.length - 2];
  Map<String, String>? asMap(String s) {
    try {
      final v = jsonDecode(s);
      if (v is Map) {
        return {for (final e in v.entries) '${e.key}': '${e.value}'};
      }
    } catch (_) {}
    return null;
  }

  var map = asMap(seg);
  var enc = ConfigEncoding.uriJson;
  if (map == null && RegExp(r'^[A-Za-z0-9_\-+/=]{8,}$').hasMatch(seg)) {
    try {
      final norm = seg.replaceAll('-', '+').replaceAll('_', '/');
      map = asMap(utf8.decode(base64.decode(base64.normalize(norm))));
      enc = ConfigEncoding.base64Json;
    } catch (_) {}
  }
  if (map == null) return (manifestUrl, null, ConfigEncoding.uriJson);
  final rest = segs.sublist(0, segs.length - 2);
  final plain = uri.replace(pathSegments: <String>[...rest, 'manifest.json']);
  return (plain.toString(), map, enc);
}

/// Where a configurable add-on's own setup page is.
String configurePageFor(Map<String, dynamic> manifest, String manifestUrl) {
  final hints = manifest['behaviorHints'];
  final url = hints is Map ? hints['configurationURL']?.toString() : null;
  if (url != null && Uri.tryParse(url)?.hasScheme == true) return url;
  return '${addonBaseUrl(splitConfiguredUrl(manifestUrl).$1)}/configure';
}

/// The manifest URL an add-on setup page is trying to install, from a link
/// it navigates to: `stremio://host/…/manifest.json`, a plain
/// `https://…/manifest.json`, or Stremio Web's `#/addons?addon=<url>`.
/// Null for anything else.
String? installUrlFrom(String navigation) {
  final s = navigation.trim();
  if (s.isEmpty) return null;
  final uri = Uri.tryParse(s);
  if (uri == null) return null;
  // stremio:///addons?addon=… and web.stremio.com/#/addons?addon=…
  final query = uri.queryParameters['addon'] ??
      (uri.fragment.contains('?')
          ? Uri.splitQueryString(
              uri.fragment.substring(uri.fragment.indexOf('?') + 1))['addon']
          : null);
  if (query != null && query.isNotEmpty) return installUrlFrom(query);
  if (uri.scheme == 'stremio') {
    final rest = s.substring('stremio://'.length);
    if (rest.isEmpty || rest.startsWith('/')) return null;
    return 'https://$rest';
  }
  if ((uri.scheme == 'http' || uri.scheme == 'https') &&
      uri.path.endsWith('/manifest.json')) {
    return s;
  }
  return null;
}
