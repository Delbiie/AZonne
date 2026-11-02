#include "window_state.h"

#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>

#include <algorithm>
#include <string>

#include "diag_log.h"

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;

std::optional<double> GetNumber(const EncodableMap& m, const char* key) {
  auto it = m.find(EncodableValue(key));
  if (it == m.end()) return std::nullopt;
  if (auto d = std::get_if<double>(&it->second)) return *d;
  if (auto i = std::get_if<int32_t>(&it->second)) return *i;
  if (auto l = std::get_if<int64_t>(&it->second)) {
    return static_cast<double>(*l);
  }
  return std::nullopt;
}

bool GetBool(const EncodableMap& m, const char* key, bool fallback) {
  auto it = m.find(EncodableValue(key));
  if (it == m.end()) return fallback;
  if (auto b = std::get_if<bool>(&it->second)) return *b;
  return fallback;
}

MONITORINFO InfoOf(HMONITOR monitor) {
  MONITORINFO mi{};
  mi.cbSize = sizeof(mi);
  ::GetMonitorInfo(monitor, &mi);
  return mi;
}

// GetWindowPlacement / SetWindowPlacement use workspace coordinates; they
// differ from screen coordinates by the taskbar on the left / top.
POINT WorkspaceOffset(const RECT& screen_rect) {
  MONITORINFO mi =
      InfoOf(::MonitorFromRect(&screen_rect, MONITOR_DEFAULTTONEAREST));
  return POINT{mi.rcWork.left - mi.rcMonitor.left,
               mi.rcWork.top - mi.rcMonitor.top};
}

const char* SysCommandName(WPARAM wparam) {
  switch (wparam & 0xFFF0) {
    case SC_MINIMIZE: return "SC_MINIMIZE";
    case SC_MAXIMIZE: return "SC_MAXIMIZE";
    case SC_RESTORE: return "SC_RESTORE";
    case SC_CLOSE: return "SC_CLOSE";
    case SC_MOVE: return "SC_MOVE";
    case SC_SIZE: return "SC_SIZE";
    default: return nullptr;
  }
}

}  // namespace

void WindowState::Attach(HWND hwnd, flutter::BinaryMessenger* messenger,
                         std::function<void()> force_redraw) {
  hwnd_ = hwnd;
  force_redraw_ = std::move(force_redraw);
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "flixquest/window",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
        HandleCall(call, std::move(result));
      });
}

void WindowState::Detach() {
  if (channel_) channel_->SetMethodCallHandler(nullptr);
  channel_ = nullptr;
  force_redraw_ = nullptr;
  hwnd_ = nullptr;
}

void WindowState::HandleCall(
    const flutter::MethodCall<EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<EncodableValue>> result) {
  if (!hwnd_) {
    result->Error("no_window", "window not ready");
    return;
  }
  const std::string& name = call.method_name();
  const EncodableMap empty;
  const auto* args = std::get_if<EncodableMap>(call.arguments());
  const EncodableMap& a = args ? *args : empty;
  if (name == "place") {
    result->Success(EncodableValue(Place(a)));
  } else if (name == "placement") {
    result->Success(EncodableValue(Placement()));
  } else if (name == "setFullScreen") {
    result->Success(EncodableValue(SetFullScreen(GetBool(a, "value", false))));
  } else if (name == "isFullScreen") {
    result->Success(EncodableValue(fullscreen_));
  } else if (name == "foreground") {
    Foreground();
    result->Success(EncodableValue(true));
  } else {
    result->NotImplemented();
  }
}

