#include "desktop_controls.h"

#include <appmodel.h>

#include <algorithm>
#include <cstdlib>
#include <string>

namespace {
using flutter::EncodableList;
using flutter::EncodableValue;
constexpr int kHotkeyBase = 0x4200;
constexpr UINT kThumbBase = 0x4220;
constexpr std::array<const char*, 12> kCommands = {
    "playPause", "next", "previous", "stop", "volumeUp", "volumeDown",
    "mute", "like", "lyrics", "mini", "stage", "show"};
constexpr wchar_t kRunKey[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kRunName[] = L"BloomeeTunes";

bool Unpackaged() {
  UINT32 length = 0;
  return ::GetCurrentPackageFullName(&length, nullptr) == APPMODEL_ERROR_NO_PACKAGE;
}

int StartupStatus() {
  if (!Unpackaged()) return 0;
  wchar_t value[32768]{};
  DWORD bytes = sizeof(value);
  if (::RegGetValueW(HKEY_CURRENT_USER, kRunKey, kRunName, RRF_RT_REG_SZ,
                      nullptr, value, &bytes) != ERROR_SUCCESS) return 0;
  return std::wstring(value).find(L" --start-in-tray") != std::wstring::npos ? 2 : 1;
}

bool SetStartup(int mode) {
  if (!Unpackaged()) return false;
  if (mode == 0) {
    const LSTATUS status = ::RegDeleteKeyValueW(HKEY_CURRENT_USER, kRunKey, kRunName);
    return status == ERROR_SUCCESS || status == ERROR_FILE_NOT_FOUND;
  }
  if (mode != 1 && mode != 2) return false;
  // Run values support at most 260 characters. Never register a truncated path.
  wchar_t path[MAX_PATH]{};
  const DWORD length = ::GetModuleFileNameW(nullptr, path, MAX_PATH);
  if (!length || length >= MAX_PATH) return false;
  std::wstring command = std::wstring(L"\"") + path + L"\"";
  if (mode == 2) command += L" --start-in-tray";
  if (command.size() >= MAX_PATH) return false;
  const auto bytes = static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t));
  return ::RegSetKeyValueW(HKEY_CURRENT_USER, kRunKey, kRunName, REG_SZ,
                          command.c_str(), bytes) == ERROR_SUCCESS;
}

// A 16px monochrome icon for Explorer's thumbnail toolbar.
HICON TransportIcon(int kind) {
  std::array<BYTE, 32> mask;
  std::array<BYTE, 32> pixels{};
  mask.fill(255);
  for (int y = 2; y < 14; ++y) {
    for (int x = 2; x < 14; ++x) {
      const int column = kind == 1 ? 15 - x : x;
      const bool triangle = column >= 3 && column <= (kind == 2 ? 13 : 10) &&
          std::abs(2 * y - 15) <= (kind == 2 ? 14 : 12) - column;
      const bool filled = kind == 3 ? (x >= 4 && x <= 6) || (x >= 9 && x <= 11)
                                   : triangle || (kind != 2 && column >= 11 && column <= 12);
      if (!filled) continue;
      const auto offset = static_cast<size_t>(y * 2 + x / 8);
      const BYTE bit = static_cast<BYTE>(1 << (7 - x % 8));
      mask[offset] = static_cast<BYTE>(mask[offset] & ~bit);
      pixels[offset] = static_cast<BYTE>(pixels[offset] | bit);
    }
  }
  return ::CreateIcon(::GetModuleHandleW(nullptr), 16, 16, 1, 1, mask.data(), pixels.data());
}
}  // namespace

