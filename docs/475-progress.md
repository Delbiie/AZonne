# 4.7.5 progress (branch wip/475 from wip/470 3f2586c = 4.7.1-pro+2019, repo /workspace/flixquest-win)
Mirror: /workspace/475-progress.md. Commit after every step. Toolchain: . /workspace/tools/env.sh; Go needs CXX=c++ (build.sh does it).
- [x] S0 branch created, docs/470-progress.md read
- [x] X explore. German-miss root causes: (a) Torrentio queried unconfigured (no language=german),
      (b) fewSeeders demotion (<3 claimed) outranks language, (c) parser misses lowercase [ger eng] etc,
      (d) engine downloads payload on metadata with no fileIdx validation, (e) movie runtime hardcoded 100 min.
- [x] L1 language detection + flags in picker (verified all sub-items done)
      - [x] parser: lower-case code lists [ger eng]/(ger,eng)/de, en; german.dl; Englisch/Spanisch/..; VOSTFR not French audio; Multi-Sub not multi audio
      - [x] Torrentio language=<app lang> injected (lib/addons/addon_language.dart; streams(preferLanguage) at 3 call sites)
      - [x] ranking: app-language torrents demoted only at 0 claimed seeders (live pre-flight decides)
      - [x] test/pro475/language_detection_test.dart (22)
      - [x] flag SVG assets + flag widget in SourceTile, all designs, neutral marker, EN/DE tooltips
      - [x] audio-track evidence once known (AudioEvidence: bt:<hash>:<idx> -> real tracks from player; drives ranking, upgrade rule, picker flags; persisted, cap 500)
- [x] T2 pre-flight + prebuffer + upgrade
      - [x] engine hold/select + per-torrent target (Go, TestHoldThenSelect)
      - [x] Dart TorrentEngine.select / TorrentStatus hold,usefulBytes,pieceLength
      - [x] lib/torrent/prebuffer.dart RateMeter(median) + planPrebuffer + simulatePlayback (tests)
      - [x] TorrentSession pre-flight flow (hold -> failsafe -> select -> probe -> plan -> buffer), legacy fallback; TorrentRejected/SlowStart exceptions; predictsStall monitor (test/pro475/session_preflight_test.dart, sim_engine.dart)
      - [x] host wiring (TorrentPreflight from runtime/height/S-E(requestId)/startAt; rejected -> next; slow start -> fast start w/ lighter same-language fallback, pending A upgraded via planned UpgradeGate; A paused while B lowBuffer (engine /api/pause); no fallback -> accept slow)
      - [x] upgrade language rule (same audio; EN -> app language only); movie runtime plumbed (title_details -> MovieStreamMetadata)
      - [x] prewarm adds with hold:true
      - [x] host widget tests test/pro475/host_fast_start_test.dart (reject, fast start + switch, EN->DE allowed, DE->EN never, pause while short; MultiSim); Go TestPauseResume
      - [x] progress UI %/ETA/peers/speed EN/DE (buffering_view_test, 4 tests)