bool WindowState::Place(const EncodableMap& args) {
  const bool maximized = GetBool(args, "maximized", false);
  auto x = GetNumber(args, "x"), y = GetNumber(args, "y");
  auto w = GetNumber(args, "w"), h = GetNumber(args, "h");
  RECT r{};
  bool usable = false;
  if (x && y && w && h && *w >= 200 && *h >= 150) {
    r = RECT{static_cast<LONG>(*x), static_cast<LONG>(*y),
             static_cast<LONG>(*x + *w), static_cast<LONG>(*y + *h)};
    if (HMONITOR m = ::MonitorFromRect(&r, MONITOR_DEFAULTTONULL)) {
      MONITORINFO mi = InfoOf(m);
      RECT i{};
      if (::IntersectRect(&i, &r, &mi.rcWork) && i.right - i.left >= 200 &&
          i.bottom - i.top >= 120) {
        // Clamp into the work area (a monitor that got smaller).
        LONG ww = std::min(r.right - r.left, mi.rcWork.right - mi.rcWork.left);
        LONG hh = std::min(r.bottom - r.top, mi.rcWork.bottom - mi.rcWork.top);
        LONG left = std::clamp(r.left, mi.rcWork.left, mi.rcWork.right - ww);
        LONG top = std::clamp(r.top, mi.rcWork.top, mi.rcWork.bottom - hh);
        r = RECT{left, top, left + ww, top + hh};
        usable = true;
      }
    }
  }
  if (!usable) {
    // No (visible) saved rect: 1440x900 logical, centred on the monitor
    // under the cursor, at most 90 % of its work area.
    POINT pt{};
    ::GetCursorPos(&pt);
    HMONITOR m = ::MonitorFromPoint(pt, MONITOR_DEFAULTTOPRIMARY);
    MONITORINFO mi = InfoOf(m);
    UINT dpi = FlutterDesktopGetDpiForMonitor(m);
    if (dpi == 0) dpi = 96;
    LONG ww = std::min<LONG>(::MulDiv(1440, dpi, 96),
                             (mi.rcWork.right - mi.rcWork.left) * 9 / 10);
    LONG hh = std::min<LONG>(::MulDiv(900, dpi, 96),
                             (mi.rcWork.bottom - mi.rcWork.top) * 9 / 10);
    LONG left = mi.rcWork.left + (mi.rcWork.right - mi.rcWork.left - ww) / 2;
    LONG top = mi.rcWork.top + (mi.rcWork.bottom - mi.rcWork.top - hh) / 2;
    r = RECT{left, top, left + ww, top + hh};
  }

  // A window must never start top-most (4.8.0: the mini player's
  // always-on-top could survive into the normal window).
  if (::GetWindowLongPtr(hwnd_, GWL_EXSTYLE) & WS_EX_TOPMOST) {
    ::SetWindowPos(hwnd_, HWND_NOTOPMOST, 0, 0, 0, 0,
                   SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    diag::Log("place: cleared a stale top-most flag");
  }

  WINDOWPLACEMENT wp{};
  wp.length = sizeof(wp);
  ::GetWindowPlacement(hwnd_, &wp);
  POINT off = WorkspaceOffset(r);
  wp.flags = 0;
  wp.showCmd = maximized ? SW_SHOWMAXIMIZED : SW_SHOWNORMAL;
  wp.rcNormalPosition = RECT{r.left - off.x, r.top - off.y, r.right - off.x,
                             r.bottom - off.y};
  placing_ = true;
  BOOL ok = ::SetWindowPlacement(hwnd_, &wp);
  placing_ = false;
  ::SetForegroundWindow(hwnd_);
  RECT now{};
  ::GetWindowRect(hwnd_, &now);
  diag::Log("place: %s rect %ld,%ld %ldx%ld, %s -> window %ld,%ld %ldx%ld, "
            "dpi %u, ok %d",
            usable ? "saved" : "default", r.left, r.top, r.right - r.left,
            r.bottom - r.top, maximized ? "maximized" : "normal", now.left,
            now.top, now.right - now.left, now.bottom - now.top,
            FlutterDesktopGetDpiForHWND(hwnd_), ok ? 1 : 0);
  return ok != FALSE;
}

EncodableMap WindowState::Placement() {
  RECT r{};
  bool maximized = false;
  if (fullscreen_) {
    // What it was before full screen; full screen itself is never saved.
    maximized = saved_maximized_;
    if (maximized) {
      r = saved_placement_.rcNormalPosition;
      POINT off = WorkspaceOffset(r);
      ::OffsetRect(&r, off.x, off.y);
    } else {
      r = saved_rect_;
    }
  } else if (::IsIconic(hwnd_) || ::IsZoomed(hwnd_)) {
    WINDOWPLACEMENT wp{};
    wp.length = sizeof(wp);
    ::GetWindowPlacement(hwnd_, &wp);
    maximized = ::IsZoomed(hwnd_) ||
                (wp.flags & WPF_RESTORETOMAXIMIZED) != 0;
    r = wp.rcNormalPosition;
    POINT off = WorkspaceOffset(r);
    ::OffsetRect(&r, off.x, off.y);
  } else {
    ::GetWindowRect(hwnd_, &r);
  }
  return EncodableMap{
      {EncodableValue("x"), EncodableValue(static_cast<double>(r.left))},
      {EncodableValue("y"), EncodableValue(static_cast<double>(r.top))},
      {EncodableValue("w"),
       EncodableValue(static_cast<double>(r.right - r.left))},
      {EncodableValue("h"),
       EncodableValue(static_cast<double>(r.bottom - r.top))},
      {EncodableValue("maximized"), EncodableValue(maximized)},
      {EncodableValue("minimized"), EncodableValue(::IsIconic(hwnd_) != 0)},
      {EncodableValue("fullScreen"), EncodableValue(fullscreen_)},
      {EncodableValue("dpi"),
       EncodableValue(static_cast<int32_t>(FlutterDesktopGetDpiForHWND(hwnd_)))},
  };
}

void WindowState::ApplyFullScreenRect() {
  MONITORINFO mi = InfoOf(::MonitorFromWindow(hwnd_, MONITOR_DEFAULTTONEAREST));
  const RECT& m = mi.rcMonitor;
  ::SetWindowPos(hwnd_, nullptr, m.left, m.top, m.right - m.left,
                 m.bottom - m.top,
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
}

bool WindowState::SetFullScreen(bool value) {
  if (value == fullscreen_) return fullscreen_;
  if (value) {
    if (::IsIconic(hwnd_)) ::ShowWindow(hwnd_, SW_RESTORE);
    saved_maximized_ = ::IsZoomed(hwnd_) != 0;
    saved_style_ = ::GetWindowLongPtr(hwnd_, GWL_STYLE);
    saved_ex_style_ = ::GetWindowLongPtr(hwnd_, GWL_EXSTYLE);
    ::GetWindowRect(hwnd_, &saved_rect_);
    saved_placement_ = WINDOWPLACEMENT{};
    saved_placement_.length = sizeof(saved_placement_);
    ::GetWindowPlacement(hwnd_, &saved_placement_);
    fullscreen_ = true;
    ::SetWindowLongPtr(hwnd_, GWL_STYLE,
                       saved_style_ & ~(WS_CAPTION | WS_THICKFRAME));
    ::SetWindowLongPtr(hwnd_, GWL_EXSTYLE,
                       saved_ex_style_ &
                           ~(WS_EX_DLGMODALFRAME | WS_EX_WINDOWEDGE |
                             WS_EX_CLIENTEDGE | WS_EX_STATICEDGE |
                             WS_EX_TOPMOST));
    ApplyFullScreenRect();
  } else {
    fullscreen_ = false;
    ::SetWindowLongPtr(hwnd_, GWL_STYLE, saved_style_);
    ::SetWindowLongPtr(hwnd_, GWL_EXSTYLE, saved_ex_style_ & ~WS_EX_TOPMOST);
    const RECT& r = saved_rect_;
    ::SetWindowPos(hwnd_, nullptr, r.left, r.top, r.right - r.left,
                   r.bottom - r.top,
                   SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
  }
  RECT now{};
  ::GetClientRect(hwnd_, &now);
  diag::Log("full screen %s: client %ldx%ld%s", value ? "on" : "off",
            now.right, now.bottom,
            saved_maximized_ ? " (was maximized)" : "");
  if (force_redraw_) force_redraw_();
  return fullscreen_;
}

void WindowState::Foreground() {
  if (::IsIconic(hwnd_)) ::ShowWindow(hwnd_, SW_RESTORE);
  if (!::IsWindowVisible(hwnd_)) ::ShowWindow(hwnd_, SW_SHOW);
  ::SetForegroundWindow(hwnd_);
}

void WindowState::AfterRestore() {
  if (!hwnd_ || ::IsIconic(hwnd_)) return;
  if (fullscreen_) ApplyFullScreenRect();
  BOOL fg = ::SetForegroundWindow(hwnd_);
  ::RedrawWindow(hwnd_, nullptr, nullptr,
                 RDW_INVALIDATE | RDW_FRAME | RDW_ALLCHILDREN | RDW_UPDATENOW);
  if (force_redraw_) force_redraw_();
  RECT c{};
  ::GetClientRect(hwnd_, &c);
  diag::Log("restored from minimized: client %ldx%ld, %s, foreground %d",
            c.right, c.bottom,
            fullscreen_ ? "full screen"
                        : (::IsZoomed(hwnd_) ? "maximized" : "normal"),
            fg ? 1 : 0);
}

std::optional<LRESULT> WindowState::PreHandle(HWND hwnd, UINT message,
                                              WPARAM wparam, LPARAM lparam) {
  switch (message) {
    case WM_NCCALCSIZE:
      // Full screen: the client area is the whole monitor (window_manager's
      // hidden-title-bar handler would take 8 px off three sides).
      if (fullscreen_ && wparam) return 0;
      break;
    case WM_SIZE:
      if (wparam == SIZE_MINIMIZED) {
        minimized_ = true;
      } else if (minimized_) {
        minimized_ = false;
        // After the restore has finished (plugins + Win32Window included).
        ::PostMessage(hwnd, kAfterRestore, 0, 0);
      }
      break;
    case WM_SYSCOMMAND: {
      const char* name = SysCommandName(wparam);
      if (name) {
        diag::Log("WM_SYSCOMMAND %s%s%s", name, fullscreen_ ? " (full screen)" : "",
                  ::IsIconic(hwnd) ? " (minimized)" : "");
      }
      const WPARAM cmd = wparam & 0xFFF0;
      // Full screen is left with Esc / F / the button, not by the system
      // menu or Win+Up / Win+Down un-maximising the borderless window.
      if (fullscreen_ && !::IsIconic(hwnd) &&
          (cmd == SC_MAXIMIZE || cmd == SC_RESTORE || cmd == SC_SIZE ||
           cmd == SC_MOVE)) {
        return 0;
      }
      break;
    }
    case WM_ACTIVATE: {
      const WORD state = LOWORD(wparam);
      diag::Log("WM_ACTIVATE %s%s",
                state == WA_INACTIVE      ? "inactive"
                : state == WA_CLICKACTIVE ? "click-active"
                                          : "active",
                HIWORD(wparam) ? " (minimized)" : "");
      break;
    }
    default:
      if (message == kAfterRestore) {
        AfterRestore();
        return 0;
      }
      break;
  }
  (void)lparam;
  return std::nullopt;
}
