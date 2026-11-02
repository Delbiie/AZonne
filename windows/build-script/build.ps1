<# Builds the existing AZonne copy. Does not install, import data or launch. #>
[CmdletBinding()]
param([switch]$SkipDependencies, [string]$OutputName = 'AZonne-candidate')
$ErrorActionPreference = 'Stop'
$workspace = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\..')).TrimEnd('\')
if ($workspace -ne 'D:\FlixQuest_ChatGPT') { throw 'This build is restricted to D:\FlixQuest_ChatGPT.' }
if ($OutputName -notmatch '^AZonne-[a-zA-Z0-9-]+$') { throw 'Invalid output folder name.' }
$source = Join-Path $workspace 'src\azonne'
$flutter = Join-Path $workspace 'tools\flutter\bin\flutter.bat'
$env:TEMP = Join-Path $workspace 'temp'
$env:TMP = $env:TEMP
$env:PUB_CACHE = Join-Path $workspace 'tools\pub-cache'
$env:NUGET_PACKAGES = Join-Path $workspace 'tools\nuget\packages'
$env:NUGET_HTTP_CACHE_PATH = Join-Path $workspace 'tools\nuget\http-cache'
$env:NUGET_PLUGINS_CACHE_PATH = Join-Path $workspace 'tools\nuget\plugin-cache'
$env:DART_SUPPRESS_ANALYTICS = 'true'
$env:FLUTTER_SUPPRESS_ANALYTICS = 'true'
New-Item -ItemType Directory -Force -Path $env:TEMP | Out-Null
if (-not (Test-Path -LiteralPath $flutter)) { throw 'Portable Flutter SDK is missing.' }
if (-not (Test-Path -LiteralPath (Join-Path $source 'native\fqtorrent\build\windows\fqtorrent.dll'))) {
  throw 'Build the native engine first with build-native.ps1.'
}
Push-Location -LiteralPath $source
try {
  if (-not $SkipDependencies) {
    & $flutter pub get
    if ($LASTEXITCODE -ne 0) { throw 'Dependency resolution failed.' }
  }
  & $flutter build windows --release --no-pub
  if ($LASTEXITCODE -ne 0) { throw 'Windows build failed. No candidate was published.' }
  $bundle = Join-Path $source 'build\windows\x64\runner\Release'
  $candidate = Join-Path (Join-Path $workspace 'outputs') $OutputName
  New-Item -ItemType Directory -Force -Path $candidate | Out-Null
  # Never package private userdata, logs or sessions.
  Get-ChildItem -LiteralPath $bundle -File | Where-Object { $_.Extension -in '.exe','.dll' } | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination $candidate -Force
  }
  Copy-Item -LiteralPath (Join-Path $bundle 'data') -Destination $candidate -Recurse -Force
  $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
  $vs = & $vswhere -latest -products '*' -version '[17.0,18.0)' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
  $crt = Get-ChildItem -Path (Join-Path $vs 'VC\Redist\MSVC\*\x64\Microsoft.VC143.CRT') -Directory |
    Sort-Object FullName -Descending | Select-Object -First 1
  if (-not $crt) { throw 'The redistributable C++ runtime is missing; candidate is not portable yet.' }
  Get-ChildItem -LiteralPath $crt.FullName -Filter '*.dll' -File | ForEach-Object {
    Copy-Item -LiteralPath $_.FullName -Destination $candidate -Force
  }
  Get-FileHash -LiteralPath (Join-Path $candidate 'AZonne.exe') -Algorithm SHA256
  Write-Output "Candidate compiled, not launched or acceptance-tested: $candidate"
} finally { Pop-Location }
