// AZonne desktop: Firebase without the native SDKs.
//
// FlutterFire's Windows plugins wrap the Firebase C++ SDK (a ~1 GB download
// at build time, documented as "for development only"), and Linux has no
// plugin at all. On desktop the app instead registers Dart implementations
// of the FlutterFire platform interfaces that talk to Firebase's public REST
// APIs (Identity Toolkit, Secure Token, Firestore, Remote Config). The app
// keeps using FirebaseAuth.instance / FirebaseFirestore.instance unchanged,
// so accounts, bookmarks, history and wellness sync exactly like on Android.
import 'package:firebase_core_platform_interface/firebase_core_platform_interface.dart';

/// Builds the FirebaseOptions from the bundled .env keys
/// (FIREBASE_API_KEY, FIREBASE_APP_ID, FIREBASE_PROJECT_ID,
/// FIREBASE_SENDER_ID, FIREBASE_STORAGE_BUCKET).
FirebaseOptions? firebaseOptionsFromEnv(Map<String, String> env) {
  final apiKey = env['FIREBASE_API_KEY'] ?? '';
  final projectId = env['FIREBASE_PROJECT_ID'] ?? '';
  final appId = env['FIREBASE_APP_ID'] ?? '';
  if (apiKey.isEmpty || projectId.isEmpty || appId.isEmpty) return null;
  return FirebaseOptions(
    apiKey: apiKey,
    appId: appId,
    projectId: projectId,
    messagingSenderId:
        env['FIREBASE_SENDER_ID'] ?? appId.split(':').elementAtOrNull(1) ?? '',
    storageBucket: env['FIREBASE_STORAGE_BUCKET'],
  );
}

class RestFirebase extends FirebasePlatform {
  RestFirebase(this.defaultOptions);

  /// Used when Firebase.initializeApp() is called without options (main.dart).
  final FirebaseOptions? defaultOptions;
  final Map<String, RestFirebaseApp> _apps = {};

  @override
  List<FirebaseAppPlatform> get apps => _apps.values.toList(growable: false);

  @override
  Future<FirebaseAppPlatform> initializeApp({
    String? name,
    FirebaseOptions? options,
  }) async {
    final n = name ?? defaultFirebaseAppName;
    final existing = _apps[n];
    if (existing != null) return existing;
    final o = options ?? defaultOptions;
    if (o == null) {
      throw FirebaseException(
        plugin: 'core',
        code: 'not-initialized',
        message: 'Firebase is not configured for desktop (missing '
            'FIREBASE_* keys in .env). Sign-in and sync are unavailable.',
      );
    }
    return _apps[n] = RestFirebaseApp(n, o);
  }

  @override
  FirebaseAppPlatform app([String name = defaultFirebaseAppName]) {
    final a = _apps[name];
    if (a == null) {
      throw FirebaseException(
        plugin: 'core',
        code: 'no-app',
        message: "No Firebase App '$name' has been created",
      );
    }
    return a;
  }
}

class RestFirebaseApp extends FirebaseAppPlatform {
  RestFirebaseApp(super.name, super.options);

  @override
  bool get isAutomaticDataCollectionEnabled => false;

  @override
  Future<void> delete() async {}

  @override
  Future<void> setAutomaticDataCollectionEnabled(bool enabled) async {}

  @override
  Future<void> setAutomaticResourceManagementEnabled(bool enabled) async {}
}
