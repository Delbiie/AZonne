import '../cloud/account_addon_cloud.dart';
import '../cloud/azonne_account.dart';
import '../cloud/profile_storage.dart';
import '../desktop/platform.dart';
import '../desktop/playback_activity.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io' show gzip;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/widgets.dart';

import '../addons/addon_runtime.dart';
import '../addons/addon_store.dart';
import '../addons/addon_sync_merge.dart';
import '../constants/app_constants.dart';

enum AddonSyncStatus { off, signedOut, idle, syncing, success, error }

/// Small string store for the sync bookkeeping (shared preferences in the
/// app, a map in tests).
abstract class AddonSyncPrefs {
  String? read(String key);
  Future<void> write(String key, String value);
}

class MemoryAddonSyncPrefs implements AddonSyncPrefs {
  final Map<String, String> values = <String, String>{};
  @override
  String? read(String key) => values[key];
  @override
  Future<void> write(String key, String value) async => values[key] = value;
}

class _SharedPrefsAddonSyncPrefs implements AddonSyncPrefs {
  const _SharedPrefsAddonSyncPrefs();
  @override
  String? read(String key) => sharedPrefsSingleton.getString(key);
  @override
  Future<void> write(String key, String value) =>
      sharedPrefsSingleton.setString(key, value);
}

/// Where a user's add-on records live.
abstract class AddonCloud {
  Future<List<Map<String, dynamic>>> fetch(String uid);
  Future<void> write(String uid, List<AddonSyncRecord> records);
  Future<void> deleteAll(String uid);
}

/// The records live in a `proAddons` map field of the user's own
/// `bookmarks-v2.0/{uid}` document (`proAddons.{sha1(key)}` -> record).
///
/// That document is the one every AZonne build already reads and writes
/// for each signed-in user (bookmark sync, sign-up), so the deployed
/// Firestore rules allow it; a new collection such as `addons-v1` would need
/// a rules deploy we cannot do. The app only ever replaces that document
/// whole while it does not exist yet (sign-up, first sync), and the bookmark
/// writes use merge/update on `movies`/`tvShows`, so the add-on field is
/// never clobbered. Each write replaces exactly the touched entries
/// (`mergeFields`), so two devices pushing different add-ons don't collide.
/// On Windows `FirebaseFirestore.instance` is the REST client (see
/// `lib/cloud/desktop_firebase.dart`), so phone and PC share this document.
class FirestoreAddonCloud implements AddonCloud {
  FirestoreAddonCloud([FirebaseFirestore? firestore]) : _given = firestore;

  static const String collectionName = 'bookmarks-v2.0';
  static const String field = 'proAddons';

  final FirebaseFirestore? _given;
  FirebaseFirestore get _firestore => _given ?? FirebaseFirestore.instance;

  DocumentReference<Map<String, dynamic>> _doc(String uid) =>
      _firestore.collection(collectionName).doc(uid);

  /// Keys hold `/`, `.` and `:`, which a map key in a field path should not.
  static String docId(String key) => sha1.convert(utf8.encode(key)).toString();

  /// The cloud map out of the user's document data.
  static List<Map<String, dynamic>> recordsOf(Map<String, dynamic>? data) {
    final raw = data?[field];
    if (raw is! Map) return const <Map<String, dynamic>>[];
    return <Map<String, dynamic>>[
      for (final v in raw.values)
        if (v is Map) _unpack(Map<String, dynamic>.from(v)),
    ];
  }

  /// Big manifests (catalogue add-ons list dozens of catalogues) go in
  /// gzip+base64 so a user's add-ons stay far below the 1 MiB document cap
  /// shared with the bookmarks.
  static const int _packAbove = 2048;

  static Map<String, dynamic> _pack(Map<String, dynamic> m) {
    for (final f in const <String>['manifest', 'setup']) {
      final v = m[f];
      if (v is String && v.length > _packAbove) {
        m[f] = null;
        m['${f}Gz'] = base64Encode(gzip.encode(utf8.encode(v)));
      }
    }
    return m;
  }

  static Map<String, dynamic> _unpack(Map<String, dynamic> m) {
    for (final f in const <String>['manifest', 'setup']) {
      final v = m.remove('${f}Gz');
      if (v is String && m[f] == null) {
        try {
          m[f] = utf8.decode(gzip.decode(base64Decode(v)));
        } catch (_) {}
      }
    }
    return m;
  }

