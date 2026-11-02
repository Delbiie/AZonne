// FirebaseAuth for desktop over the Identity Toolkit + Secure Token REST
// APIs. See rest_core.dart for why.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';

import 'rest_http.dart';

/// The signed-in account as stored between launches.
class AuthSession {
  AuthSession({
    required this.uid,
    required this.idToken,
    required this.refreshToken,
    required this.expiresAt,
    this.email,
    this.displayName,
    this.photoUrl,
    this.emailVerified = false,
    this.isAnonymous = false,
    this.createdAt,
    this.lastLoginAt,
    this.providers = const [],
  });

  final String uid;
  final String idToken;
  final String refreshToken;
  final DateTime expiresAt;
  final String? email;
  final String? displayName;
  final String? photoUrl;
  final bool emailVerified;
  final bool isAnonymous;
  final int? createdAt;
  final int? lastLoginAt;
  final List<String> providers;

  AuthSession copyWith({
    String? idToken,
    String? refreshToken,
    DateTime? expiresAt,
    String? email,
    String? displayName,
    String? photoUrl,
    bool? emailVerified,
    bool? isAnonymous,
    int? createdAt,
    int? lastLoginAt,
    List<String>? providers,
    bool clearDisplayName = false,
    bool clearPhotoUrl = false,
  }) =>
      AuthSession(
        uid: uid,
        idToken: idToken ?? this.idToken,
        refreshToken: refreshToken ?? this.refreshToken,
        expiresAt: expiresAt ?? this.expiresAt,
        email: email ?? this.email,
        displayName: clearDisplayName ? null : displayName ?? this.displayName,
        photoUrl: clearPhotoUrl ? null : photoUrl ?? this.photoUrl,
        emailVerified: emailVerified ?? this.emailVerified,
        isAnonymous: isAnonymous ?? this.isAnonymous,
        createdAt: createdAt ?? this.createdAt,
        lastLoginAt: lastLoginAt ?? this.lastLoginAt,
        providers: providers ?? this.providers,
      );

  Map<String, Object?> toJson() => {
        'uid': uid,
        'idToken': idToken,
        'refreshToken': refreshToken,
        'expiresAt': expiresAt.millisecondsSinceEpoch,
        'email': email,
        'displayName': displayName,
        'photoUrl': photoUrl,
        'emailVerified': emailVerified,
        'isAnonymous': isAnonymous,
        'createdAt': createdAt,
        'lastLoginAt': lastLoginAt,
        'providers': providers,
      };

  static AuthSession? fromJson(Object? j) {
    if (j is! Map) return null;
    final uid = j['uid'], refresh = j['refreshToken'];
    if (uid is! String || refresh is! String || uid.isEmpty) return null;
    return AuthSession(
      uid: uid,
      idToken: (j['idToken'] as String?) ?? '',
      refreshToken: refresh,
      expiresAt: DateTime.fromMillisecondsSinceEpoch(
        (j['expiresAt'] as num?)?.toInt() ?? 0,
      ),
      email: j['email'] as String?,
      displayName: j['displayName'] as String?,
      photoUrl: j['photoUrl'] as String?,
      emailVerified: j['emailVerified'] == true,
      isAnonymous: j['isAnonymous'] == true,
      createdAt: (j['createdAt'] as num?)?.toInt(),
      lastLoginAt: (j['lastLoginAt'] as num?)?.toInt(),
      providers: [
        for (final p in (j['providers'] as List?) ?? const []) p.toString(),
      ],
    );
  }
}

/// Where the session survives restarts.
abstract class AuthSessionStore {
  Future<AuthSession?> load();
  Future<void> save(AuthSession session);
  Future<void> clear();
}

class MemoryAuthSessionStore implements AuthSessionStore {
  AuthSession? value;
  @override
  Future<AuthSession?> load() async => value;
  @override
  Future<void> save(AuthSession session) async => value = session;
  @override
  Future<void> clear() async => value = null;
}

/// A JSON file (the portable data folder on Windows). [protect] and
/// [unprotect] can encrypt the bytes (DPAPI on Windows).
class FileAuthSessionStore implements AuthSessionStore {
  FileAuthSessionStore(this.path, {this.protect, this.unprotect});
  final String path;
  final List<int> Function(List<int>)? protect;
  final List<int> Function(List<int>)? unprotect;

