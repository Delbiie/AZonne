// 4.8.1: the one list of video file types the PC build opens: the local
// library scan, "Add files", drag & drop and "Open file". libmpv plays all
// of them; ffprobe/ffmpeg read them for the recognition.
library;

/// Lower-case, without the dot.
const Set<String> pcVideoExtensions = <String>{
  'mkv', 'mk3d', 'mp4', 'm4v', 'mov', 'qt', 'avi', 'divx', 'xvid', //
  'wmv', 'asf', 'flv', 'f4v', 'webm', 'ts', 'm2ts', 'mts', 'm2t', 'tp', //
  'trp', 'mpg', 'mpeg', 'mpe', 'm1v', 'm2v', 'vob', 'ogv', 'ogm', 'ogg', //
  '3gp', '3g2', 'rm', 'rmvb', 'mxf', 'dv', 'nut', 'y4m', 'evo', 'wtv', //
  'dvr-ms', //
};

/// The extension of [path] (lower case, no dot), '' when none. Works on
/// Windows and POSIX paths and ignores dots in folder names.
String videoExtensionOf(String path) {
  final slash = path.lastIndexOf(RegExp(r'[\\/]'));
  final name = slash < 0 ? path : path.substring(slash + 1);
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return '';
  return name.substring(dot + 1).toLowerCase();
}

/// Whether [path] is a video the PC build opens.
bool isPcVideoPath(String path) =>
    pcVideoExtensions.contains(videoExtensionOf(path));

/// What media_kit/libmpv gets for a local file: the plain Windows path
/// (spaces, umlauts, '#' and '%' are fine there, a file:// URI with them
/// is easy to get wrong). file:// URIs are turned back into the path; the
/// \\?\ long-path prefix is dropped (libmpv opens long paths itself).
String localMediaTarget(String pathOrUri) {
  var v = pathOrUri.trim();
  if (v.toLowerCase().startsWith('file:')) {
    try {
      v = Uri.parse(v).toFilePath(windows: _looksWindows(v));
    } catch (_) {}
  }
  if (v.startsWith(r'\\?\UNC\')) {
    v = r'\\' + v.substring(8);
  } else if (v.startsWith(r'\\?\')) {
    v = v.substring(4);
  }
  return v;
}

bool _looksWindows(String uri) =>
    RegExp(r'^file:/{0,3}[A-Za-z]:', caseSensitive: false).hasMatch(uri) ||
    RegExp(r'^file://[^/]', caseSensitive: false).hasMatch(uri);

/// Whether [url] names a file on this PC (a path or a file:// URI), so it
/// never goes through the torrent engine or an HTTP check.
bool isLocalMediaUrl(String url) {
  final v = url.trim();
  if (v.toLowerCase().startsWith('file:')) return true;
  return RegExp(r'^[A-Za-z]:[\\/]').hasMatch(v) ||
      v.startsWith(r'\\') ||
      (v.startsWith('/') && !v.startsWith('//'));
}

/// What the player opens for [url]: local files as their plain path (see
/// [localMediaTarget]), everything else unchanged.
String playerTarget(String url) =>
    isLocalMediaUrl(url) ? localMediaTarget(url) : url;
