# 4.7.0 progress (branch wip/470 from wip/461 05c2e49, repo /workspace/flixquest-win)
Plan change (Winston): no separate 4.6.1 release; 4.7.0 then final testing -> 4.7.1 release.
- [x] S0 branch + notes/screenshots read (/workspace/screens/user470)
- [x] A1 details PC: right pane runs to the monitor edge (980 cap removed, pane-width MediaQuery), grid columns scale with width (wide: max(6,w/200) portrait / max(4,w/340) landscape), recs auto-load pages until the grid fills the screen (max 6 pages); text tabs capped at 1280 readable width
- [x] A2 PC tab bar: transparent at rest, frosted (blur 24 + page@0.62 + hairline) once scrolled, pinned, chips/tabs start at the pane gutter (aligned with grid)
- [x] A3 back button top-left: root cause of the black strip = PC details Row inside the art-wash Stack got loose constraints and centred the short start column vertically (~80px down). Fixed (Row stretch + Stack expand); Back now centre (28,28) like every AppBar back. Test pc_details_layout_test (5 designs x 1920/2560/3440)
- [x] A4 borderless: TitleBarStyle.hidden + custom title bar, F11/Esc fullscreen, "Start in fullscreen" (default ON)
  - lib/desktop/desktop_frame.dart: DesktopFrame wraps UiZoom in MaterialApp.builder (flixquest_main + audit harness). Windowed → 34 px bar (palette.page, drag/dbl-click maximise, fullscreen/min/max/close, red close hover) + content below with reduced MediaQuery size; fullscreen/compact → no bar. No Tooltip (bar is above the Navigator Overlay).
  - DesktopWindow: TitleBarStyle.hidden; maximized + title notifiers; compact switches to TitleBarStyle.normal and back; init reads prefs 'desktop_app_start_fullscreen' (default true) and goes full screen before show.
  - DesktopSettings.appStartFullscreen (key DesktopSettings.appStartFullscreenKey); Settings › PC › Window: "Start the app in full screen". DE strings in l10n_src/pro_strings_de_470.txt (added to pro_gen.py).
  - F11/Esc already handled in desktop_app._onKey. Player fullscreen only exits if it entered it.
  - test/pro470/pc_window_frame_test.dart. Audit: FQ_AUDIT_FRAME=1 renders PC shots windowed with the bar.
  - Note for tests: never call DesktopWindow methods with debugReady=true (platform channel never answers → hang).
- [x] A5 settings/menus full width (side nav / two columns)
  - lib/mobile/widgets/wide_sections.dart: WideSections (left category nav 248 px, click → ensureVisible, scroll-spy highlight, focusable items; groups split into 1/2/3 balanced columns by row weight: >=1040 → 2, >=2000 → 3). WideSections.isWide = width >= 1000.
  - Done: Settings (search pill header, filtered groups while searching), Settings › PC, About (ProAboutSection.groups()). Audit ids added: pc_settings, downloads (SyncScreen needs Firebase → not in audit).
  - Add-on manager: installed list left + side column (Your look, Your devices) on PC (key addons-wide). Downloads: 2-4 card columns on PC (downloads-wide). Account/sync: full width, poster grid 5-12 columns (~180 px each).
- [x] T torrent reliability (parent steering 02:49, BEFORE final testing F):
  1. no hard ~30 s timeout while engine reports progress (peers, bytes, first pieces); show peers/speed/% prebuffer; give up only on stall (0 peers & 0 bytes for ~25 s) → next candidate.
  2. pre-flight health probe (5-10 s, early end): peers/seeders + measured rate vs estimated bitrate (size/runtime, else by resolution); start only if rate >= 1.3×bitrate or prebuffer covers; else next candidate (parallel probes, capped).
  3. order: app-language best healthy → lower-quality app-language → English; none healthy → best anyway + "slow source" notice. Upgrade must pass the health check too.
  4. UI: "Checking source… X peers, Y MB/s" (EN/DE), health badge in sources list.
  5. tests: decision logic, no fail at 30 s with progress, ordering, upgrade gating; Go tests + rebuild libfqtorrent.so/fqtorrent.dll if engine API changes; new DLL in Windows zip.