  @override
  Future<AuthSession?> load() async {
    try {
      final f = File(path);
      if (!f.existsSync()) return null;
      var bytes = await f.readAsBytes();
      final u = unprotect;
      final plain = u == null ? bytes : u(bytes);
      return AuthSession.fromJson(jsonDecode(utf8.decode(plain)));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(AuthSession session) async {
    final f = File(path);
    f.parent.createSync(recursive: true);
    final plain = utf8.encode(jsonEncode(session.toJson()));
    final p = protect;
    final tmp = File('$path.tmp');
    await tmp.writeAsBytes(p == null ? plain : p(plain), flush: true);
    await tmp.rename(path);
  }

  @override
  Future<void> clear() async {
    try {
      final f = File(path);
      if (f.existsSync()) await f.delete();
    } catch (_) {}
  }
}

/// Maps an Identity Toolkit error ("WEAK_PASSWORD : Password should be...")
/// to the FirebaseAuthException codes the screens already handle.
FirebaseAuthException authExceptionFrom(Object e) {
  if (e is FirebaseAuthException) return e;
  if (e is! RestApiError) {
    return FirebaseAuthException(code: 'internal-error', message: '$e');
  }
  if (e.httpStatus == 0) {
    return FirebaseAuthException(
      code: 'network-request-failed',
      message: 'A network error occurred. Check your connection.',
    );
  }
  final raw = e.message;
  final key = raw.split(RegExp(r'[ :]')).first.trim();
  final detail =
      raw.contains(':') ? raw.split(':').skip(1).join(':').trim() : null;
  const codes = <String, String>{
    'EMAIL_NOT_FOUND': 'user-not-found',
    'USER_NOT_FOUND': 'user-not-found',
    'INVALID_PASSWORD': 'wrong-password',
    'INVALID_LOGIN_CREDENTIALS': 'invalid-credential',
    'INVALID_IDP_RESPONSE': 'invalid-credential',
    'USER_DISABLED': 'user-disabled',
    'EMAIL_EXISTS': 'email-already-in-use',
    'OPERATION_NOT_ALLOWED': 'operation-not-allowed',
    'PASSWORD_LOGIN_DISABLED': 'operation-not-allowed',
    'TOO_MANY_ATTEMPTS_TRY_LATER': 'too-many-requests',
    'WEAK_PASSWORD': 'weak-password',
    'INVALID_EMAIL': 'invalid-email',
    'MISSING_EMAIL': 'invalid-email',
    'MISSING_PASSWORD': 'missing-password',
    'CREDENTIAL_TOO_OLD_LOGIN_AGAIN': 'requires-recent-login',
    'TOKEN_EXPIRED': 'user-token-expired',
    'INVALID_ID_TOKEN': 'user-token-expired',
    'INVALID_REFRESH_TOKEN': 'user-token-expired',
    'INVALID_GRANT_TYPE': 'internal-error',
    'EXPIRED_OOB_CODE': 'expired-action-code',
    'INVALID_OOB_CODE': 'invalid-action-code',
    'QUOTA_EXCEEDED': 'quota-exceeded',
  };
  final code = codes[key] ?? key.toLowerCase().replaceAll('_', '-');
  return FirebaseAuthException(code: code, message: detail ?? raw);
}

class RestMultiFactor extends MultiFactorPlatform {
  RestMultiFactor(super.auth);
}

class RestUserCredential extends UserCredentialPlatform {
  RestUserCredential({
    required super.auth,
    super.user,
    super.additionalUserInfo,
    super.credential,
  });
}

class RestUser extends UserPlatform {
  RestUser(RestFirebaseAuth auth, this.session)
      : _rest = auth,
        super(auth, RestMultiFactor(auth), _details(session));

  final RestFirebaseAuth _rest;
  final AuthSession session;

  static InternalUserDetails _details(AuthSession s) => InternalUserDetails(
        userInfo: InternalUserInfo(
          uid: s.uid,
          email: s.email,
          displayName: s.displayName,
          photoUrl: s.photoUrl,
          isAnonymous: s.isAnonymous,
          isEmailVerified: s.emailVerified,
          providerId: 'firebase',
          refreshToken: s.refreshToken,
          creationTimestamp: s.createdAt,
          lastSignInTimestamp: s.lastLoginAt,
        ),
        providerData: [
          for (final p in s.providers)
            <Object?, Object?>{
              'uid': s.uid,
              'email': s.email,
              'displayName': s.displayName,
              'photoUrl': s.photoUrl,
              'isAnonymous': false,
              'isEmailVerified': s.emailVerified,
              'providerId': p,
            },
        ],
      );

  @override
  Future<void> delete() => _rest.deleteUser();

  @override
  Future<String?> getIdToken(bool forceRefresh) =>
      _rest.idToken(forceRefresh: forceRefresh);

  @override
  Future<IdTokenResult> getIdTokenResult(bool forceRefresh) async {
    final token = await _rest.idToken(forceRefresh: forceRefresh);
    final s = _rest._session!;
    return IdTokenResult(
      InternalIdTokenResult(
        token: token,
        expirationTimestamp: s.expiresAt.millisecondsSinceEpoch,
        authTimestamp: s.lastLoginAt,
        issuedAtTimestamp: s.expiresAt
            .subtract(const Duration(hours: 1))
            .millisecondsSinceEpoch,
        signInProvider: s.providers.firstOrNull ?? 'password',
      ),
    );
  }

  @override
  Future<void> reload() => _rest.reloadUser();

  @override
  Future<UserCredentialPlatform> reauthenticateWithCredential(
    AuthCredential credential,
  ) =>
      _rest.reauthenticate(credential);

  @override
  Future<void> sendEmailVerification(ActionCodeSettings? actionCodeSettings) =>
      _rest.sendOob('VERIFY_EMAIL', withIdToken: true);

  @override
  Future<void> updateEmail(String newEmail) =>
      _rest.updateAccount({'email': newEmail});

  @override
  Future<void> updatePassword(String newPassword) =>
      _rest.updateAccount({'password': newPassword});

  @override
  Future<void> updateProfile(Map<String, String?> profile) {
    final body = <String, Object?>{};
    final delete = <String>[];
    if (profile.containsKey('displayName')) {
      final v = profile['displayName'];
      v == null ? delete.add('DISPLAY_NAME') : body['displayName'] = v;
    }
    if (profile.containsKey('photoURL')) {
      final v = profile['photoURL'];
      v == null ? delete.add('PHOTO_URL') : body['photoUrl'] = v;
    }
    if (delete.isNotEmpty) body['deleteAttribute'] = delete;
    return _rest.updateAccount(body);
  }

  @override
  Future<void> verifyBeforeUpdateEmail(
    String newEmail, [
    ActionCodeSettings? actionCodeSettings,
  ]) =>
      _rest.sendOob(
        'VERIFY_AND_CHANGE_EMAIL',
        withIdToken: true,
        extra: {'newEmail': newEmail},
      );
}

class RestFirebaseAuth extends FirebaseAuthPlatform {
  RestFirebaseAuth({
    super.appInstance,
    RestClient? client,
    AuthSessionStore? store,
    DateTime Function()? clock,
  })  : _client = client ?? RestClient(),
        _store = store ?? MemoryAuthSessionStore(),
        _clock = clock ?? DateTime.now;

  /// The process-wide factory instance (set as FirebaseAuthPlatform.instance).
  /// [storeFor] gives each Firebase app its session store.
  factory RestFirebaseAuth.registry({
    required AuthSessionStore Function(String appName) storeFor,
    RestClient? client,
  }) {
    final r = RestFirebaseAuth(client: client);
    r._storeFor = storeFor;
    return r;
  }

  final RestClient _client;
  AuthSessionStore _store;
  final DateTime Function() _clock;
  AuthSessionStore Function(String appName)? _storeFor;

  static final Map<String, RestFirebaseAuth> _byApp = {};
  static Future<String?> Function()? externalToken;
  static Future<void> Function()? externalSignOut;

  /// The delegate for [appName], if FirebaseAuth was used for it.
  static RestFirebaseAuth? forApp(String appName) => _byApp[appName];

  AuthSession? _session;
  RestUser? _user;
  final _authState = StreamController<UserPlatform?>.broadcast(sync: true);
  final _idTokens = StreamController<UserPlatform?>.broadcast(sync: true);
  final _userChanges = StreamController<UserPlatform?>.broadcast(sync: true);
  Future<AuthSession>? _refreshing;
  String? _languageCode;

  String get _apiKey => app.options.apiKey;

  Uri _idt(String method) => Uri.parse(
        'https://identitytoolkit.googleapis.com/v1/accounts:$method?key=$_apiKey',
      );

  /// Restores the stored session. Done before the app first reads
  /// currentUser (desktop bootstrap awaits [restoreAll]).
  Future<void> restore() async {
    final s = await _store.load();
    if (s != null) _setSession(s, notify: false);
  }

  static Future<void> restoreFor(String appName) async =>
      _byApp[appName]?.restore();

  @override
  FirebaseAuthPlatform delegateFor({required FirebaseApp app}) {
    return _byApp.putIfAbsent(app.name, () {
      final d = RestFirebaseAuth(
        appInstance: app,
        client: _client,
        store: _storeFor?.call(app.name) ?? MemoryAuthSessionStore(),
        clock: _clock,
      );
      return d;
    });
  }

  @override
  FirebaseAuthPlatform setInitialValues({
    InternalUserDetails? currentUser,
    String? languageCode,
  }) {
    _languageCode = languageCode;
    return this;
  }

  @override
  UserPlatform? get currentUser => _user;

  @override
  set currentUser(UserPlatform? userPlatform) {
    if (userPlatform is RestUser) {
      _setSession(userPlatform.session);
    } else if (userPlatform == null) {
      unawaited(signOut());
    }
  }

  @override
  String? get languageCode => _languageCode;

  @override
  Future<void> setLanguageCode(String? languageCode) async =>
      _languageCode = languageCode;

  @override
  void sendAuthChangesEvent(String appName, UserPlatform? userPlatform) {
    _authState.add(userPlatform);
    _idTokens.add(userPlatform);
    _userChanges.add(userPlatform);
  }

  Stream<UserPlatform?> _withCurrent(StreamController<UserPlatform?> c) =>
      Stream<UserPlatform?>.multi((m) {
        m.add(_user);
        final sub = c.stream.listen(m.add, onError: m.addError);
        m.onCancel = sub.cancel;
      });

  @override
  Stream<UserPlatform?> authStateChanges() => _withCurrent(_authState);

  @override
  Stream<UserPlatform?> idTokenChanges() => _withCurrent(_idTokens);

  @override
  Stream<UserPlatform?> userChanges() => _withCurrent(_userChanges);

  void installExternalSession(AuthSession? session) => _setSession(session);

  void _setSession(AuthSession? s, {bool notify = true}) {
    final before = _session?.uid;
    _session = s;
    _user = s == null ? null : RestUser(this, s);
    if (!notify) return;
    if (before != s?.uid) _authState.add(_user);
    _idTokens.add(_user);
    _userChanges.add(_user);
  }

  Future<void> _persist(AuthSession s) async {
    try {
      await _store.save(s);
    } catch (e) {
      debugPrint('[auth] could not store the session: $e');
    }
  }

  DateTime _expiry(Object? expiresIn) =>
      _clock().add(Duration(seconds: int.tryParse('$expiresIn') ?? 3600));

  /// Reads the account (verified flag, profile, timestamps, providers).
  Future<AuthSession> _lookup(AuthSession s) async {
    final r = await _client.postJson(_idt('lookup'), {'idToken': s.idToken});
    final users = (r is Map ? r['users'] : null) as List?;
    final u = users?.firstOrNull;
    if (u is! Map) return s;
    return s.copyWith(
      email: u['email'] as String?,
      displayName: u['displayName'] as String?,
      photoUrl: u['photoUrl'] as String?,
      emailVerified: u['emailVerified'] == true,
      createdAt: int.tryParse('${u['createdAt']}'),
      lastLoginAt: int.tryParse('${u['lastLoginAt']}'),
      providers: [
        for (final p in (u['providerUserInfo'] as List?) ?? const [])
          if (p is Map && p['providerId'] != null) '${p['providerId']}',
      ],
      isAnonymous: (u['email'] == null || '${u['email']}'.isEmpty) &&
          ((u['providerUserInfo'] as List?)?.isEmpty ?? true),
    );
  }

  Future<UserCredentialPlatform> _signedIn(
    Map r, {
    bool isNewUser = false,
    String? providerId,
    AuthCredential? credential,
    bool anonymous = false,
  }) async {
    var s = AuthSession(
      uid: r['localId'] as String,
      idToken: r['idToken'] as String,
      refreshToken: r['refreshToken'] as String,
      expiresAt: _expiry(r['expiresIn']),
      email: r['email'] as String?,
      displayName: r['displayName'] as String?,
      isAnonymous: anonymous,
      lastLoginAt: _clock().millisecondsSinceEpoch,
    );
    try {
      s = await _lookup(s);
    } catch (_) {
      // The tokens are valid; the profile refreshes on the next reload.
    }
    _setSession(s);
    await _persist(s);
    return RestUserCredential(
      auth: this,
      user: _user,
      credential: credential,
      additionalUserInfo: AdditionalUserInfo(
        isNewUser: isNewUser || r['isNewUser'] == true,
        providerId: providerId,
      ),
    );
  }

  Future<T> _guard<T>(Future<T> Function() f) async {
    try {
      return await f();
    } catch (e) {
      final ex = authExceptionFrom(e);
      if (ex.code == 'user-token-expired' ||
          ex.code == 'user-disabled' ||
          (ex.code == 'user-not-found' && _session != null)) {
        // The account was deleted, disabled or its tokens revoked elsewhere.
        await _dropSession();
      }
      throw ex;
    }
  }

  Future<void> _dropSession() async {
    await _store.clear();
    _setSession(null);
  }

  @override
  Future<UserCredentialPlatform> signInWithEmailAndPassword(
    String email,
    String password,
  ) =>
      _guard(() async {
        final r = await _client.postJson(_idt('signInWithPassword'), {
          'email': email,
          'password': password,
          'returnSecureToken': true,
        }) as Map;
        return _signedIn(r, providerId: 'password');
      });

  @override
  Future<UserCredentialPlatform> createUserWithEmailAndPassword(
    String email,
    String password,
  ) =>
      _guard(() async {
        final r = await _client.postJson(_idt('signUp'), {
          'email': email,
          'password': password,
          'returnSecureToken': true,
        }) as Map;
        return _signedIn(r, isNewUser: true, providerId: 'password');
      });

  @override
  Future<UserCredentialPlatform> signInAnonymously() => _guard(() async {
        final r = await _client
            .postJson(_idt('signUp'), {'returnSecureToken': true}) as Map;
        return _signedIn(r, isNewUser: true, anonymous: true);
      });

  @override
  Future<UserCredentialPlatform> signInWithCredential(
    AuthCredential credential,
  ) {
    if (credential is EmailAuthCredential && credential.password != null) {
      return signInWithEmailAndPassword(credential.email, credential.password!);
    }
    if (credential is OAuthCredential) {
      return _guard(() async {
        final post = <String>[
          if (credential.idToken != null) 'id_token=${credential.idToken}',
          if (credential.accessToken != null)
            'access_token=${credential.accessToken}',
          'providerId=${credential.providerId}',
        ].join('&');
        final r = await _client.postJson(_idt('signInWithIdp'), {
          'postBody': post,
          'requestUri': 'http://localhost',
          'returnIdpCredential': true,
          'returnSecureToken': true,
        }) as Map;
        return _signedIn(
          r,
          providerId: credential.providerId,
          credential: credential,
        );
      });
    }
    throw FirebaseAuthException(
      code: 'operation-not-allowed',
      message: 'This sign-in method is not available on desktop.',
    );
  }

  @override
  Future<UserCredentialPlatform> signInWithCustomToken(String token) =>
      _guard(() async {
        final r = await _client.postJson(_idt('signInWithCustomToken'), {
          'token': token,
          'returnSecureToken': true,
        }) as Map;
        return _signedIn(r, providerId: 'custom');
      });

  @override
  Future<void> sendPasswordResetEmail(
    String email, [
    ActionCodeSettings? actionCodeSettings,
  ]) =>
      _guard(
        () => _client.postJson(_idt('sendOobCode'), {
          'requestType': 'PASSWORD_RESET',
          'email': email,
        }),
      );

  @override
  Future<void> confirmPasswordReset(String code, String newPassword) => _guard(
        () => _client.postJson(_idt('resetPassword'), {
          'oobCode': code,
          'newPassword': newPassword,
        }),
      );

  @override
  Future<List<String>> fetchSignInMethodsForEmail(String email) =>
      _guard(() async {
        final r = await _client.postJson(_idt('createAuthUri'), {
          'identifier': email,
          'continueUri': 'http://localhost',
        });
        return [
          for (final m in ((r as Map)['signinMethods'] as List?) ?? const [])
            '$m',
        ];
      });

  @override
  Future<void> signOut() async {
    if (externalSignOut != null) {
      await externalSignOut!();
      return;
    }
    await _dropSession();
  }

  @override
  Future<void> useAuthEmulator(String host, int port) async {}

  @override
  Future<void> setPersistence(Persistence persistence) async {}

  @override
  Future<void> setSettings({
    bool appVerificationDisabledForTesting = false,
    String? userAccessGroup,
    String? phoneNumber,
    String? smsCode,
    bool? forceRecaptchaFlow,
  }) async {}

  // ---- used by RestUser and the Firestore client ----

  /// A valid ID token for REST calls (refreshed 5 minutes before expiry),
  /// or null when signed out.
  Future<String?> idToken({bool forceRefresh = false}) async {
    if (externalToken != null) return externalToken!();
    final s = _session;
    if (s == null) return null;
    if (!forceRefresh &&
        s.idToken.isNotEmpty &&
        s.expiresAt.isAfter(_clock().add(const Duration(minutes: 5)))) {
      return s.idToken;
    }
    return (await _refresh()).idToken;
  }

  Future<AuthSession> _refresh() {
    final running = _refreshing;
    if (running != null) return running;
    final f = _guard(() async {
      final s = _session;
      if (s == null) {
        throw FirebaseAuthException(code: 'no-current-user');
      }
      final r = await _client.postForm(
        Uri.parse(
          'https://securetoken.googleapis.com/v1/token?key=$_apiKey',
        ),
        {
          'grant_type': 'refresh_token',
          'refresh_token': s.refreshToken,
        },
      ) as Map;
      final next = s.copyWith(
        idToken: r['id_token'] as String,
        refreshToken: r['refresh_token'] as String?,
        expiresAt: _expiry(r['expires_in']),
      );
      if (_session?.uid == s.uid) {
        _session = next;
        _user = RestUser(this, next);
        _idTokens.add(_user);
        await _persist(next);
      }
      return next;
    });
    _refreshing = f;
    return f.whenComplete(() => _refreshing = null);
  }

  Future<String> _requireToken() async {
    final t = await idToken();
    if (t == null) throw FirebaseAuthException(code: 'no-current-user');
    return t;
  }

  Future<void> deleteUser() => _guard(() async {
        await _client
            .postJson(_idt('delete'), {'idToken': await _requireToken()});
        await _dropSession();
      });

  Future<void> reloadUser() => _guard(() async {
        await _requireToken();
        final s = await _lookup(_session!);
        _setSession(s);
        await _persist(s);
      });

  Future<void> updateAccount(Map<String, Object?> changes) => _guard(() async {
        final r = await _client.postJson(_idt('update'), {
          'idToken': await _requireToken(),
          ...changes,
          'returnSecureToken': true,
        }) as Map;
        var s = _session!;
        if (r['idToken'] is String) {
          s = s.copyWith(
            idToken: r['idToken'] as String,
            refreshToken: r['refreshToken'] as String?,
            expiresAt: _expiry(r['expiresIn']),
          );
        }
        s = s.copyWith(
          email: r['email'] as String?,
          displayName: r['displayName'] as String?,
          photoUrl: r['photoUrl'] as String?,
          clearDisplayName:
              (changes['deleteAttribute'] as List?)?.contains('DISPLAY_NAME') ??
                  false,
          clearPhotoUrl:
              (changes['deleteAttribute'] as List?)?.contains('PHOTO_URL') ??
                  false,
        );
        _setSession(s);
        await _persist(s);
      });

  Future<void> sendOob(
    String type, {
    bool withIdToken = false,
    Map<String, Object?> extra = const {},
  }) =>
      _guard(() async {
        await _client.postJson(_idt('sendOobCode'), {
          'requestType': type,
          if (withIdToken) 'idToken': await _requireToken(),
          ...extra,
        });
      });

  Future<UserCredentialPlatform> reauthenticate(AuthCredential credential) =>
      _guard(() async {
        final uid = _session?.uid;
        if (uid == null) throw FirebaseAuthException(code: 'no-current-user');
        if (credential is! EmailAuthCredential || credential.password == null) {
          throw FirebaseAuthException(
            code: 'operation-not-allowed',
            message:
                'Only email and password can confirm it is you on desktop.',
          );
        }
        final r = await _client.postJson(_idt('signInWithPassword'), {
          'email': credential.email,
          'password': credential.password,
          'returnSecureToken': true,
        }) as Map;
        if (r['localId'] != uid) {
          throw FirebaseAuthException(code: 'user-mismatch');
        }
        return _signedIn(r, providerId: 'password', credential: credential);
      });
}
