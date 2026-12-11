import 'dart:convert';

import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/debrid/debrid_enricher.dart';
import 'package:flixquest/sources/debrid/debrid_service.dart';
import 'package:flixquest/sources/debrid/torbox_client.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/stream_quality.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const String _key = 'tb-secret-key-0123456789';
const String _base = 'https://api.torbox.test/v1/api';
const String _hash = 'abcdef0123456789abcdef0123456789abcdef01';
const String _hash2 = '2222222222222222222222222222222222222222';

http.Response _json(Object? body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: const <String, String>{'content-type': 'application/json'},
    );

TorBoxClient _client(MockClientHandler handler) => TorBoxClient(
      apiKey: _key,
      client: MockClient(handler),
      baseUrl: _base,
      timeout: const Duration(seconds: 2),
      cacheCheckTimeout: const Duration(seconds: 2),
    );

RankingPrefs _prefs({
  List<String> langs = const <String>['de'],
  bool allowTorrents = true,
  bool allowUsenet = true,
  bool preferUsenet = true,
  bool preferDebrid = true,
  bool debridCachedOnly = true,
}) =>
    RankingPrefs(
      preferredLanguages: langs,
      allowTorrents: allowTorrents,
      allowUsenet: allowUsenet,
      preferUsenet: preferUsenet,
      preferDebrid: preferDebrid,
      debridCachedOnly: debridCachedOnly,
    );

SourceCandidate _p2p(String hash, int height, {int seeders = 120}) =>
    SourceCandidate.addon(StremioStream(
      infoHash: hash,
      fileIdx: 0,
      name: 'Torrentio',
      title: 'Film 2024 $height' 'p German WEB-DL',
      seeders: seeders,
      addonName: 'Torrentio',
    ));

SourceCandidate _usenet(int height) {
  final base = SourceCandidate.usenetRelease(
    id: 'nzb-$height',
    nzbUrl: 'https://treasure-maps.test/api?t=get&id=$height',
    title: 'Film 2024 $height' 'p German DL WEB-DL',
    originName: 'Treasure Maps',
  );
  return SourceCandidate.nativeDebrid(base,
      providerId: 'torbox', providerName: 'TorBox');
}

class _FakeProvider implements DebridProvider {
  _FakeProvider(this.cached);
  final Set<String> cached;

  @override
  DebridProviderId get id => DebridProviderId.torbox;

  @override
  String get displayName => 'TorBox';

  @override
  Future<Map<String, DebridCacheHit>> checkTorrentCache(List<String> hashes) async =>
      <String, DebridCacheHit>{
        for (final h in hashes)
          h: DebridCacheHit(hash: h, cached: cached.contains(h)),
      };

  @override
  Future<Map<String, DebridCacheHit>> checkUsenetCache(List<String> hashes) async =>
      <String, DebridCacheHit>{
        for (final h in hashes)
          h: DebridCacheHit(hash: h, cached: true, isUsenet: true),
      };

  @override
  Future<DebridAccountInfo> verifyAccount() async => const DebridAccountInfo(
      email: 'a@b.c', planLabel: 'Pro', planTier: 2, supportsUsenet: true);

  @override
  Future<DebridResolvedStream> resolveTorrent({
    required String infoHash,
    String? magnet,
    int? fileIdx,
    String? fileName,
    int? season,
    int? episode,
    Duration? runtime,
    int? height,
    bool instantOnly = false,
  }) async =>
      const DebridResolvedStream(
          url: 'https://cdn.test/x', fileName: 'x.mkv', providerName: 'TorBox');

  @override
  Future<DebridResolvedStream> resolveUsenet({
    required String nzbUrl,
    String? password,
    String? fileName,
    int? season,
    int? episode,
    Duration? runtime,
    int? height,
    bool instantOnly = false,
  }) async =>
      const DebridResolvedStream(
          url: 'https://cdn.test/x',
          fileName: 'x.mkv',
          providerName: 'TorBox',
          isUsenet: true);
}

