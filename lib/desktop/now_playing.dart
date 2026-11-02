// What is playing, for everything outside the player that shows it or
// controls it: the window title, the tray menu, Windows' media overlay
// (SMTC, media keys), taskbar buttons and Discord.
import 'package:flutter/foundation.dart';

class NowPlayingInfo {
  const NowPlayingInfo({
    required this.title,
    this.subtitle,
    this.artworkUrl,
    this.playing = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.hasNext = false,
    this.live = false,
  });
  final String title;
  final String? subtitle;
  final String? artworkUrl;
  final bool playing;
  final Duration position;
  final Duration duration;
  final bool hasNext;
  final bool live;

  NowPlayingInfo copyWith(
          {bool? playing,
          Duration? position,
          Duration? duration,
          bool? hasNext}) =>
      NowPlayingInfo(
        title: title,
        subtitle: subtitle,
        artworkUrl: artworkUrl,
        playing: playing ?? this.playing,
        position: position ?? this.position,
        duration: duration ?? this.duration,
        hasNext: hasNext ?? this.hasNext,
        live: live,
      );
}

/// Commands from outside the player.
abstract class NowPlayingControls {
  void togglePlay();
  void play();
  void pause();
  void next();
  void seekBy(Duration d);
  void stop();
}

abstract interface class ProfilePlaybackControls {
  Future<void> finishForProfileChange();
}

class NowPlaying extends ValueNotifier<NowPlayingInfo?> {
  NowPlaying._() : super(null);
  static final NowPlaying instance = NowPlaying._();

  NowPlayingControls? _controls;
  Object? _owner;

  void claim(Object owner, NowPlayingInfo info, NowPlayingControls controls) {
    _owner = owner;
    _controls = controls;
    value = info;
  }

  void update(Object owner, NowPlayingInfo Function(NowPlayingInfo) f) {
    final v = value;
    if (_owner != owner || v == null) return;
    value = f(v);
  }

  void release(Object owner) {
    if (_owner != owner) return;
    _owner = null;
    _controls = null;
    value = null;
  }

  NowPlayingControls? get controls => _controls;
}
