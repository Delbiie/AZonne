import 'dart:async';
import 'dart:convert';

import 'package:flixquest/cloud/profile_storage.dart';
import 'package:flixquest/cloud/sync_preferences.dart';
import 'package:flixquest/desktop/platform.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences raw;
  late SyncedPreferences prefs;
  setUp(() async {
    debugIsDesktopOverride = true;
    ProfileStorage.publish(null, null);
    SharedPreferences.setMockInitialValues({});
    raw = await SharedPreferences.getInstance();
    prefs = SyncedPreferences(raw)..tracking = true;
  });
  tearDown(() {
    ProfileStorage.publish(null, null);
    debugIsDesktopOverride = null;
  });
  Map<String, dynamic> remote(String key, Object? value,
          {int stamp = 1,
          String operation = 'remote',
          String? field,
          bool deleted = false}) =>
      {
        'key': key,
        'value': value,
        'stamp': stamp,
        'operation': operation,
        'deleted': deleted,
        if (field != null) 'field': field
      };

  test('guest and two viewers retain separate preferences and journals',
      () async {
    await prefs.setString('en', 'de');
    ProfileStorage.publish('adult', 'account');
    expect(prefs.getString('en'), isNull);
    await prefs.setString('en', 'en');
    ProfileStorage.publish('child', 'account');
    expect(prefs.getString('en'), isNull);
    await prefs.setString('en', 'fr');
    expect(prefs.getKeys().where((k) => k.contains('adult')), isEmpty);
    ProfileStorage.publish('adult', 'account');
    expect(prefs.getString('en'), 'en');
    expect(prefs.journal['en']['value'], 'en');
    expect(await ProfileStorage.readGuest(() async => prefs.getString('en')),
        'de');
    expect(raw.getString('azonne.profile.child.en'), 'fr');
  });

  test('an asynchronous local save stays with its originating viewer',
      () async {
    ProfileStorage.publish('adult', 'account');
    final gate = Completer<void>();
    final save = ProfileStorage.run(() async {
      await gate.future;
      await prefs.setInt('seek', 30);
      expect(ProfileStorage.isCurrent, isFalse);
    });
    ProfileStorage.publish('child', 'account');
    gate.complete();
    await save;
    expect(prefs.getInt('seek'), isNull);
    expect(raw.getInt('azonne.profile.adult.seek'), 30);
  });

  test('bound player callbacks keep their viewer after a profile switch',
      () async {
    ProfileStorage.publish('adult', 'account');
    final save = ProfileStorage.bind(() => prefs.setInt('seek', 15));
    ProfileStorage.publish('child', 'account');
    await save();
    expect(prefs.getInt('seek'), isNull);
    expect(raw.getInt('azonne.profile.adult.seek'), 15);
  });

  test('queued remote data cannot land in a newly selected viewer', () async {
    ProfileStorage.publish('adult', 'account');
    final apply = prefs.applyRemote(remote('en', 'de'));
    ProfileStorage.publish('child', 'account');
    await expectLater(apply, throwsStateError);
    expect(prefs.getString('en'), isNull);
    expect(raw.getString('azonne.profile.adult.en'), isNull);
  });

  test('new defaults seed at zero and cannot overwrite established cloud data',
      () async {
    prefs.tracking = false;
    await prefs.setInt('seek', 10);
    prefs.tracking = true;
    await prefs.seedJournal();
    expect(prefs.journal['seek']['stamp'], 0);
    expect(await prefs.applyRemote(remote('seek', 30, stamp: 100)), isTrue);
    expect(prefs.getInt('seek'), 30);
    expect(prefs.journal['seek']['dirty'], isFalse);
  });

  test('stale remote updates and acknowledgements preserve a newer local edit',
      () async {
    await prefs.setString('en', 'de');
    final old = Map<String, dynamic>.from(prefs.journal['en']);
    await prefs.setString('en', 'fr');
    expect(await prefs.applyRemote(old), isFalse);
    expect(prefs.getString('en'), 'fr');
    expect(prefs.journal['en']['dirty'], isTrue);
  });

  test('independent structured fields merge without losing other titles',
      () async {
    await prefs
        .applyRemote(remote('fqpro_audio_choice_v1', 'de', field: 'movie1'));
    await prefs
        .applyRemote(remote('fqpro_audio_choice_v1', 'en', field: 'movie2'));
    expect(jsonDecode(prefs.getString('fqpro_audio_choice_v1')!),
        {'movie1': 'de', 'movie2': 'en'});
    await prefs.applyRemote(remote('fqpro_audio_choice_v1', null,
        field: 'movie1', stamp: 2, deleted: true));
    expect(jsonDecode(prefs.getString('fqpro_audio_choice_v1')!),
        {'movie2': 'en'});
    expect(
        await prefs.applyRemote(
            remote('fqpro_audio_choice_v1', 'de', field: 'movie1')),
        isFalse);
  });

  test('themes, desktop mode, file paths and secrets are never imported',
      () async {
    for (final key in [
      'azonne.desktop.mode',
      'theme',
      'tmdbApiKey',
      'download_path',
      'fqpro_resume_file://D:/movie.mkv'
    ]) {
      expect(SyncedPreferenceKeys.contains(key), isFalse);
      expect(await prefs.applyRemote(remote(key, 'remote-value')), isFalse);
      expect(raw.get(key), isNull);
    }
  });

  test('hydration does not create a new upload operation', () async {
    await SyncedPreferences.withoutTracking(() => prefs.setString('en', 'de'));
    expect(prefs.getString('en'), 'de');
    expect(prefs.journal, isEmpty);
  });

  test('same-timestamp conflicts have a deterministic winner on both devices',
      () {
    final a = remote('en', 'de', stamp: 10, operation: 'a');
    final b = remote('en', 'en', stamp: 10, operation: 'b');
    expect(SyncedPreferences.compare(a, b), lessThan(0));
    expect(SyncedPreferences.compare(b, a), greaterThan(0));
    expect(SyncedPreferences.compare(a, a), 0);
  });
}