DesktopControls::DesktopControls(HWND window, flutter::BinaryMessenger* messenger)
    : window_(window),
      taskbar_created_(::RegisterWindowMessageW(L"TaskbarButtonCreated")),
      channel_(messenger, "ls.bloomee/desktop_controls", &flutter::StandardMethodCodec::GetInstance()) {
  for (int i = 0; i < 4; ++i) icons_[i] = TransportIcon(i);
  channel_.SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& method = call.method_name();
    const auto* arguments = call.arguments();
    const auto* values = arguments ? std::get_if<EncodableList>(arguments) : nullptr;
    if (method == "hotkeys" && values && values->size() == keys_.size()) {
      std::array<int, 12> requested{};
      for (size_t i = 0; i < requested.size(); ++i) {
        const auto* key = std::get_if<int32_t>(&(*values)[i]);
        if (!key || (*key != 0 && !(*key >= 'A' && *key <= 'Z') &&
                                 !(*key >= '0' && *key <= '9'))) {
          result->Error("invalid_key");
          return;
        }
        requested[i] = *key;
      }
      const int conflict = SetHotkeys(requested);
      if (conflict == -1) result->Success();
      else result->Error("hotkey_conflict", kCommands[conflict]);
    } else if (method == "startupStatus") {
      result->Success(EncodableValue(StartupStatus()));
    } else if (method == "startup" && arguments && std::get_if<int32_t>(arguments)) {
      result->Success(EncodableValue(SetStartup(std::get<int32_t>(*arguments))));
    } else if (method == "bounds") {
      RECT rect{};
      if (::IsIconic(window_) || ::IsZoomed(window_) || !::GetWindowRect(window_, &rect)) {
        result->Success();
      } else {
        result->Success(EncodableValue(EncodableList{
            EncodableValue(static_cast<int32_t>(rect.left)),
            EncodableValue(static_cast<int32_t>(rect.top)),
            EncodableValue(static_cast<int32_t>(rect.right - rect.left)),
            EncodableValue(static_cast<int32_t>(rect.bottom - rect.top))}));
      }
    } else if (method == "restoreBounds" && values) {
      RestoreBounds(*values);
      result->Success();
    } else if (method == "transport" && values && values->size() == 2) {
      const auto* playing = std::get_if<bool>(&(*values)[0]);
      const auto* track = std::get_if<bool>(&(*values)[1]);
      if (playing && track && (playing_ != *playing || has_track_ != *track)) {
        playing_ = *playing;
        has_track_ = *track;
        RefreshThumbbar();
      }
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
}

DesktopControls::~DesktopControls() {
  channel_.SetMethodCallHandler(nullptr);
  for (size_t i = 0; i < keys_.size(); ++i) {
    if (keys_[i]) ::UnregisterHotKey(window_, kHotkeyBase + static_cast<int>(i));
  }
  for (const HICON icon : icons_) if (icon) ::DestroyIcon(icon);
}

int DesktopControls::SetHotkeys(const std::array<int, 12>& keys) {
  constexpr UINT modifiers = MOD_CONTROL | MOD_ALT | MOD_NOREPEAT;
  const auto previous = keys_;
  for (size_t i = 0; i < keys.size(); ++i) {
    if (previous[i]) ::UnregisterHotKey(window_, kHotkeyBase + static_cast<int>(i));
  }
  keys_.fill(0);
  for (size_t i = 0; i < keys.size(); ++i) {
    if (!keys[i]) continue;
    if (!::RegisterHotKey(window_, kHotkeyBase + static_cast<int>(i), modifiers,
                          static_cast<UINT>(keys[i]))) {
      for (size_t j = 0; j < keys.size(); ++j) {
        const int id = kHotkeyBase + static_cast<int>(j);
        if (keys_[j]) ::UnregisterHotKey(window_, id);
      }
      keys_.fill(0);
      for (size_t j = 0; j < keys.size(); ++j) {
        if (previous[j] && ::RegisterHotKey(window_, kHotkeyBase + static_cast<int>(j),
                                            modifiers, static_cast<UINT>(previous[j]))) {
          keys_[j] = previous[j];
        }
      }
      return static_cast<int>(i);
    }
    keys_[i] = keys[i];
  }
  return -1;
}

void DesktopControls::RestoreBounds(const EncodableList& values) {
  if (values.size() != 4) return;
  std::array<LONG, 4> bounds{};
  for (size_t i = 0; i < values.size(); ++i) {
    const auto* value = std::get_if<int32_t>(&values[i]);
    if (!value || *value < -100000 || *value > 100000) return;
    bounds[i] = *value;
  }
  RECT rect{bounds[0], bounds[1], bounds[0] + bounds[2], bounds[1] + bounds[3]};
  MONITORINFO monitor{sizeof(MONITORINFO)};
  if (!::GetMonitorInfoW(::MonitorFromRect(&rect, MONITOR_DEFAULTTONEAREST), &monitor)) return;
  const RECT work = monitor.rcWork;
  const LONG width = std::min(std::max(380L, bounds[2]), work.right - work.left);
  const LONG height = std::min(std::max(560L, bounds[3]), work.bottom - work.top);
  ::SetWindowPos(window_, nullptr, std::clamp(bounds[0], work.left, work.right - width),
                 std::clamp(bounds[1], work.top, work.bottom - height), width, height,
                 SWP_NOACTIVATE | SWP_NOZORDER);
}

void DesktopControls::RefreshThumbbar() {
  if (!taskbar_) return;
  constexpr std::array<const wchar_t*, 3> hints = {L"Previous", L"Play", L"Next"};
  std::array<THUMBBUTTON, 3> buttons{};
  for (size_t i = 0; i < buttons.size(); ++i) {
    auto& button = buttons[i];
    button.dwMask = THB_ICON | THB_TOOLTIP | THB_FLAGS;
    button.iId = kThumbBase + static_cast<UINT>(i);
    button.hIcon = icons_[i == 1 ? (playing_ ? 3 : 2) : (i == 0 ? 1 : 0)];
    button.dwFlags = has_track_ ? THBF_ENABLED : THBF_DISABLED;
    ::lstrcpynW(button.szTip, i == 1 && playing_ ? L"Pause" : hints[i], 260);
  }
  const auto count = static_cast<UINT>(buttons.size());
  if (thumbbar_added_) taskbar_->ThumbBarUpdateButtons(window_, count, buttons.data());
  else thumbbar_added_ = SUCCEEDED(taskbar_->ThumbBarAddButtons(window_, count, buttons.data()));
}

void DesktopControls::Command(const char* command) {
  channel_.InvokeMethod("command", std::make_unique<EncodableValue>(std::string(command)));
}

std::optional<LRESULT> DesktopControls::HandleMessage(HWND, UINT message,
                                                      WPARAM wparam, LPARAM) {
  if (taskbar_created_ && message == taskbar_created_) {
    thumbbar_added_ = false;
    taskbar_.Reset();
    if (SUCCEEDED(::CoCreateInstance(CLSID_TaskbarList, nullptr, CLSCTX_INPROC_SERVER,
                                    IID_PPV_ARGS(taskbar_.GetAddressOf()))) &&
        SUCCEEDED(taskbar_->HrInit())) RefreshThumbbar();
    else taskbar_.Reset();
  } else if (message == WM_HOTKEY && wparam >= kHotkeyBase &&
             wparam < kHotkeyBase + keys_.size()) {
    const auto index = wparam - kHotkeyBase;
    if (keys_[index]) Command(kCommands[index]);
    return 0;
  } else if (message == WM_COMMAND && HIWORD(wparam) == THBN_CLICKED &&
             LOWORD(wparam) >= kThumbBase && LOWORD(wparam) < kThumbBase + 3) {
    constexpr std::array<const char*, 3> transport = {"previous", "playPause", "next"};
    if (has_track_) Command(transport[LOWORD(wparam) - kThumbBase]);
    return 0;
  } else if (message == WM_DISPLAYCHANGE && !::IsIconic(window_) &&
             !::IsZoomed(window_) && !::MonitorFromWindow(window_, MONITOR_DEFAULTTONULL)) {
    RECT rect{};
    if (::GetWindowRect(window_, &rect)) RestoreBounds({
        EncodableValue(static_cast<int32_t>(rect.left)), EncodableValue(static_cast<int32_t>(rect.top)),
        EncodableValue(static_cast<int32_t>(rect.right - rect.left)),
        EncodableValue(static_cast<int32_t>(rect.bottom - rect.top))});
  }
  return std::nullopt;
}