- [x] F3 video-file failsafe: lib/torrent/video_file_failsafe.dart + test/pro475/failsafe_test.dart (done); wired in session
- [x] RT real torrent tests (Go engine on box, fake local add-on): test/pro475/real_torrent_test.dart, FQT_RT=1 (local) / FQT_LIVE=1 (internet); 6/6 pass (Oct 25 06:44 CET, 3:54 min)
  - ramp (0 B/s 20 s -> 60/150/320 KB/s): ready after 61 s, no skip, findingPeers -> gainingSpeed, h264+aac[ger] decodes
  - dead swarm: "No peers" stall after 60 s, not before
  - failsafe (sample mkv + rar + Setup.exe): rejected, 0 payload requests to the web seed
  - season pack S01E02 with wrong fileIdx: E02 picked, hint overruled, bytes SHA-1 match
  - fast start + upgrade: 1080p SlowStart (584 s ETA) -> 720p plays -> pickUpgrade = 1080p, UpgradeGate ready at 60 s, range + decode at position OK
  - live webtorrent.io Sintel / BBB / ToS via .torrent + HTTPS web seed: ready in 9-10 s, right file, 206 ranges, ffprobe + 5 s decode at 40 % seek; Sintel "GERMAN.DL" claim ranked first, then audio evidence {en} drops de
  - fixes found: warm-up stage said "Finding peers" while web-seed data flowed (now gainingSpeed once bytes arrive); failsafe check list showed "ok" for archive/sample when an .exe rejected the torrent (all files now checked)
  - Go live test renamed TestLiveSintel (it was Sintel's hash), defaults to the .torrent; passes in 7.3 s
  - limitation: box blocks UDP/raw TCP -> no DHT/peer-wire swarm testable here; real torrents ran over the web seed only
- [x] G glitch pass (25 Oct)
  - golden audit 5 designs x EN/DE x phone/land/tablet/pc/pc1440/pcuw: 1000 screens, 0 overflow/exception, focus.tsv 0 off-screen
    (new: buffering warm-up + prebuffer screens, multi-language source row; flags render as SVG)
  - fixed (with tests in test/pro475/host_fast_start_test.dart, each fails without the fix):
    1 fast start onto a direct/built-in stream never upgraded to the pending best torrent, and A could stay paused
    2 the search-based upgrade (_maybeStartUpgrade) cancelled the pending same-language upgrade
    3 prewarmed next torrents lingered 2 min after leaving the warm-up (SourcePrebuffer.release -> runtime.dropPrewarm)
    4 desktop: a failed upgrade switch left the player dead (now reopens the previous URL at the position, same audio);
      after a successful switch HDR window/external player/copy link used the stale closed URL (currentQuality)
    5 lighter source B failing closed the best torrent A via the upgrader's abandon (host now owns A)
    6 Continue Watching: host prebuffered from 0 (startAt now passed from movie/tv loaders + add-on entry points,
      focus offset at the resume spot); add-on player fallback ignored launch.resumeAt
  - checked ok: fqtorrent.dll exports fqt_start/stop/free match FFI, HTTP endpoints match; warm-up/failsafe covered by
    warmup/failsafe/real_torrent tests; picker focus; cancel during warm-up leaves no sessions/timers
  - full suite 2116 pass / 1016 skip / 0 fail; flutter analyze clean
- [x] R release 4.7.5-pro+2020 (25 Oct)
  - About notes EN/DE: Languages at a glance, Patience with torrents, Playback without buffering, Fast start, Only real video files, Fixes in 4.7.5
  - 4.7.1 APK archived to /workspace/apk-archive/; APK /workspace/AZonne.apk = AZonne-4.7.5-pro.apk, 31051519 B,
    sha256 79c6049d8c27393cea79143e5915aa204c9a4155090b47e41051b71671bb2e1e, versionCode 2020, cert 6b818cd1…5961e21 (apksigner)
  - libfqtorrent.so in APK is the jniLibs d32a2642…7870 (21279224 B) after Gradle strip-debug: 21279216 B, byte-identical to
    llvm-strip --strip-debug of the source, same build id 80f1aab4…
  - Windows: /workspace/pack475.sh (checks DLL hash, verifies joined parts); zip sha256 8bb46c06e559dcdfcbd8532ad7a6f5533d11a2e0e058c97ea1b0ae941982959c
    (2070 files), parts src.part00..src.part04; DLL 27ccfb88…39ee9e 20812800 B; build.ps1 unchanged since 4.7.1 (sha256 4f47b1b3…), no new prerequisites

## W – warm-up grace (Winston feedback on 4.7.1, 25 Oct)
- [x] warm-up phase before any speed verdict: lib/torrent/warmup.dart WarmupRules (warmup 35 s, judgeWindow 25 s,
      fastPassAfter 5 s at >=1.3x, noPeerTimeout 60 s, maxJudge 120 s, clearlySlow <0.75x, rising x1.15 / peers +2 or +20 %)
- [x] SpeedJudge: median of interval rates over the window (bytes + engine speed), keeps waiting while rate/peers rise;
      used by session phase 2 (preflight) and the legacy TorrentHealthProbe; early fast start still allowed (best keeps downloading)
- [x] 0 peers -> stall "No peers found in 60 s" (not earlier); stall tracker 60 s; UpgradeGate stall/metadata 90 s
- [x] UI "Finding peers… / Gaining speed… {peers}, {speed}, {s}" EN/DE (TorrentProgress.warmup/waited)
- [x] host prewarms the next 2 torrent candidates (metadata only, hold) while warming; first one never abandoned early
- [x] RebufferMonitor.torrent(): 4 stalls of >=4 s in 3 min to switch (short dips ignored), torrent launches only
- [x] tests: test/pro475/warmup_test.dart (14), host ramp no-skip in pro470, buffering_view EN/DE; pro450/451 expectations
      updated (90 s); golden torrent_buffering updated. Full suite 2105 pass / 910 skip / 0 fail, analyze clean
- [x] slow ramp-up in the real-torrent run (RT): passes, ready after 61 s, never skipped
