// ignore_for_file: unawaited_futures

import 'package:better_player_plus/better_player_plus.dart';
import 'package:better_player_plus/src/video_player/video_player_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'better_player_mock_controller.dart';
import 'better_player_test_utils.dart';
import 'mock_method_channel.dart';

Map<String, Object?> _t(
  int g,
  int t,
  String? lang,
  String? label, {
  bool selected = false,
  bool isDefault = false,
  int channels = 2,
  String mime = 'audio/mp4a-latm',
  bool supported = true,
}) => <String, Object?>{
  'group': g,
  'track': t,
  'language': lang,
  'label': label,
  'channels': channels,
  'mimeType': mime,
  'selected': selected,
  'supported': supported,
  'isDefault': isDefault,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final mock = MockMethodChannel();
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(mock.channel, (call) {
      calls.add(call);
      if (call.method == 'selectAudioTrackAt') return Future<Object?>.value(true);
      return mock.handle(call);
    });
  });

  test('native tracks (an MKV with three audio tracks) replace the manifest list', () async {
    final c = BetterPlayerMockController(const BetterPlayerConfiguration());
    final events = <BetterPlayerEvent>[];
    c.addEventsListener(events.add);
    try {
      await c.setupDataSource(BetterPlayerDataSource.network(BetterPlayerTestUtils.forBiggerBlazesUrl));
      c.videoPlayerController!.handleEventForTesting(
        VideoEvent(
          eventType: VideoEventType.audioTracksChanged,
          key: null,
          audioTracks: <Map<String, Object?>>[
            _t(0, 0, 'eng', 'English', selected: true, channels: 6, mime: 'audio/ac3'),
            _t(1, 0, 'ger', 'Deutsch'),
            _t(2, 0, 'jpn', null, channels: 8, mime: 'audio/eac3'),
          ],
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final tracks = c.betterPlayerAsmsAudioTracks!;
      expect(c.audioTracksAreNative, isTrue);
      expect(tracks.map((t) => t.language), <String?>['eng', 'ger', 'jpn']);
      expect(tracks.map((t) => t.id), <int?>[0, 1, 2]);
      expect(c.betterPlayerAsmsAudioTrack, same(tracks.first));
      expect(tracks.first.channelLabel, '5.1');
      expect(tracks.first.codecLabel, 'AC-3');
      expect(tracks.last.channelLabel, '7.1');
      expect(tracks.last.codecLabel, 'E-AC-3');
      expect(events.map((e) => e.betterPlayerEventType), contains(BetterPlayerEventType.audioTracksChanged));

      c.setAudioTrack(tracks[1], byUser: true);
      await Future<void>.delayed(Duration.zero);
      final select = calls.lastWhere((x) => x.method == 'selectAudioTrackAt');
      expect((select.arguments as Map)['group'], 1);
      expect((select.arguments as Map)['track'], 0);
      expect(c.betterPlayerAsmsAudioTrack, same(tracks[1]));
      final changed = events.lastWhere((e) => e.betterPlayerEventType == BetterPlayerEventType.changedAudioTrack);
      expect(changed.parameters!['byUser'], isTrue);
      expect(changed.parameters!['language'], 'ger');
      expect(calls.where((x) => x.method == 'setAudioTrack'), isEmpty, reason: 'no label/order guessing');
    } finally {
      c.dispose();
    }
  });

  test('an empty native list keeps the manifest tracks', () async {
    final c = BetterPlayerMockController(const BetterPlayerConfiguration());
    try {
      await c.setupDataSource(BetterPlayerDataSource.network(BetterPlayerTestUtils.forBiggerBlazesUrl));
      c.videoPlayerController!.handleEventForTesting(
        VideoEvent(eventType: VideoEventType.audioTracksChanged, key: null, audioTracks: const []),
      );
      await Future<void>.delayed(Duration.zero);
      expect(c.audioTracksAreNative, isFalse);
    } finally {
      c.dispose();
    }
  });

  test('preferred languages reach the native selector once the player exists', () async {
    final c = BetterPlayerMockController(const BetterPlayerConfiguration());
    try {
      await c.setPreferredAudioLanguages(<String>['de', 'en']);
      expect(calls.where((x) => x.method == 'setPreferredAudioLanguages'), isEmpty);
      await c.setupDataSource(BetterPlayerDataSource.network(BetterPlayerTestUtils.forBiggerBlazesUrl));
      await Future<void>.delayed(Duration.zero);
      final call = calls.lastWhere((x) => x.method == 'setPreferredAudioLanguages');
      expect((call.arguments as Map)['languages'], <String>['de', 'en']);
      expect(c.preferredAudioLanguages, <String>['de', 'en']);
    } finally {
      c.dispose();
    }
  });

  test('method channel parses the audioTracks event', () {
    final track = BetterPlayerAsmsAudioTrack.fromNative(0, _t(3, 1, ' de ', '', isDefault: true));
    expect(track.language, 'de');
    expect(track.label, isNull);
    expect(track.isDefault, isTrue);
    expect(track.isNative, isTrue);
  });

  group('4.5.2', () {
    VideoEvent tracksEvent(List<Map<String, Object?>> t) =>
        VideoEvent(eventType: VideoEventType.audioTracksChanged, key: null, audioTracks: t);

    test('tracks this phone cannot decode stay listed and are not selected', () async {
      final c = BetterPlayerMockController(const BetterPlayerConfiguration());
      try {
        await c.setupDataSource(BetterPlayerDataSource.network(BetterPlayerTestUtils.forBiggerBlazesUrl));
        c.videoPlayerController!.handleEventForTesting(tracksEvent(<Map<String, Object?>>[
          _t(1, 0, 'de', null, channels: 6, mime: 'audio/eac3', supported: false, isDefault: true),
          _t(2, 0, 'en', null, channels: 6, mime: 'audio/ac3', supported: false),
          _t(3, 0, 'en', "Director's Commentary", selected: true),
        ]));
        await Future<void>.delayed(Duration.zero);
        final tracks = c.betterPlayerAsmsAudioTracks!;
        expect(tracks.map((t) => t.supported), <bool>[false, false, true]);
        expect(tracks.map((t) => t.groupIndex), <int?>[1, 2, 3]);
        expect(c.betterPlayerAsmsAudioTrack, same(tracks[2]));
        calls.clear();
        c.setAudioTrack(tracks[0], byUser: true);
        await Future<void>.delayed(Duration.zero);
        expect(calls.where((x) => x.method == 'selectAudioTrackAt'), isEmpty);
        expect(c.betterPlayerAsmsAudioTrack, same(tracks[2]));
      } finally {
        c.dispose();
      }
    });

    test('a new file drops the last file\'s tracks; an empty native report clears them', () async {
      final c = BetterPlayerMockController(const BetterPlayerConfiguration());
      try {
        await c.setupDataSource(BetterPlayerDataSource.network(BetterPlayerTestUtils.forBiggerBlazesUrl));
        c.videoPlayerController!.handleEventForTesting(tracksEvent(<Map<String, Object?>>[
          _t(1, 0, 'de', null, selected: true),
          _t(2, 0, 'en', null),
        ]));
        await Future<void>.delayed(Duration.zero);
        expect(c.betterPlayerAsmsAudioTracks, hasLength(2));
        c.videoPlayerController!.handleEventForTesting(tracksEvent(const <Map<String, Object?>>[]));
        await Future<void>.delayed(Duration.zero);
        expect(c.betterPlayerAsmsAudioTracks, isEmpty);
        expect(c.betterPlayerAsmsAudioTrack, isNull);
        c.videoPlayerController!.handleEventForTesting(tracksEvent(<Map<String, Object?>>[_t(1, 0, 'de', null)]));
        await Future<void>.delayed(Duration.zero);
        expect(c.betterPlayerAsmsAudioTracks, hasLength(1));
        // (the mock's second setup never completes; the reset happens first)
        c.setupDataSource(BetterPlayerDataSource.network(BetterPlayerTestUtils.forBiggerBlazesUrl));
        await Future<void>.delayed(Duration.zero);
        expect(c.betterPlayerAsmsAudioTracks ?? const <BetterPlayerAsmsAudioTrack>[], isEmpty);
      } finally {
        c.dispose();
      }
    });

    test('keepOverride reaches the native selector', () async {
      final c = BetterPlayerMockController(const BetterPlayerConfiguration());
      try {
        await c.setupDataSource(BetterPlayerDataSource.network(BetterPlayerTestUtils.forBiggerBlazesUrl));
        await c.setPreferredAudioLanguages(<String>['ja', 'de', 'en'], keepOverride: true);
        final call = calls.lastWhere((x) => x.method == 'setPreferredAudioLanguages');
        expect((call.arguments as Map)['keepOverride'], isTrue);
        await c.setPreferredAudioLanguages(<String>['de', 'en']);
        expect((calls.lastWhere((x) => x.method == 'setPreferredAudioLanguages').arguments as Map)['keepOverride'], isFalse);
      } finally {
        c.dispose();
      }
    });

    test('fromNative reads supported and codecs', () {
      final m = _t(0, 0, 'de', null, supported: false)..['codecs'] = 'ec-3';
      final t = BetterPlayerAsmsAudioTrack.fromNative(0, m);
      expect(t.supported, isFalse);
      expect(t.codecs, 'ec-3');
      expect(BetterPlayerAsmsAudioTrack.fromNative(0, _t(0, 0, 'de', null)).supported, isTrue);
    });
  });
}
