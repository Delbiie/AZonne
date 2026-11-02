// 4.8.0 B3: local files / AI recognition settings (provider order, models,
// base URLs, frames, threshold, ffmpeg folder). Plain JSON in userdata;
// the keys and sign-in tokens are NOT here: they live in the DPAPI
// secret store.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../desktop/db_path.dart';
import 'ai/ai_provider.dart';
import 'ai/oauth.dart';
import 'ai/secret_store.dart';
import 'local_renamer.dart';
import 'recognizer.dart';

class LocalSettings extends ChangeNotifier {
  LocalSettings({this.path});
  static LocalSettings instance = LocalSettings();

  final String? path;

  /// Fallback order: the first usable provider is asked first.
  List<AiProviderConfig> providers = defaultProviders();
  bool aiEnabled = true;
  int maxFrames = 20;
  double autoThreshold = 0.9;
  String ffmpegDir = '';
  bool homeRow = true;
  bool grid = false;

  /// 4.8.1: rename identified files ("Title (Year).ext", …), default on.
  bool renameFiles = true;

  /// 4.8.1: also sort them into Movies\… / Series\…\Season NN (off).
  bool renameFolders = false;

  /// 4.8.1: write a Kodi / Jellyfin .nfo next to them (on).
  bool writeNfo = true;

  /// 4.8.1: title and ids as MKV tags via mkvpropedit (off).
  bool mkvTags = false;

  RenameSettings get rename => RenameSettings(
      rename: renameFiles,
      folders: renameFolders,
      nfo: writeNfo,
      mkvTags: mkvTags);

  static List<AiProviderConfig> defaultProviders() => [
        for (final k in AiProviderKind.values) AiProviderConfig(kind: k),
      ];

  RecognizerSettings get recognizer => RecognizerSettings(
      autoThreshold: autoThreshold.clamp(0.5, 1.0),
      maxFrames: maxFrames.clamp(1, 20));

  AiProviderConfig config(AiProviderKind k) =>
      providers.firstWhere((p) => p.kind == k);

  void move(AiProviderKind k, int delta) {
    final i = providers.indexWhere((p) => p.kind == k);
    final j = (i + delta).clamp(0, providers.length - 1);
    if (i < 0 || i == j) return;
    final p = providers.removeAt(i);
    providers.insert(j, p);
    changed();
  }

  void changed() {
    notifyListeners();
    save();
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'v': 1,
        'providers': [for (final p in providers) p.toJson()],
        'aiEnabled': aiEnabled,
        'maxFrames': maxFrames,
        'autoThreshold': autoThreshold,
        'ffmpegDir': ffmpegDir,
        'homeRow': homeRow,
        'grid': grid,
        'renameFiles': renameFiles,
        'renameFolders': renameFolders,
        'writeNfo': writeNfo,
        'mkvTags': mkvTags,
      };

  void fromJson(Object? j) {
    if (j is! Map) return;
    final list = <AiProviderConfig>[];
    final raw = j['providers'];
    if (raw is List) {
      for (final e in raw) {
        final c = AiProviderConfig.fromJson(e);
        if (c != null && !list.any((x) => x.kind == c.kind)) list.add(c);
      }
    }
    for (final k in AiProviderKind.values) {
      if (!list.any((x) => x.kind == k)) list.add(AiProviderConfig(kind: k));
    }
    providers = list;
    aiEnabled = j['aiEnabled'] != false;
    maxFrames = ((j['maxFrames'] as num?)?.toInt() ?? 20).clamp(1, 20);
    autoThreshold =
        ((j['autoThreshold'] as num?)?.toDouble() ?? 0.9).clamp(0.5, 1.0);
    ffmpegDir = j['ffmpegDir'] as String? ?? '';
    homeRow = j['homeRow'] != false;
    grid = j['grid'] == true;
    renameFiles = j['renameFiles'] != false;
    renameFolders = j['renameFolders'] == true;
    writeNfo = j['writeNfo'] != false;
    mkvTags = j['mkvTags'] == true;
  }

  Future<File> _file() async =>
      File(path ?? await localDatabasePath('local_files_settings.json'));

  Future<void> load() async {
    try {
      final f = await _file();
      if (await f.exists()) fromJson(jsonDecode(await f.readAsString()));
    } catch (e) {
      debugPrint('[Local] settings unreadable: $e');
    }
    notifyListeners();
  }

  Future<void>? _saving;

  /// Saves are queued (two at once would race on the temp file).
  Future<void> save() {
    final prev = _saving ?? Future<void>.value();
    final next = prev.then((_) => _save());
    _saving = next;
    return next;
  }

  Future<void> _save() async {
    try {
      final f = await _file();
      await f.parent.create(recursive: true);
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode(toJson()));
      await tmp.rename(f.path);
    } catch (e) {
      debugPrint('[Local] settings not saved: $e');
    }
  }

  /// How a provider gets its credential: the stored API key, or (OpenAI
  /// in sign-in mode) the auto-refreshed access token. The compatible /
  /// local provider works without a key.
  CredentialSource credentialFor(AiProviderConfig c, SecretStore secrets,
      {OpenAiSignIn? signIn}) {
    if (c.kind == AiProviderKind.openai &&
        c.authMode == AiAuthMode.oauth &&
        signIn != null) {
      return signIn.accessToken;
    }
    return () => secrets.read(c.keyName);
  }

  /// Whether [c] can be used right now (enabled and has what it needs).
  Future<bool> usable(AiProviderConfig c, SecretStore secrets,
      {OpenAiSignIn? signIn}) async {
    if (!c.enabled || c.baseUrl.trim().isEmpty || c.model.trim().isEmpty) {
      return false;
    }
    if (c.kind == AiProviderKind.compatible) return true;
    if (c.kind == AiProviderKind.openai && c.authMode == AiAuthMode.oauth) {
      return (await signIn?.session()) != null;
    }
    final k = await secrets.read(c.keyName);
    return k != null && k.trim().isNotEmpty;
  }

  /// Why [buildRouter] gives no AI (null when it does): shown in the
  /// file's note and the progress bar, so "the AI never starts" has a
  /// reason on screen.
  Future<String?> aiOffReason(SecretStore secrets,
      {OpenAiSignIn? signIn}) async {
    if (!aiEnabled) return 'switched off in the AI settings';
    final enabled = providers.where((p) => p.enabled).toList();
    if (enabled.isEmpty) return 'no AI provider is enabled';
    for (final c in enabled) {
      if (await usable(c, secrets, signIn: signIn)) return null;
    }
    final why = <String>[
      for (final c in enabled)
        '${AiDefaults.label(c.kind)}: ${c.kind == AiProviderKind.openai && c.authMode == AiAuthMode.oauth ? 'not signed in' : (c.model.trim().isEmpty ? 'no model' : 'no API key')}'
    ];
    return why.join(', ');
  }

  /// The AI chain for recognition, or null: AI stays off until at least
  /// one provider is configured (and the master switch is on).
  Future<AiRouter?> buildRouter(SecretStore secrets,
      {OpenAiSignIn? signIn,
      AiClient Function(AiProviderConfig, CredentialSource)? make}) async {
    if (!aiEnabled) return null;
    final clients = <AiClient>[];
    for (final c in providers) {
      if (!await usable(c, secrets, signIn: signIn)) continue;
      final cred = credentialFor(c, secrets, signIn: signIn);
      clients.add(make?.call(c, cred) ?? HttpAiClient(c, cred));
    }
    return clients.isEmpty ? null : AiRouter(clients);
  }
}
