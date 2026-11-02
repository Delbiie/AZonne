# 4.7.8 progress (branch wip/478 from 0a2cc52, 4.7.7-pro+2022)
Goal: rock-solid DualSense (BT) input on Windows via raw HID; Android pad path check; dsdiag.exe; release 4.7.8-pro+2023.
Design: Go package native/fqtorrent/dspad (parsers + Windows HID via setupapi/hid.dll syscalls, overlapped reads, hot-plug manager),
exported from fqtorrent.dll as fqp_* (polled by Dart every 8 ms, non-blocking snapshot copy, latched short presses).
XInput (Xbox) + winmm (others) stay as fallback in the Dart isolate. build.ps1 unchanged (fqtorrent.dll already shipped).
## Steps
- [x] S0 branch wip/478 created
- [x] S1 Go dspad: parsers (USB 0x01, BT 0x01 simple, BT 0x31 + CRC, DS4 0x11) + tests
- [x] S2 Go Windows HID backend + manager (hot-plug, release on disconnect) + fqp_* exports + dsdiag.exe
- [x] S3 Dart: HID source, XInput/winmm fallback, accelerating repeat, tests
- [x] S4 focus traversal: dead ends (scroll + retry), lost focus after resize, dialogs
- [x] S5 Android: release on device removal, names dedupe, right stick fallback
- [x] S6 version 4.7.8-pro+2023, About notes, goldens; full tests
- [x] R release APK + Drive; pack478.sh

## S1/S2 notes
- dspad: parse.go, manager.go (+tests), hid_windows.go (setupapi/hid.dll, overlapped ReadFile 100 ms timeout, CancelIoEx on close), hid_other.go stub.
- lib/pad.go: fqp_start/poll/stop/log/inject exports. fqtorrent.dll rebuilt: sha256 d140d99b8b1fb8e6ff4947b055dc109d58960e42d8f65d6bdaae7ef47ae9a539 (rebuild changes it if Go changes again).
- dsdiag.exe built: /workspace/windows-build/dsdiag.exe (CGO_ENABLED=0 GOOS=windows, go build ./cmd/dsdiag).
- Fixed flaky fqtorrent TestResumeCacheAcrossRestart (waited for background re-verify).
- S3: lib/gamepad/pad_hid.dart (HidSlot/HidPadDecoder/HidPadSource/FfiHidPad), WindowsPadSource = HID + isolate (XInput, winmm fallback; winmm skips Sony when HID runs, off while XInput has a pad). press() ignored in background. Accelerating repeat 400 -> 120 ms -8 ms/step -> 50 ms. test/pro478/hid_pad_test.dart (14 tests, incl. host .so FFI).
- S4: PadDefaults.move(): dead end -> nearest list that can scroll that way moves 60 % and the move is retried once; focused item scrolled out of sight / lost focus (resize) -> start from the first visible item in the D-pad direction (revealed fully); a hidden focused item is let go. In-app mini player: Square/touchpad play-pause, R3 expands. test/pro478/focus_traversal_test.dart (6 tests: first focus, 30x20 grid both ways on screen, held repeat, resize, dialog capture + return, tall block dead end).
- S5: GamepadBridge.kt: skip "Motion Sensors"/"Touchpad" devices, dedupe by descriptor; per-device axis layout (LTRIGGER/BRAKE kl layout: stick Z/RZ; no Z: stick RX/RY; hid-playstation w/o kl "DualSense": stick RX/RY, triggers Z/RZ; generic HID: stick Z/RZ, triggers RX/RY); forwards hat (HAT_X/Y) and triggers (hysteresis .5/.3). pad_android.dart: per-button source set (key/hat/axis) so each acts once; any removal -> releaseAll. test/pro478/android_pad_test.dart (6 tests). Kotlin compiled only by the release APK build.
- S6: version 4.7.8-pro+2023, About "Fixes in 4.7.8"/"Korrekturen in 4.7.8" (l10n_src/pro_strings_de_478.txt), tv_settings goldens (only goldens changed). Full flutter test +2234 ~1016 all pass; analyze clean; CXX=c++ go test ./... ok (fqtorrent, dspad).
- R: APK /workspace/AZonne-4.7.8-pro.apk (= AZonne.apk) 31,063,143 B sha256 af8b67ad9f3e278bb98b0e44a65a7b49079e8488c18d3098fc15028044012c17, versionCode 2023 / 4.7.8-pro, cert SHA-256 6b818cd1…5961e21 verified. Drive https://drive.google.com/file/d/1Y4qrvZcMT_DqVNO-tAd5Ko_Ep_Oh6DO6/view (id 1Y4qrvZcMT_DqVNO-tAd5Ko_Ep_Oh6DO6). 4.7.7 APK -> /workspace/apk-archive/.
  fqtorrent.dll rebuilt 20,884,480 B sha256 a606badfa92c31778a09a0bb96bb5a708f711344979e5cf1df58a30a2437a778. /workspace/pack478.sh -> flixquest-src.zip 101,516,673 B sha256 2f3fc683877e115f8b4fac35d3b0ffb193ecfde0dbeaef595ca215a605193644 (2094 files, built from 2eb138c), parts src.part00-04 (4x20 MiB + 17,630,593 B), joined == zip. build.ps1 unchanged sha256 4f47b1b38a34e52997748865a60736d7753384b03c49ae269fda32febd8ef09c.
  dsdiag.exe /workspace/windows-build/dsdiag.exe 1,908,736 B sha256 febeee35aa761c02a4848f0d7312b590d76b322064c2da2a41cb422134ea5798 (CGO_ENABLED=0 GOOS=windows go build -trimpath -ldflags "-s -w" ./cmd/dsdiag).
