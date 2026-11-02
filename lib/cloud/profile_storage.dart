import 'dart:async';
import 'package:flutter/foundation.dart';
import '../desktop/platform.dart';

/// Local partition identifier, separate from the account's authentication ID.
/// Guests retain the historical database paths for lossless migration.
abstract final class ProfileStorage {
  static String? profileId;
  static String? accountId;
  static final changes = ValueNotifier<int>(0);
  static final Object _zoneKey = Object();
  static ({String? profile, String? account}) get _scope =>
      Zone.current[_zoneKey] as ({String? profile, String? account})? ??
      (profile: profileId, account: accountId);

  /// An asynchronous operation keeps its original partition across awaits.
  /// A profile change cannot redirect its second database write to a child.
  static Future<T> run<T>(Future<T> Function() action) {
    if (!isDesktop || Zone.current[_zoneKey] != null) return action();
    return runZoned(action, zoneValues: {_zoneKey: _scope});
  }

  /// Long-lived callbacks (notably player saves) retain the viewer that
  /// created them even when their final asynchronous save outlives a route.
  static Future<T> Function() bind<T>(Future<T> Function() action) {
    final captured = _scope;
    return () => runZoned(action, zoneValues: {_zoneKey: captured});
  }

  /// Reads the preserved anonymous partition for an explicit import.
  static Future<T> readGuest<T>(Future<T> Function() read) =>
      runZoned(read, zoneValues: {_zoneKey: (profile: null, account: null)});

  /// Lifecycle work after publishing a new identity must leave the initiating
  /// request's old zone (for example a revoked session detected during sync).
  static Future<T> runCurrent<T>(Future<T> Function() action) =>
      runZoned(action,
          zoneValues: {_zoneKey: (profile: profileId, account: accountId)});

  static bool get isCurrent =>
      !isDesktop ||
      (_scope.profile == profileId && _scope.account == accountId);
  static void requireCurrent() {
    if (!isCurrent) throw StateError('Das Zuschauerprofil wurde gewechselt.');
  }

  static void publish(String? profile, String? account) {
    final changed = profileId != profile || accountId != account;
    profileId = profile;
    accountId = account;
    if (changed) changes.value++;
  }

  static String get databaseScope =>
      isDesktop ? (_scope.profile ?? 'guest') : 'guest';
  static String preferenceKey(String key, {bool accountWide = false}) {
    if (!isDesktop) return key;
    final scope = accountWide ? _scope.account : _scope.profile;
    return scope == null
        ? key
        : 'azonne.${accountWide ? 'account' : 'profile'}.$scope.$key';
  }
}
