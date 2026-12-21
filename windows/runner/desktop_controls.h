#ifndef RUNNER_DESKTOP_CONTROLS_H_
#define RUNNER_DESKTOP_CONTROLS_H_

#include <windows.h>
#include <shobjidl.h>
#include <wrl/client.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <array>
#include <optional>

class DesktopControls {
 public:
  DesktopControls(HWND window, flutter::BinaryMessenger* messenger);
  ~DesktopControls();
  std::optional<LRESULT> HandleMessage(HWND hwnd, UINT message, WPARAM wparam,
                                       LPARAM lparam);

 private:
  void RefreshThumbbar();
  void Command(const char* command);
  int SetHotkeys(const std::array<int, 12>& keys);
  void RestoreBounds(const flutter::EncodableList& values);

  HWND window_;
  UINT taskbar_created_;
  bool thumbbar_added_ = false;
  bool playing_ = false;
  bool has_track_ = false;
  std::array<int, 12> keys_{};
  std::array<HICON, 4> icons_{};
  Microsoft::WRL::ComPtr<ITaskbarList3> taskbar_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
};

#endif  // RUNNER_DESKTOP_CONTROLS_H_
