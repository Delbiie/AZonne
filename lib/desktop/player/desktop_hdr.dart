// HDR on the PC.
//  - Is Windows' "Use HDR" on for a display? DXGI (IDXGIOutput6::GetDesc1)
//    reports the colour space of each output; PQ/BT.2020 means HDR is on.
//  - libmpv options for the two ways of showing video:
//    * in the app (Flutter texture, 8-bit SDR): HDR video is tone-mapped
//      by libmpv (bt.2390, scene peak detection) so it looks right on SDR;
//    * the HDR window: libmpv's own gpu-next/d3d11 output in a borderless
//      full-screen window with target-colorspace-hint, so Windows gets a
//      10-bit HDR10 swap chain (real HDR passthrough).
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

import '../desktop_settings.dart';

/// libmpv properties for playback inside the app window.
Map<String, String> inAppVideoOptions(DesktopSettings s) => <String, String>{
      'hwdec': s.hardwareDecoding ? 'auto-safe' : 'no',
      // HDR (PQ/HLG) content on the SDR Flutter surface: tone-map.
      'tone-mapping': s.toneMapping == 'auto' ? 'bt.2390' : s.toneMapping,
      'hdr-compute-peak': s.hdrPeakDetect ? 'yes' : 'no',
      'target-trc': 'srgb',
      'target-prim': 'bt.709',
      // Better scaling than media_kit's phone defaults on a big screen.
      'scale': 'ewa_lanczossharp',
      'cscale': 'ewa_lanczossharp',
      'dscale': 'mitchell',
      'dither': 'fruit',
      'correct-downscaling': 'yes',
      'linear-downscaling': 'yes',
      'sigmoid-upscaling': 'yes',
      'deband': 'yes',
    };

/// libmpv properties for the HDR window (gpu-next with its own window).
Map<String, String> hdrWindowOptions(DesktopSettings s, {String? inputConf}) =>
    <String, String>{
      'gpu-api': Platform.isWindows ? 'd3d11' : 'auto',
      'gpu-context': Platform.isWindows ? 'd3d11' : 'auto',
      'hwdec': s.hardwareDecoding ? 'auto-safe' : 'no',
      'target-colorspace-hint': 'yes',
      if (Platform.isWindows) 'd3d11-output-format': 'rgb10_a2',
      if (Platform.isWindows) 'd3d11-output-csp': 'auto',
      'hdr-compute-peak': s.hdrPeakDetect ? 'yes' : 'no',
      'tone-mapping': s.toneMapping == 'auto' ? 'auto' : s.toneMapping,
      'fullscreen': 'yes',
      'force-window': 'yes',
      'border': 'no',
      'keep-open': 'yes',
      'input-default-bindings': 'yes',
      'input-vo-keyboard': 'yes',
      'osd-level': '1',
      'osd-bar': 'yes',
      'osc': 'yes',
      'title': 'AZonne · HDR',
      if (inputConf != null) 'input-conf': inputConf,
    };

/// The key bindings of the HDR window: the app's shortcuts, and closing
/// returns to the app instead of quitting libmpv.
const String hdrInputConf = '''
ESC set user-data/fq/exit 1
q set user-data/fq/exit 1
CLOSE_WIN set user-data/fq/exit 1
f cycle fullscreen
MBTN_LEFT_DBL cycle fullscreen
SPACE cycle pause
k cycle pause
MBTN_LEFT cycle pause
j seek -10
l seek 10
LEFT seek -5
RIGHT seek 5
UP add volume 5
DOWN add volume -5
WHEEL_UP add volume 5
WHEEL_DOWN add volume -5
m cycle mute
c cycle sub
a cycle audio
n set user-data/fq/next 1
''';

/// Whether HDR video should go to the HDR window: HDR output wanted
/// (on, or auto with Windows HDR on) and the video is PQ or HLG.
bool wantsHdrWindow(DesktopSettings s, {required String? gamma}) {
  if (!s.hdrOutputActive) return false;
  final g = (gamma ?? '').toLowerCase();
  return g == 'pq' || g == 'hlg';
}

// ---- DXGI ------------------------------------------------------------------

/// True when any display Windows drives has HDR switched on (PQ BT.2020
/// colour space). False on failure and off Windows.
bool windowsHdrEnabled() {
  if (!Platform.isWindows) return false;
  try {
    return _dxgiAnyHdr();
  } catch (e) {
    debugPrint('[hdr] DXGI query failed: $e');
    return false;
  }
}

typedef _CreateFactoryC = Int32 Function(
    Pointer<_Guid>, Pointer<Pointer<IntPtr>>);
typedef _CreateFactoryD = int Function(
    Pointer<_Guid>, Pointer<Pointer<IntPtr>>);
