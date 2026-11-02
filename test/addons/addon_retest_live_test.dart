// Live retest of real add-ons through the app's own install and setup code:
// install (setting up with defaults when the add-on asks for setup and its
// defaults are enough), then each resource it offers. Writes a pass/fail
// table to build/addon_retest.md and .json. Run with:
//   flutter test test/addons/addon_retest_live_test.dart
@Tags(['live'])
library;

import 'dart:convert';
import 'dart:io';

import 'package:flixquest/addons/addon_config.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/stremio_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

const _others = <String>[
  'https://v3-cinemeta.strem.io/manifest.json',
  'https://watchhub.strem.io/manifest.json',
  'https://caching.stremio.net/publicdomainmovies.now.sh/manifest.json',
  'https://1fe84bc728af-stremio-radios.baby-beamup.club/manifest.json',
  'https://099757617587-watch-next.baby-beamup.club/manifest.json',
  'https://aftercredits.almosteffective.com/manifest.json',
  'https://addon.peario.xyz/manifest.json',
  'https://discussio.elfhosted.com/manifest.json',
  'https://gtsubs.strem.top/manifest.json',
  'https://4b139a4b7f94-ktuvit-stremio.baby-beamup.club/manifest.json',
  'https://4b139a4b7f94-wizdom-stremio-v2.baby-beamup.club/manifest.json',
  'https://tr-altyazi.altyazi.workers.dev/manifest.json',
  'https://api.cinesenseai.com/stremio/manifest.json',
  'https://plaviohd.edon.workers.dev/manifest.json',
  'https://hydra-torrent.noe359866.workers.dev/manifest.json',
  'https://muvikor.dipo.web.id/manifest.json',
  'https://lucky-term-218b.az51blog.workers.dev/manifest.json',
  // Retired or moved, kept to check the messages.
  'https://knightcrawler.elfhosted.com/manifest.json',
  'https://letterboxd.almosteffective.com/manifest.json',
];

class _Result {
  _Result(this.name, this.url);
  String name;
  final String url;
  String install = '';
  final Map<String, String> calls = <String, String>{};
  String verdict = 'FAIL';
  String reason = '';

  Map<String, Object> toJson() => <String, Object>{
        'name': name,
        'url': url,
        'install': install,
        'calls': calls,
        'verdict': verdict,
        'reason': reason,
      };
}

String _short(Object e) {
  final s = e is AddonInstallException ? e.message : '$e';
  final line = s.split('\n').first;
  return line.length > 90 ? '${line.substring(0, 90)}…' : line;
}

final Map<String, Map<String, dynamic>> _hostedInfo =
    <String, Map<String, dynamic>>{};

