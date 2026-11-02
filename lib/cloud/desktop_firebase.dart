import 'azonne_account.dart';
import 'azonne_documents.dart';
// Registers the REST implementations of FlutterFire on desktop.
import 'dart:io';

import 'package:cloud_firestore_platform_interface/cloud_firestore_platform_interface.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_auth_platform_interface/firebase_auth_platform_interface.dart';
import 'package:firebase_core_platform_interface/firebase_core_platform_interface.dart';
import 'package:firebase_remote_config_platform_interface/firebase_remote_config_platform_interface.dart';

import 'rest_auth.dart';
import 'rest_core.dart';
import 'rest_firestore.dart';
import 'rest_remote_config.dart';

bool _installed = false;
String? _dataDirectory;

/// Call once, before Firebase.initializeApp(), with the folder for the
/// session/config files and the bundled .env values.
Future<void> installDesktopFirebase({
  required String dataDir,
  required Map<String, String> env,
  String appVersion = '',
  String languageCode = 'en',
  List<int> Function(List<int>)? protect,
  List<int> Function(List<int>)? unprotect,
}) async {
  if (_installed) return;
  _installed = true;
  _dataDirectory = dataDir;
  final sep = Platform.pathSeparator;
  FirebasePlatform.instance = RestFirebase(
    const FirebaseOptions(
      apiKey: 'azonne-local-compatibility',
      appId: '1:0:windows:azonne',
      messagingSenderId: '0',
      projectId: 'azonne',
    ),
  );
  RestFirebaseAuth.externalToken = AzonneAccount.instance.accessToken;
  RestFirebaseAuth.externalSignOut = AzonneAccount.instance.signOut;
  final auth = RestFirebaseAuth.registry(
    storeFor: (app) => FileAuthSessionStore(
      '$dataDir${sep}account-$app.session',
      protect: protect,
      unprotect: unprotect,
    ),
  );
  FirebaseAuthPlatform.instance = auth;
  FieldValueFactoryPlatform.instance = RestFieldValueFactory();
  FirebaseFirestorePlatform.instance = RestFirestore(
    client: AzonneDocuments(),
    tokenProvider: AzonneAccount.instance.accessToken,
  );
  FirebaseRemoteConfigPlatform.instance = RestRemoteConfig(
    cacheFile: '$dataDir${sep}remote-config.json',
    appVersion: appVersion,
    languageCode: languageCode,
  );
}

/// After Firebase.initializeApp(): restores the signed-in account so
/// FirebaseAuth.instance.currentUser is set before the first screen.
Future<void> restoreDesktopSession() async {
  final auth = FirebaseAuth.instance;
  // Touching currentUser creates (and registers) the REST delegate.
  auth.currentUser;
  await AzonneAccount.instance.initialize(_dataDirectory!);
}
