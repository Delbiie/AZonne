# AZonne for Windows: build it on your PC

You get a **portable** AZonne: one folder (and a zip of it) with `AZonne.exe`.
Settings, sign-in, downloads and the torrent cache stay in the `userdata` folder next to the exe.
Copy the folder or the zip anywhere (a USB stick works too). Nothing is installed into Windows apart from the build tools.

## What you need
- Windows 10 (1809+) or Windows 11, 64-bit, with internet access.
- **Disk space:** ~10 GB free on the build drive (default `C:\fqbuild`), plus ~7 GB on C: if the
  Visual Studio Build Tools still need installing. The finished app is ~150 MB.
- **Time:** first run 25-45 min (VS Build Tools 10-25 min, Flutter download 3-10 min, first build 5-15 min).
  Later rebuilds take 3-6 min.
- The two files from Google Drive in the same folder, e.g. `Downloads\fq\`:
  `build.ps1` and `flixquest-src.zip`.

## Steps (PowerShell)
1. Open **PowerShell** (Start → type `PowerShell` → Enter; *not* as administrator).
2. Go to the folder with the two files:
   ```powershell
   cd "$env:USERPROFILE\Downloads\fq"
   Unblock-File .\build.ps1, .\flixquest-src.zip
   ```
3. Optional check first (installs/downloads nothing, ~5 s). It lists what's missing, checks disk space
   and the zip:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\build.ps1 -DryRun
   ```
4. Build:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\build.ps1 -Run
   ```
   - If Git, the **Visual Studio 2022 Build Tools (C++)** or **Developer Mode** are missing, Windows shows
     **one UAC prompt** ("Windows PowerShell", publisher Microsoft). Click **Yes**. A small Visual Studio
     installer window then shows the progress. Everything else runs without admin rights.
   - If the Build Tools ask for a restart, restart and run the same command again. It continues where it stopped.
   - `-Run` starts the app at the end.
5. Done. The script prints:
   - **App:** `C:\fqbuild\AZonne\AZonne.exe`
   - **Portable zip:** `C:\fqbuild\AZonne-windows-x64.zip`
   - **Log:** `C:\fqbuild\build-<date>.log`
   - It also adds a Start-menu shortcut "AZonne" (current user).

## Options
| Option | Effect |
|---|---|
| `-WorkDir D:\fq` | Build on another drive (keep the path short) |
| `-RegisterMagnet` | `magnet:` links open in AZonne (current user only, no admin) |
| `-NoShortcut` | No Start-menu shortcut |
| `-Clean` | Delete the unpacked sources first (after a new `flixquest-src.zip`) |
| `-SkipPrereqs` | Skip the Git/VS/Developer Mode check |
| `-DryRun` | Only check, change nothing |

## Updating
Put the new `flixquest-src.zip` next to `build.ps1` and run step 4 again. Flutter and the Build Tools
are reused. `C:\fqbuild\AZonne` is replaced, but its `userdata` folder (sign-in, settings,
history, downloads) is kept. The portable zip never contains `userdata`, so you can share it safely.

## Troubleshooting
- **"running scripts is disabled"**: use the exact `powershell -ExecutionPolicy Bypass -File ...` line.
- **"winget is missing"**: install "App Installer" from the Microsoft Store, then run again.
- **Build error**: send me the log file named at the end. `-Clean` plus a new run fixes most stale-build problems.
- **SmartScreen** doesn't appear for the app because it's built on your own PC.
- **HDR:** turn on Windows Settings → System → Display → "Use HDR". AZonne then plays HDR
  titles in its HDR window (Settings › PC › HDR). With HDR off, HDR video is tone-mapped.