Future<void> _probe(StremioClient client, _Result r) async {
  final store = AddonStore(MemoryAddonStorage(), client: client);
  await store.load();
  InstalledAddon? a;
  try {
    final h = _hostedInfo[r.url];
    if (h?['setup'] == 'web') {
      // As Discover does: straight to its own setup page.
      throw AddonNeedsSetupException('web setup first',
          manifestUrl: r.url, configurePage: h!['configure'] as String?);
    }
    a = await store.installFromUrl(r.url);
    r.install = 'installed';
  } on AddonNeedsSetupException catch (e) {
    final fields = e.fields;
    if (fields.isNotEmpty) {
      final values = initialConfigValues(fields);
      final missing = validateConfig(fields, values);
      if (missing.isEmpty) {
        final url = buildConfiguredManifestUrl(
            e.manifestUrl, sdkConfigPayload(fields, values));
        try {
          a = await store.installFromUrl(url,
              force: true,
              setup:
                  AddonSetup(baseManifestUrl: e.manifestUrl, values: values));
          r.install = 'set up in-app (${fields.length} fields, defaults)';
        } catch (e2) {
          r.install = 'setup failed: ${_short(e2)}';
        }
      } else {
        r.install = 'needs setup: form with ${fields.length} fields, '
            'needs ${missing.keys.join(', ')}';
        r.verdict = 'SETUP';
        r.reason = 'Needs the user\'s own ${missing.keys.join('/')}; '
            'in-app form offered';
        return;
      }
    } else {
      final page = e.configurePage;
      String state = 'no page';
      if (page != null) {
        try {
          final res = await http
              .get(Uri.parse(page))
              .timeout(const Duration(seconds: 20));
          state = 'HTTP ${res.statusCode}';
        } catch (x) {
          state = _short(x);
        }
      }
      r.install = 'needs setup: web page $page ($state)';
      r.verdict = state == 'HTTP 200' ? 'SETUP' : 'FAIL';
      r.reason = state == 'HTTP 200'
          ? 'Setup page opens in-app; install link is caught'
          : 'Setup page unreachable ($state)';
      return;
    }
  } catch (e) {
    r.install = _short(e);
    r.reason = r.install;
    return;
  }
  if (a == null) {
    r.reason = r.install;
    return;
  }
  final m = a.stremio!;
  r.name = m.name;
  final base = a.baseUrl!;
  var worked = 0, failed = 0;
  Future<void> call(String what, Future<int> Function() f) async {
    try {
      final n = await f().timeout(const Duration(seconds: 25));
      r.calls[what] = 'ok $n';
      if (n > 0) worked++;
    } catch (e) {
      r.calls[what] = 'FAIL ${_short(e)}';
      failed++;
    }
  }

  final cat = m.catalogs.where((c) => c.isBrowsable).firstOrNull;
  String? metaId;
  String? metaType;
  if (cat != null) {
    await call('catalog', () async {
      final items = await client.catalog(base, cat.type, cat.id);
      if (items.isNotEmpty) {
        metaId = items.first.id;
        metaType = items.first.type.isEmpty ? cat.type : items.first.type;
      }
      return items.length;
    });
  }
  if (metaId != null && m.supports('meta', metaType!, metaId)) {
    await call(
        'meta',
        () async =>
            (await client.meta(base, metaType!, metaId!)) == null ? 0 : 1);
  }
  final movie = m.types.contains('movie') || !m.types.contains('series');
  final type = movie ? 'movie' : 'series';
  final id = movie ? 'tt0111161' : 'tt0944947:1:1';
  if (m.supports('stream', type, id)) {
    await call(
        'stream', () async => (await client.streams(base, type, id)).length);
  } else if (metaId != null && m.supports('stream', metaType!, metaId)) {
    await call('stream',
        () async => (await client.streams(base, metaType!, metaId!)).length);
  }
  if (m.supports('subtitles', type, id)) {
    await call('subtitles',
        () async => (await client.subtitles(base, type, id)).length);
  }
  if (r.calls.isEmpty) {
    r.verdict = 'PASS';
    r.reason = 'Installed; offers ${m.resources.map((x) => x.name).join(', ')} '
        'for ids not tested here';
  } else if (failed == 0) {
    r.verdict = 'PASS';
    r.reason = worked > 0
        ? 'All calls answered'
        : 'All calls answered, no results for the sample title';
  } else if (worked > 0) {
    r.verdict = 'PARTIAL';
    r.reason = r.calls.entries
        .where((e) => e.value.startsWith('FAIL'))
        .map((e) => '${e.key}: ${e.value.substring(5)}')
        .join('; ');
  } else {
    r.reason = r.calls.values.firstWhere((v) => v.startsWith('FAIL'));
  }
}

void main() {
  test('retest: hosted instances and popular add-ons', () async {
    final hosted = jsonDecode(
        File('assets/addons/hosted_instances.json').readAsStringSync());
    final entries =
        (hosted is List ? hosted : (hosted as Map)['addons']) as List;
    for (final e in entries) {
      final m = e as Map;
      _hostedInfo[m['transportUrl'] as String] =
          Map<String, dynamic>.from(m['hosted'] as Map);
    }
    final urls = <String>{
      for (final e in entries) (e as Map)['transportUrl'] as String,
      ..._others,
    }.toList();
    expect(urls.length, greaterThanOrEqualTo(40));
    final client = StremioClient(timeout: const Duration(seconds: 25));
    final results = <_Result>[
      for (final u in urls) _Result(Uri.parse(u).host, u),
    ];
    var next = 0;
    Future<void> worker() async {
      while (next < results.length) {
        final r = results[next++];
        try {
          await _probe(client, r).timeout(const Duration(seconds: 120));
        } catch (e) {
          r.reason = 'timed out: ${_short(e)}';
        }
      }
    }

    await Future.wait(<Future<void>>[for (var i = 0; i < 8; i++) worker()]);
    final out = StringBuffer()
      ..writeln('| # | Add-on | Verdict | Install | Calls | Reason |')
      ..writeln('|---|---|---|---|---|---|');
    for (final (i, r) in results.indexed) {
      out.writeln(
          '| ${i + 1} | ${r.name.replaceAll('|', '/')} | ${r.verdict} | '
          '${r.install.replaceAll('|', '/')} | '
          '${r.calls.entries.map((e) => '${e.key} ${e.value}').join('; ').replaceAll('|', '/')} | '
          '${r.reason.replaceAll('|', '/')} |');
    }
    final counts = <String, int>{};
    for (final r in results) {
      counts.update(r.verdict, (n) => n + 1, ifAbsent: () => 1);
    }
    out.writeln('\n$counts of ${results.length}');
    Directory('build').createSync(recursive: true);
    File('build/addon_retest.md').writeAsStringSync(out.toString());
    File('build/addon_retest.json').writeAsStringSync(
        const JsonEncoder.withIndent(' ')
            .convert(results.map((r) => r.toJson()).toList()));
    // ignore: avoid_print
    print(out);
    // The in-app setup must turn configurable add-ons into working ones.
    expect(results.where((r) => r.install.startsWith('set up in-app')),
        isNotEmpty);
    expect(results.where((r) => r.verdict == 'PASS').length,
        greaterThanOrEqualTo(25));
  }, timeout: const Timeout(Duration(minutes: 15)));
}
