import '../cloud/profile_storage.dart';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'platform.dart';

/// Where a local database file lives. Android keeps its historic path
/// (documents path + name, no separator) so existing data stays; the PC
/// keeps them in the app support (portable: userdata\support) folder, which
/// works without a user Documents folder.
Future<String> localDatabasePath(String name) async {
  if (!isDesktop) {
    final d = await getApplicationDocumentsDirectory();
    return '${d.path}$name';
  }
  final scope = ProfileStorage.databaseScope;
  final perViewer = const {
        'movies.db',
        'tv.db',
        'recent_movies.db',
        'recent_episodes_v2.db',
      }.contains(name) &&
      scope != 'guest';
  final sep = Platform.pathSeparator;
  final dir = Directory(
    '${(await getApplicationSupportDirectory()).path}'
    '${sep}databases${perViewer ? '${sep}profiles$sep$scope' : ''}',
  )..createSync(recursive: true);
  return '${dir.path}$sep$name';
}
