// 4.8.1 S4: which local files a player has open right now, so the renamer
// leaves them alone (and retries later) instead of failing on a lock or
// pulling the file away from under the player.
import 'video_types.dart';

class FilesInUse {
  FilesInUse._();
  static final FilesInUse instance = FilesInUse._();

  final Map<Object, String> _byOwner = <Object, String>{};

  /// Called whenever the player listened to by [owner] gets an url
  /// ("the file in use is now this one"; a non-local url clears it).
  void playing(Object owner, String url) {
    if (isLocalMediaUrl(url)) {
      _byOwner[owner] = _norm(localMediaTarget(url));
    } else {
      _byOwner.remove(owner);
    }
  }

  void release(Object owner) => _byOwner.remove(owner);

  bool contains(String path) => _byOwner.containsValue(_norm(path));

  static String _norm(String p) => p.replaceAll('/', r'\').toLowerCase();
}
