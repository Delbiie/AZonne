// Settings that only exist on the PC version.
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum HdrMode { auto, on, off }

enum ExternalPlayer { none, mpv, vlc, custom }

class DesktopSettings extends ChangeNotifier {
  DesktopSettings._();
  static final DesktopSettings instance = DesktopSettings._();

  static const _p = 'desktop_';

  /// Read by the window before the settings load (no flash of a window).
  // 4.8.1: new key, default off (the old one defaulted to on and every start
  // went through full screen, see native_window.dart).
  static const appStartFullscreenKey = 'desktop_app_start_fullscreen_v2';
  SharedPreferences? _prefs;

  // ---- video / HDR
  HdrMode hdrMode = HdrMode.auto;

  /// What Windows reports for the window's display (DXGI colour space).
  bool displayHdr = false;

  /// libmpv tone mapping for HDR on an SDR screen.
  String toneMapping = 'auto';

  /// Measures each scene's brightness for better tone mapping.
  bool hdrPeakDetect = true;

  /// Hardware decoding (d3d11va on Windows); off = software.
  bool hardwareDecoding = true;

  bool get hdrOutputActive =>
      hdrMode == HdrMode.on || (hdrMode == HdrMode.auto && displayHdr);

  // ---- player
  /// Playback opens in full screen (as on the phone); Esc leaves it.
  bool playerStartFullscreen = true;

  /// Player volume 0-100, kept between sessions.
  double volume = 100;

  /// HDR video moves to the HDR window by itself when HDR output is on.
  bool hdrWindowAuto = true;

  /// Seconds of the J/L keys and the skip buttons.
  int seekSeconds = 10;

  // ---- window / system
  /// 4.7.0: the app window opens borderless full screen (F11 / Esc leave).
  bool appStartFullscreen = false;
  bool closeToTray = false;
  bool showTrayIcon = true;
  bool miniPlayerOnTop = true;
  bool pauseOnMinimize = false;
  bool discordPresence = false;
  String discordClientId = '';

  /// Interface size on the PC: 0 sizes it to the window (larger on big
  /// screens), otherwise a fixed factor (1.0 = 100 %).
  double uiScale = 0;

  // ---- files
  ExternalPlayer externalPlayer = ExternalPlayer.none;
  String externalPlayerPath = '';
  String downloadFolder = '';
  bool magnetHandler = false;

  // ---- updates (off unless a URL is set and the check is enabled)
  bool updateCheck = false;
  String updateUrl = '';

  Future<void> load([SharedPreferences? prefs]) async {
    final p = _prefs = prefs ?? await SharedPreferences.getInstance();
    hdrMode = HdrMode.values.asNameMap()[p.getString('${_p}hdr_mode')] ??
        HdrMode.auto;
    toneMapping = p.getString('${_p}tone_mapping') ?? 'auto';
    hdrPeakDetect = p.getBool('${_p}hdr_peak') ?? true;
    hardwareDecoding = p.getBool('${_p}hwdec') ?? true;
    playerStartFullscreen = p.getBool('${_p}start_fullscreen') ?? true;
    volume = (p.getDouble('${_p}volume') ?? 100).clamp(0, 100).toDouble();
    hdrWindowAuto = p.getBool('${_p}hdr_window_auto') ?? true;
    seekSeconds = p.getInt('${_p}seek_seconds') ?? 10;
    appStartFullscreen = p.getBool(appStartFullscreenKey) ?? false;
    closeToTray = p.getBool('${_p}close_to_tray') ?? false;
    showTrayIcon = p.getBool('${_p}tray_icon') ?? true;
    miniPlayerOnTop = p.getBool('${_p}mini_on_top') ?? true;
    pauseOnMinimize = p.getBool('${_p}pause_on_minimize') ?? false;
    discordPresence = p.getBool('${_p}discord') ?? false;
    discordClientId = p.getString('${_p}discord_client_id') ?? '';
    uiScale = (p.getDouble('${_p}ui_scale') ?? 0).clamp(0, 2).toDouble();
    externalPlayer =
        ExternalPlayer.values.asNameMap()[p.getString('${_p}ext_player')] ??
            ExternalPlayer.none;
    externalPlayerPath = p.getString('${_p}ext_player_path') ?? '';
    downloadFolder = p.getString('${_p}download_folder') ?? '';
    magnetHandler = p.getBool('${_p}magnet_handler') ?? false;
    updateCheck = p.getBool('${_p}update_check') ?? false;
    updateUrl = p.getString('${_p}update_url') ?? '';
    notifyListeners();
  }

  Future<void> update(void Function(DesktopSettings s) change) async {
    change(this);
    notifyListeners();
    final p = _prefs ??= await SharedPreferences.getInstance();
    await Future.wait([
      p.setString('${_p}hdr_mode', hdrMode.name),
      p.setString('${_p}tone_mapping', toneMapping),
      p.setBool('${_p}hdr_peak', hdrPeakDetect),
      p.setBool('${_p}hwdec', hardwareDecoding),
      p.setBool('${_p}start_fullscreen', playerStartFullscreen),
      p.setDouble('${_p}volume', volume),
      p.setBool('${_p}hdr_window_auto', hdrWindowAuto),
      p.setInt('${_p}seek_seconds', seekSeconds),
      p.setBool(appStartFullscreenKey, appStartFullscreen),
      p.setBool('${_p}close_to_tray', closeToTray),
      p.setBool('${_p}tray_icon', showTrayIcon),
      p.setBool('${_p}mini_on_top', miniPlayerOnTop),
      p.setBool('${_p}pause_on_minimize', pauseOnMinimize),
      p.setBool('${_p}discord', discordPresence),
      p.setString('${_p}discord_client_id', discordClientId),
      p.setDouble('${_p}ui_scale', uiScale),
      p.setString('${_p}ext_player', externalPlayer.name),
      p.setString('${_p}ext_player_path', externalPlayerPath),
      p.setString('${_p}download_folder', downloadFolder),
      p.setBool('${_p}magnet_handler', magnetHandler),
      p.setBool('${_p}update_check', updateCheck),
      p.setString('${_p}update_url', updateUrl),
    ]);
  }

  /// Only the volume (no listeners: the player sets it often).
  Future<void> saveVolume(double v) async {
    volume = v.clamp(0, 100).toDouble();
    final p = _prefs ??= await SharedPreferences.getInstance();
    await p.setDouble('${_p}volume', volume);
  }

  /// Windows' HDR switch changed (window moved to another screen, toggled).
  void setDisplayHdr(bool value) {
    if (displayHdr == value) return;
    displayHdr = value;
    notifyListeners();
  }

  @visibleForTesting
  void resetForTest() {
    hdrMode = HdrMode.auto;
    displayHdr = false;
    toneMapping = 'auto';
    hdrPeakDetect = true;
    hardwareDecoding = true;
    playerStartFullscreen = true;
    volume = 100;
    hdrWindowAuto = true;
    seekSeconds = 10;
    appStartFullscreen = false;
    closeToTray = false;
    showTrayIcon = true;
    miniPlayerOnTop = true;
    pauseOnMinimize = false;
    discordPresence = false;
    discordClientId = '';
    uiScale = 0;
    externalPlayer = ExternalPlayer.none;
    externalPlayerPath = '';
    downloadFolder = '';
    magnetHandler = false;
    updateCheck = false;
    updateUrl = '';
  }
}