void main() {
  group('TorBoxClient account', () {
    test('reads the plan tier and Usenet entitlement', () async {
      Uri? seen;
      final c = _client((req) async {
        seen = req.url;
        expect(req.headers['Authorization'], 'Bearer $_key');
        return _json({
          'success': true,
          'data': {
            'plan': 2,
            'email': 'me@example.com',
            'premium_expires_at': '2027-01-01T00:00:00Z',
          },
        });
      });
      final info = await c.verifyAccount();
      expect(seen!.path, '/v1/api/user/me');
      expect(info.planTier, 2);
      expect(info.planLabel, 'Pro');
      expect(info.supportsUsenet, isTrue);
      expect(info.email, 'me@example.com');
      expect(info.expiresAt, DateTime.parse('2027-01-01T00:00:00Z'));
    });

    test('an error never leaks the API key', () async {
      final c = _client((req) async => _json({
            'success': false,
            'detail': 'Invalid API token $_key',
          }, 401));
      Object? error;
      try {
        await c.verifyAccount();
      } catch (e) {
        error = e;
      }
      expect(error, isA<DebridException>());
      final text = error.toString();
      expect(text.contains(_key), isFalse);
      expect(text, contains('[redacted]'));
    });

    test('a non-JSON body is reported, not thrown raw', () async {
      final c = _client((req) async => http.Response('<html>oops</html>', 502));
      expect(c.verifyAccount(), throwsA(isA<DebridException>()));
    });
  });

  group('TorBoxClient cache lookups', () {
    test('batches 85 torrent hashes into 80 + 5 requests and caches', () async {
      final chunks = <List<String>>[];
      var calls = 0;
      final c = _client((req) async {
        calls++;
        final hashes =
            req.url.queryParameters['hash']!.split(',').toList(growable: false);
        chunks.add(hashes);
        expect(req.url.queryParameters['format'], 'object');
        // The file list made the response an order of magnitude larger; the
        // names only matter when a stream is resolved, not while ranking.
        expect(req.url.queryParameters.containsKey('list_files'), isFalse);
        // Reply the way TorBox does when the file list was asked for.
        return _json({
          'success': true,
          'data': {
            for (final h in hashes)
              h: {
                'name': 'Film',
                'size': 1000,
                'files': <Map<String, Object?>>[
                  {'id': 1, 'short_name': 'Film.mkv', 'size': 1000},
                ],
              },
          },
        });
      });
      final hashes = <String>[
        for (var i = 0; i < 85; i++) i.toRadixString(16).padLeft(40, '0'),
      ];
      final hits = await c.checkTorrentCache(hashes);
      expect(calls, 2);
      expect(chunks.map((c) => c.length), <int>[80, 5]);
      expect(hits, hasLength(85));
      expect(hits.values.every((h) => h.cached), isTrue);
      expect(hits.values.first.files.single.name, 'Film.mkv');

      // Second call is served from the in-memory cache (5 min TTL).
      await c.checkTorrentCache(hashes);
      expect(calls, 2);
    });

    test('accepts the list payload shape and reports misses', () async {
      final c = _client((req) async {
        final hashes = req.url.queryParameters['hash']!.split(',');
        return _json({
          'success': true,
          'data': <Map<String, Object?>>[
            {
              'hash': hashes.first,
              'name': 'Film',
              'size': 4242,
              'files': <Map<String, Object?>>[],
            },
          ],
        });
      });
      final hits = await c.checkTorrentCache(<String>[_hash, _hash2]);
      expect(hits[_hash]!.cached, isTrue);
      expect(hits[_hash]!.sizeBytes, 4242);
      expect(hits[_hash2]!.cached, isFalse);
    });

    test('a rate-limited call is retried instead of failing the lookup',
        () async {
      var calls = 0;
      final c = _client((req) async {
        calls++;
        if (calls == 1) {
          return http.Response(
            jsonEncode({'success': false, 'detail': 'slow down'}),
            429,
            headers: const <String, String>{'content-type': 'application/json'},
          );
        }
        return _json({
          'success': true,
          'data': {_hash: true},
        });
      });
      final hits = await c.checkTorrentCache(<String>[_hash]);
      expect(calls, 2);
      expect(hits[_hash]!.cached, isTrue);
    });

    test('a torrent already in the account is reused, not re-added', () async {
      var createCalls = 0;
      Future<http.Response> handler(http.Request req) async {
        final path = req.url.path;
        if (path.endsWith('/torrents/createtorrent')) {
          createCalls++;
          return _json(
            {'success': false, 'detail': 'TORRENT_ALREADY_EXISTS'},
            400,
          );
        }
        if (path.endsWith('/torrents/mylist')) {
          return _json({
            'success': true,
            'data': <Map<String, Object?>>[
              {
                'id': 77,
                'hash': _hash,
                'files': <Map<String, Object?>>[
                  {
                    'id': 8,
                    'short_name': 'Film.2024.1080p.mkv',
                    'size': 2400000000,
                  },
                ],
              },
            ],
          });
        }
        if (path.endsWith('/torrents/requestdl')) {
          return _json({'success': true, 'data': 'https://store.test/dl/reused'});
        }
        return _json({'success': false, 'detail': 'unexpected $path'}, 404);
      }

      final c = _client(handler);
      final r = await c.resolveTorrent(infoHash: _hash);
      expect(createCalls, 1);
      expect(r.url, 'https://store.test/dl/reused');
      expect(r.fileName, 'Film.2024.1080p.mkv');
    });

    test('Usenet lookups use their own endpoint', () async {
      final c = _client((req) async {
        expect(req.url.path, '/v1/api/usenet/checkcached');
        expect(req.url.queryParameters.containsKey('list_files'), isFalse);
        return _json({
          'success': true,
          'data': {'abc123': true},
        });
      });
      final hits = await c.checkUsenetCache(<String>['abc123', 'def456']);
      expect(hits['abc123']!.cached, isTrue);
      expect(hits['abc123']!.isUsenet, isTrue);
      expect(hits['def456']!.cached, isFalse);
    });
  });

  group('TorBoxClient resolution', () {
    test('creates, lists, picks the episode file and requests a link',
        () async {
      Uri? dl;
      final c = _client((req) async {
        final path = req.url.path;
        if (path.endsWith('/torrents/createtorrent')) {
          expect(req.method, 'POST');
          expect(req.body, contains('magnet'));
          return _json({
            'success': true,
            'data': {'torrent_id': 42},
          });
        }
        if (path.endsWith('/torrents/mylist')) {
          return _json({
            'success': true,
            'data': {
              'files': <Map<String, Object?>>[
                {'id': 5, 'short_name': 'Show.S01E01.1080p.mkv', 'size': 1100000000},
                {'id': 7, 'short_name': 'Show.S01E02.1080p.mkv', 'size': 1200000000},
              ],
            },
          });
        }
        if (path.endsWith('/torrents/requestdl')) {
          dl = req.url;
          return _json({'success': true, 'data': 'https://store.test/dl/abc'});
        }
        return _json({'success': false, 'detail': 'unexpected $path'}, 404);
      });

      final r = await c.resolveTorrent(
        infoHash: _hash,
        fileName: 'Show.S01E02.1080p.mkv',
        season: 1,
        episode: 2,
      );
      expect(r.url, 'https://store.test/dl/abc');
      expect(r.fileName, 'Show.S01E02.1080p.mkv');
      expect(r.sizeBytes, 1200000000);
      expect(r.isUsenet, isFalse);
      expect(dl!.queryParameters['token'], _key);
      expect(dl!.queryParameters['torrent_id'], '42');
      expect(dl!.queryParameters['file_id'], '7');
    });

    test('invalid info-hash is rejected before any request', () async {
      var calls = 0;
      final c = _client((req) async {
        calls++;
        return _json({'success': true, 'data': <String, Object?>{}});
      });
      expect(c.resolveTorrent(infoHash: 'nope'),
          throwsA(isA<DebridException>()));
      expect(calls, 0);
    });

    test('resolves a Usenet NZB through TorBox', () async {
      final c = _client((req) async {
        final path = req.url.path;
        if (path.endsWith('/usenet/createusenetdownload')) {
          return _json({
            'success': true,
            'data': {'usenet_id': 9},
          });
        }
        if (path.endsWith('/usenet/mylist')) {
          return _json({
            'success': true,
            'data': {
              'files': <Map<String, Object?>>[
                {'id': 3, 'short_name': 'Film.2024.German.1080p.mkv', 'size': 4200000000},
              ],
            },
          });
        }
        if (path.endsWith('/usenet/requestdl')) {
          return _json({'success': true, 'data': 'https://store.test/nzb/abc'});
        }
        return _json({'success': false, 'detail': 'unexpected $path'}, 404);
      });
      final r = await c.resolveUsenet(
          nzbUrl: 'https://treasure-maps.test/api?t=get&id=1');
      expect(r.url, 'https://store.test/nzb/abc');
      expect(r.isUsenet, isTrue);
      expect(r.fileName, contains('German'));
    });
  });

  group('enrichWithNativeDebrid', () {
    test('no provider: the list is returned untouched', () async {
      final input = <SourceCandidate>[_p2p(_hash, 1080)];
      expect(identical(await enrichWithNativeDebrid(input), input), isTrue);
    });

    test('a cached P2P hash gains a cached native row, P2P kept as fallback',
        () async {
      final input = <SourceCandidate>[_p2p(_hash, 2160), _p2p(_hash2, 1080)];
      final out = await enrichWithNativeDebrid(input,
          provider: _FakeProvider(<String>{_hash}));
      expect(out, hasLength(3));
      final native = out.firstWhere((c) => c.isNativeDebrid);
      expect(native.id, contains('native:torbox'));
      expect(native.quality.debrid, DebridCache.cached);
      expect(native.quality.debridService, 'TorBox');
      expect(native.playable, isTrue);
      expect(native.label, contains('TorBox'));
      expect(out.where((c) => c.isNativeDebrid), hasLength(1));
      expect(out.where((c) => !c.isNativeDebrid), hasLength(2));
    });

    test('an NZB candidate is promoted for TorBox without a cache lookup',
        () async {
      final input = <SourceCandidate>[
        SourceCandidate.addon(const StremioStream(
          url: 'https://treasure-maps.test/download/7.nzb',
          name: 'Addon',
          title: 'Film 2024 1080p German',
          addonName: 'Addon',
          fileName: 'Film.2024.nzb',
        )),
      ];
      final out = await enrichWithNativeDebrid(input,
          provider: _FakeProvider(const <String>{}));
      expect(out, hasLength(2));
      expect(out.first.isNativeDebrid, isTrue);
      expect(out.last.isNativeDebrid, isFalse);
    });
  });

  group('delivery ranking', () {
    test('Usenet > cached native Debrid > direct > P2P', () {
      final usenet = _usenet(1080);
      final debrid4k = SourceCandidate.nativeDebrid(
        _p2p(_hash, 2160),
        providerId: 'torbox',
        providerName: 'TorBox',
      );
      final direct4k = SourceCandidate.addon(const StremioStream(
        url: 'https://cdn.test/film-2160.mkv',
        name: 'Addon',
        title: 'Film 2024 2160p German WEB-DL',
        addonName: 'Addon',
      ));
      final p2p4k = _p2p(_hash2, 2160);

      final ranked = rankCandidates(
          <SourceCandidate>[p2p4k, direct4k, debrid4k, usenet], _prefs());
      expect(ranked.map((r) => r.candidate.id).toList(), <String>[
        usenet.id,
        debrid4k.id,
        direct4k.id,
        p2p4k.id,
      ]);
      expect(ranked.every((r) => r.demotion == Demotion.none), isTrue);
    });

    test('a native Debrid row survives torrents-off, the P2P one does not', () {
      final debrid = SourceCandidate.nativeDebrid(
        _p2p(_hash, 2160),
        providerId: 'torbox',
        providerName: 'TorBox',
      );
      final p2p = _p2p(_hash2, 2160);
      final ranked = rankCandidates(
          <SourceCandidate>[p2p, debrid], _prefs(allowTorrents: false));
      expect(ranked.first.candidate.id, debrid.id);
      expect(ranked.first.demotion, Demotion.none);
      final p2pRow = ranked.firstWhere((r) => r.candidate.id == p2p.id);
      expect(p2pRow.demotion, Demotion.torrentsOff);
    });

    test('the app language beats a bigger stream in another tier', () {
      final germanSd = SourceCandidate.addon(const StremioStream(
        url: 'https://cdn.test/de.mkv',
        name: 'Addon',
        title: 'Film 2024 1080p German WEB-DL',
        addonName: 'Addon',
      ));
      final englishUsenet = SourceCandidate.nativeDebrid(
        SourceCandidate.usenetRelease(
          id: 'en',
          nzbUrl: 'https://treasure-maps.test/x.nzb',
          title: 'Film 2024 2160p English WEB-DL',
          originName: 'Treasure Maps',
        ),
        providerId: 'torbox',
        providerName: 'TorBox',
      );
      final ranked =
          rankCandidates(<SourceCandidate>[englishUsenet, germanSd], _prefs());
      expect(ranked.first.candidate.id, germanSd.id);
    });

    test('an SD Usenet row never outranks a 4K Debrid row', () {
      final sdUsenet = _usenet(480);
      final debrid4k = SourceCandidate.nativeDebrid(
        _p2p(_hash, 2160),
        providerId: 'torbox',
        providerName: 'TorBox',
      );
      final ranked =
          rankCandidates(<SourceCandidate>[sdUsenet, debrid4k], _prefs());
      expect(ranked.first.candidate.id, debrid4k.id);
    });

    test('with preferUsenet off, cached Debrid leads', () {
      final usenet = _usenet(1080);
      final debrid = SourceCandidate.nativeDebrid(
        _p2p(_hash, 1080),
        providerId: 'torbox',
        providerName: 'TorBox',
      );
      final ranked = rankCandidates(
          <SourceCandidate>[usenet, debrid], _prefs(preferUsenet: false));
      expect(ranked.first.candidate.id, debrid.id);
    });
  });
}
