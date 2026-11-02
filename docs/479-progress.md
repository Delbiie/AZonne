# 4.7.9 progress (branch wip/479 from wip/478 0a73672, 4.7.8-pro+2023)
Goal: WINDOWS-ONLY controller (DualSense) + keyboard-arrow navigation fixes, plus the Windows resize hang. No APK; Android behaviour unchanged (guards: isDesktop / Platform.isWindows).
Report: can't scroll past a point; stick + D-pad don't work with carousels / UI; hover (focus) view doesn't align. Resize hangs the UI (audio continues).
## Steps
- [x] S0 branch wip/479 created
- [x] S1 root causes (nav: dead-end 60% scroll ping-pong + _firstVisible reset, same-Scrollable filter, hero<->top bar cycle, pinned header inset, lagging/unclipped ring, Pressable reveal fight)
- [x] S1b resize hang: Flutter 3.35 merges UI+platform threads by default (engine flutter_windows_engine.cc ui_task_runner = platform runner unless RunOnSeparateThread); OnWindowSizeChanged pumps PollOnce until a frame of the new size -> Dart runs inside WM_SIZE, re-entrant with window_manager (hidden title bar) -> freeze (flutter#176088/#173843/#175135). Fix: main.cpp RunOnSeparateThread (FQ_MERGED_THREADS=1 = old). HID checked: non-blocking (goroutines, overlapped I/O, poll = snapshot).
  Diagnostics: userdata\logs\window-native.log (runner, watchdog) + window-pad.log (Dart: window events, slow frames, stalls, HID). Env: FQ_NO_RAWHID=1, FQ_MERGED_THREADS=1, FQ_DIAG_VERBOSE=1, FQ_NO_DIAG_LOG=1. Tests test/pro479/resize_diag_test.dart. Runner changed -> PC rebuild with unchanged build.ps1.
- [ ] S2 nav fixes: PadNav, reveal, hero pager, ring, stick gate, smooth right stick
- [ ] S3 tests (sizes 800x500..3840x2160 zoom), full suite, screenshots
- [ ] S4 version 4.7.9-pro+2024, About notes; pack479.sh
