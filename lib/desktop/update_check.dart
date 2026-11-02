// Optional update check (Settings › PC): off unless the user turns it on
// and enters a URL. The URL returns JSON {"version": "4.8.1", "url": "…"};
// the app only says that a newer version exists and opens the page.
import 'dart:convert';
import 'dart:io';

class UpdateInfo {
  const UpdateInfo(this.version, this.url);
  final String version;
  final String? url;
}

/// -1, 0 or 1 comparing dotted versions ("4.5.1-pro" == "4.5.1").
int compareVersions(String a, String b) {
  List<int> parts(String v) => v
      .split(RegExp(r'[-+ ]'))
      .first
      .split('.')
      .map((s) => int.tryParse(s) ?? 0)
      .toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < x.length || i < y.length; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d.sign;
  }
  return 0;
}

/// Background checks stay quiet when offline.
Future<UpdateInfo?> checkForUpdate(String url, String current,
    {HttpClient? client}) async {
  try {
    return await queryUpdate(url, current, client: client);
  } catch (_) {
    return null;
  }
}

/// Null means a valid feed confirmed there is no newer version. Failures
/// throw, so an explicit check cannot report "up to date" while offline.
Future<UpdateInfo?> queryUpdate(String url, String current,
    {HttpClient? client}) async {
  final uri = Uri.tryParse(url.trim());
  if (uri == null || !(uri.scheme == 'https' || uri.scheme == 'http')) {
    throw const FormatException('Invalid update feed URL');
  }
  final c = client ?? HttpClient()
    ..connectionTimeout = const Duration(seconds: 8);
  try {
    final req = await c.getUrl(uri);
    final res = await req.close().timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) throw HttpException('Update feed unavailable');
    final bytes = <int>[];
    await for (final chunk in res.timeout(const Duration(seconds: 10))) {
      bytes.addAll(chunk);
      if (bytes.length > 1048576)
        throw const FormatException('Update feed is too large');
    }
    final body = utf8.decode(bytes);
    final j = jsonDecode(body);
    if (j is! Map ||
        j['version'] is! String ||
        !RegExp(r'^\d+\.\d+(\.\d+)?([-+].*)?$')
            .hasMatch(j['version'] as String)) {
      throw const FormatException('Invalid update feed');
    }
    final v = j['version'] as String;
    if (compareVersions(v, current) <= 0) return null;
    final target = j['url'] is String ? Uri.tryParse(j['url'] as String) : null;
    return UpdateInfo(
        v,
        target != null && {'https', 'http'}.contains(target.scheme)
            ? target.toString()
            : null);
  } finally {
    if (client == null) c.close();
  }
}