  /// The set() payload and field mask for [records].
  static ({Map<String, dynamic> data, List<FieldPath> mask}) writeOf(
      List<AddonSyncRecord> records) {
    final entries = <String, dynamic>{
      for (final r in records) docId(r.key): _pack(r.toCloud()),
    };
    return (
      data: <String, dynamic>{field: entries},
      mask: <FieldPath>[for (final id in entries.keys) FieldPath([field, id])],
    );
  }

  @override
  Future<List<Map<String, dynamic>>> fetch(String uid) async {
    final snapshot = await _doc(uid).get();
    return recordsOf(snapshot.data());
  }

  @override
  Future<void> write(String uid, List<AddonSyncRecord> records) async {
    if (records.isEmpty) return;
    final w = writeOf(records);
    await _doc(uid).set(w.data, SetOptions(mergeFields: w.mask));
  }

  @override
  Future<void> deleteAll(String uid) async {
    try {
      await _doc(uid).update(<String, dynamic>{field: FieldValue.delete()});
    } catch (_) {
      // No document (never synced) or already removed with the account.
    }
  }
}

/// Per-add-on bookkeeping on this device: when it last changed here (or
/// arrived from the cloud), whether that still has to be pushed, and a
/// tombstone once it is removed.
class _Meta {
  _Meta(this.fingerprint, this.at, {this.dirty = false, this.deleted = false});

  factory _Meta.fromJson(Map<String, dynamic> m) => _Meta(
        '${m['fp'] ?? ''}',
        (m['at'] as num?)?.toInt() ?? 0,
        dirty: m['dirty'] == true,
        deleted: m['del'] == true,
      );

  String fingerprint;
  int at;
  bool dirty;
  bool deleted;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'fp': fingerprint,
        'at': at,
        if (dirty) 'dirty': true,
        if (deleted) 'del': true,
      };
}

/// Keeps a signed-in user's add-ons the same on all their devices (Android
/// phone and TV, Windows PC): installs, removals, load order, on/off and the
/// settings each add-on was set up with (configured URL included).
///
/// Follows the other sync services: one Firestore document per add-on under
/// the user's id, last write wins per add-on on a UTC stamp, removals travel
/// as tombstones so a deleted add-on does not come back from another device.
/// Every change in the add-on store is pushed a few seconds later; pulls run
/// at start, at sign-in, when the app comes back and every few minutes.
/// Changes made offline stay marked and go out with the next sync.
///
/// The configured URL and the answers may contain a password or key the
/// user gave the add-on; they are stored only in the user's own documents
/// and never logged.
class AddonSyncService {
  AddonSyncService({
    required this.store,
    required this.cloud,
    required this.prefs,
    required String? Function() uid,
    Stream<String?>? uidChanges,
    int Function()? clock,
    this.pushDelay = const Duration(seconds: 3),
    this.pullInterval = const Duration(seconds: 30),
    this.minPullGap = const Duration(seconds: 20),
    this.watchLifecycle = false,
  })  : _uid = uid,
        _uidChanges = uidChanges,
        _clock = clock ?? (() => DateTime.now().toUtc().millisecondsSinceEpoch);

  static AddonSyncService? _instance;

  /// The app's one service, for the signed-in AZonne account.
  static AddonSyncService get instance => _instance ??= AddonSyncService(
        store: addonStore,
        cloud: isDesktop ? AccountAddonCloud() : FirestoreAddonCloud(),
        prefs: const _SharedPrefsAddonSyncPrefs(),
        uid: () {
          try {
            if (isDesktop) return AzonneAccount.instance.userId;
            final u = FirebaseAuth.instance.currentUser;
            return u == null || u.isAnonymous ? null : u.uid;
          } catch (_) {
            return null; // Firebase not set up (tests, first frames).
          }
        },
        uidChanges: _authChanges(),
        watchLifecycle: true,
      );

  static Stream<String?>? _authChanges() {
    try {
      return FirebaseAuth.instance
          .authStateChanges()
          .map((u) => isDesktop ? AzonneAccount.instance.userId : (u == null || u.isAnonymous ? null : u.uid));
    } catch (_) {
      return null;
    }
  }

  static const String enabledKey = 'fqpro_addon_sync_enabled';
  static const String metaKeyPrefix = 'fqpro_addon_sync_meta_v1:';
  static const String lastSyncKeyPrefix = 'fqpro_addon_sync_last_v1:';

