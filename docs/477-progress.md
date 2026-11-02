# 4.7.7 progress (branch wip/477 from 326743d)
Goal: Windows app responsive/glitch-free at any size/state (user report: resizing fumbles UI).
## Steps
- [x] S0 branch created
- [x] S1 sweep harness test/pro477 (20 sizes, DPR 1/1.25/1.5/2, fullscreen toggles, mid-test resize)
  Root causes: (1) UiZoom auto factor followed window width -> dragging zoomed instead of reflowing + image re-decode per pixel;
  (2) UiZoom + DesktopFrame swapped the widget tree (f==1, F11, mini player, ready) -> whole app remounted, state lost;
  (3) desktop windows <1000 px fell to tablet layouts, hero sized by width only -> hero filled short windows;
  (4) 4K@100% tiny (cap 1.35); (5) minSize 960x600 blocked quarter snap; (6) runner Show() SW_SHOWNORMAL flash/unmaximize, maximized never remembered, off-screen bounds.
- [x] S2 structural fixes: UiZoom display-based + stable tree; DesktopFrame stable tree; minSize 800x500; remember maximized; offscreen bounds; runner show fallback; wide breakpoint 700 on PC; hero <=60% of window height; zoom setting shows custom value
- [x] S3 billboard hero fits short/narrow windows (buttons 380 min width, compact logo/text); tests: ui_zoom (monitor-based, tree stable), frame state kept on F11/mini
- [x] S4 input/player: German "/" (Shift+7) + numpad / open search (key_mods character-aware); player speed < > by typed char (DE "<>" key);
  player resize-edge wrapper stable (mini toggle no longer rebuilds Video/focus); double-click window 300 ms (kDoubleTapTimeout);
  in-app mini player glued to corner during window resize (was gliding 220 ms behind). Tests: altgr_shortcuts (DE /), pro477/mini_resize_test.
  Checked OK (no change): Shift+wheel horizontal rows (Flutter native), RowArrows, dialogs scroll (help dialog in SingleChildScrollView), cursor auto-hide 3 s, AltGr guarded in player.
- [x] S5 version 4.7.7-pro+2022, About notes "Fixes in 4.7.7" EN/DE (l10n_src/pro_strings_de_477.txt), tv_settings goldens. Before: full flutter test +2208 ~1016 all pass; FQ_SWEEP_ALL 200 pass; go test ok (CXX=c++).
- [x] R release: full flutter test after S5 +2208 ~1016 all pass; analyze clean. APK 4.7.7-pro (versionCode 2022) sha256 c8c7d6a8acd7ffc0d4ce5966f65013fb8fd4319c7fd225ca3c4df6803f343210, cert 6b818cd1…5961e21 OK;
  Drive https://drive.google.com/file/d/1RZXjLVlqvk53fbVWXvO2-33HZVza5l4h/view (id 1RZXjLVlqvk53fbVWXvO2-33HZVza5l4h). 4.7.6 APK -> /workspace/apk-archive/.
  Windows source pack: /workspace/pack477.sh (fqtorrent.dll unchanged 0b725e42…, build.ps1 unchanged 4f47b1b3…). Not built on the PC (Winston builds).
