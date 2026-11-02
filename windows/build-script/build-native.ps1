[CmdletBinding()]
param()
$ErrorActionPreference = 'Stop'
$workspace = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..\..')).TrimEnd('\')
if ($workspace -ne 'D:\FlixQuest_ChatGPT') { throw 'This build is restricted to D:\FlixQuest_ChatGPT.' }
$env:TEMP = Join-Path $workspace 'temp'
$env:TMP = $env:TEMP
$env:GOTMPDIR = $env:TEMP
$env:GOPATH = Join-Path $workspace 'tools\go-work'
$env:GOMODCACHE = Join-Path $env:GOPATH 'pkg\mod'
$env:GOCACHE = Join-Path $workspace 'tools\go-cache'
$env:GOTOOLCHAIN = 'local'
$env:GOENV = 'off'
$env:PATH = "$workspace\tools\go\bin;$workspace\tools\mingw64\bin;" + $env:PATH
$env:CGO_ENABLED = '1'
$env:GOOS = 'windows'
$env:GOARCH = 'amd64'
$env:CC = 'gcc'
$env:CXX = 'g++'
$env:CGO_LDFLAGS = '-static -static-libgcc -static-libstdc++'
Push-Location -LiteralPath (Join-Path $workspace 'src\azonne\native\fqtorrent')
try {
  New-Item -ItemType Directory -Force -Path 'build\windows' | Out-Null
  & go build -tags nosqlite,noboltdb -trimpath -ldflags '-s -w -checklinkname=0' -buildmode=c-shared -o build/windows/fqtorrent.dll ./lib
  if ($LASTEXITCODE -ne 0) { throw 'Native engine compilation failed.' }
  Get-FileHash -LiteralPath 'build\windows\fqtorrent.dll' -Algorithm SHA256
} finally { Pop-Location }