- [x] A6 PC audit 1920/2560/3440: grids scale (pc_grid_columns/pc_columns), hover, wheel+row arrows, right-click context (commits 4cd00d2, 15a44dc, b9fb9a0)
- [x] B1 gamepad layer (mapping + tests), Windows DualSense BT via winmm FFI (no new build prereqs)
- [x] B2 Android KeyEvents through same layer
- [x] B3 focus everywhere + legend + hot-plug
- [x] SY add-on sync moved to bookmarks-v2.0/{uid}.proAddons (existing allowed per-user doc; mergeFields per add-on; gzip big manifests); tests (fake cloud = real doc layout, REST commit shape)
- [x] L content language always follows app language (request-time lang, lang-keyed caches, refetch on change, never show stored overview of other lang) + tests de<->en
- [x] T torrent reliability (no hard timeout, stall-only give-up, 5-10 s health pre-flight >=1.3x bitrate, slow-source fallback, badge)
- [x] S background speed test + bitrate-fit stream selection ('Limit quality to my connection')
- [x] I skip intro/outro hardening (layered segment sources, first-episode-of-season rule, 'Auto-skip intro' setting, credits/next)
- [x] P Windows PiP mini player outside the app (borderless always-on-top window 480x270 16:9 bottom-right of work area, resizable min 320x180 keeping aspect, drag anywhere, hover overlay play/pause/seek/volume/close/back, Ctrl+P + controller, Esc/double-click restore to exact previous state incl. fullscreen, same media_kit player, remember size/pos in portable userdata, monitor/DPI safe; Android swipe-down mini player kept + native PiP hook; tests)
- [x] F final testing (suite, analyze, golden audit, glitch hunt) -> 4.7.1 fixes
- [x] R release 4.7.1 (see 'Release 4.7.1' below)
## Notes
- L (done): ContentLanguage.app notifier set by SettingsProvider.appLanguage; LocalizedTexts LRU registry keyed lang|kind|id (filled from catalogue/search responses, TMDB-by-id resolve with dedupe); LocalizedItemText in hero/title sheet/New&Hot never shows a TMDB item's stored overview; FollowsContentLanguage mixin refetches Home (hero+rows), details (+more like this, round guard), seasons, episodes, person, collections, add-on meta, search, New&Hot on change; home widgets refresh on language change. Root cause of Winston's EN-UI/German-overview hero: stored/synced/cached item text was shown as-is and screens only read the language at open time.
- L tests: test/pro470/content_language_test.dart + language_switch_test.dart (Home + Details de->en and en->de, no stored text, registry no leak). Updated outdated expectations: pro461 stored-overview (now hidden for TMDB items), title_details remote-flag tests (Play never hidden since S2); fake TMDB details now return the fixture overview, so goldens are unchanged. Full suite 1851 pass / 490 skip, analyze clean. Evidence render: /workspace/screens/user470/home_hero_en_after_de_FIXED.png.

## Item R — card Play button never covers ratings/text  [x]
- Root cause: CardPlayButton sat at bottom-end of every card, exactly where RPDB posters draw IMDb/TMDB/RT and where 16:9 cards print the title.
- Fix (all designs; phone/tablet/PC share the card; TV cards have no Play overlay): posters -> top-end corner of the artwork (Netflix TOP 10 -> top-start, away from the badge); 16:9 cards -> top-start, and the badge/tag shifts right past the button (_PlaySlot inherited marker).
- Test: test/pro471/card_play_overlap_test.dart, 5 designs x badges x (tmdb / art-less add-on item) at narrowest widths (96 poster, 150 landscape): Play rect inside card, no overlap with RatingStrip or any text. Fails with old bottom-end and with a centred button.
- Goldens updated (addons browser, add-on catalogs, playlists). Full suite otherwise green.