  /// Local tombstones older than this are dropped (the cloud keeps its own).
  static const Duration tombstoneTtl = Duration(days: 180);

  final AddonStore store;
  final AddonCloud cloud;
  final AddonSyncPrefs prefs;
  final String? Function() _uid;
  final Stream<String?>? _uidChanges;
  final int Function() _clock;
  final Duration pushDelay;
  final Duration pullInterval;
  final Duration minPullGap;
  final bool watchLifecycle;

  final ValueNotifier<AddonSyncStatus> statusNotifier =
      ValueNotifier<AddonSyncStatus>(AddonSyncStatus.idle);
  final ValueNotifier<DateTime?> lastSyncedNotifier =
      ValueNotifier<DateTime?>(null);
  final ValueNotifier<bool> enabledNotifier = ValueNotifier<bool>(true);

  bool get enabled => enabledNotifier.value;
  String? get uid => _uid();

  bool _initialized = false;
  String? _loadedAccount;
  bool _accountLoaded = false;
  Future<void>? _preparingAccount;
  bool _applying = false;
  bool _syncing = false;
  bool _again = false;
  int _lastPull = 0;
  Timer? _pushTimer;
  Timer? _pullTimer;
  StreamSubscription<String?>? _authSub;
  AppLifecycleListener? _lifecycle;

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    enabledNotifier.value = prefs.read(enabledKey) != 'false';
    store.addListener(_onStoreChanged);
    _authSub = _uidChanges?.listen((id) {
      _refreshStatus();
      if (isDesktop) unawaited(syncNow());
      else if (id != null) unawaited(syncNow());
    });
    _pullTimer = Timer.periodic(pullInterval, (_) => unawaited(autoSync()));
    if (watchLifecycle) {
      try {
        _lifecycle = AppLifecycleListener(
          onResume: () => unawaited(autoSync()),
          onPause: () => unawaited(flushPending()),
          onHide: () => unawaited(flushPending()),
        );
      } catch (_) {}
    }
    final id = uid;
    if (id != null) {
      final last = int.tryParse(prefs.read('$lastSyncKeyPrefix$id') ?? '');
      if (last != null) {
        lastSyncedNotifier.value =
            DateTime.fromMillisecondsSinceEpoch(last, isUtc: true).toLocal();
      }
    }
    _refreshStatus();
    if (store.loaded) await _track();
    unawaited(syncNow());
  }

  @visibleForTesting
  Future<void> dispose() async {
    store.removeListener(_onStoreChanged);
    _pushTimer?.cancel();
    _pullTimer?.cancel();
    await _authSub?.cancel();
    _lifecycle?.dispose();
    _initialized = false;
  }

  Future<void> setEnabled(bool on) async {
    enabledNotifier.value = on;
    await prefs.write(enabledKey, on ? 'true' : 'false');
    _refreshStatus();
    if (on) unawaited(syncNow());
  }

  void _refreshStatus() {
    if (statusNotifier.value == AddonSyncStatus.syncing) return;
    if (!enabled) {
      statusNotifier.value = AddonSyncStatus.off;
    } else if (uid == null) {
      statusNotifier.value = AddonSyncStatus.signedOut;
    } else if (statusNotifier.value == AddonSyncStatus.off ||
        statusNotifier.value == AddonSyncStatus.signedOut) {
      statusNotifier.value = AddonSyncStatus.idle;
    }
  }

  void _onStoreChanged() {
    if (_applying) return;
    if (_syncing) {
      // Noted by the follow-up sync, which re-reads the store first.
      _again = true;
      return;
    }
    unawaited(_track().then((dirty) {
      if (dirty) _schedulePush();
    }));
  }

  void _schedulePush() {
    _pushTimer?.cancel();
    _pushTimer = Timer(pushDelay, () {
      _pushTimer = null;
      unawaited(syncNow());
    });
  }

  /// Pushes waiting changes now (the app is going to the background).
  Future<void> flushPending() async {
    if (_pushTimer == null && !_hasDirty()) return;
    _pushTimer?.cancel();
    _pushTimer = null;
    await syncNow();
  }

  /// A pull that skips itself when one ran a moment ago and nothing waits.
  Future<void> autoSync() async {
    // A cloud-folder pull reads and decodes every device's snapshot. During
    // playback that lands as a visible stutter, so the periodic timer stands
    // down; pending changes still go out through the push timer and on exit.
    if (PlaybackActivity.playing) return;
    final gap = _clock() - _lastPull;
    if (gap < minPullGap.inMilliseconds && !_hasDirty()) return;
    await syncNow();
  }

  // ---- Bookkeeping ----

  Map<String, _Meta>? _loadMeta(String id) {
    final raw = prefs.read('$metaKeyPrefix$id');
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw) as Map;
      final items = m['items'] as Map? ?? const <String, Object?>{};
      return <String, _Meta>{
        for (final e in items.entries)
          '${e.key}': _Meta.fromJson(Map<String, dynamic>.from(e.value as Map)),
      };
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveMeta(String id, Map<String, _Meta> meta) =>
      prefs.write(
          '$metaKeyPrefix$id',
          jsonEncode(<String, Object?>{
            'v': 1,
            'items': <String, Object?>{
              for (final e in meta.entries) e.key: e.value.toJson(),
            },
          }));

  bool _hasDirty() {
    final id = uid;
    if (id == null) return false;
    return _loadMeta(id)?.values.any((m) => m.dirty) ?? false;
  }

  /// This device's add-ons as records, in load order.
  Map<String, AddonSyncRecord> _current({Map<String, _Meta>? meta}) {
    final list = store.syncable;
    return <String, AddonSyncRecord>{
      for (var i = 0; i < list.length; i++)
        list[i].key: _record(list[i], i, meta?[list[i].key]?.at ?? 0),
    };
  }

  AddonSyncRecord _record(InstalledAddon a, int order, int at) {
    final r = AddonSyncRecord.fromAddon(a, order: order, updatedAt: at);
    // On/off of a design, layout or sound pack belongs to the device.
    if (a.lookSlot == null) return r;
    return AddonSyncRecord(
      key: r.key,
      kind: r.kind,
      url: r.url,
      manifest: r.manifest,
      setup: r.setup,
      enabled: true,
      order: r.order,
      installedAt: r.installedAt,
      updatedAt: r.updatedAt,
    );
  }

  /// Notes what changed in the store since last time. Returns true when
  /// something waits to be pushed.
  Future<bool> _track() async {
    final id = uid;
    if (id == null || !store.loaded) return false;
    var meta = _loadMeta(id);
    final current = _current();
    if (meta == null) {
      // First time this device syncs this account: what is here joins the
      // account's list, but anything the account already has a newer word on
      // (stamp 0 loses every conflict) follows the account.
      meta = <String, _Meta>{
        for (final r in current.values) r.key: _Meta(r.fingerprint, 0, dirty: true),
      };
      await _saveMeta(id, meta);
      return meta.isNotEmpty;
    }
    final now = _clock();
    var changed = false;
    for (final r in current.values) {
      final m = meta[r.key];
      if (m != null && !m.deleted && m.fingerprint == r.fingerprint) continue;
      meta[r.key] = _Meta(r.fingerprint, _after(now, m), dirty: true);
      changed = true;
    }
    for (final e in meta.entries) {
      if (e.value.deleted || current.containsKey(e.key)) continue;
      e.value
        ..deleted = true
        ..fingerprint = 'deleted'
        ..at = _after(now, e.value)
        ..dirty = true;
      changed = true;
    }
    meta.removeWhere((_, m) =>
        m.deleted && !m.dirty && now - m.at > tombstoneTtl.inMilliseconds);
    if (changed) await _saveMeta(id, meta);
    return meta.values.any((m) => m.dirty);
  }

  /// A local change is always newer than what it replaces.
  int _after(int now, _Meta? m) => m == null || now > m.at ? now : m.at + 1;

  // ---- Sync ----

  /// Pull, merge, apply, push. Returns false when it did not run or failed.
  Future<void> _prepareAccount() async {
    if (!isDesktop) return;
    while (_preparingAccount != null) { await _preparingAccount; }
    ProfileStorage.requireCurrent();
    final id = uid;
    if (_accountLoaded && id == _loadedAccount) return;
    _applying = true;
    final preparation = store.load();
    _preparingAccount = preparation;
    try {
      await preparation;
      ProfileStorage.requireCurrent();
      _loadedAccount = id; _accountLoaded = true;
    } finally { _applying = false; _preparingAccount = null; }
  }

  Future<bool> syncNow() async {
    try { return await ProfileStorage.run(_syncScoped); }
    catch (_) { statusNotifier.value = AddonSyncStatus.error; return false; }
  }

  Future<bool> _syncScoped() async {
    await _prepareAccount();
    final id = uid;
    if (!enabled || id == null) {
      _refreshStatus();
      return false;
    }
    // One at a time: a sync asked for during another runs right after it.
    while (_inflight != null) {
      await _inflight;
    }
    ProfileStorage.requireCurrent();
    if (id != uid) return false;
    final run = _run(id);
    _inflight = run;
    try {
      return await run;
    } finally {
      _inflight = null;
    }
  }

  Future<bool>? _inflight;

  Future<bool> _run(String id) async {
    _syncing = true;
    statusNotifier.value = AddonSyncStatus.syncing;
    try {
      await _track();
      final meta = _loadMeta(id) ?? <String, _Meta>{};
      final rows = await cloud.fetch(id);
      _lastPull = _clock();
      final remote = <String, AddonSyncRecord>{};
      for (final row in rows) {
        final r = AddonSyncRecord.fromCloud(row);
        if (r == null) continue;
        final had = remote[r.key];
        if (had == null || r.updatedAt > had.updatedAt) remote[r.key] = r;
      }
      final local = <String, AddonSyncRecord>{
        ..._current(meta: meta),
        for (final e in meta.entries)
          if (e.value.deleted) e.key: AddonSyncRecord.tombstone(e.key, e.value.at),
      };
      final plan = mergeAddonRecords(local: local, cloud: remote);

      if (plan.pull.isNotEmpty) {
        final byKey = <String, InstalledAddon>{
          for (final a in store.syncable) a.key: a,
        };
        final next = <InstalledAddon>[];
        for (final r in plan.live) {
          final a = plan.pull.contains(r.key) ? r.toAddon() : byKey[r.key];
          if (a != null) next.add(a);
        }
        _applying = true;
        try {
          ProfileStorage.requireCurrent();
          await store.applySync(next);
        } finally {
          _applying = false;
        }
        final now = _current();
        for (final key in plan.pull) {
          final w = plan.merged[key]!;
          if (w.deleted) {
            meta[key] = _Meta('deleted', w.updatedAt, deleted: true);
            continue;
          }
          final here = now[key];
          if (here == null) {
            // Broken manifest: leave it to the next pull.
            meta.remove(key);
            continue;
          }
          meta[key] = _Meta(here.fingerprint, w.updatedAt);
        }
        // Applying renumbers the load order; note the new places without
        // making them newer than what they came from.
        for (final r in now.values) {
          final m = meta[r.key];
          if (m == null || m.fingerprint == r.fingerprint) continue;
          m
            ..fingerprint = r.fingerprint
            ..dirty = true;
        }
      }

      final current = _current(meta: meta);
      final out = <AddonSyncRecord>[];
      for (final e in meta.entries) {
        final m = e.value;
        if (!(m.dirty || plan.push.contains(e.key))) continue;
        if (plan.pull.contains(e.key) && !m.dirty) continue;
        final r = m.deleted
            ? AddonSyncRecord.tombstone(e.key, m.at)
            : current[e.key];
        if (r != null) out.add(r);
      }
      for (final key in plan.push) {
        if (meta.containsKey(key)) continue;
        final r = current[key];
        if (r != null) {
          out.add(r);
          meta[key] = _Meta(r.fingerprint, r.updatedAt);
        }
      }
      if (out.isNotEmpty) await cloud.write(id, out);
      for (final r in out) {
        meta[r.key]?.dirty = false;
      }
      await _saveMeta(id, meta);
      final at = _clock();
      await prefs.write('$lastSyncKeyPrefix$id', '$at');
      lastSyncedNotifier.value =
          DateTime.fromMillisecondsSinceEpoch(at, isUtc: true).toLocal();
      statusNotifier.value = AddonSyncStatus.success;
      return true;
    } catch (error) {
      // Only the kind of failure: add-on URLs can carry the user's keys.
      debugPrint('Add-on sync failed: ${_describe(error)}');
      statusNotifier.value = AddonSyncStatus.error;
      return false;
    } finally {
      _syncing = false;
      if (_again) {
        _again = false;
        _schedulePush();
      }
    }
  }

  static String _describe(Object error) {
    if (error is FirebaseException) return '${error.plugin}/${error.code}';
    return error.runtimeType.toString();
  }

  /// Removes the user's add-on records from the cloud (account deletion).
  Future<void> deleteAccountData(String id) async {
    await cloud.deleteAll(id);
    await prefs.write('$metaKeyPrefix$id', '{"v":1,"items":{}}');
  }
}
