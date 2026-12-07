#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

#include <memory>

#include "win32_window.h"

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
  void RestorePanel();
  void DockPanel(bool show_shortcuts);
  void CaptureScreenshot(RECT bounds, HWND target, std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void StartRecording(RECT bounds, HWND target, const std::wstring& mic, std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void StopRecording(std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  std::wstring CapturePath(const wchar_t* extension);

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> capture_channel_;
  PROCESS_INFORMATION recording_process_{};
  HANDLE recording_input_ = nullptr;
  std::wstring recording_path_;
  RECT expanded_bounds_{};
  bool docked_ = false;
  bool tab_pinned_ = true;
  bool dock_dragging_ = false;
  bool has_dock_position_ = false;
  POINT dock_position_{};
  RECT preview_restore_bounds_{};
  bool tray_icon_added_ = false;
  std::wstring notification_path_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
