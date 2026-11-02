import '../l10n/tx.dart';
import '../models/live_tv.dart';

/// Why a Live TV request failed; picks the message shown with the retry
/// button.
enum LiveTvFailure { network, timeout, geoBlocked, invalid, unavailable }

class DaddyLiveException implements Exception {
  const DaddyLiveException(this.message, [this.kind]);

  final String message;
  final LiveTvFailure? kind;

  @override
  String toString() => message;
}

/// Shown when Live TV is switched off remotely.
String get liveTvUnavailableMessage =>
    tx('Live TV is temporarily unavailable. Please try again.');

/// Converts network and API failures into copy that is safe to show in the
/// UI (EN/DE): no URLs, platform details or stack-like text.
String friendlyLiveTvError(Object error) {
  if (error is DaddyLiveException && error.kind != null) {
    return switch (error.kind!) {
      LiveTvFailure.network => tx(
          'Couldn’t connect to Live TV. Check your internet connection and try again.'),
      LiveTvFailure.timeout =>
        tx('Live TV is taking too long to respond. Please try again.'),
      LiveTvFailure.geoBlocked => tx(
          'This channel is only available in Germany (the broadcaster blocks other countries).'),
      LiveTvFailure.invalid =>
        tx('Live TV returned an invalid response. Please try again later.'),
      LiveTvFailure.unavailable => liveTvUnavailableMessage,
    };
  }
  final unavailable = liveTvUnavailableMessage;
  final raw =
      (error is DaddyLiveException ? error.message : error.toString()).trim();
  if (raw.isEmpty) return unavailable;

  final lower = raw.toLowerCase();
  if (lower.contains('timeout') || lower.contains('timed out')) {
    return friendlyLiveTvError(
        const DaddyLiveException('', LiveTvFailure.timeout));
  }
  if (lower.contains('socketexception') ||
      lower.contains('clientexception') ||
      lower.contains('failed host lookup') ||
      lower.contains('connection reset') ||
      lower.contains('connection refused') ||
      lower.contains('handshakeexception') ||
      lower.contains('network is unreachable')) {
    return friendlyLiveTvError(
        const DaddyLiveException('', LiveTvFailure.network));
  }
  if (lower.contains('formatexception') ||
      lower.contains('invalid data') ||
      lower.contains('unexpected response') ||
      lower.contains('json')) {
    return friendlyLiveTvError(
        const DaddyLiveException('', LiveTvFailure.invalid));
  }
  if (RegExp(
    r'https?://|uri[=:]|platformexception|methodchannel|stack trace|flixquest',
    caseSensitive: false,
  ).hasMatch(raw)) {
    return unavailable;
  }

  final concise = raw
      .replaceFirst(
        RegExp(r'^(?:Bad state:\s*|[A-Za-z0-9_.]+(?:Exception|Error):\s*)'),
        '',
      )
      .split('\n')
      .first
      .trim();
  if (concise.isEmpty || concise.length > 140) return unavailable;
  return concise;
}

class DaddyLiveCatalog {
  const DaddyLiveCatalog({
    required this.channels,
    required this.epg,
    required this.categories,
  });

  final List<Channel> channels;
  final DaddyLiveEpg epg;
  final List<String> categories;
}

abstract interface class LiveTvService {
  Future<DaddyLiveCatalog> getCatalog({bool refresh = false});

  Future<DaddyLiveStream> getStream(String channelId);

  void close();
}
