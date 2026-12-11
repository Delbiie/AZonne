import 'dart:convert';

import 'package:flixquest/addons/addon_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// The manifest a Stremio add-on served at its *configured* address: it already
/// carries the catalogs and options picked during setup, unlike the generic
/// manifest of the bare add-on.
Map<String, dynamic> _configuredManifest() => <String, dynamic>{
      'id': 'org.test.addon',
      'version': '1.2.3',
      'name': 'Test Addon',
      'description': 'Configured German catalogs',
      'resources': <dynamic>['catalog', 'stream'],
      'types': <dynamic>['movie', 'series'],
      'catalogs': <dynamic>[
        <String, dynamic>{
          'type': 'movie',
          'id': 'de-top',
          'name': 'Deutsch Top',
          'extra': <dynamic>[
            <String, dynamic>{'name': 'search'},
          ],
        },
      ],
    };

InstalledAddon _stremio({String? url, AddonSetup? setup}) => InstalledAddon(
      kind: AddonKind.stremio,
      json: _configuredManifest(),
      url: url,
      setup: setup,
    );

void main() {
  group('shareManifestJson', () {
    test('copies the applied manifest, not a generic one', () {
      final addon = _stremio(url: 'https://addon.test/config.json');

      final copy = addon.shareManifestJson;
      final parsed = jsonDecode(copy) as Map<String, dynamic>;

      expect(parsed['id'], 'org.test.addon');
      expect(parsed['version'], '1.2.3');
      final catalogs = parsed['catalogs'] as List<dynamic>;
      expect(catalogs.single['id'], 'de-top',
          reason: 'the configured catalog selection must be in the copy');
      expect(parsed.toString(), contains('Deutsch Top'));
    });

    test('is pretty-printed and round-trips', () {
      final copy = _stremio().shareManifestJson;

      expect(copy, startsWith('{\n  "id": "org.test.addon"'));
      expect(jsonDecode(copy), _configuredManifest());
    });

    test('never leaks the configured URL or a secret answer', () {
      final addon = _stremio(
        url: 'https://addon.test/hunter2-secret/config.json?apikey=hunter2',
        setup: const AddonSetup(
          baseManifestUrl: 'https://addon.test/config.json',
          values: <String, String>{'password': 'hunter2', 'language': 'de'},
          secretKeys: <String>{'password'},
          viaWebPage: true,
        ),
      );

      final copy = addon.shareManifestJson;

      expect(copy, isNot(contains('hunter2')));
      expect(copy, isNot(contains('addon.test')));
      expect(copy, isNot(contains('apikey')));
      expect(copy, isNot(contains('"url"')));
      // The manifest itself is still complete.
      expect(jsonDecode(copy), _configuredManifest());
    });

    test('works for a AZonne add-on as well', () {
      final addon = InstalledAddon(
        kind: AddonKind.flixquest,
        json: <String, dynamic>{
          'flixquest': 1,
          'id': 'azonne.look.test',
          'name': 'Test Look',
          'version': '2.0.0',
          'design': <String, dynamic>{'kind': 'apple'},
        },
      );

      final parsed =
          jsonDecode(addon.shareManifestJson) as Map<String, dynamic>;

      expect(parsed['flixquest'], 1);
      expect(parsed['id'], 'azonne.look.test');
      expect(parsed['design'], <String, dynamic>{'kind': 'apple'});
    });

    test('a web-page setup with an unreadable URL still yields the manifest',
        () {
      final addon = _stremio(
        url: 'https://addon.test/verylongconfigurationstring/manifest.json',
        setup: const AddonSetup(
          baseManifestUrl: 'https://addon.test/manifest.json',
          viaWebPage: true,
        ),
      );

      expect(addon.hasSecrets, isTrue);
      expect(jsonDecode(addon.shareManifestJson), _configuredManifest());
    });
  });

  group('installUrl', () {
    test('the configured manifest address is the install link', () {
      const url = 'https://torrentio.test/configure/eyJkZQ/manifest.json';
      expect(_stremio(url: url).installUrl, url);
    });

    test('always ends in .json, even from a query or a bare directory', () {
      expect(
        _stremio(url: 'https://addon.test/config/abc/manifest.json?x=1')
            .installUrl,
        'https://addon.test/config/abc/manifest.json',
      );
      expect(
        _stremio(url: 'https://addon.test/config/abc').installUrl,
        'https://addon.test/config/abc/manifest.json',
      );
      expect(
        _stremio(url: 'https://addon.test/').installUrl,
        'https://addon.test/manifest.json',
      );
    });

    test('a secret add-on still has one: that is what makes it the same setup',
        () {
      final addon = _stremio(
        url: 'https://addon.test/hunter2/manifest.json',
        setup: const AddonSetup(
          baseManifestUrl: 'https://addon.test/manifest.json',
          values: <String, String>{'password': 'hunter2'},
          secretKeys: <String>{'password'},
        ),
      );
      expect(addon.hasSecrets, isTrue);
      expect(addon.installUrl, 'https://addon.test/hunter2/manifest.json');
    });

    test('a pasted AZonne add-on has no link, and junk is ignored', () {
      expect(
        InstalledAddon(
          kind: AddonKind.flixquest,
          json: <String, dynamic>{
            'flixquest': 1,
            'id': 'azonne.look.test',
            'name': 'Test Look',
          },
        ).installUrl,
        isNull,
      );
      expect(_stremio().installUrl, isNull);
      expect(_stremio(url: '  ').installUrl, isNull);
      expect(_stremio(url: 'not a url').installUrl, isNull);
    });
  });
}
