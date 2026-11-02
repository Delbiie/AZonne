#!/bin/sh
# Builds media3 1.8.0's ffmpeg_jni.cc for the host (Linux x86_64, system FFmpeg
# 6/7 dev packages) so the Robolectric tests decode AC-3/E-AC-3/DTS/TrueHD
# through FfmpegAudioRenderer like a phone does with the jellyfin prebuilt.
#   sh tool/host_ffmpeg_jni/build.sh /tmp/ffjni
#   FQ_HOST_FFMPEG_JNI_DIR=/tmp/ffjni ./gradlew :better_player_plus:testDebugUnitTest
set -e
out=${1:-/tmp/ffjni}; here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out/android"
cp "$here/android_log.h" "$out/android/log.h"
curl -sSfL -o "$out/ffmpeg_jni.cc" https://raw.githubusercontent.com/androidx/media/1.8.0/libraries/decoder_ffmpeg/src/main/jni/ffmpeg_jni.cc
J=${JAVA_HOME:?set JAVA_HOME}
clang++ -shared -fPIC -O2 -I"$out" -I"$J/include" -I"$J/include/linux" "$out/ffmpeg_jni.cc" \
  -o "$out/libffmpegJNI.so" -lavcodec -lavutil -lswresample
echo "$out/libffmpegJNI.so"
