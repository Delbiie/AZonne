#include "diag_log.h"

#include <atomic>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>

namespace diag {
namespace {

std::mutex g_mutex;
HANDLE g_file = INVALID_HANDLE_VALUE;
bool g_ready = false;
bool g_verbose = false;
unsigned long long g_written = 0;
unsigned long long g_start_ms = 0;
// One session writes at most this much (a drag logged verbosely is a lot).
constexpr unsigned long long kSessionCap = 4ull << 20;
constexpr unsigned long long kRotateAt = 1ull << 20;

std::atomic<int> g_depth{0};
std::atomic<UINT> g_outer{0};
std::atomic<UINT> g_inner{0};
std::atomic<unsigned long long> g_outer_since{0};
std::atomic<unsigned long long> g_last_activity{0};
std::atomic<bool> g_sizemove{false};

std::atomic<bool> g_watch_run{false};
std::thread g_watch;
HANDLE g_watch_wake = nullptr;

unsigned long long NowMs() { return ::GetTickCount64(); }

std::wstring Env(const wchar_t* name) {
  wchar_t buf[1024];
  DWORD n = ::GetEnvironmentVariableW(name, buf, 1024);
  if (n == 0 || n >= 1024) return L"";
  return std::wstring(buf, n);
}

bool Writable(const std::wstring& dir) {
  ::CreateDirectoryW(dir.c_str(), nullptr);
  DWORD a = ::GetFileAttributesW(dir.c_str());
  if (a == INVALID_FILE_ATTRIBUTES || !(a & FILE_ATTRIBUTE_DIRECTORY)) {
    return false;
  }
  std::wstring probe = dir + L"\\.log-test";
  HANDLE h = ::CreateFileW(probe.c_str(), GENERIC_WRITE, 0, nullptr,
                           CREATE_ALWAYS, FILE_FLAG_DELETE_ON_CLOSE, nullptr);
  if (h == INVALID_HANDLE_VALUE) return false;
  ::CloseHandle(h);
  return true;
}

std::wstring LogDir() {
  std::wstring forced = Env(L"AZONNE_PORTABLE_DIR");
  if (forced.empty()) forced = Env(L"FQ_PORTABLE_DIR");
  if (!forced.empty()) {
    ::CreateDirectoryW(forced.c_str(), nullptr);
    std::wstring d = forced + L"\\logs";
    if (Writable(d)) return d;
  }
  wchar_t exe[MAX_PATH];
  DWORD n = ::GetModuleFileNameW(nullptr, exe, MAX_PATH);
  if (n > 0 && n < MAX_PATH) {
    std::wstring dir(exe, n);
    size_t slash = dir.find_last_of(L"\\/");
    if (slash != std::wstring::npos) dir.resize(slash);
    std::wstring marker = dir + L"\\AZonne.installed";
    if (::GetFileAttributesW(marker.c_str()) == INVALID_FILE_ATTRIBUTES) {
      std::wstring user = dir + L"\\userdata";
      ::CreateDirectoryW(user.c_str(), nullptr);
      std::wstring d = user + L"\\logs";
      if (Writable(d)) return d;
    }
  }
  std::wstring local = Env(L"LOCALAPPDATA");
  if (!local.empty()) {
    std::wstring app = local + L"\\AZonne";
    ::CreateDirectoryW(app.c_str(), nullptr);
    std::wstring d = app + L"\\logs";
    if (Writable(d)) return d;
  }
  return L"";
}

void WriteRaw(const char* s, size_t len) {
  if (g_file == INVALID_HANDLE_VALUE) return;
  if (g_written > kSessionCap) return;
  DWORD out = 0;
  ::WriteFile(g_file, s, static_cast<DWORD>(len), &out, nullptr);
  g_written += out;
  if (g_written > kSessionCap) {
    const char* cap = "-- log cap reached for this session --\r\n";
    ::WriteFile(g_file, cap, static_cast<DWORD>(strlen(cap)), &out, nullptr);
  }
}

void VLog(const char* format, va_list args) {
  char body[900];
  int n = vsnprintf(body, sizeof(body), format, args);
  if (n < 0) return;
  SYSTEMTIME t;
  ::GetLocalTime(&t);
  char line[1024];
  int m = snprintf(line, sizeof(line),
                   "%04d-%02d-%02d %02d:%02d:%02d.%03d +%llums [t%lu] %s\r\n",
                   t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond,
                   t.wMilliseconds, NowMs() - g_start_ms,
                   ::GetCurrentThreadId(), body);
  if (m <= 0) return;
  size_t len = static_cast<size_t>(m);
  if (len >= sizeof(line)) len = sizeof(line) - 1;
  std::lock_guard<std::mutex> lock(g_mutex);
  WriteRaw(line, len);
}

void Watch(HWND hwnd) {
  bool stuck = false;
  unsigned long long stuck_since = 0;
  unsigned long long last_report = 0;
  while (g_watch_run.load()) {
    if (::WaitForSingleObject(g_watch_wake, 1000) == WAIT_OBJECT_0) break;
    if (!g_watch_run.load()) break;
    DWORD_PTR r = 0;
    unsigned long long sent = NowMs();
    LRESULT ok = ::SendMessageTimeoutW(hwnd, WM_NULL, 0, 0, SMTO_NORMAL, 3000,
                                       &r);
    if (!g_watch_run.load()) break;
    unsigned long long now = NowMs();
    if (ok == 0) {
      if (!::IsWindow(hwnd)) break;
      if (!stuck) {
        stuck = true;
        stuck_since = sent;
        last_report = now;
        UINT outer = g_outer.load();
        UINT inner = g_inner.load();
        Log("WATCHDOG: platform thread did not answer within 3000 ms "
            "(in %s / innermost %s, depth %d, outer for %llu ms, "
            "last message activity %llu ms ago, size/move loop %d)",
            MessageName(outer), MessageName(inner), g_depth.load(),
            g_depth.load() > 0 ? now - g_outer_since.load() : 0ull,
            now - g_last_activity.load(), g_sizemove.load() ? 1 : 0);
      } else if (now - last_report >= 10000) {
        last_report = now;
        Log("WATCHDOG: still not answering after %llu ms (innermost %s, "
            "depth %d)",
            now - stuck_since, MessageName(g_inner.load()), g_depth.load());
      }
    } else if (stuck) {
      stuck = false;
      Log("WATCHDOG: platform thread answers again after %llu ms",
          now - stuck_since);
    } else if (now - sent > 500) {
      Log("WATCHDOG: slow WM_NULL answer %llu ms", now - sent);
    }
  }
}

}  // namespace

bool EnvFlag(const wchar_t* name) {
  std::wstring v = Env(name);
  return v == L"1" || v == L"true" || v == L"TRUE" || v == L"yes";
}

bool Verbose() { return g_verbose; }

void Init() {
  if (g_ready) return;
  g_ready = true;
  g_start_ms = NowMs();
  g_last_activity = g_start_ms;
  if (EnvFlag(L"FQ_NO_DIAG_LOG")) return;
  g_verbose = EnvFlag(L"FQ_DIAG_VERBOSE");
  std::wstring dir = LogDir();
  if (dir.empty()) return;
  std::wstring path = dir + L"\\window-native.log";
  WIN32_FILE_ATTRIBUTE_DATA fa;
  if (::GetFileAttributesExW(path.c_str(), GetFileExInfoStandard, &fa)) {
    unsigned long long size =
        (static_cast<unsigned long long>(fa.nFileSizeHigh) << 32) |
        fa.nFileSizeLow;
    if (size > kRotateAt) {
      std::wstring old = path + L".1";
      ::MoveFileExW(path.c_str(), old.c_str(), MOVEFILE_REPLACE_EXISTING);
    }
  }
  g_file = ::CreateFileW(path.c_str(), FILE_APPEND_DATA,
                         FILE_SHARE_READ | FILE_SHARE_WRITE, nullptr,
                         OPEN_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (g_file == INVALID_HANDLE_VALUE) return;
  Log("==== session start, pid %lu ====", ::GetCurrentProcessId());
}

void Log(const char* format, ...) {
  if (g_file == INVALID_HANDLE_VALUE) return;
  va_list args;
  va_start(args, format);
  VLog(format, args);
  va_end(args);
}

unsigned long long Enter(UINT message) {
  unsigned long long now = NowMs();
  int d = ++g_depth;
  if (d == 1) {
    g_outer = message;
    g_outer_since = now;
  }
  g_inner = message;
  g_last_activity = now;
  if (message == WM_ENTERSIZEMOVE) g_sizemove = true;
  return now;
}

void Leave(UINT message, unsigned long long token, WPARAM wparam,
           LPARAM lparam) {
  unsigned long long now = NowMs();
  int d = --g_depth;
  g_last_activity = now;
  if (message == WM_EXITSIZEMOVE) g_sizemove = false;
  if (g_file == INVALID_HANDLE_VALUE) return;
  unsigned long long took = now - token;
  // A size/move drag runs a modal loop inside WM_SYSCOMMAND /
  // WM_NCLBUTTONDOWN: long by design, logged by the size/move lines.
  bool modal = message == WM_SYSCOMMAND || message == WM_NCLBUTTONDOWN ||
               message == WM_NCLBUTTONDBLCLK;
  if (took > 100 && !modal) {
    Log("slow %s: %llu ms (depth %d, wParam 0x%llx, lParam 0x%llx)",
        MessageName(message), took, d,
        static_cast<unsigned long long>(wparam),
        static_cast<unsigned long long>(lparam));
  }
}

void StartWatchdog(HWND hwnd) {
  if (g_file == INVALID_HANDLE_VALUE || g_watch_run.load()) return;
  g_watch_wake = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
  if (!g_watch_wake) return;
  g_watch_run = true;
  g_watch = std::thread(Watch, hwnd);
}

void StopWatchdog() {
  if (!g_watch_run.exchange(false)) return;
  ::SetEvent(g_watch_wake);
  // The watchdog can sit in SendMessageTimeout to this (busy) thread for up
  // to 3 s; let it finish on its own rather than block the exit on it.
  if (g_watch.joinable()) g_watch.detach();
}

const char* MessageName(UINT message) {
  switch (message) {
    case 0:
      return "-";
    case WM_SIZE:
      return "WM_SIZE";
    case WM_SIZING:
      return "WM_SIZING";
    case WM_MOVE:
      return "WM_MOVE";
    case WM_MOVING:
      return "WM_MOVING";
    case WM_ENTERSIZEMOVE:
      return "WM_ENTERSIZEMOVE";
    case WM_EXITSIZEMOVE:
      return "WM_EXITSIZEMOVE";
    case WM_WINDOWPOSCHANGING:
      return "WM_WINDOWPOSCHANGING";
    case WM_WINDOWPOSCHANGED:
      return "WM_WINDOWPOSCHANGED";
    case WM_GETMINMAXINFO:
      return "WM_GETMINMAXINFO";
    case WM_NCCALCSIZE:
      return "WM_NCCALCSIZE";
    case WM_NCHITTEST:
      return "WM_NCHITTEST";
    case WM_NCACTIVATE:
      return "WM_NCACTIVATE";
    case WM_ACTIVATE:
      return "WM_ACTIVATE";
    case WM_DPICHANGED:
      return "WM_DPICHANGED";
    case WM_SHOWWINDOW:
      return "WM_SHOWWINDOW";
    case WM_PAINT:
      return "WM_PAINT";
    case WM_TIMER:
      return "WM_TIMER";
    case WM_SYSCOMMAND:
      return "WM_SYSCOMMAND";
    case WM_NCLBUTTONDOWN:
      return "WM_NCLBUTTONDOWN";
    case WM_NCLBUTTONDBLCLK:
      return "WM_NCLBUTTONDBLCLK";
    case WM_CLOSE:
      return "WM_CLOSE";
    case WM_DESTROY:
      return "WM_DESTROY";
    case WM_DEVICECHANGE:
      return "WM_DEVICECHANGE";
    case WM_INPUT:
      return "WM_INPUT";
    default: {
      // A few rotating buffers: one log line names up to two messages.
      static thread_local char buf[4][16];
      static thread_local int next = 0;
      char* b = buf[next++ & 3];
      snprintf(b, 16, "msg 0x%04x", message);
      return b;
    }
  }
}

}  // namespace diag