### A6 (cont.) [x] hover / wheel / right-click
- Right-click (secondary tap) on any Pressable card/row and search entries opens the title sheet (same as long-press). test/pro470/right_click_test.dart
- Mouse wheel scrolls the page; horizontal rows had no mouse path (no drag, no arrows). New DesktopScrollBehavior (lib/desktop/row_scroll.dart) adds hover chevrons to every horizontal list >=90 px tall on PC only; pages 80% of viewport. test/pro470/row_arrows_test.dart
- Hover states: Pressable already highlights on hover (FocusableActionDetector). 
- A6 DONE. Suite 1910 green, analyze clean.

## Item TV — Live TV  [x]
- Root cause (Winston, Android, German UI: "doesn't work at all"): the Live TV backend was the DLHD/daddylive scraper behind FLIXQUEST_API_URL; that URL is empty in .env and remote config, so every request went to a host-less URI and failed -> empty list. The source itself is a piracy re-streamer, so it was not revived.
- Fix: removed the DLHD scraper (lib/services/daddylive_service.dart, tool/dlhd_live_smoke.dart, its test) and the disabled sports proxy (ethio_sports_service.dart). New lib/services/free_tv_service.dart: curated official free-to-air streams only (Das Erste, ZDF, 3sat, arte, phoenix, tagesschau24, ZDFneo, ZDFinfo, KiKA, ARD alpha, BR, hr, MDR, NDR, rbb, SR, SWR, WDR; English: DW, France 24, Al Jazeera, NHK World, Bloomberg EU) from the broadcasters' own CDNs, with fallback URLs; order is app language first, then English. Guide: public XMLTV (epgshare01 DE1, gzip, parsed in an isolate, 36 h window, 6 h cache), now/next on every channel card, schedule = one section per channel.
- Playback: each stream is probed (200 + #EXTM3U) and fails over to the next URL; plays via the normal LivePlayer, fullscreen. Errors give a clear message + retry: offline / timeout / geo-blocked ("only available in Germany") / invalid; a guide failure keeps the channels and shows "programme guide couldn't be loaded" + Refresh. EN/DE strings (tx + tv_events_count). Phone/tablet/PC (ChannelList) and TV (TvLiveScreen) both use it; existing focus/keyboard navigation unchanged.
- Shared types moved to lib/services/live_tv_service.dart (LiveTvFailure, friendlyLiveTvError, LiveTvService).
- Tests: test/pro470/free_tv_test.dart (XMLTV parsing/window/unescape, now/next + sections, language order, curated list sanity, failover, geo-block EN/DE, offline, non-playlist 200, gzip catalog + cache, guide down; widget EN/DE x classic/netflix: channels in language order, guide error + Refresh). Suite 1922 pass / 910 skip, analyze clean.
- Box check (US IP), docs/470-livetv-stream-check.txt: 200 + variant 200 for Das Erste, tagesschau24, KiKA, ARD alpha, BR, hr, NDR, SR, WDR, DW, France 24, Al Jazeera, NHK World, Bloomberg EU. ZDF/ZDFneo/ZDFinfo/3sat/phoenix/arte/MDR/rbb/SWR answer 403 = geo-block outside DE (official DE-only rights); expected to play from Germany. EPG 200 (4.3 MB gz).

## Item T — torrent reliability  [x]
- lib/sources/torrent_health.dart: TorrentStallTracker (give up only on 0 peers & 0 bytes ~25 s, or peers sending nothing 90 s; never when complete), TorrentHealthProbe (5-10 s, early end, rate = max(bytes delta, mean downSpeed) vs requiredKbps = size*8/runtime clamped to resolution estimate /4..x4, ratio 1.3), TorrentHealthBook (per candidate, 30 min).
- TorrentSession: no hard metadata timeout (optional cap only for tests); phases metadata → checking → buffering; start(probe, acceptSlow) throws TorrentUnhealthyException; uses package:clock (fakeable). torrent_runtime no longer passes stallSeconds+15.
- SmartPlaybackHost: unhealthy → next candidate in fallbackOrder (language first, lower quality, then English); max 4 checks, then best slow (highest ratio) plays with toast "Slow source…"; buffering view notice "Source too slow (x) – checking the next one"; torrents get a 180 s player startup timeout (the host owns stalls); upgrade torrent session also health-checked; resumes skip the probe for the first candidate.
- UI: "Checking source… X peers, Y MB/s" / "Quelle wird geprüft …"; SourceTile health badge (Fast/Slow · speed · peers).
- Bug: isBufferingReason missed German "Puffern" (regex now buffer|puffer).
- Engine API unchanged → no Go/lib rebuild.
- Tests: test/pro470/torrent_health_test.dart (15), smart_play_ui updated (golden torrent_buffering). Full suite 1937 pass / 910 skip; analyze clean.

## Item S — speed test + bitrate-fit selection  [x]
- lib/sources/speed_test.dart: 15 s download test after first frame (+3 s delay), 4 parallel streaming GETs, Cloudflare __down then Hetzner fsn1/OVH/Hetzner ash fallbacks, 1 s samples, first 2 s discarded, 20% trimmed mean (robustMbps)
- result {Mbit/s, time, network type, bytes, capped} stored in prefs (fq_speed_test_v1) and reused; re-run when older than the session or network type changes (1 min poll); never while a chooser/player is active (busy counter cancels a running test)
- mobile data: runs capped at 25 MB (setting 'Speed test on mobile data', default ON; OFF skips)
- selection: measured value seeds BitrateMeter.baselineKbps (until playback measures the link itself); fit headroom 1.3; language order kept (app language best-fitting first, then English); torrents still bounded by swarm estimate + T pre-flight; upgrade only to streams that fit the link
- no measurement: stored value, else previous behaviour
- Settings (Playback > When you press Play): 'Measured speed: X Mbit/s (time)' + Test now/again, 'Limit quality to my connection' (ON), EN/DE
- tests test/pro470/speed_test_test.dart (19): averaging, parallel/fallback/cap/cancel, service session/network/limit/mobile/busy, selection fits/doesn't fit, language first with cap, no-measurement fallback, upgrade, settings EN/DE; playback audit goldens updated

## Item I — skip intro / credits (series + movies)  [x]
- New lib/skip/skip_segments.dart: SkipKey (tv:ID:sXeY / movie:ID), validateSegments (duration-checked bounds: intro/recap in first half ≤5 min & ≤25 %, credits in second half ≤35 %, ≥4 s, clamp to duration, unknown duration → nothing), chapter names EN/DE (Intro/Opening/OP/Vorspann, Recap/Rückblick, Credits/Ending/ED/Outro/Abspann, Preview/Vorschau), movie end-credits estimate (last 4 %, 1–6 min, only shown as button, never auto).
- Sources layered per kind (first wins): TheIntroDB v3 → AniSkip v2 (anime TV; TMDB→MAL+episode via api.ani.zip; results with wrong episodeLength >20 s dropped) → stream chapters (desktop: mpv chapter-list) → learned (manual intro skips of the season) → movie credits estimate.
- Cache SharedPreferences fq_skip_cache_v1 (30 days with data, 1 day empty, 400 entries); network errors never cached, never throw. Seeks clamped to duration-500 ms, never to 0/garbage.
- Rule: first episode of a season the user watches (ep1 or wherever they start) plays the intro with Skip button; all other episodes of that season auto-skip (once — rewinding to watch it again does not re-skip). Movies never auto-skip intros.
- Settings (Play group → "Intro & credits"): 'Auto-skip intro' / 'Intro automatisch überspringen' (default ON; OFF = buttons only), 'Auto-skip credits' / 'Abspann automatisch überspringen' (default ON; OFF = no countdown/auto-advance, button "Next episode"). Local PlaybackPrefs — the app has no account settings sync (only add-ons/bookmarks/recently watched/wellness), so not synced.
- Android player: same resolver, auto-skip intro, credits countdown honours the setting. Android has no chapter API (better_player/ExoPlayer) → chapters desktop only. Desktop: focusable Skip button (Enter / A / Cross), "Intro skipped" toast, Skip credits → next episode or close movie.
- Audio fingerprint repeat-detection not feasible without PCM access → replaced by learning manual intro skips per season.
- Tests test/pro470/skip_intro_test.dart (26). Goldens updated: sources_settings, 5× playback audit EN. Full suite: 1976 pass / 910 skip, only the 6 expected golden diffs (updated). Analyze clean.

## Item P — Windows mini player outside the app  [x]
- lib/desktop/mini_window.dart: MiniPlacement (480x270 16:9, min 320x180, ≤ half work area, bottom-right of the window's monitor work area with 16 px margin, taskbar respected), MiniBoundsStore (SharedPreferences 'desktop_mini_bounds_v1' -> portable userdata on Windows), MiniWindowController (enter: leave fullscreen/unmaximize, snapshot, borderless + always-on-top + aspect 16:9 + min size; leave: save mini bounds, restore exact bounds then maximized/fullscreen), keepOnScreen on monitor/DPI changes (metrics observer, 500 ms debounce). NativeMiniWindowOps converts screen_retriever work areas (per-monitor scale) to window logical coords.
- screen_retriever ^0.2.0 is now a direct dependency (was transitive via window_manager; no new download, no build.ps1 change).
- Player: mini overlay pills (back to full app, close, ±seek, play/pause, seek bar, mute, volume), drag anywhere on the video (startDragging), hidden native title bar keeps left/right/bottom native resize; top edge + corners via DragToResizeArea (also added to the normal PC window frame when not maximized). Esc / double-click / P (Ctrl+P) toggle; same media_kit Player, no reopen. Close from mini restores the app window; up-next keeps the mini window for the next episode; any other player exit restores it.
- Android: in-app swipe-down mini player kept; native PiP already present (better_player autoPictureInPicture + PiP button, manifest supportsPictureInPicture) — no change.
- Controller mapping (R3 toggles mini) comes with item B.
- Tests: test/pro470/pc_mini_player_test.dart (12). Full suite 1994 pass / 910 skip, analyze clean.

## Item B — PS5 DualSense / controllers (Windows + Android)  [x]
- lib/gamepad/: pad_core (mapping, repeat 400/110 ms, handler stack, defaults: focus/select/back/info/menu/tabs/page/scroll), pad_windows (winmm joyGetPosEx in an isolate, 60 Hz, 2 s hot-plug rescan; DualSense/DS4/XInput layouts, hat diagonals, stick hysteresis), pad_android (KeyEvents + GamepadBridge.kt for devices + right stick), pad_overlay (focus ring in all designs, button legend, connect toast), pad_keyboard (on-screen keyboard EN/DE/symbols for login/search/add-ons), pad_tap (GestureDetector -> focusable with a pad), app_pad (Square=search, PS=home, Options=Mine, Create=Settings, L1/R1 main tabs).
- Windows input only while the window is focused; releases on blur.
- Desktop player: Cross/Square/Touchpad play-pause (Cross skips intro when shown), D-pad seek 5 s / volume, L2/R2 seek, Triangle/L1 language panel (D-pad picks), R1 next, L3 subtitles, R3 PC mini player, Options context menu, Circle closes.
- Android player: Cross/Square/Touchpad play-pause, D-pad L/R + L2/R2 seek 10 s, Triangle language, R3 PiP, Circle back.
- Tests: test/pro470/gamepad_test.dart (18). build.ps1 unchanged.

## Item F — final bug & glitch testing of 4.7.0  [x]
- Golden audit: 5 designs x EN/DE x phone/land/tablet/pc/pc1440/pcuw, all screens (900 shots): no overflow, no layout exceptions.
- DE text dump (FQ_AUDIT_TEXTS) — untranslated strings found and fixed (test/pro471/l10n_fixes_test.dart):
  1. source sort labels (Best match/Quality/Size/Bitrate/Seeders/Add-on), 2. source type chip "Direct" -> "Direkt",
  3. add-on browser "N playlists", 4. TMDB status (always English from TMDB: Released/Ended/Returning Series/...),
  5. spoken languages showed English names -> app-language names, 6. bundled design add-on names ("Netflix-style" -> "Netflix-Stil" etc.) on Add-ons / design picker / active look.
- Play button: every details screen (movie + series, all designs, EN+DE) shows Play/Abspielen (S1:E1).
- Gamepad: new D-pad probe in the audit (FQ_AUDIT_FOCUS=<file>): 40x down / 60x up per screen, reports nodes visited, reachable-but-unreached nodes below/above, focus off-screen. 900 combos: no traps, nothing unreachable.
  Bug found + fixed: the home hero carousel kept auto-turning while it had gamepad/remote focus; the focused card was swapped out and focus jumped to an earlier node, sometimes off-screen (seen on Apple design, phone landscape). HeroCarousel now pauses while focus is inside it and resumes when focus leaves (test: home_screen_test 'the hero holds still while it has gamepad focus').
- AltGr/German keyboard login (AltGr+Q types @, never quits): covered by test/pro461/altgr_shortcuts_test.dart, passes.
- Content language both ways, Live TV (free-to-air only), torrent pre-flight, speed-test stream pick, skip intro, mini player: test/pro470/* pass.
- Windows: no windows/ native changes since 4.6.0; Dart side analyzes clean (FFI joystick/mini player code included). Real compile happens on the PC.
- Not bugs: fixture genre/catalog names, add-on manifest config labels, auth exception texts (UI maps codes to tr()).
- Final: flutter test +2018 passed, ~910 skipped (audit goldens, run with FQ_AUDIT), 0 failed; flutter analyze: No issues found.

## Release 4.7.1-pro+2019  [x]
- a15902d: pubspec 4.7.1-pro+2019, proVersion 4.7.1-pro, About notes EN/DE (Live TV, content language, Play on every page, reliable torrents, speed test, skip intro/credits, controllers, PC window + mini player, big screens, add-on sync, card buttons, German keyboard/AltGr, Fixes in 4.7.1); DE in l10n_src/pro_strings_de_471.txt (893 keys, 0 missing); about_notes_test extended; tv_settings goldens (version line).
- Suite 2018 pass / 910 skip / 0 fail; analyze clean.
- 4.6.0 APK archived: /workspace/apk-archive/AZonne-4.6.0-pro.apk
- APK: /workspace/AZonne.apk = /workspace/AZonne-4.7.1-pro.apk, 30980211 bytes, sha256 319f930a165ef0a8d0a0743bb54dd6f493712b7e2fff6e811861df9c080ff979; versionCode 2019 / 4.7.1-pro, arm64 only; signer cert sha256 6b818cd1238dd446eeb5eeeb8f4581da9ab2c8afc8c9b23b333bf59115961e21 (matches). Symbols /workspace/flixquestpro-symbols.
- Windows: /workspace/pack471.sh -> /workspace/windows-build/flixquest-src.zip (2005 files incl. .env + fqtorrent.dll sha256 0e762d78…873f), zip sha256 b0e8f0c7a0a712f1485a144759f70e65addc41b102d451894c903741624a555f; parts/src.part00..04 (4x20 MB + 17218686 B), cat of parts verified = zip.
- build.ps1 unchanged vs 4.6.x (sha256 4f47b1b3…f09c); no windows/ or native/ changes since 4.6.0; new pub deps clock + screen_retriever were already transitive; gamepad uses system winmm.dll -> no new prerequisites.
