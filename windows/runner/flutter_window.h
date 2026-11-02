#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include "win32_window.h"
#include "window_state.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // WM_TIMER id of the "show the window if Dart has not" safety net.
  static constexpr UINT_PTR kShowFallbackTimer = 0x4651;

  // The window procedure proper; MessageHandler() wraps it with the 4.7.9
  // diagnostics (diag_log.h).
  LRESULT HandleMessage(HWND window, UINT const message, WPARAM const wparam,
                        LPARAM const lparam) noexcept;

  // Writes the resize / show / DPI lines of the diagnostics log.
  void LogMessage(HWND window, UINT message, WPARAM wparam, LPARAM lparam,
                  unsigned long long took_ms);

  // Size/move drag statistics for the diagnostics log.
  bool in_sizemove_ = false;
  unsigned int drag_sizes_ = 0;
  unsigned long long drag_max_ms_ = 0;
  unsigned long long drag_total_ms_ = 0;

  // The project to run.
  flutter::DartProject project_;

  // 4.8.1: start placement, full screen, restore (window_state.h).
  WindowState window_state_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