typedef _EnumC = Int32 Function(
    Pointer<IntPtr>, Uint32, Pointer<Pointer<IntPtr>>);
typedef _EnumD = int Function(Pointer<IntPtr>, int, Pointer<Pointer<IntPtr>>);
typedef _QiC = Int32 Function(
    Pointer<IntPtr>, Pointer<_Guid>, Pointer<Pointer<IntPtr>>);
typedef _QiD = int Function(
    Pointer<IntPtr>, Pointer<_Guid>, Pointer<Pointer<IntPtr>>);
typedef _ReleaseC = Uint32 Function(Pointer<IntPtr>);
typedef _ReleaseD = int Function(Pointer<IntPtr>);
typedef _Desc1C = Int32 Function(Pointer<IntPtr>, Pointer<Uint8>);
typedef _Desc1D = int Function(Pointer<IntPtr>, Pointer<Uint8>);

final class _Guid extends Struct {
  @Uint32()
  external int a;
  @Uint16()
  external int b;
  @Uint16()
  external int c;
  @Array(8)
  external Array<Uint8> d;
}

Pointer<_Guid> _guid(Arena arena, int a, int b, int c, List<int> d) {
  final g = arena<_Guid>();
  g.ref
    ..a = a
    ..b = b
    ..c = c;
  for (var i = 0; i < 8; i++) {
    g.ref.d[i] = d[i];
  }
  return g;
}

Pointer<NativeFunction<T>> _slot<T extends Function>(
  Pointer<IntPtr> obj,
  int index,
) {
  final vtable = Pointer<Pointer<IntPtr>>.fromAddress(obj.address).value;
  return Pointer<NativeFunction<T>>.fromAddress((vtable + index).value);
}

void _release(Pointer<IntPtr> obj) =>
    _slot<_ReleaseC>(obj, 2).asFunction<_ReleaseD>()(obj);

/// DXGI_COLOR_SPACE_RGB_FULL_G2084_NONE_P2020.
const int _csHdr10 = 12;

bool _dxgiAnyHdr() => using((Arena a) {
      final dxgi = DynamicLibrary.open('dxgi.dll');
      final create = dxgi.lookupFunction<_CreateFactoryC, _CreateFactoryD>(
        'CreateDXGIFactory1',
      );
      // IID_IDXGIFactory1 {770aae78-f26f-4dba-a829-253c83d1b387}
      final iidFactory1 = _guid(a, 0x770aae78, 0xf26f, 0x4dba, [
        0xa8,
        0x29,
        0x25,
        0x3c,
        0x83,
        0xd1,
        0xb3,
        0x87,
      ]);
      // IID_IDXGIOutput6 {068346e8-aaec-4b84-add7-137f513f77a1}
      final iidOutput6 = _guid(a, 0x068346e8, 0xaaec, 0x4b84, [
        0xad,
        0xd7,
        0x13,
        0x7f,
        0x51,
        0x3f,
        0x77,
        0xa1,
      ]);
      final pf = a<Pointer<IntPtr>>();
      if (create(iidFactory1, pf) != 0) return false;
      final factory = pf.value;
      var hdr = false;
      try {
        final enumAdapters1 = _slot<_EnumC>(factory, 12).asFunction<_EnumD>();
        for (var i = 0; i < 16 && !hdr; i++) {
          final pa = a<Pointer<IntPtr>>();
          if (enumAdapters1(factory, i, pa) != 0) break;
          final adapter = pa.value;
          try {
            final enumOutputs = _slot<_EnumC>(adapter, 7).asFunction<_EnumD>();
            for (var j = 0; j < 16 && !hdr; j++) {
              final po = a<Pointer<IntPtr>>();
              if (enumOutputs(adapter, j, po) != 0) break;
              final output = po.value;
              try {
                final qi = _slot<_QiC>(output, 0).asFunction<_QiD>();
                final p6 = a<Pointer<IntPtr>>();
                if (qi(output, iidOutput6, p6) == 0) {
                  final o6 = p6.value;
                  try {
                    // DXGI_OUTPUT_DESC1 is 152 bytes; ColorSpace at 100.
                    final desc = a<Uint8>(160);
                    final getDesc1 =
                        _slot<_Desc1C>(o6, 27).asFunction<_Desc1D>();
                    if (getDesc1(o6, desc) == 0) {
                      final cs = (desc + 100).cast<Uint32>().value;
                      if (cs == _csHdr10) hdr = true;
                    }
                  } finally {
                    _release(o6);
                  }
                }
              } finally {
                _release(output);
              }
            }
          } finally {
            _release(adapter);
          }
        }
      } finally {
        _release(factory);
      }
      return hdr;
    });
