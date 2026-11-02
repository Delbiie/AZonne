import 'dart:convert';

import 'addon_store.dart';

/// One add-on as it travels between a user's devices.
///
/// [key] is [InstalledAddon.key]: the manifest URL for a Stremio add-on (so
/// two set-ups of the same add-on stay apart) and the manifest id for a
/// AZonne add-on. [updatedAt] is the UTC time (ms) of the last change on
/// whichever device made it; a removal keeps its record as a tombstone
/// ([deleted]) so another device cannot bring the add-on back.
///
/// [url] and [setup] can hold the passwords and keys the add-on was set up
/// with. They are only ever written to the user's own cloud documents and
/// are never part of [toString] or a log line.
class AddonSyncRecord {
  const AddonSyncRecord({
    required this.key,
    required this.kind,
    required this.updatedAt,
    this.url,
    this.manifest,
    this.setup,
    this.enabled = true,
    this.order = 0,
    this.installedAt = 0,
    this.deleted = false,
  });

  factory AddonSyncRecord.tombstone(String key, int at, {String? kind}) =>
      AddonSyncRecord(
          key: key, kind: kind ?? key.split(':').first, updatedAt: at,
          deleted: true, enabled: false);

  /// [order] is the add-on's place among the synced add-ons.
  factory AddonSyncRecord.fromAddon(InstalledAddon a,
          {required int order, required int updatedAt}) =>
      AddonSyncRecord(
        key: a.key,
        kind: a.kind.name,
        url: a.url,
        manifest: a.json,
        setup: a.setup?.toJson(),
        enabled: a.enabled,
        order: order,
        installedAt: a.installedAt,
        updatedAt: updatedAt,
      );

  final String key;
  final String kind;
  final String? url;
  final Map<String, dynamic>? manifest;
  final Map<String, dynamic>? setup;
  final bool enabled;
  final int order;
  final int installedAt;
  final int updatedAt;
  final bool deleted;

  /// What a change is measured by. The manifest is left out on purpose:
  /// every device refreshes it from the add-on, which is not a user change.
  String get fingerprint => deleted
      ? 'deleted'
      : jsonEncode(<Object?>[kind, url, enabled, order, setup]);

  /// Builds the add-on again; null for a tombstone or a broken manifest.
  InstalledAddon? toAddon() {
    final m = manifest;
    if (deleted || m == null) return null;
    try {
      return InstalledAddon(
        kind: kind == AddonKind.flixquest.name
            ? AddonKind.flixquest
            : AddonKind.stremio,
        json: m,
        url: url,
        enabled: enabled,
        setup: AddonSetup.fromJson(setup),
        installedAt: installedAt == 0 ? null : installedAt,
      );
    } catch (_) {
      return null;
    }
  }

  /// The cloud document. Manifest and setup go as JSON text so any key an
  /// add-on uses is safe as a Firestore value.
  Map<String, dynamic> toCloud() => <String, dynamic>{
        'key': key,
        'kind': kind,
        'updatedAtUtc': updatedAt,
        'deleted': deleted,
        if (deleted) 'deletedAtUtc': updatedAt,
        if (!deleted) ...<String, dynamic>{
          'url': url,
          'manifest': manifest == null ? null : jsonEncode(manifest),
          'setup': setup == null ? null : jsonEncode(setup),
          'enabled': enabled,
          'order': order,
          'installedAt': installedAt,
        },
      };

  static AddonSyncRecord? fromCloud(Map<String, dynamic> m) {
    final key = m['key'];
    final at = _int(m['updatedAtUtc']) ?? _int(m['deletedAtUtc']);
    if (key is! String || key.isEmpty || at == null) return null;
    final kind = m['kind'] is String ? m['kind'] as String : 'stremio';
    if (m['deleted'] == true || m['deletedAtUtc'] != null) {
      return AddonSyncRecord.tombstone(key, at, kind: kind);
    }
    Map<String, dynamic>? decode(Object? v) {
      if (v is Map) return Map<String, dynamic>.from(v);
      if (v is! String || v.isEmpty) return null;
      try {
        final d = jsonDecode(v);
        return d is Map ? Map<String, dynamic>.from(d) : null;
      } catch (_) {
        return null;
      }
    }

    final manifest = decode(m['manifest']);
    if (manifest == null) return null;
    return AddonSyncRecord(
      key: key,
      kind: kind,
      url: m['url'] as String?,
      manifest: manifest,
      setup: decode(m['setup']),
      enabled: m['enabled'] != false,
      order: _int(m['order']) ?? 0,
      installedAt: _int(m['installedAt']) ?? 0,
      updatedAt: at,
    );
  }

  static int? _int(Object? v) => v is int
      ? v
      : v is num
          ? v.toInt()
          : v is String
              ? int.tryParse(v)
              : null;

  @override
  String toString() =>
      'AddonSyncRecord($kind, ${deleted ? 'deleted' : 'live'}, $updatedAt)';
}

/// What a merge decided.
class AddonMergePlan {
  const AddonMergePlan(this.merged, this.push, this.pull);

  /// The winner for every key either side knows, tombstones included.
  final Map<String, AddonSyncRecord> merged;

  /// Keys where this device's copy wins and the cloud must be updated.
  final Set<String> push;

  /// Keys where the cloud wins and this device must change.
  final Set<String> pull;

  /// The live add-ons in load order.
  List<AddonSyncRecord> get live => orderedLive(merged.values);
}

/// Live records sorted by their place; ties (two devices that each put
/// something first) keep a stable order by key.
List<AddonSyncRecord> orderedLive(Iterable<AddonSyncRecord> records) {
  final list = records.where((r) => !r.deleted).toList();
  list.sort((a, b) {
    final c = a.order.compareTo(b.order);
    return c != 0 ? c : a.key.compareTo(b.key);
  });
  return list;
}

/// Two-way merge of this device's add-ons ([local], tombstones included)
/// with the cloud's.
///
/// * Union: an add-on only one side has is kept and copied to the other.
/// * Last write wins, per add-on, on [AddonSyncRecord.updatedAt]: config,
///   order and on/off come from the newer copy.
/// * A removal is a newer write like any other, so a tombstone newer than
///   the other side's copy removes it there; an install (or change) newer
///   than the tombstone brings it back.
/// * On a tie with different content the cloud wins, so every device ends
///   up the same instead of pushing back and forth.
AddonMergePlan mergeAddonRecords({
  required Map<String, AddonSyncRecord> local,
  required Map<String, AddonSyncRecord> cloud,
}) {
  final merged = <String, AddonSyncRecord>{};
  final push = <String>{};
  final pull = <String>{};
  for (final key in <String>{...local.keys, ...cloud.keys}) {
    final l = local[key];
    final c = cloud[key];
    if (c == null) {
      merged[key] = l!;
      push.add(key);
      continue;
    }
    if (l == null) {
      merged[key] = c;
      // A tombstone for something this device never had changes nothing.
      if (!c.deleted) pull.add(key);
      continue;
    }
    if (l.fingerprint == c.fingerprint && l.deleted == c.deleted) {
      merged[key] = l.updatedAt >= c.updatedAt ? l : c;
      if (l.updatedAt > c.updatedAt) push.add(key);
      continue;
    }
    if (l.updatedAt > c.updatedAt) {
      merged[key] = l;
      push.add(key);
    } else {
      merged[key] = c;
      pull.add(key);
    }
  }
  return AddonMergePlan(merged, push, pull);
}
