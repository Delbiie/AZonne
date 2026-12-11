import 'profile_storage.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../desktop/dpapi.dart';
import 'azonne_config.dart';
import 'folder_sync.dart';
import 'rest_auth.dart';

String azonneUuid() {
  final random = Random.secure();
  final b = List<int>.generate(16, (_) => random.nextInt(256));
  b[6] = (b[6] & 15) | 64;
  b[8] = (b[8] & 63) | 128;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

class AzonneCloudException implements Exception {
  const AzonneCloudException(this.status, this.code, this.message);
  final int status;
  final String code;
  final String message;
  @override
  String toString() => message;
}

/// An abandoned login dialog must not establish a session from a late response.
class AzonneLoginAttempt {
  final _cancelled = Completer<void>();
  Future<void> get cancelled => _cancelled.future;
  void cancel() {
    if (!_cancelled.isCompleted) _cancelled.complete();
  }

  void check() {
    if (_cancelled.isCompleted) {
      throw const AzonneCloudException(
          499, 'login_cancelled', 'Die Anmeldung wurde abgebrochen.');
    }
  }
}

/// Supabase authentication is independent of the inherited cloud project.
/// The compatibility identity below exists only for existing local providers.
class AzonneAccount extends ChangeNotifier {
  AzonneAccount._();
  static final instance = AzonneAccount._();
  final _http = http.Client();
  Map<String, dynamic>? _session;
  List<Map<String, dynamic>> profiles = [];
  List<Map<String, dynamic>> devices = [];
  String? activeProfileId;
  String deviceId = '';
  String? sessionId;
  String? statusMessage;
  late String _directory;
  Future<void>? _refreshing;
  Future<void> _persistence = Future<void>.value();
  int _sessionEpoch = 0;
  Future<void> Function(String? previous, String? next)? onProfileChanging;
  Future<void> Function()? onProfileChanged;
  FolderSync? _folder;
  /// Account-free sync through a cloud folder instead of the AZonne server.
  bool get folderMode => _folder != null;
  String? get folderPath => _folder?.directory;
  bool get signedIn => _session != null;
  String? get userId => (_session?['user'] as Map?)?['id'] as String?;
  String? get email => (_session?['user'] as Map?)?['email'] as String?;
  String get profileName =>
      profiles.where((p) => p['id'] == activeProfileId).firstOrNull?['name']
          as String? ??
      'Gast';
  File get _file =>
      File('$_directory${Platform.pathSeparator}azonne-account.session');

  Future<void> initialize(String directory) async {
    _directory = directory;
    final deviceFile = File(
      '$directory${Platform.pathSeparator}azonne-device.id',
    );
    if (await deviceFile.exists())
      deviceId = (await deviceFile.readAsString()).trim();
    if (!RegExp(r'^[a-f0-9-]{36}$').hasMatch(deviceId)) {
      deviceId = azonneUuid();
      await deviceFile.parent.create(recursive: true);
      await deviceFile.writeAsString(deviceId, flush: true);
    }
    if (await _file.exists()) {
      try {
        final data =
            jsonDecode(utf8.decode(dpapiUnprotect(await _file.readAsBytes())))
                as Map;
        _session = Map<String, dynamic>.from(data['session'] as Map);
        activeProfileId = data['profile'] as String?;
        profiles = [
          for (final p in data['profiles'] as List? ?? [])
            Map<String, dynamic>.from(p as Map),
        ];
      } catch (_) {
        statusMessage =
            'Die gespeicherte Anmeldung konnte nicht geöffnet werden. Bitte erneut anmelden.';
      }
    }
    await _restoreFolder();
    if (signedIn) {
      try {
        await accessToken();
        await _register();
        await refreshProfiles();
      } on AzonneCloudException catch (e) {
        if (e.status == 401 || e.status == 403)
          await _clear();
        else
          statusMessage = 'Offline – deine lokalen Daten bleiben verfügbar.';
      } catch (_) {
        statusMessage = 'Offline – deine lokalen Daten bleiben verfügbar.';
      }
    }
    _publish();
  }

  Future<dynamic> request(
    String method,
    String path, {
    Object? body,
    bool authenticated = true,
    Map<String, String>? query,
  }) async {
    if (authenticated) ProfileStorage.requireCurrent();
    final requestEpoch = _sessionEpoch;
    final requestProfile = activeProfileId;
    final token = authenticated ? await accessToken() : null;
    if (authenticated) ProfileStorage.requireCurrent();
    if (authenticated && token == null)
      throw const AzonneCloudException(
        401,
        'signed_out',
        'Bitte zuerst anmelden.',
      );
    final folder = _folder;
    if (folder != null) {
      dynamic value;
      try {
        value = await folder.handle(method, path, query: query, body: body);
      } on FolderSyncFailure catch (e) {
        throw AzonneCloudException(e.status, e.code, e.message);
      }
      if (authenticated) {
        ProfileStorage.requireCurrent();
        if (requestEpoch != _sessionEpoch || requestProfile != activeProfileId) {
          throw StateError(
              'Die Anmeldung oder das Zuschauerprofil wurde gewechselt.');
        }
      }
      return value;
    }
    final uri = Uri.parse('$azonneApiUrl$path').replace(queryParameters: query);
    final request = http.Request(method, uri)
      ..headers.addAll({
        'apikey': azonnePublishableKey,
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      });
    if (body != null) request.body = jsonEncode(body);
    http.Response response;
    try {
      response = await http.Response.fromStream(
        await _http.send(request).timeout(const Duration(seconds: 25)),
      ).timeout(const Duration(seconds: 25));
    } on SocketException {
      throw const AzonneCloudException(
        503,
        'server_unreachable',
        'Der AZonne-Server ist nicht erreichbar. Nutze stattdessen die Synchronisation über einen Cloud-Ordner (Mein AZonne).',
      );
    } on HandshakeException {
      throw const AzonneCloudException(
        503,
        'server_unreachable',
        'Die sichere Verbindung zum AZonne-Server ist fehlgeschlagen. Nutze stattdessen die Synchronisation über einen Cloud-Ordner (Mein AZonne).',
      );
    } on TimeoutException {
      throw const AzonneCloudException(
        504,
        'server_timeout',
        'Der AZonne-Server antwortet nicht. Nutze stattdessen die Synchronisation über einen Cloud-Ordner (Mein AZonne).',
      );
    }
    if (authenticated) {
      ProfileStorage.requireCurrent();
      if (requestEpoch != _sessionEpoch || requestProfile != activeProfileId) {
        throw StateError(
            'Die Anmeldung oder das Zuschauerprofil wurde gewechselt.');
      }
    }
    dynamic value;
    try {
      value = response.body.isEmpty ? null : jsonDecode(response.body);
    } catch (_) {}
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final code =
          value is Map ? '${value['code'] ?? value['error_code'] ?? ''}' : '';
      final message = switch (code) {
        'invalid_credentials' => 'E-Mail oder Passwort ist nicht korrekt.',
        'email_not_confirmed' => 'Bitte bestätige zuerst deine E-Mail-Adresse.',
        'over_email_send_rate_limit' ||
        'over_request_rate_limit' =>
          'Zu viele Versuche. Bitte versuche es später erneut.',
        'weak_password' => 'Bitte verwende ein längeres, stärkeres Passwort.',
        '40001' =>
          'Die Daten wurden gleichzeitig geändert. Der Abgleich wird wiederholt.',
        '42501' =>
          'Der Gerätezugriff ist nicht mehr gültig. Bitte erneut anmelden.',
        _ =>
          'Der Kontodienst konnte die Anfrage nicht abschließen (${response.statusCode}).',
      };
      throw AzonneCloudException(response.statusCode, code, message);
    }
    return value;
  }

  Future<String?> accessToken() async {
    if (_folder != null) return _session?['access_token'] as String?;
    if (_session == null) return null;
    final expires = (_session!['expires_at'] as num?)?.toInt() ?? 0;
    if (DateTime.now().millisecondsSinceEpoch ~/ 1000 >= expires - 90) {
      final running = _refreshing;
      if (running != null)
        await running;
      else {
        final prior = _session;
        final operation = () async {
          final next = await request(
            'POST',
            '/auth/v1/token',
            authenticated: false,
            query: {'grant_type': 'refresh_token'},
            body: {'refresh_token': prior!['refresh_token']},
          ) as Map;
          if (identical(_session, prior)) {
            _session = Map<String, dynamic>.from(next);
            await _save();
          }
        }();
        _refreshing = operation;
        try {
          await operation;
        } on AzonneCloudException catch (e) {
          if (identical(_session, prior) &&
              (e.status == 401 ||
                  const {
                    'refresh_token_not_found',
                    'refresh_token_already_used',
                    'session_not_found',
                    'session_expired',
                    'invalid_grant',
                  }.contains(e.code))) {
            statusMessage =
                'Deine Anmeldung ist abgelaufen oder wurde beendet. Bitte melde dich erneut an.';
            await _clear();
          }
          rethrow;
        } finally {
          _refreshing = null;
        }
      }
    }
    return _session?['access_token'] as String?;
  }

  Future<void> _accept(Map response) async {
    if (response['access_token'] == null)
      throw const AzonneCloudException(
        400,
        'missing_session',
        'Es wurde keine Anmeldung bestätigt.',
      );
    final previousSession = _session;
    statusMessage = null;
    final previousProfiles = profiles;
    final previousProfile = activeProfileId;
    final previousSessionId = sessionId;
    _sessionEpoch++;
    _session = Map<String, dynamic>.from(response);
    profiles = [];
    activeProfileId = null;
    try {
      await _register();
      await refreshProfiles();
      if (profiles.isEmpty) await createProfile('Nutzer 1');
      final next = profiles.first['id'] as String;
      activeProfileId = previousProfile;
      await switchProfile(next);
    } catch (_) {
      _sessionEpoch++;
      _session = previousSession;
      profiles = previousProfiles;
      activeProfileId = previousProfile;
      sessionId = previousSessionId;
      if (_session != null) {
        await _save();
      } else {
        await _persistence.catchError((Object _) {});
        if (await _file.exists()) await _file.delete();
      }
      _publish();
      rethrow;
    }
  }

  Future<void> signIn(String email, String password,
      {AzonneLoginAttempt? attempt}) async {
    final response = await request(
      'POST',
      '/auth/v1/token',
      authenticated: false,
      query: {'grant_type': 'password'},
      body: {'email': email.trim(), 'password': password},
    ) as Map;
    attempt?.check();
    await _accept(response);
  }

  Future<bool> signUp(String email, String password,
      {AzonneLoginAttempt? attempt}) async {
    final response = await request(
      'POST',
      '/auth/v1/signup',
      authenticated: false,
      body: {'email': email.trim(), 'password': password},
    ) as Map;
    attempt?.check();
    if (response['access_token'] != null) {
      await _accept(response);
      return true;
    }
    return false;
  }

  Future<void> verifyEmail(
    String email,
    String token, {
    String type = 'signup',
    AzonneLoginAttempt? attempt,
  }) async {
    final response = await request(
      'POST',
      '/auth/v1/verify',
      authenticated: false,
      body: {'email': email.trim(), 'token': token.trim(), 'type': type},
    ) as Map;
    attempt?.check();
    await _accept(response);
  }

  Future<void> requestPasswordReset(String email) async => request(
        'POST',
        '/auth/v1/recover',
        authenticated: false,
        body: {'email': email.trim()},
      );
  Future<void> resendConfirmation(String email) async => request(
        'POST',
        '/auth/v1/resend',
        authenticated: false,
        body: {'email': email.trim(), 'type': 'signup'},
      );
  Future<void> updatePassword(String password) async =>
      request('PUT', '/auth/v1/user', body: {'password': password});

  /// System browser + loopback + PKCE; no OAuth client secret in the app.
  Future<void> signInWithGoogle({AzonneLoginAttempt? attempt}) async {
    if (_folder != null) {
      throw const AzonneCloudException(
        400,
        'folder_mode_active',
        'Die Ordner-Synchronisation ist bereits aktiv. Eine Anmeldung ist dafür nicht nötig.',
      );
    }
    attempt?.check();
    final random = Random.secure();
    String nonce() => base64Url
        .encode(List<int>.generate(32, (_) => random.nextInt(256)))
        .replaceAll('=', '');
    final verifier = nonce();
    final state = nonce();
    final challenge = base64Url
        .encode(sha256.convert(utf8.encode(verifier)).bytes)
        .replaceAll('=', '');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 52439);
    try {
      final callback = Uri.parse(
        'http://127.0.0.1:52439/auth/callback',
      ).replace(queryParameters: {'state': state});
      final uri = Uri.parse('$azonneApiUrl/auth/v1/authorize').replace(
        queryParameters: {
          'provider': 'google',
          'redirect_to': callback.toString(),
          'code_challenge': challenge,
          'code_challenge_method': 's256',
        },
      );
      final result = Completer<String>();
      final subscription = server.listen((request) async {
        request.response.headers.set('Cache-Control', 'no-store');
        request.response.headers.contentType = ContentType.html;
        if (request.uri.path != '/auth/callback' ||
            request.uri.queryParameters['state'] != state) {
          request.response.statusCode = 400;
          request.response.write('Ungültige Anfrage.');
        } else {
          final code = request.uri.queryParameters['code'];
          request.response.write(
            '<!doctype html><title>AZonne</title><body style="background:#10141f;color:white;font:24px system-ui;padding:10%">AZonne – du kannst dieses Fenster schließen und zur App zurückkehren.</body>',
          );
          if (!result.isCompleted) {
            if (code != null)
              result.complete(code);
            else
              result.completeError(
                const AzonneCloudException(
                  400,
                  'oauth_cancelled',
                  'Google-Anmeldung wurde nicht abgeschlossen.',
                ),
              );
          }
        }
        await request.response.close();
      });
      try {
        attempt?.check();
        if (!await launchUrl(uri, mode: LaunchMode.externalApplication))
          throw StateError('Browser konnte nicht geöffnet werden.');
        final code = await Future.any<String>([
          result.future,
          if (attempt != null)
            attempt.cancelled.then((_) {
              attempt.check();
              throw StateError('Login cancellation did not complete.');
            }),
        ]).timeout(const Duration(minutes: 4));
        attempt?.check();
        final response = await request(
          'POST',
          '/auth/v1/token',
          authenticated: false,
          query: {'grant_type': 'pkce'},
          body: {'auth_code': code, 'code_verifier': verifier},
        ) as Map;
        attempt?.check();
        await _accept(response);
      } finally {
        await subscription.cancel();
      }
    } finally {
      await server.close(force: true);
    }
  }

  static const _folderDirectoryKey = 'azonne.folderSync.directory';

  /// Reopens the sync folder chosen in a previous session.
  Future<void> _restoreFolder() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final directory = prefs.getString(_folderDirectoryKey);
      if (directory == null || directory.isEmpty) return;
      if (!Directory(directory).existsSync()) {
        statusMessage =
            'Der Synchronisationsordner „$directory“ ist nicht erreichbar. Bitte wähle ihn erneut aus.';
        return;
      }
      await _attachFolder(directory);
    } catch (e) {
      statusMessage =
          'Der Synchronisationsordner konnte nicht geöffnet werden. Bitte wähle ihn erneut aus.';
      debugPrint('[account] folder sync restore failed: $e');
    }
  }

  /// Enables account-free sync through a folder that a cloud client already
  /// keeps in step (Google Drive, OneDrive, Nextcloud, …).
  Future<void> enableFolderSync(String directory) async {
    await _attachFolder(directory);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_folderDirectoryKey, directory);
    sessionId = null;
    await _save();
    _publish();
    await _register();
    await refreshProfiles();
    if (profiles.isEmpty) await createProfile('Nutzer 1');
    await _save();
    _publish();
    notifyListeners();
    await onProfileChanged?.call();
  }

  Future<void> _attachFolder(String directory) async {
    final folder = await FolderSync.open(
      directory,
      deviceId: deviceId,
      deviceName: Platform.localHostname,
    );
    await folder.ensureDefaultProfile();
    final info = await folder.accountInfo();
    _folder = folder;
    _sessionEpoch++;
    _session = <String, dynamic>{
      'access_token': 'folder-sync',
      'refresh_token': 'folder-sync',
      'expires_at': DateTime.now()
              .add(const Duration(days: 3650))
              .millisecondsSinceEpoch ~/
          1000,
      'user': <String, dynamic>{
        'id': '${info['accountId']}',
        'email': null,
      },
    };
    profiles = await folder.profiles();
    activeProfileId = profiles.isEmpty ? null : profiles.first['id'] as String;
  }

  Future<void> _detachFolder() async {
    _folder = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_folderDirectoryKey);
    } catch (_) {}
    await _clear();
  }

  Future<void> _register() async {
    sessionId = await request(
      'POST',
      '/rest/v1/rpc/register_device',
      body: {
        'p_device_id': deviceId,
        'p_name': Platform.localHostname,
        'p_platform': Platform.operatingSystem,
      },
    ) as String;
  }

  Future<void> refreshProfiles() async {
    final result = await request(
      'GET',
      '/rest/v1/viewer_profiles',
      query: {
        'select': '*',
        'deleted_at': 'is.null',
        'order': 'created_at.asc',
      },
    ) as List;
    final previous = activeProfileId;
    profiles = [for (final p in result) Map<String, dynamic>.from(p as Map)];
    if (!profiles.any((p) => p['id'] == previous)) {
      final next = profiles.firstOrNull?['id'] as String?;
      if (ProfileStorage.profileId == previous &&
          ProfileStorage.accountId == userId) {
        if (next != null) {
          await switchProfile(next);
        } else {
          await onProfileChanging?.call(previous, null);
          activeProfileId = null;
          _publish();
          await onProfileChanged?.call();
        }
      } else {
        activeProfileId = next;
      }
    }
    await _save();
    notifyListeners();
  }

  static const profileAvatars = {
    'sun',
    'moon',
    'star',
    'rocket',
    'planet',
    'leaf',
    'cat',
    'game'
  };
  void _validateProfile(String name, String avatar) {
    if (name.trim().isEmpty ||
        name.trim().runes.length > 60 ||
        !profileAvatars.contains(avatar)) {
      throw const AzonneCloudException(400, 'invalid_profile',
          'Bitte wähle einen Namen mit 1–60 Zeichen und ein Profilbild.');
    }
  }

  Future<void> createProfile(String name,
      {bool child = false, String avatar = 'sun'}) async {
    _validateProfile(name, avatar);
    await request(
      'POST',
      '/rest/v1/viewer_profiles',
      body: {
        'user_id': userId,
        'name': name.trim(),
        'is_child': child,
        'avatar': avatar
      },
    );
    await refreshProfiles();
  }

  Future<void> updateProfile(String id, String name,
      {required bool child, required String avatar}) async {
    _validateProfile(name, avatar);
    if (!profiles.any((p) => p['id'] == id))
      throw ArgumentError('Unknown profile');
    await request('PATCH', '/rest/v1/viewer_profiles',
        query: {'id': 'eq.$id', 'user_id': 'eq.$userId'},
        body: {'name': name.trim(), 'is_child': child, 'avatar': avatar});
    await refreshProfiles();
  }

  Future<void> switchProfile(String id) async {
    if (!profiles.any((p) => p['id'] == id))
      throw ArgumentError('Unknown profile');
    await onProfileChanging?.call(activeProfileId, id);
    activeProfileId = id;
    await _save();
    _publish();
    await onProfileChanged?.call();
  }

  Future<void> refreshDevices() async {
    try {
      await _register();
    } on AzonneCloudException catch (e) {
      if (e.code == '42501' || e.status == 401) {
        statusMessage =
            'Der Zugriff dieses Geräts wurde beendet. Bitte melde dich erneut an.';
        await _clear();
      }
      rethrow;
    }
    devices = [
      for (final d in await request(
        'GET',
        '/rest/v1/device_sessions',
        query: {'select': '*', 'order': 'last_seen_at.desc'},
      ) as List)
        Map<String, dynamic>.from(d as Map),
    ];
    notifyListeners();
  }

  Future<void> revokeDevice(String id) async {
    await request(
      'POST',
      '/rest/v1/rpc/revoke_device',
      body: {'p_session_id': id},
    );
    if (id == sessionId)
      await _clear();
    else
      await refreshDevices();
  }

  Future<void> signOut() async {
    if (_folder != null) {
      await _detachFolder();
      return;
    }
    try {
      await request('POST', '/auth/v1/logout', query: {'scope': 'local'});
    } finally {
      await _clear();
    }
  }

  Future<void> _clear() async {
    _sessionEpoch++;
    await onProfileChanging?.call(activeProfileId, null);
    _session = null;
    activeProfileId = null;
    sessionId = null;
    profiles = [];
    devices = [];
    await _persistence.catchError((Object _) {});
    if (await _file.exists()) await _file.delete();
    _publish();
    await onProfileChanged?.call();
  }

  void _publish() {
    ProfileStorage.publish(activeProfileId, userId);
    final identity = signedIn && activeProfileId != null
        ? AuthSession(
            uid: activeProfileId!,
            idToken: _session?['access_token'] as String? ?? '',
            refreshToken: '',
            expiresAt: DateTime.fromMillisecondsSinceEpoch(
              ((_session?['expires_at'] as num?)?.toInt() ?? 0) * 1000,
            ),
            email: email,
            displayName: profileName,
            emailVerified: true,
            providers: const ['azonne'],
          )
        : null;
    RestFirebaseAuth.forApp('[DEFAULT]')?.installExternalSession(identity);
    notifyListeners();
  }

  Future<void> _save() {
    if (_session == null) return Future<void>.value();
    final epoch = _sessionEpoch;
    final bytes = dpapiProtect(
      utf8.encode(
        jsonEncode({
          'session': _session,
          'profile': activeProfileId,
          'profiles': profiles,
        }),
      ),
    );
    // Refresh and profile changes may both persist; serialize atomic renames.
    final write = _persistence.catchError((Object _) {}).then((_) async {
      if (epoch != _sessionEpoch || _session == null) return;
      await _file.parent.create(recursive: true);
      final temporary = File('${_file.path}.tmp');
      await temporary.writeAsBytes(bytes, flush: true);
      if (epoch != _sessionEpoch || _session == null) {
        await temporary.delete();
        return;
      }
      await temporary.rename(_file.path);
    });
    _persistence = write;
    return write;
  }
}
