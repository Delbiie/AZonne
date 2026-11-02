// What ProDevice reports on desktop (Android asks ProDeviceBridge.kt).
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart';

import '../sources/pro_device.dart';
import '../sources/source_ranking.dart';
import 'desktop_settings.dart';

class DesktopDevice {
  /// libmpv (FFmpeg + D3D11VA/DXVA2 or VAAPI, software as fallback) decodes
  /// HEVC, AV1, VP9 and Dolby Vision profile 5 (via libplacebo) up to 4K.
  /// HDR counts as shown when HDR output is on (Windows HDR display).
  static DeviceCapabilities capabilities() {
    final hdr = DesktopSettings.instance.hdrOutputActive;
    return DeviceCapabilities(
      hevc: true,
      av1: true,
      vp9: true,
      dolbyVision: hdr,
      hdr10: hdr,
      hdr10Plus: hdr,
      hlg: hdr,
      maxHeight: 2160,
    );
  }

  /// Desktops are on Ethernet or Wi-Fi; metered connections are rare.
  static NetworkInfo network() => const NetworkInfo('ethernet');

  static Future<({int free, int total})> diskSpace(String path) async {
    try {
      if (Platform.isWindows) return _windowsDisk(path);
      final r = await Process.run('df', ['-B1', '--output=avail,size', path]);
      final lines = '${r.stdout}'.trim().split('\n');
      final parts = lines.last.trim().split(RegExp(r'\s+'));
      return (free: int.parse(parts[0]), total: int.parse(parts[1]));
    } catch (_) {
      return (free: -1, total: -1);
    }
  }

  static ({int free, int total}) _windowsDisk(String path) {
    var dir = Directory(path);
    while (!dir.existsSync() && dir.parent.path != dir.path) {
      dir = dir.parent;
    }
    return using((Arena a) {
      final free = a<Uint64>();
      final total = a<Uint64>();
      final ok = GetDiskFreeSpaceEx(
          dir.path.toNativeUtf16(allocator: a), free, total, nullptr);
      if (ok == 0) return (free: -1, total: -1);
      return (free: free.value, total: total.value);
    });
  }
}
