# 4.7.6 progress (branch wip/476 from 07a318b)
Bug: prebuffer stays 0% of 21 MB while downloading ~20 MB/s (Comet, 10.2 GB mkv).
## Steps
- [x] S0 branch created

## S1 root cause reproduced (engine)
- `prioritize()` called `f.Download()`: the whole 10 GB file wanted at once; every peer's request queue filled with rarest-first chunks from all over the file, stragglers held head chunks, head pieces (16 MB on big torrents, need every chunk + hash) never completed -> 0 % while 20 MB/s arrived.
- Repro: swarm_test.go (16 MiB pieces, 4 fast + 8 slow seeders): 0 MB ready while 58 MB arrived; light variant (1 MiB pieces): ready only after 101.6 MB received (9 s).

## S2 engine fix: head first, then release
- prioritize: file priority None; head pieces Now, 2 MiB tail High, all other pieces reset; `releaseWhenHead` goroutine (150 ms) wants the whole file once the head and any focus window are complete (generation counter; a new select/focus takes over).
- focusAt records focusBytes, marks the window Now (old window unmarked), re-holds the rest if the window is not complete.
- Status: startReceived / aheadReceived (partial pieces pro rata, for the progress shown), released.
- Light test after fix: ready after 2.5 s with 26.4 MB received (old: 9 s / 101.6 MB) -> TestHeadFirstThenRelease (default), TestSwarmHeadFirst (FQT_SWARM=1).

## S3 Dart side
- TorrentProgress.received (engine startReceived/aheadReceived); fraction and time left use max(have, received), readiness still verified bytes -> no more "0 %" while data arrives.
- planPrebuffer: minimum buffer 12 s at 1.3x bitrate, shrinks linearly to 6 s at >= 3x (never < 4 MB); screenshot case 19.7 MB/s on ~1.75 MB/s video -> 10.2 MB instead of 21 MB.
- _preflight: probe ends early (>= 1 s) when rate >= bitrate*safety and the head plan is already met (no fixed 5 s wait); rate falls back to the meter median.
- test/pro476/fast_prebuffer_test.dart (screenshot scenario: 16 MB pieces at 19.7 MB/s ready by 4 s, progress > 0 as soon as bytes arrive); pro475 expectations updated for the new floor.
- Tests: go test FQT_SWARM=1 all pass (52.9 s); flutter test test/pro476 test/pro475 104 pass; FQT_RT=1 real_torrent + test/torrent: +8 ~1 all pass; analyze clean.

## S4 release prep
- version 4.7.6-pro+2021, About "Fixes in 4.7.6" EN/DE (l10n_src/pro_strings_de_476.txt), tv settings goldens (version line)
- jniLibs libfqtorrent.so rebuilt (21288824 B); fqtorrent.dll rebuilt via mingw: 0b725e429ce8830b7faf440c5f091ffa82e1ee61462497851bded0981096f2ae, 20821504 B

## R release 4.7.6-pro+2021 (25 Oct)
- full flutter test 2123 pass / 1016 skip / 0 fail; analyze clean
- APK /workspace/AZonne-4.7.6-pro.apk (= /workspace/AZonne.apk), 31057259 B, sha256 091a59fc2aff8b65d6772a6f4f5c88736dce9774310cc5a5d8979c2e4d8033d1,
  versionCode 2021, cert 6b818cd1…5961e21 (apksigner); 4.7.5 APK moved to /workspace/apk-archive/
  Drive: https://drive.google.com/file/d/1ISkBVE3Pr9UIi3vfTTSleXHeuk8Y58Mu/view (id 1ISkBVE3Pr9UIi3vfTTSleXHeuk8Y58Mu)
- Windows: /workspace/pack476.sh; zip sha256 deb4ae9f5eb09b71ba1c4eeaf3c6633bf98cda8f6c7c8900ac921a860cd7280a (2074 files, snapshot f1a96cf),
  parts src.part00..src.part04 (joined == zip); DLL 0b725e42…96f2ae 20821504 B; build.ps1 unchanged (4f47b1b3…)
