#!/usr/bin/env bash
# Builds libfqtorrent.so for Android arm64 (into the app's jniLibs) and for
# this computer (build/host/, used by the Dart FFI tests and the Linux
# desktop build).
#   ./build.sh          android + host
#   ./build.sh host     host only
#   ./build.sh windows  build/windows/fqtorrent.dll (x86_64, mingw-w64 + cgo,
#                       no runtime DLL dependencies besides Windows' own)
# Needs Go >= 1.24, the Android NDK (ANDROID_NDK or $ANDROID_HOME/ndk/<ver>)
# and a host C/C++ compiler.
set -euo pipefail
# No g++ on some hosts: fall back to the C++ driver that is there.
command -v g++ >/dev/null 2>&1 || export CXX=${CXX:-c++}
cd "$(dirname "$0")"
TAGS=nosqlite,noboltdb
LDFLAGS="-s -w -checklinkname=0"
if [[ "${1:-}" == windows ]]; then
  mkdir -p build/windows
  CGO_ENABLED=1 GOOS=windows GOARCH=amd64 CC=x86_64-w64-mingw32-gcc CXX=x86_64-w64-mingw32-g++ \
    CGO_LDFLAGS="-static -static-libgcc -static-libstdc++" \
    go build -tags $TAGS -trimpath -ldflags "$LDFLAGS" -buildmode=c-shared -o build/windows/fqtorrent.dll ./lib
  rm -f build/windows/fqtorrent.h
  echo "windows x64: $(stat -c %s build/windows/fqtorrent.dll) bytes"
  exit 0
fi
NDK=${ANDROID_NDK:-$(ls -d "${ANDROID_HOME:?}"/ndk/* | sort -V | tail -1)}
TC=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin
out=../../android/app/src/main/jniLibs/arm64-v8a
mkdir -p "$out" build/host
if [[ "${1:-}" != host ]]; then
  CGO_LDFLAGS="-static-libstdc++" CGO_ENABLED=1 GOOS=android GOARCH=arm64 CC=$TC/aarch64-linux-android24-clang CXX=$TC/aarch64-linux-android24-clang++ \
    go build -tags $TAGS -trimpath -ldflags "$LDFLAGS" -buildmode=c-shared -o "$out/libfqtorrent.so" ./lib
  rm -f "$out/libfqtorrent.h"
  echo "android arm64: $(stat -c %s "$out/libfqtorrent.so") bytes"
fi
CGO_ENABLED=1 go build -tags $TAGS -trimpath -ldflags "$LDFLAGS" -buildmode=c-shared -o build/host/libfqtorrent.so ./lib
rm -f build/host/libfqtorrent.h
echo "host: build/host/libfqtorrent.so"
