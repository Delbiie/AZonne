import 'dart:async';
/// Supported native Debrid services.
enum DebridProviderId {
  none,
  torbox;

  String get displayName => switch (this) {
        none => 'None',
        torbox => 'TorBox',
      };

  static DebridProviderId fromStorage(String? raw) {
    if (raw == null) return none;
    for (final v in values) {
      if (v.name == raw.trim().toLowerCase()) return v;
    }
    return none;
  }
}

/// One file inside a cached/active Debrid item.
class DebridFileInfo {
  const DebridFileInfo({
    required this.id,
    required this.name,
    required this.size,
  });

  final int id;
  final String name;
  final int size;
}

/// Verified Debrid account metadata.
class DebridAccountInfo {
  const DebridAccountInfo({
    required this.email,
    required this.planLabel,
    required this.planTier,
    required this.supportsUsenet,
    this.expiresAt,
  });

  final String email;
  final String planLabel;
  final int planTier;
  final bool supportsUsenet;
  final DateTime? expiresAt;
}

/// Result of a Debrid cache lookup for a single torrent/NZB hash.
class DebridCacheHit {
  const DebridCacheHit({
    required this.hash,
    required this.cached,
    this.isUsenet = false,
    this.name,
    this.sizeBytes,
    this.files = const <DebridFileInfo>[],
  });

  final String hash;
  final bool cached;
  final bool isUsenet;
  final String? name;
  final int? sizeBytes;
  final List<DebridFileInfo> files;
}

/// Direct HTTP stream resolved from a native Debrid provider.
class DebridResolvedStream {
  const DebridResolvedStream({
    required this.url,
    required this.fileName,
    this.sizeBytes,
    required this.providerName,
    this.isUsenet = false,
  });

  final String url;
  final String fileName;
  final int? sizeBytes;
  final String providerName;
  final bool isUsenet;
}

/// Sanitizes secrets (API keys, query tokens) out of error messages.
String sanitizeDebridText(String text, [String? secret]) {
  var out = text;
  if (secret != null && secret.isNotEmpty) {
    out = out.replaceAll(secret, '[redacted]');
  }
  out = out.replaceAll(
    RegExp(r'([?&]token=)[^&\s]+', caseSensitive: false),
    r'$1[redacted]',
  );
  out = out.replaceAll(
    RegExp(r'(Bearer\s+)[A-Za-z0-9._-]+', caseSensitive: false),
    r'$1[redacted]',
  );
  return out;
}

/// Error raised by a native Debrid provider (safe for logs/UI — never carries secrets).
class DebridException implements Exception {
  DebridException(String message, {this.statusCode, String? redactSecret})
      : message = sanitizeDebridText(message, redactSecret);

  final String message;
  final int? statusCode;

  @override
  String toString() =>
      statusCode == null ? message : 'DebridException($statusCode): $message';
}

/// Interface for native Debrid service integrations (TorBox, future RD/AD/PM).
abstract class DebridProvider {
  DebridProviderId get id;
  String get displayName;

  Future<DebridAccountInfo> verifyAccount();

  Future<Map<String, DebridCacheHit>> checkTorrentCache(List<String> hashes);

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
  });

  Future<Map<String, DebridCacheHit>> checkUsenetCache(List<String> hashes);

  Future<DebridResolvedStream> resolveUsenet({
    required String nzbUrl,
    String? password,
    String? fileName,
    int? season,
    int? episode,
    Duration? runtime,
    int? height,
    bool instantOnly = false,
  });
}

