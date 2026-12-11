# AZonne Nightly: Windows release build + Inno Setup installer.
# Usage: powershell -NoProfile -ExecutionPolicy Bypass -File windows\build-script\build-nightly.ps1
$ErrorActionPreference = 'Stop'

$repoRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..'))
Set-Location $repoRoot

$flutter = 'C:\fqbuild\flutter\bin\flutter.bat'
if (-not (Test-Path $flutter)) { $flutter = 'flutter' }

$env:DART_SUPPRESS_ANALYTICS = 'true'
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'

$envFile = Join-Path $repoRoot '.env'
$nativeDll = Join-Path $repoRoot 'native\fqtorrent\build\windows\fqtorrent.dll'
if (-not (Test-Path $envFile)) { throw "Missing .env at $envFile" }
if (-not (Test-Path $nativeDll)) { throw "Missing torrent engine DLL at $nativeDll" }

$buildName = '5.1.0-nightly.20261211'
$buildNumber = '2051'
Write-Host "Building AZonne $buildName+$buildNumber ..." -ForegroundColor Cyan
& $flutter build windows --release --no-pub --build-name=$buildName --build-number=$buildNumber
if ($LASTEXITCODE -ne 0) { throw "flutter build windows failed ($LASTEXITCODE)" }

$release = Join-Path $repoRoot 'build\windows\x64\runner\Release'
if (-not (Test-Path $release)) { throw "Release folder not found: $release" }

$outDir = Join-Path $repoRoot 'outputs\nightly'
$staging = Join-Path $outDir 'staging'
if (Test-Path $staging) { Remove-Item $staging -Recurse -Force }
New-Item -ItemType Directory -Path $staging -Force | Out-Null

Write-Host 'Staging files ...' -ForegroundColor Cyan
Copy-Item (Join-Path $release '*.exe') $staging -Force
Copy-Item (Join-Path $release '*.dll') $staging -Force
Copy-Item (Join-Path $release 'data') $staging -Recurse -Force
Copy-Item (Join-Path $repoRoot 'windows\installer\Start-AZonne.vbs') $staging -Force
# Never stage user data or secrets.
Remove-Item (Join-Path $staging 'userdata') -Recurse -Force -ErrorAction SilentlyContinue
Remove-Item (Join-Path $staging '.env') -Force -ErrorAction SilentlyContinue

# VC143 runtime DLLs (the Flutter runner links against them).
$vswhere = 'C:\Program Files (x86)\Microsoft Visual Studio\Installer\vswhere.exe'
if (Test-Path $vswhere) {
    $vsPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
    if ($vsPath) {
        $crt = Join-Path $vsPath 'VC\Redist\MSVC'
        if (Test-Path $crt) {
            $redist = Get-ChildItem $crt -Directory |
                Sort-Object Name -Descending |
                ForEach-Object { Join-Path $_.FullName 'x64\Microsoft.VC143.CRT' } |
                Where-Object { Test-Path $_ } |
                Select-Object -First 1
            if ($redist) {
                Copy-Item (Join-Path $redist '*.dll') $staging -Force
                Write-Host "CRT DLLs from $redist" -ForegroundColor DarkGray
            }
        }
    }
}

$iscc = 'C:\Users\frrod\AppData\Local\Programs\Inno Setup 6\ISCC.exe'
if (-not (Test-Path $iscc)) { throw "ISCC.exe not found at $iscc" }

Write-Host 'Compiling installer ...' -ForegroundColor Cyan
& $iscc "/DStagingDir=$staging" "/DOutputDir=$outDir" (Join-Path $repoRoot 'windows\installer\AZonne-nightly.iss')
if ($LASTEXITCODE -ne 0) { throw "ISCC failed ($LASTEXITCODE)" }

$installer = Join-Path $outDir 'AZonne-Setup-5.1.0-nightly-20261211-x64.exe'
if (-not (Test-Path $installer)) { throw "Installer not produced: $installer" }

$hash = (Get-FileHash $installer -Algorithm SHA256).Hash
$size = (Get-Item $installer).Length
Write-Host ''
Write-Host "Installer: $installer" -ForegroundColor Green
Write-Host ("Size:      {0:N1} MB" -f ($size / 1MB))
Write-Host "SHA-256:   $hash"

