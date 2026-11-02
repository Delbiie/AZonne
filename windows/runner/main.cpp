#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>

#include "diag_log.h"
#include "flutter_window.h"
#include "utils.h"

#ifndef FLUTTER_VERSION
#define FLUTTER_VERSION "unknown"
#endif

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // anacrolix/torrent 1.61 defaults to mmap storage, whose file cache keeps
  // a reference after Torrent.Drop(). On Windows those handles prevent cache
  // deletion and keep files locked even after playback stops. Select regular
  // file IO before Dart loads fqtorrent.dll (Go reads this during DLL init).
  ::SetEnvironmentVariableW(L"TORRENT_STORAGE_DEFAULT_FILE_IO", L"classic");

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  diag::Init();

  flutter::DartProject project(L"data");

  // 4.7.9: run Dart on its own UI thread, as Flutter did before 3.35.
  // Flutter 3.35 merged the UI and platform threads on Windows by default,
  // so Dart (layout, our window_manager calls, the controller polling) now
  // runs inside the window procedure, and while a resize waits for a frame
  // of the new size the engine pumps Dart tasks from inside WM_SIZE. With
  // window_manager's TitleBarStyle.hidden that freezes the UI on resize /
  // leaving full screen while audio (its own thread) keeps playing
  // (flutter/flutter#176088, #173843, #175135). The separate thread is the
  // documented opt-out; FQ_MERGED_THREADS=1 restores the 3.35 default for
  // comparison.
  const bool merged = diag::EnvFlag(L"FQ_MERGED_THREADS");
  if (!merged) {
    project.set_ui_thread_policy(flutter::UIThreadPolicy::RunOnSeparateThread);
  }
  diag::Log("AZonne runner, Flutter " FLUTTER_VERSION
            ", UI thread: %s, FQ_NO_RAWHID=%d",
            merged ? "merged with platform (FQ_MERGED_THREADS=1)"
                   : "separate",
            diag::EnvFlag(L"FQ_NO_RAWHID") ? 1 : 0);

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(L"AZonne", origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
