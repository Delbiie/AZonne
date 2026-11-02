#ifndef RUNNER_WINDOW_STATE_H_
#define RUNNER_WINDOW_STATE_H_

// 4.8.1: the runner owns the window state that window_manager got wrong on
// Windows (start placement, full screen, restore from minimised):
//
//  * start: ONE SetWindowPlacement from the saved normal rect + maximised
//    flag (physical pixels, screen coordinates), validated against the
//    monitors, then shown and brought to the foreground. No more
//    setBounds -> setFullScreen -> maximize -> show -> focus sequence with
//    a WM_SIZE (and a frame wait) per step.
//  * full screen: Chromium's borderless approach (caption + frame bits off,
//    one SetWindowPos to the monitor rect) and WM_NCCALCSIZE answered here,
//    before window_manager's TitleBarStyle.hidden handler, which shaved
//    8 px off a full-screen window and whose WM_SIZE state machine lost
//    track after a minimise in full screen (no more "restore" events).
//  * restore from minimised: full-screen rect re-applied, the window
//    brought to the foreground and the Flutter view redrawn.
//  * full screen and minimised are never reported as the placement to
//    save, so neither can be persisted.
//
// Dart side: lib/desktop/native_window.dart, channel "flixquest/window".

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <functional>
#include <memory>
#include <optional>

class WindowState {
 public:
  WindowState() = default;

  void Attach(HWND hwnd, flutter::BinaryMessenger* messenger,
              std::function<void()> force_redraw);
  void Detach();

  // Before Flutter and the plugins see [message]: returns a result when the
  // message is handled here (full-screen WM_NCCALCSIZE, blocked system
  // commands, the posted after-restore message).
  std::optional<LRESULT> PreHandle(HWND hwnd, UINT message, WPARAM wparam,
                                   LPARAM lparam);

  // True while a SetWindowPlacement of ours runs: its WM_DPICHANGED must
  // not rescale the rect we asked for (it is already in the target
  // monitor's pixels).
  bool placing() const { return placing_; }
  bool fullscreen() const { return fullscreen_; }

 private:
  static constexpr UINT kAfterRestore = WM_APP + 0x51;

  void HandleCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  bool Place(const flutter::EncodableMap& args);
  flutter::EncodableMap Placement();
  bool SetFullScreen(bool value);
  void ApplyFullScreenRect();
  void AfterRestore();
  void Foreground();

  HWND hwnd_ = nullptr;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
  std::function<void()> force_redraw_;

  bool placing_ = false;
  bool minimized_ = false;
  bool fullscreen_ = false;
  bool saved_maximized_ = false;
  LONG_PTR saved_style_ = 0;
  LONG_PTR saved_ex_style_ = 0;
  RECT saved_rect_{};
  WINDOWPLACEMENT saved_placement_{};
};

#endif  // RUNNER_WINDOW_STATE_H_
