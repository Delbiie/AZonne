import 'dart:async';

import 'package:media_kit/media_kit.dart';

/// The PC's hidden second player for the seamless torrent upgrade: opens
/// [url] muted and paused at [at] in libmpv and reports whether it decodes
/// (video size known, or a duration and a video track) within [timeout].
Future<bool> desktopUpgradeProbe(
  String url,
  Duration at, {
  Duration timeout = const Duration(seconds: 25),
}) async {
  final p = Player(
    configuration: const PlayerConfiguration(
      muted: true,
      title: 'AZonne probe',
      logLevel: MPVLogLevel.error,
    ),
  );
  final done = Completer<bool>();
  final subs = <StreamSubscription<Object?>>[];
  void check() {
    if (done.isCompleted) return;
    final s = p.state;
    final video = s.tracks.video.where((t) => t.id != 'auto' && t.id != 'no');
    if ((s.width ?? 0) > 0 ||
        (s.duration > Duration.zero && video.isNotEmpty && !s.buffering)) {
      done.complete(true);
    }
  }

  try {
    subs
      ..add(p.stream.width.listen((_) => check()))
      ..add(p.stream.duration.listen((_) => check()))
      ..add(p.stream.tracks.listen((_) => check()))
      ..add(p.stream.buffering.listen((_) => check()))
      ..add(
        p.stream.error.listen((_) {
          if (!done.isCompleted) done.complete(false);
        }),
      );
    await p.setVolume(0);
    await p.open(Media(url, start: at), play: false);
    return await done.future.timeout(timeout, onTimeout: () => false);
  } catch (_) {
    return false;
  } finally {
    for (final s in subs) {
      unawaited(s.cancel());
    }
    unawaited(p.dispose());
  }
}
