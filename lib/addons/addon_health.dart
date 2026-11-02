// Discovery health: add-ons the 4.5.1 live audit found dead, broken or
// usable only with a paid debrid/Usenet account are not listed, and piracy
// hoster scrapers never are. The list is generated from the audit
// (/workspace/451-addons-audit.md); an installed add-on is never touched.
import 'package:flutter/foundation.dart';

part 'addon_health.g.dart';

/// The day the hidden list was checked.
const addonHealthChecked = _auditDate;

final _hosterScrapers = RegExp(
    r'\b(moflix|kinoger|kinoking|serienstream|s\.to|bs\.to|aniworld)\b',
    caseSensitive: false);

String _key(String url) {
  var u = url.trim();
  if (u.startsWith('stremio://')) u = 'https://${u.substring(10)}';
  return u;
}

/// Why the add-on at [manifestUrl] named [name] is not offered, or null.
String? addonHiddenReason(String? manifestUrl, String name) {
  if (_hosterScrapers.hasMatch(name) ||
      (manifestUrl != null && _hosterScrapers.hasMatch(manifestUrl))) {
    return 'piracy hoster scraper';
  }
  if (manifestUrl == null) return null;
  return _hidden[_key(manifestUrl)];
}

@visibleForTesting
int get addonHiddenCount => _hidden.length;
