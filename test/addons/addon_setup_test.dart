import 'dart:convert';
import 'dart:io';

import 'package:flixquest/addons/addon_config.dart';
import 'package:flixquest/addons/addon_discovery.dart';
import 'package:flixquest/addons/addon_store.dart';
import 'package:flixquest/addons/stremio_client.dart';
import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/addons/ui/addon_setup.dart';
import 'package:flixquest/design/app_design.dart';
import 'package:flixquest/design/design_presets.dart';
import 'package:flutter/material.dart';
import 'package:flixquest/design/design_nav.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// A configurable add-on as the Stremio SDK publishes it: the plain
/// manifest lists nothing; the configured one does.
const _base = 'https://cfg.invalid/manifest.json';
Map<String, dynamic> _plain() => <String, dynamic>{
      'id': 'test.cfg',
      'name': 'Configurable',
      'version': '1.0.0',
      'resources': <Object>[],
      'types': <String>['movie'],
      'catalogs': <Object>[],
      'behaviorHints': <String, Object>{
        'configurable': true,
        'configurationRequired': true,
      },
      'config': <Object>[
        {'key': 'apiKey', 'type': 'text', 'title': 'API key', 'required': true},
        {
          'key': 'quality',
          'type': 'select',
          'title': 'Quality',
          'options': ['1080p', '4K'],
          'default': '4K',
        },
        {'key': 'cached', 'type': 'checkbox', 'title': 'Cached only'},
        {
          'key': 'hdr',
          'type': 'checkbox',
          'title': 'HDR',
          'default': 'checked'
        },
        {'key': 'limit', 'type': 'number', 'title': 'Limit'},
        {'type': 'text', 'title': 'no key, skipped'},
      ],
    };

Map<String, dynamic> _configured() => <String, dynamic>{
      ..._plain(),
      'resources': <String>['stream'],
      'behaviorHints': <String, Object>{'configurable': true},
    };

final List<String> _requests = <String>[];

http.Client _http() => MockClient((req) async {
      final url = req.url.toString();
      _requests.add(url);
      if (url == _base) return http.Response(jsonEncode(_plain()), 200);
      if (url.startsWith('https://cfg.invalid/') &&
          url.endsWith('/manifest.json')) {
        return http.Response(jsonEncode(_configured()), 200);
      }
      if (url.startsWith('https://page.invalid')) {
        return http.Response('<html>setup</html>', 200,
            headers: {'content-type': 'text/html'});
      }
      if (url.startsWith('https://empty.invalid')) {
        return http.Response(
            jsonEncode(<String, Object>{
              'id': 'x.empty',
              'name': 'Empty',
              'version': '1',
              'resources': <Object>[],
              'types': <Object>[],
              'catalogs': <Object>[],
            }),
            200);
      }
      return http.Response('nope', 404);
    });

AddonStore _store(MemoryAddonStorage prefs, MemorySecretStore secrets) =>
    AddonStore(prefs, client: StremioClient(client: _http()), secrets: secrets);

