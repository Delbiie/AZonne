#include "flutter_window.h"

#include <optional>

#include "diag_log.h"
#include "flutter/generated_plugin_registrant.h"

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  window_state_.Attach(GetHandle(), flutter_controller_->engine()->messenger(),
                       [this]() {
                         if (flutter_controller_) {
                           flutter_controller_->ForceRedraw();
                         }
                       });
  diag::Log("window created: client %ldx%ld, dpi %u",
            frame.right - frame.left, frame.bottom - frame.top,
            FlutterDesktopGetDpiForHWND(GetHandle()));
  diag::StartWatchdog(GetHandle());

  // 4.7.7: the Dart side (window_manager) shows the window once it has its
  // saved bounds / maximised / full screen state, so there is no flash of a
  // default-sized window that then jumps (and Show()'s SW_SHOWNORMAL no
  // longer un-maximises a window restored maximised). Safety net: still
  // hidden 2.5 s after the first frame -> show it here.
  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    diag::Log("first frame");
    ::SetTimer(GetHandle(), kShowFallbackTimer, 2500, nullptr);
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  diag::Log("window destroyed");
  window_state_.Detach();
  diag::StopWatchdog();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // 4.7.9: every message is timed for the diagnostics log; the handling
  // itself is unchanged (HandleMessage).
  unsigned long long token = diag::Enter(message);
  // 4.8.1: full screen / restore handling comes before Flutter and the
  // plugins (window_manager), see window_state.h.
  LRESULT result;
  if (std::optional<LRESULT> own =
          window_state_.PreHandle(hwnd, message, wparam, lparam)) {
    result = *own;
  } else {
    result = HandleMessage(hwnd, message, wparam, lparam);
  }
  unsigned long long took = ::GetTickCount64() - token;
  LogMessage(hwnd, message, wparam, lparam, took);
  diag::Leave(message, token, wparam, lparam);
  return result;
}

void FlutterWindow::LogMessage(HWND hwnd, UINT message, WPARAM wparam,
                               LPARAM lparam, unsigned long long took) {
  switch (message) {
    case WM_ENTERSIZEMOVE: {
      in_sizemove_ = true;
      drag_sizes_ = 0;
      drag_max_ms_ = 0;
      drag_total_ms_ = 0;
      RECT r;
      ::GetClientRect(hwnd, &r);
      diag::Log("size/move start: client %ldx%ld", r.right, r.bottom);
      break;
    }
    case WM_EXITSIZEMOVE: {
      in_sizemove_ = false;
      RECT r;
      ::GetClientRect(hwnd, &r);
      diag::Log("size/move end: client %ldx%ld, %u WM_SIZE, max %llu ms, "
                "total %llu ms",
                r.right, r.bottom, drag_sizes_, drag_max_ms_, drag_total_ms_);
      break;
    }
    case WM_SIZE: {
      if (in_sizemove_) {
        drag_sizes_++;
        drag_total_ms_ += took;
        if (took > drag_max_ms_) drag_max_ms_ = took;
      }
      // Outside a drag (maximise, restore, full screen, minimise) always;
      // inside one only when slow or with FQ_DIAG_VERBOSE=1.
      if (diag::Verbose() || !in_sizemove_ || took > 100) {
        const char* kind = wparam == SIZE_MAXIMIZED   ? "SIZE_MAXIMIZED"
                           : wparam == SIZE_MINIMIZED ? "SIZE_MINIMIZED"
                                                      : "SIZE_RESTORED";
        diag::Log("WM_SIZE %s %dx%d took %llu ms%s", kind, LOWORD(lparam),
                  HIWORD(lparam), took,
                  window_state_.fullscreen() ? " (full screen)" : "");
      }
      break;
    }
    case WM_SIZING:
    case WM_WINDOWPOSCHANGED:
      if (diag::Verbose()) {
        diag::Log("%s took %llu ms", diag::MessageName(message), took);
      }
      break;
    case WM_DPICHANGED:
      diag::Log("WM_DPICHANGED dpi %u took %llu ms", HIWORD(wparam), took);
      break;
    case WM_SHOWWINDOW:
      diag::Log("WM_SHOWWINDOW %s", wparam ? "show" : "hide");
      break;
    case WM_DEVICECHANGE:
      if (diag::Verbose()) diag::Log("WM_DEVICECHANGE 0x%llx",
                                     static_cast<unsigned long long>(wparam));
      break;
    default:
      break;
  }
}

LRESULT
FlutterWindow::HandleMessage(HWND hwnd, UINT const message,
                             WPARAM const wparam,
                             LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_TIMER:
      if (wparam == kShowFallbackTimer) {
        ::KillTimer(hwnd, kShowFallbackTimer);
        if (!::IsWindowVisible(hwnd)) {
          diag::Log("show fallback: Dart did not show the window in 2.5 s");
          this->Show();
        }
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case WM_DPICHANGED:
      // Our own SetWindowPlacement already asked for the target monitor's
      // pixels; Win32Window would rescale them by the DPI ratio again.
      if (window_state_.placing()) {
        diag::Log("WM_DPICHANGED during place: kept the requested rect");
        return 0;
      }
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
