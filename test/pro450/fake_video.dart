// ignore_for_file: implementation_imports
import 'package:better_player_plus/src/video_player/video_player.dart';
import 'package:better_player_plus/src/video_player/video_player_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A video controller with no native player: records what the app asks.
class FakeVideo extends VideoPlayerController {
  FakeVideo() : super(autoCreate: false) {
    value = VideoPlayerValue(duration: Duration.zero);
  }
  final List<String> calls = <String>[];
  @override
  Future<void> play() async => value = value.copyWith(isPlaying: true);
  @override
  Future<void> pause() async => value = value.copyWith(isPlaying: false);
  @override
  Future<void> setLooping(bool looping) async {}
  @override
  Future<void> seekTo(Duration? position) async {
    calls.add('seek:${position?.inMilliseconds}');
    value = value.copyWith(position: position);
  }

  @override
  Future<Duration?> get position async => value.position;
  @override
  Future<void> setVolume(double volume) async {
    calls.add('volume:$volume');
  }

  @override
  Future<void> setSpeed(double speed) async {}
  @override
  Future<bool> selectAudioTrackAt(int group, int track) async {
    calls.add('audio:$group/$track');
    return true;
  }

  @override
  Future<void> setPreferredAudioLanguages(List<String> languages) async {
    calls.add('prefer:${languages.join(',')}');
  }

  @override
  Future<void> setPreferredAudioLanguagesKeepingTrack(
      List<String> languages) async {
    calls.add('prefer:${languages.join(',')}:keep');
  }

  String? lastSource;
  Duration? lastStart;

  @override
  Future<void> setNetworkDataSource(
    String dataSource, {
    VideoFormat? formatHint,
    Map<String, String?>? headers,
    bool useCache = false,
    int? maxCacheSize,
    int? maxCacheFileSize,
    String? cacheKey,
    bool? showNotification,
    String? title,
    String? author,
    String? imageUrl,
    String? notificationChannelName,
    Duration? overriddenDuration,
    String? licenseUrl,
    String? certificateUrl,
    Map<String, String>? drmHeaders,
    String? activityName,
    String? clearKey,
    String? videoExtension,
    bool isLive = false,
    DataSource? preRollDataSource,
    Duration? contentStartPosition,
  }) async {
    calls.add('source:$dataSource');
    lastSource = dataSource;
    lastStart = contentStartPosition;
  }

  /// The native player reporting its audio tracks.
  void reportAudio(List<Map<String, Object?>> tracks) =>
      handleEventForTesting(VideoEvent(
          eventType: VideoEventType.audioTracksChanged,
          key: null,
          audioTracks: tracks));
}

Map<String, Object?> nativeTrack(int g, String? lang, String? label,
        {bool selected = false,
        bool isDefault = false,
        int channels = 2,
        String mime = 'audio/mp4a-latm',
        bool supported = true,
        String? codecs}) =>
    <String, Object?>{
      'group': g,
      'track': 0,
      'language': lang,
      'label': label,
      'channels': channels,
      'mimeType': mime,
      'selected': selected,
      'supported': supported,
      'isDefault': isDefault,
      if (codecs != null) 'codecs': codecs,
    };

void mockPlayerChannels() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  for (final name in <String>[
    'better_player_channel',
    'better_player_plus/brightness',
    'better_player_plus/volume',
  ]) {
    messenger.setMockMethodCallHandler(MethodChannel(name),
        (call) async => name == 'better_player_channel' ? null : .5);
  }
}
