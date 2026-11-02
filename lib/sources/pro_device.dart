import 'package:flutter/services.dart';

import '../desktop/desktop_device.dart';
import '../desktop/platform.dart';

import 'source_ranking.dart';

class NetworkInfo {
  const NetworkInfo(this.type, {this.metered = false});
  static const unknown = NetworkInfo('unknown');

  /// wifi, ethernet, cellular, other, none, unknown.
  final String type;
  final bool metered;

  bool get isWifiLike => type == 'wifi' || type == 'ethernet';

  /// Mobile data, or a metered hotspot.
  bool get isMobileData => type == 'cellular' || (metered && !isWifiLike);
}

/// The Android side of the source picker (ProDeviceBridge.kt).
class ProDevice {
  ProDevice._();
  static final ProDevice instance = ProDevice._();

  static const _channel = MethodChannel('dev.winston.flixquestpro/device');

  /// Tests set these instead of a platform.
  static NetworkInfo? debugNetwork;
  static DeviceCapabilities? debugCapabilities;

  DeviceCapabilities? _caps;

  /// Tests set this (free, total bytes).
  static ({int free, int total})? debugDisk;

  /// Free and total bytes on the volume of [path]; -1 when unknown.
  Future<({int free, int total})> diskSpace(String path) async {
    final d = debugDisk;
    if (d != null) return d;
    if (isDesktop) return DesktopDevice.diskSpace(path);
    try {
      final m = await _channel.invokeMapMethod<String, Object?>(
          'freeSpace', <String, Object?>{'path': path});
      return (
        free: (m?['free'] as num?)?.toInt() ?? -1,
        total: (m?['total'] as num?)?.toInt() ?? -1,
      );
    } catch (_) {
      return (free: -1, total: -1);
    }
  }

  Future<NetworkInfo> network() async {
    final d = debugNetwork;
    if (d != null) return d;
    if (isDesktop) return DesktopDevice.network();
    try {
      final m = await _channel.invokeMapMethod<String, Object?>('network');
      if (m == null) return NetworkInfo.unknown;
      return NetworkInfo(m['type'] as String? ?? 'unknown',
          metered: m['metered'] == true);
    } catch (_) {
      return NetworkInfo.unknown;
    }
  }

  Future<DeviceCapabilities> capabilities() async {
    final d = debugCapabilities;
    if (d != null) return d;
    // Not cached: HDR follows the display the window is on.
    if (isDesktop) return DesktopDevice.capabilities();
    final cached = _caps;
    if (cached != null) return cached;
    try {
      final m =
          await _channel.invokeMapMethod<Object?, Object?>('videoCapabilities');
      return _caps = m == null
          ? DeviceCapabilities.unknown
          : DeviceCapabilities.fromMap(m);
    } catch (_) {
      return DeviceCapabilities.unknown;
    }
  }
}
