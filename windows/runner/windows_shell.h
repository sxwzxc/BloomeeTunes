#ifndef RUNNER_WINDOWS_SHELL_H_
#define RUNNER_WINDOWS_SHELL_H_

#include <windows.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <optional>
#include <vector>

class WindowsShell {
 public:
  WindowsShell(HWND child, flutter::BinaryMessenger* messenger);
  ~WindowsShell();

  static bool ForwardCommandLine(HWND target);
  std::optional<LRESULT> HandleMessage(UINT message, LPARAM lparam);

 private:
  static LRESULT CALLBACK DropProc(HWND hwnd, UINT message, WPARAM wparam,
                                   LPARAM lparam, UINT_PTR id, DWORD_PTR data);
  bool Deliver(flutter::EncodableList files);

  HWND child_;
  bool drop_enabled_;
  bool ready_ = false;
  std::vector<flutter::EncodableList> pending_;
  flutter::MethodChannel<flutter::EncodableValue> channel_;
};

#endif  // RUNNER_WINDOWS_SHELL_H_
