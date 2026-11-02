// 4.7.9: a small native diagnostics log for the window (resize / show /
// full screen) and a watchdog that notices when the platform thread stops
// pumping messages. Written to <exe dir>\userdata\logs\window-native.log
// (portable mode) or %LOCALAPPDATA%\AZonne\logs\window-native.log
// (installed mode, or when userdata cannot be written). Rotates at 1 MiB.
//
// Environment (all optional, for diagnosing on a PC):
//   AZONNE_PORTABLE_DIR  private data root, shared with the Dart application
//   FQ_PORTABLE_DIR      legacy fallback for existing portable installations
//   FQ_DIAG_VERBOSE=1    log every WM_SIZE / WM_SIZING / WM_WINDOWPOSCHANGED
//   FQ_NO_DIAG_LOG=1     no log file, no watchdog
#ifndef RUNNER_DIAG_LOG_H_
#define RUNNER_DIAG_LOG_H_

#include <windows.h>

namespace diag {

// Resolves the log path and writes the session header. Safe to call once
// before anything else; every other call is a no-op until then.
void Init();

// printf-style, thread-safe, one line with a local timestamp and thread id.
void Log(const char* format, ...);

// True when FQ_DIAG_VERBOSE=1.
bool Verbose();

// True when the environment variable |name| is "1" / "true" / "yes".
bool EnvFlag(const wchar_t* name);

// The window procedure is handling |message| (nested calls allowed).
// Returns a token for Leave().
unsigned long long Enter(UINT message);
// Done with the message Enter() returned |token| for; messages that took
// longer than 100 ms are logged.
void Leave(UINT message, unsigned long long token, WPARAM wparam,
           LPARAM lparam);

// A background thread that every 500 ms checks whether a window message has
// been in progress for over 2 s, and whether |hwnd| answers a WM_NULL within
// 3 s; both are logged (and their recovery). Never touches the UI.
void StartWatchdog(HWND hwnd);
void StopWatchdog();

// A readable name for the messages this log cares about.
const char* MessageName(UINT message);

}  // namespace diag

#endif  // RUNNER_DIAG_LOG_H_
