#ifndef RUNNER_DESKTOP_SURFACES_H_
#define RUNNER_DESKTOP_SURFACES_H_

#include <windows.h>

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <array>
#include <optional>
#include <string>

class DesktopSurfaces {
 public:
  DesktopSurfaces(HWND window, flutter::BinaryMessenger* messenger);
  ~DesktopSurfaces();
  std::optional<LRESULT> HandleMessage(HWND hwnd, UINT message, WPARAM wparam,
                                       LPARAM lparam);

 private:
  enum Kind { kLyrics, kMini, kStage };
  struct Pane {
    DesktopSurfaces* owner = nullptr;
    Kind kind = kLyrics;
    HWND hwnd = nullptr;
    std::array<HWND, 3> buttons{};
  };

  static LRESULT CALLBACK WindowProc(HWND hwnd, UINT message, WPARAM wparam,
                                     LPARAM lparam);
  static void Layout(Pane& pane);
  bool Toggle(Kind kind, const std::wstring& label);
  void Hide(Pane& pane);
  void Position(Pane& pane);
  void ApplyOptions();
  void Paint(const Pane& pane, HDC dc, const RECT& bounds);
  flutter::EncodableList Visible() const;
  void PublishVisible();

  HWND main_;
  HINSTANCE instance_;
  bool registered_ = false;
  bool locked_ = false;
  bool click_through_ = false;
  bool fullscreen_ = false;
  bool playing_ = false;
  std::wstring display_;
  std::wstring title_;
  std::wstring artist_;
  std::wstring line_;
  std::wstring next_;
  std::wstring stage_line_;
  std::array<std::wstring, 4> transport_{};
  std::array<double, 48> levels_{};
  COLORREF accent_ = RGB(234, 139, 166);
  std::array<Pane, 3> panes_{};
  flutter::MethodChannel<flutter::EncodableValue> channel_;
};

#endif  // RUNNER_DESKTOP_SURFACES_H_
