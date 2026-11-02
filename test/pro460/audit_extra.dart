import 'package:flixquest/addons/stremio_models.dart';
import 'package:flixquest/sources/source_candidate.dart';
import 'package:flixquest/sources/source_gatherer.dart';
import 'package:flixquest/sources/source_ranking.dart';
import 'package:flixquest/sources/ui/source_chooser.dart';
import 'package:flixquest/sources/ui/torrent_buffering_view.dart';
import 'package:flixquest/torrent/prebuffer.dart';
import 'package:flixquest/torrent/torrent_engine.dart';
import 'package:flixquest/torrent/torrent_session.dart';
import 'package:flixquest/torrent/warmup.dart';
import 'package:flutter/material.dart';

var _n = 0;
SourceCandidate _t(String release, {int seeders = 200, String size = '4 GB'}) =>
    SourceCandidate.addon(StremioStream(
      name: 'Torrentio\n',
      title: '$release\n👤 $seeders 💾 $size ⚙️ 1337x',
      infoHash: (_n++).toRadixString(16).padLeft(40, '0'),
      addonName: 'Torrentio',
    ))
      ..order = _n;

List<SourceCandidate> auditCandidates() => <SourceCandidate>[
      _t('Dune.Part.Two.2024.2160p.BluRay.REMUX.HEVC.DV.TrueHD.Atmos',
          seeders: 900, size: '70 GB'),
      _t('Dune.Part.Two.2024.1080p.BluRay.x264.DTS', seeders: 500),
      _t('Dune.Part.Two.2024.German.720p.WEB.x264', seeders: 90),
      _t('Dune.Part.Two.2024.German.DL.1080p.BluRay.x264', seeders: 60),
      _t('Dune.Part.Two.2024.German.DL.2160p.WEB.HEVC',
          seeders: 40, size: '18 GB'),
      _t('Dune.Part.Two.2024.FRENCH.2160p.WEB.HEVC', seeders: 300),
      _t('Dune.Part.Two.2024.MULTi.1080p.WEB [ger eng fre spa ita]',
          seeders: 25),
    ];

const auditRanking = RankingPrefs(
    preferredLanguages: <String>['de', 'en'],
    originalLanguage: 'en',
    capabilities:
        DeviceCapabilities(hevc: true, hdr10: true, dolbyVision: true));

Widget sourceChooserPage() => Scaffold(
      backgroundColor: Colors.black,
      body: Align(
        alignment: Alignment.bottomCenter,
        child: SourceChooser(
          initial: GatherSnapshot(auditCandidates(), const <JobStatus>[],
              complete: true),
          prefs: auditRanking,
          title: 'Dune: Part Two (2024)',
          startInList: true,
          runtime: const Duration(minutes: 166),
        ),
      ),
    );

Map<String, dynamic> setupManifestForAudit() => <String, dynamic>{
      'id': 'test.cfg',
      'name': 'Configurable',
      'version': '1.0.0',
      'description': 'Streams from your debrid account.',
      'resources': <Object>[],
      'types': <String>['movie', 'series'],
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
      ],
    };

// 4.7.5 G: the torrent wait screens (warm-up and prebuffer) in the audit.
const _mb = 1024 * 1024;
Widget bufferingWarmupPage() => TorrentBufferingView(
      title: 'Dune: Part Two (2024)',
      sourceLabel: 'Dune.Part.Two.2024.German.DL.1080p.BluRay.x264 · Torrentio',
      onCancel: () {},
      onSkip: () {},
      progress: const TorrentProgress(
        TorrentPhase.checking,
        TorrentStatus(
            id: 'h1', hasInfo: true, peers: 3, seeds: 1, downSpeed: 180 * 1024),
        warmup: WarmupStage.gainingSpeed,
        waited: Duration(seconds: 17),
        rate: 180 * 1024,
      ),
    );

Widget bufferingPrebufferPage() => TorrentBufferingView(
      title: 'Dune: Part Two (2024)',
      sourceLabel: 'Dune.Part.Two.2024.German.DL.1080p.BluRay.x264 · Torrentio',
      onCancel: () {},
      onSkip: () {},
      progress: const TorrentProgress(
        TorrentPhase.buffering,
        TorrentStatus(
            id: 'h1',
            hasInfo: true,
            peers: 14,
            seeds: 6,
            downSpeed: 2.0 * _mb,
            fileSize: 2048 * _mb,
            file: 'Dune.Part.Two.2024.German.DL.1080p.BluRay.x264.mkv'),
        plan: PrebufferPlan(
            requiredBytes: 100 * _mb,
            requiredSeconds: 300,
            bitrate: .34 * _mb,
            rate: 2.0 * _mb,
            fileSize: 2048 * _mb),
        have: 25 * _mb,
        rate: 2.0 * _mb,
      ),
    );
