// Host shim for building media3's ffmpeg_jni.cc on Linux (tests only).
#pragma once
#include <stdio.h>
#define ANDROID_LOG_ERROR 6
#define __android_log_print(prio, tag, ...) (fprintf(stderr, "%s: ", tag), fprintf(stderr, __VA_ARGS__), fprintf(stderr, "\n"))