void main() {
  setUp(_requests.clear);

  group('config fields', () {
    final fields = configFieldsOf(_plain());

    test('reads the SDK config array leniently', () {
      expect(fields.map((f) => f.key),
          <String>['apiKey', 'quality', 'cached', 'hdr', 'limit']);
      expect(fields[0].required, isTrue);
      expect(fields[1].type, ConfigFieldType.select);
      expect(fields[1].options.map((o) => o.value), <String>['1080p', '4K']);
      expect(fields[4].type, ConfigFieldType.number);
      final mapped = AddonConfigField.fromJson(<String, Object>{
        'key': 'lang',
        'type': 'select',
        'options': <String, String>{'en': 'English', 'de': 'German'},
        'required': 'true',
      })!;
      expect(mapped.options.last.label, 'German');
      expect(mapped.required, isTrue);
      expect(
          AddonConfigField.fromJson(
                  <String, Object>{'key': 'x', 'type': 'weird'})!
              .type,
          ConfigFieldType.text);
    });

    test('initial values follow the SDK defaults', () {
      expect(initialConfigValues(fields), <String, String>{
        'apiKey': '',
        'quality': '4K',
        'cached': '',
        'hdr': 'on',
        'limit': '',
      });
    });

    test('secrets: passwords and key-like names only', () {
      expect(fields[0].secret, isTrue);
      expect(fields[1].secret, isFalse);
      bool secret(String key, [String type = 'text']) =>
          AddonConfigField.fromJson(<String, String>{'key': key, 'type': type})!
              .secret;
      expect(secret('rd_token'), isTrue);
      expect(secret('Password'), isTrue);
      expect(secret('anything', 'password'), isTrue);
      expect(secret('pin'), isTrue);
      expect(secret('spinner'), isFalse);
      expect(secret('language'), isFalse);
    });

    test('validation: required answers and numbers', () {
      final values = initialConfigValues(fields)..['limit'] = 'ten';
      expect(validateConfig(fields, values),
          <String, String>{'apiKey': 'Required', 'limit': 'Must be a number'});
      values
        ..['apiKey'] = 'k'
        ..['limit'] = '10';
      expect(validateConfig(fields, values), isEmpty);
    });

    test('payload: ticked boxes are "on", unticked left out', () {
      final values = initialConfigValues(fields)..['apiKey'] = 'k';
      expect(sdkConfigPayload(fields, values), <String, String>{
        'apiKey': 'k',
        'quality': '4K',
        'hdr': 'on',
        'limit': '',
      });
    });
  });

  group('configured URLs', () {
    test('encodeURIComponent matches JavaScript', () {
      expect(jsEncodeUriComponent("a b&c=d/é!~*'()_.-"),
          "a%20b%26c%3Dd%2F%C3%A9!~*'()_.-");
      expect(jsEncodeUriComponent('{"k":"v"}'), '%7B%22k%22%3A%22v%22%7D');
    });

    test('built the way the SDK landing page does', () {
      final url = buildConfiguredManifestUrl(
          'https://h.invalid/sub/manifest.json', <String, String>{'k': 'a b'});
      // encodeURIComponent(JSON.stringify({k: "a b"}))
      expect(url,
          'https://h.invalid/sub/%7B%22k%22%3A%22a%20b%22%7D/manifest.json');
    });

    test('split recovers base and answers; rebuild replaces them', () {
      const url = 'https://h.invalid/%7B%22k%22%3A%22a%20b%22%7D/manifest.json';
      final (plain, values, enc) = splitConfiguredUrl(url);
      expect(plain, 'https://h.invalid/manifest.json');
      expect(values, <String, String>{'k': 'a b'});
      expect(enc, ConfigEncoding.uriJson);
      expect(buildConfiguredManifestUrl(url, <String, String>{'k': 'c'}),
          'https://h.invalid/%7B%22k%22%3A%22c%22%7D/manifest.json');
    });

    test('base64 config segments round-trip', () {
      final url = buildConfiguredManifestUrl(
          _base, <String, String>{'token': 'xyz', 'n': '1'},
          encoding: ConfigEncoding.base64Json);
      expect(url, isNot(contains('%')));
      final (plain, values, enc) = splitConfiguredUrl(url);
      expect(plain, _base);
      expect(values, <String, String>{'token': 'xyz', 'n': '1'});
      expect(enc, ConfigEncoding.base64Json);
    });

    test('a plain path segment is not mistaken for config', () {
      const url = 'https://h.invalid/stremio/manifest.json';
      expect(splitConfiguredUrl(url).$1, url);
      expect(splitConfiguredUrl(url).$2, isNull);
    });

    test('setup page: behaviorHints first, then /configure', () {
      expect(
          configurePageFor(_plain(), _base), 'https://cfg.invalid/configure');
      expect(
          configurePageFor(<String, dynamic>{
            'behaviorHints': <String, String>{
              'configurationURL': 'https://x.invalid/setup'
            }
          }, _base),
          'https://x.invalid/setup');
    });

    test('install links a setup page navigates to', () {
      expect(installUrlFrom('stremio://h.invalid/abc/manifest.json'),
          'https://h.invalid/abc/manifest.json');
      expect(installUrlFrom('https://h.invalid/abc/manifest.json'),
          'https://h.invalid/abc/manifest.json');
      expect(
          installUrlFrom('https://web.stremio.com/#/addons?addon='
              '${Uri.encodeComponent('https://h.invalid/x/manifest.json')}'),
          'https://h.invalid/x/manifest.json');
      expect(installUrlFrom('https://h.invalid/configure'), isNull);
      expect(installUrlFrom('stremio:///discover'), isNull);
    });

    test('normalize: setup pages, fragments and addon= links', () {
      expect(normalizeManifestUrl('https://h.invalid/configure'),
          'https://h.invalid/manifest.json');
      expect(normalizeManifestUrl('https://h.invalid/abc/configure.html#x'),
          'https://h.invalid/abc/manifest.json');
      expect(
          normalizeManifestUrl('stremio:///addons?addon='
              '${Uri.encodeComponent('https://h.invalid/m/manifest.json')}'),
          'https://h.invalid/m/manifest.json');
    });
  });

  group('installing', () {
    test('an empty configurable manifest asks for setup', () async {
      final store = _store(MemoryAddonStorage(), MemorySecretStore());
      await store.load();
      final e = await store
          .installFromUrl(_base)
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect(e, isA<AddonNeedsSetupException>());
      final n = e! as AddonNeedsSetupException;
      expect(n.fields, hasLength(5));
      expect(n.configurePage, 'https://cfg.invalid/configure');
      expect(n.canInstallAnyway, isFalse);
      expect(StremioManifest.fromJson(_plain()).needsSetup, isTrue);
      expect(store.all, isEmpty);
    });

    test('a web page asks for setup on that page', () async {
      final store = _store(MemoryAddonStorage(), MemorySecretStore());
      final e = await store
          .installFromUrl('https://page.invalid/configure')
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect(e, isA<AddonNeedsSetupException>());
      expect((e! as AddonNeedsSetupException).message, contains('web page'));
    });

    test('a manifest URL that answers with a page: moved or retired', () async {
      final store = _store(MemoryAddonStorage(), MemorySecretStore());
      final e = await store
          .installFromUrl('https://page.invalid/manifest.json')
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect(e, isA<AddonInstallException>());
      expect(e, isNot(isA<AddonNeedsSetupException>()));
      expect('$e', contains('retired'));
    });

    test('a hosted instance marked for web setup goes to its page', () async {
      final list = parseAddonCollection(<Object>[
        {
          'transportUrl': _base,
          'hosted': {
            'by': 'Host',
            'setup': 'web',
            'configure': 'https://cfg.invalid/configure',
          },
          'manifest': _configured(),
        }
      ], hostedInstancesSource);
      final d = list.single;
      expect(d.needsSetup, isTrue);
      expect(d.hasConfigForm, isFalse);
      final store = _store(MemoryAddonStorage(), MemorySecretStore());
      final e = await d
          .installInto(store)
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect(e, isA<AddonNeedsSetupException>());
      final n = e! as AddonNeedsSetupException;
      expect(n.configurePage, 'https://cfg.invalid/configure');
      expect(n.fields, isEmpty);
      expect(n.manifest!['name'], 'Configurable');
      expect(_requests, isEmpty);
    });

    test('an empty manifest that cannot be set up says so', () async {
      final store = _store(MemoryAddonStorage(), MemorySecretStore());
      final e = await store
          .installFromUrl('https://empty.invalid/manifest.json')
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect(e, isA<AddonInstallException>());
      expect(e, isNot(isA<AddonNeedsSetupException>()));
      expect('$e', contains('lists nothing'));
    });

    test('a 404 gets a plain message', () async {
      final store = _store(MemoryAddonStorage(), MemorySecretStore());
      final e = await store
          .installFromUrl('https://gone.invalid/manifest.json')
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect('$e', contains('404'));
    });

    test('secrets go to the vault, not preferences; reload restores', () async {
      final prefs = MemoryAddonStorage();
      final secrets = MemorySecretStore();
      final store = _store(prefs, secrets);
      await store.load();
      final values = <String, String>{'apiKey': 'SECRET123', 'quality': '4K'};
      final url = buildConfiguredManifestUrl(_base, values);
      final a = await store.installFromUrl(url,
          setup: AddonSetup(
              baseManifestUrl: _base,
              values: values,
              secretKeys: const <String>{'apiKey'}));
      expect(a.hasSecrets, isTrue);
      expect(prefs.value, isNot(contains('SECRET123')));
      expect(prefs.value, contains('"quality"'));
      expect(secrets.values[a.vaultKey], contains('SECRET123'));

      final again = _store(prefs, secrets);
      await again.load();
      final b = again.all.single;
      expect(b.url, url);
      expect(b.setup!.values['apiKey'], 'SECRET123');
      expect(b.needsSetupAgain, isFalse);

      // The keystore lost it (new phone, cleared data): set up again.
      secrets.values.clear();
      final lost = _store(prefs, secrets);
      await lost.load();
      expect(lost.all.single.needsSetupAgain, isTrue);
      expect(lost.all.single.setup!.values['quality'], '4K');
      expect(lost.all.single.setup!.values.containsKey('apiKey'), isFalse);
    });

    test('setting up again replaces in place and clears the old vault',
        () async {
      final prefs = MemoryAddonStorage();
      final secrets = MemorySecretStore();
      final store = _store(prefs, secrets);
      await store.load();
      await store.installJson(<String, Object>{
        'id': 'first',
        'name': 'First',
        'version': '1',
        'resources': <String>['stream'],
        'types': <String>['movie'],
      }, url: 'https://first.invalid/manifest.json');
      final v1 = <String, String>{'apiKey': 'one'};
      final old = await store.installFromUrl(
          buildConfiguredManifestUrl(_base, v1),
          setup: AddonSetup(
              baseManifestUrl: _base,
              values: v1,
              secretKeys: const <String>{'apiKey'}));
      await store.setEnabled(old.key, false);
      await Future<void>.delayed(const Duration(milliseconds: 2));
      final v2 = <String, String>{'apiKey': 'two'};
      final fresh = await store.installFromUrl(
          buildConfiguredManifestUrl(_base, v2),
          setup: AddonSetup(
              baseManifestUrl: _base,
              values: v2,
              secretKeys: const <String>{'apiKey'}),
          replacing: old.key);
      expect(store.all.map((a) => a.name), <String>['First', 'Configurable']);
      expect(store.all.last.enabled, isFalse);
      expect(store.all.last.url, contains('two'));
      expect(secrets.values.containsKey(old.vaultKey),
          old.vaultKey == fresh.vaultKey);
      expect(secrets.values[fresh.vaultKey], contains('two'));
      await store.remove(fresh.key);
      expect(secrets.values, isEmpty);
    });
  });

  group('setup form', () {
    testWidgets('builds the configured URL from the answers and installs',
        (tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);
      final prefs = MemoryAddonStorage();
      final secrets = MemorySecretStore();
      final store = _store(prefs, secrets);
      await tester.runAsync(store.load);
      await tester.pumpWidget(MaterialApp(
        home: AddonSetupScreen(
          manifest: _plain(),
          baseManifestUrl: _base,
          store: store,
        ),
      ));
      await tester.pump();
      expect(find.byKey(const ValueKey('config-apiKey')), findsOneWidget);
      expect(find.text('Quality'), findsOneWidget);

      final state =
          tester.state<AddonSetupScreenState>(find.byType(AddonSetupScreen));
      // Without the required key Install waits, and the line over it
      // names the field; nothing is fetched.
      expect(state.missing.map((f) => f.key), <String>['apiKey']);
      expect(find.byKey(const ValueKey('config-missing')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('config-install')));
      await tester.pump();
      expect(_requests, isEmpty);
      // Only whitespace still counts as blank.
      await tester.enterText(find.byKey(const ValueKey('config-apiKey')), '  ');
      await tester.pump();
      expect(find.byKey(const ValueKey('config-missing')), findsOneWidget);
      // A direct install() still reports the field inline.
      await tester.runAsync(state.install);
      await tester.pump();
      expect(find.text('Required'), findsOneWidget);
      expect(_requests, isEmpty);

      await tester.enterText(
          find.byKey(const ValueKey('config-apiKey')), 'k 1');
      await tester.pump();
      expect(find.byKey(const ValueKey('config-missing')), findsNothing);
      expect(find.text('Required'), findsNothing);
      expect(
          state.configuredUrl,
          buildConfiguredManifestUrl(_base, <String, String>{
            'apiKey': 'k 1',
            'quality': '4K',
            'hdr': 'on',
            'limit': '',
          }));
      await tester.runAsync(state.install);
      await tester.pump();
      final a = store.all.single;
      expect(a.url, state.configuredUrl);
      expect(a.setup!.secretKeys, <String>{'apiKey'});
      expect(prefs.value, isNot(contains('k 1')));
    });

    testWidgets('prefills answers when setting up again', (tester) async {
      final store = _store(MemoryAddonStorage(), MemorySecretStore());
      final existing = InstalledAddon(
        kind: AddonKind.stremio,
        json: _configured(),
        url: buildConfiguredManifestUrl(
            _base, <String, String>{'apiKey': 'old', 'quality': '1080p'}),
      );
      await tester.pumpWidget(MaterialApp(
        home: AddonSetupScreen(
          manifest: _plain(),
          baseManifestUrl: _base,
          existing: existing,
          store: store,
        ),
      ));
      await tester.pump();
      final state =
          tester.state<AddonSetupScreenState>(find.byType(AddonSetupScreen));
      expect(state.values['apiKey'], 'old');
      expect(state.values['quality'], '1080p');
      // Absent from the old URL means it was unticked.
      expect(state.values['hdr'], '');
    });
  });

  group('hosted instances', () {
    test('the bundled list parses, every entry hosted and under 50KB', () {
      final file = File(hostedInstancesAsset);
      // rootBundle hands bigger assets to an isolate, which never finishes
      // under the test clock.
      expect(file.lengthSync(), lessThan(50 * 1024));
      final list = parseAddonCollection(
          jsonDecode(file.readAsStringSync()), hostedInstancesSource);
      expect(list.length, greaterThanOrEqualTo(20));
      for (final a in list) {
        expect(a.hosted, isNotNull, reason: a.name);
        expect(a.hosted!.by, isNotEmpty);
        expect(a.manifestUrl, startsWith('https://'));
      }
      expect(list.where((a) => a.needsSetup), isNotEmpty);
      expect(list.where((a) => a.hasConfigForm), isNotEmpty);
    });
  });

  group('designs', () {
    test('presets by id; overrides on top; junk falls back', () {
      expect(AppDesign.fromJson('netflix'), AppDesign.netflix);
      expect(AppDesign.fromJson(<String, Object>{'preset': 'nope'}),
          AppDesign.classic);
      final d = AppDesign.fromJson(<String, Object>{
        'preset': 'prime',
        'nav': 'floating',
        'cardRadius': 99,
        'cards': 'bogus',
        'wash': ['#000000', '#FFFFFF'],
      });
      expect(d.nav, NavStyle.floating);
      expect(d.cardRadius, 24);
      expect(d.cards, AppDesign.prime.cards);
      expect(d.wash!.$2, const Color(0xFFFFFFFF));
      expect(d.hero, AppDesign.prime.hero);
    });

    test('each preset really differs from the others', () {
      const p = AppDesign.presets;
      expect(p.map((d) => d.id).toSet(), hasLength(5));
      // Since 4.4.0 each design has its own tab set (DesignNav), not only
      // its own bar style.
      expect(
          p
              .map((d) => DesignNav.destinations(d)
                  .map((n) => '${n.tab.id}:${n.label}')
                  .join(','))
              .toSet(),
          hasLength(5));
      expect(p.map((d) => d.details).toSet(), hasLength(5));
      for (final d in p) {
        expect(d.label.toLowerCase(),
            anyOf(contains('-style'), 'flixquest classic'));
      }
    });

    test('preset add-ons equal the built-in catalog entries', () {
      final catalog = jsonDecode(
              File('assets/addons/flixquest_catalog.json').readAsStringSync())
          as Map<String, dynamic>;
      final entries = <String, dynamic>{
        for (final a in catalog['addons'] as List)
          (a as Map)['id'] as String: a,
      };
      for (final d in AppDesign.presets.where((d) => !d.isClassic)) {
        final json = DesignPresets.addonJson(d)!;
        expect(jsonEncode(entries[json['id']]), jsonEncode(json), reason: d.id);
      }
      expect(DesignPresets.addonJson(AppDesign.classic), isNull);
    });

    test('store: chooseDesign puts one preset on top, others off', () async {
      final store = AddonStore(MemoryAddonStorage());
      await store.load();
      expect(store.design, AppDesign.classic);
      await store.chooseDesign(
          DesignPresets.addonJson(AppDesign.apple), DesignPresets.keys);
      expect(store.design, AppDesign.apple);
      await store.chooseDesign(
          DesignPresets.addonJson(AppDesign.disney), DesignPresets.keys);
      expect(store.design, AppDesign.disney);
      expect(store.enabled.map((a) => a.key),
          <String>[DesignPresets.keyOf(AppDesign.disney)]);
      expect(store.all, hasLength(2));
      await store.chooseDesign(null, DesignPresets.keys);
      expect(store.design, AppDesign.classic);
      // A design add-on from elsewhere wins when it is higher.
      await store.installJson(<String, Object>{
        'flixquest': 1,
        'id': 'mine',
        'name': 'Mine',
        'version': '1',
        'design': <String, Object>{'preset': 'netflix', 'nav': 'top'},
      });
      expect(store.design.nav, NavStyle.top);
      expect(store.design.id, 'netflix');
    });
  });
}
