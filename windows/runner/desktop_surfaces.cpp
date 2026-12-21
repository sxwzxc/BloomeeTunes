#include "desktop_surfaces.h"

#include <algorithm>
#include <cmath>
#include <cwchar>

#include "utils.h"

namespace {
using flutter::EncodableList;
using flutter::EncodableValue;
constexpr wchar_t kSurfaceClass[] = L"BloomeeDesktopSurface";
constexpr std::array<const char*, 3> kKinds = {"lyrics", "mini", "stage"};
constexpr std::array<const char*, 3> kTransport = {"previous", "playPause", "next"};
constexpr int kButton = 140;
constexpr DWORD kWindowStyle = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_THICKFRAME;

std::wstring StringAt(const EncodableList& args, size_t index) {
  const auto* text = index < args.size() ? std::get_if<std::string>(&args[index]) : nullptr;
  if (!text || text->empty() || text->size() > 16384) return {};
  const int length = static_cast<int>(text->size());
  const int count = ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                          text->data(), length, nullptr, 0);
  if (!count) return {};
  std::wstring wide(static_cast<size_t>(count), L'\0');
  if (!::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, text->data(), length,
                             wide.data(), count)) return {};
  return wide;
}

bool BoolAt(const EncodableList& args, size_t index) {
  const auto* value = index < args.size() ? std::get_if<bool>(&args[index]) : nullptr;
  return value && *value;
}

BOOL CALLBACK AppendMonitor(HMONITOR monitor, HDC, LPRECT, LPARAM data) {
  MONITORINFOEXW info{};
  info.cbSize = sizeof(info);
  if (!::GetMonitorInfoW(monitor, reinterpret_cast<MONITORINFO*>(&info))) return TRUE;
  auto* output = reinterpret_cast<EncodableList*>(data);
  output->emplace_back(Utf8FromUtf16(info.szDevice));
  return TRUE;
}

struct MonitorLookup {
  const std::wstring& name;
  HMONITOR result = nullptr;
};

BOOL CALLBACK FindMonitor(HMONITOR monitor, HDC, LPRECT, LPARAM data) {
  MONITORINFOEXW info{};
  info.cbSize = sizeof(info);
  auto* lookup = reinterpret_cast<MonitorLookup*>(data);
  if (::GetMonitorInfoW(monitor, reinterpret_cast<MONITORINFO*>(&info)) &&
      lookup->name == info.szDevice) {
    lookup->result = monitor;
    return FALSE;
  }
  return TRUE;
}

int Dp(HWND hwnd, int size) {
  const auto dpi = static_cast<int>(::GetDpiForWindow(hwnd));
  return ::MulDiv(size, dpi ? dpi : 96, 96);
}

void Text(HDC dc, const std::wstring& value, RECT area, int height, int weight,
          COLORREF color, UINT format) {
  if (value.empty() || area.bottom <= area.top || area.right <= area.left) return;
  HFONT font = ::CreateFontW(-height, 0, 0, 0, weight, FALSE, FALSE, FALSE,
      DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
      CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Segoe UI");
  HGDIOBJ previous = font ? ::SelectObject(dc, font) : nullptr;
  ::SetTextColor(dc, color);
  ::SetBkMode(dc, TRANSPARENT);
  ::DrawTextW(dc, value.c_str(), static_cast<int>(value.size()), &area,
              format | DT_NOPREFIX);
  if (font) {
    ::SelectObject(dc, previous);
    ::DeleteObject(font);
  }
}
}  // namespace

DesktopSurfaces::DesktopSurfaces(HWND window, flutter::BinaryMessenger* messenger)
    : main_(window), instance_(::GetModuleHandleW(nullptr)),
      channel_(messenger, "ls.bloomee/desktop_surfaces", &flutter::StandardMethodCodec::GetInstance()) {
  WNDCLASSW window_class{};
  window_class.lpfnWndProc = WindowProc;
  window_class.hInstance = instance_;
  window_class.lpszClassName = kSurfaceClass;
  window_class.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
  registered_ = ::RegisterClassW(&window_class) != 0;
  for (size_t i = 0; i < panes_.size(); ++i) {
    panes_[i].owner = this;
    panes_[i].kind = static_cast<Kind>(i);
  }
  channel_.SetMethodCallHandler([this](const auto& call, auto result) {
    const auto& method = call.method_name();
    const auto* args = call.arguments();
    const auto* values = args ? std::get_if<EncodableList>(args) : nullptr;
    if (method == "visible") {
      result->Success(EncodableValue(Visible()));
    } else if (method == "monitors") {
      EncodableList monitors;
      ::EnumDisplayMonitors(nullptr, nullptr, AppendMonitor, reinterpret_cast<LPARAM>(&monitors));
      result->Success(EncodableValue(std::move(monitors)));
    } else if (method == "toggle" && values && values->size() == 2) {
      const auto* name = std::get_if<std::string>(&values->front());
      if (name) {
        for (size_t i = 0; i < kKinds.size(); ++i) {
          if (*name == kKinds[i]) {
            if (Toggle(static_cast<Kind>(i), StringAt(*values, 1))) result->Success();
            else result->Error("window_unavailable");
            return;
          }
        }
      }
      result->Error("unknown_surface");
    } else if (method == "options" && values && values->size() == 4) {
      locked_ = BoolAt(*values, 0);
      click_through_ = BoolAt(*values, 1);
      display_ = StringAt(*values, 2);
      fullscreen_ = BoolAt(*values, 3);
      ApplyOptions();
      result->Success();
    } else if (method == "content" && values && values->size() == 10) {
      title_ = StringAt(*values, 0);
      artist_ = StringAt(*values, 1);
      line_ = StringAt(*values, 2);
      next_ = StringAt(*values, 3);
      playing_ = BoolAt(*values, 4);
      stage_line_ = StringAt(*values, 9);
      for (size_t i = 0; i < transport_.size(); ++i) transport_[i] = StringAt(*values, i + 5);
      auto& mini = panes_[kMini];
      if (mini.hwnd && mini.buttons[0]) {
        ::SetWindowTextW(mini.buttons[0], transport_[0].c_str());
        ::SetWindowTextW(mini.buttons[1], transport_[playing_ ? 2 : 1].c_str());
        ::SetWindowTextW(mini.buttons[2], transport_[3].c_str());
      }
      for (auto& pane : panes_) if (pane.hwnd && ::IsWindowVisible(pane.hwnd))
        ::InvalidateRect(pane.hwnd, nullptr, FALSE);
      result->Success();
    } else if (method == "spectrum" && values && values->size() == levels_.size() + 1) {
      if (const auto* color = std::get_if<int32_t>(&values->front())) {
        accent_ = RGB((*color >> 16) & 255, (*color >> 8) & 255, *color & 255);
      }
      for (size_t i = 0; i < levels_.size(); ++i) {
        const auto* level = std::get_if<double>(&(*values)[i + 1]);
        levels_[i] = level && std::isfinite(*level) ? std::clamp(*level, 0.0, 1.0) : 0.0;
      }
      const auto hwnd = panes_[kStage].hwnd;
      if (hwnd && ::IsWindowVisible(hwnd)) ::InvalidateRect(hwnd, nullptr, FALSE);
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
}

DesktopSurfaces::~DesktopSurfaces() {
  channel_.SetMethodCallHandler(nullptr);
  for (auto& pane : panes_) if (pane.hwnd) ::DestroyWindow(pane.hwnd);
  if (registered_) ::UnregisterClassW(kSurfaceClass, instance_);
}

bool DesktopSurfaces::Toggle(Kind kind, const std::wstring& label) {
  auto& pane = panes_[kind];
  if (pane.hwnd && ::IsWindowVisible(pane.hwnd)) {
    Hide(pane);
    return true;
  }
  if (!pane.hwnd) {
    if (!registered_) return false;
    pane.hwnd = ::CreateWindowExW(WS_EX_TOOLWINDOW | (kind == kStage ? 0 : WS_EX_TOPMOST),
        kSurfaceClass, label.c_str(), kWindowStyle | WS_CLIPCHILDREN,
        0, 0, 480, 180, nullptr, nullptr, instance_, &pane);
    if (!pane.hwnd) return false;
    if (kind == kMini) {
      for (size_t i = 0; i < pane.buttons.size(); ++i) {
        pane.buttons[i] = ::CreateWindowExW(0, L"BUTTON", L"",
            WS_CHILD | WS_VISIBLE | WS_TABSTOP | BS_PUSHBUTTON,
            0, 0, 0, 0, pane.hwnd, reinterpret_cast<HMENU>(static_cast<INT_PTR>(kButton + i)),
            instance_, nullptr);
        ::SendMessageW(pane.buttons[i], WM_SETFONT,
            reinterpret_cast<WPARAM>(::GetStockObject(DEFAULT_GUI_FONT)), TRUE);
      }
    }
    Position(pane);
  }
  ApplyOptions();
  Layout(pane);
  ::ShowWindow(pane.hwnd, kind == kLyrics ? SW_SHOWNOACTIVATE : SW_SHOW);
  PublishVisible();
  return true;
}

void DesktopSurfaces::Position(Pane& pane) {
  MonitorLookup requested{display_};
  if (pane.kind == kStage && !display_.empty()) {
    ::EnumDisplayMonitors(nullptr, nullptr, FindMonitor, reinterpret_cast<LPARAM>(&requested));
  }
  MONITORINFO info{};
  info.cbSize = sizeof(info);
  if (!::GetMonitorInfoW(requested.result ? requested.result :
          ::MonitorFromWindow(main_, MONITOR_DEFAULTTONEAREST), &info)) return;
  const auto hwnd = pane.hwnd;
  if (pane.kind == kStage && fullscreen_) {
    const auto& r = info.rcMonitor;
    ::SetWindowLongPtrW(hwnd, GWL_STYLE, WS_POPUP | WS_CLIPCHILDREN | (::IsWindowVisible(hwnd) ? WS_VISIBLE : 0));
    ::SetWindowPos(hwnd, HWND_TOP, r.left, r.top, r.right - r.left, r.bottom - r.top,
                   SWP_NOACTIVATE | SWP_FRAMECHANGED);
  } else {
    if (pane.kind == kStage) {
      ::SetWindowLongPtrW(hwnd, GWL_STYLE,
          kWindowStyle | WS_CLIPCHILDREN | (::IsWindowVisible(hwnd) ? WS_VISIBLE : 0));
    }
    const auto& r = info.rcWork;
    const LONG width = std::min<LONG>(r.right - r.left, Dp(hwnd, pane.kind == kStage ? 1080 : pane.kind == kLyrics ? 620 : 400));
    const LONG height = std::min<LONG>(r.bottom - r.top, Dp(hwnd, pane.kind == kStage ? 620 : 172));
    const LONG top = pane.kind == kStage ? r.top + (r.bottom - r.top - height) / 2
                                        : std::max(r.top, r.bottom - height - Dp(hwnd, 24));
    const LONG left = pane.kind == kMini ? std::max(r.left, r.right - width - Dp(hwnd, 24))
                                       : r.left + (r.right - r.left - width) / 2;
    ::SetWindowPos(hwnd, pane.kind == kStage ? HWND_TOP : HWND_TOPMOST, left, top,
                   width, height, SWP_NOACTIVATE | SWP_FRAMECHANGED);
  }
}

void DesktopSurfaces::ApplyOptions() {
  if (const auto lyrics = panes_[kLyrics].hwnd) {
    auto flags = ::GetWindowLongPtrW(lyrics, GWL_EXSTYLE);
    flags &= ~(static_cast<LONG_PTR>(WS_EX_LAYERED) | WS_EX_TRANSPARENT);
    if (click_through_) flags |= WS_EX_LAYERED | WS_EX_TRANSPARENT;
    ::SetWindowLongPtrW(lyrics, GWL_EXSTYLE, flags);
    if (click_through_) ::SetLayeredWindowAttributes(lyrics, 0, 255, LWA_ALPHA);
    ::SetWindowPos(lyrics, nullptr, 0, 0, 0, 0,
        SWP_NOZORDER | SWP_NOACTIVATE | SWP_NOMOVE | SWP_NOSIZE | SWP_FRAMECHANGED);
  }
  if (panes_[kStage].hwnd) Position(panes_[kStage]);
}

void DesktopSurfaces::Hide(Pane& pane) {
  ::ShowWindow(pane.hwnd, SW_HIDE);
  PublishVisible();
}

EncodableList DesktopSurfaces::Visible() const {
  EncodableList result;
  for (const auto& pane : panes_) if (pane.hwnd && ::IsWindowVisible(pane.hwnd))
    result.emplace_back(std::string(kKinds[pane.kind]));
  return result;
}

void DesktopSurfaces::PublishVisible() {
  channel_.InvokeMethod("visible", std::make_unique<EncodableValue>(Visible()));
}

void DesktopSurfaces::Layout(Pane& pane) {
  if (pane.kind != kMini || !pane.buttons[0]) return;
  RECT rect{};
  ::GetClientRect(pane.hwnd, &rect);
  const int pad = Dp(pane.hwnd, 12);
  const int height = Dp(pane.hwnd, 36);
  const int width = std::max(1, (static_cast<int>(rect.right) - pad * 4) / 3);
  for (size_t i = 0; i < pane.buttons.size(); ++i) {
    ::MoveWindow(pane.buttons[i], pad + static_cast<int>(i) * (width + pad),
        std::max(pad, static_cast<int>(rect.bottom) - height - pad), width, height, TRUE);
  }
}

void DesktopSurfaces::Paint(const Pane& pane, HDC dc, const RECT& bounds) {
  const HBRUSH background = ::CreateSolidBrush(RGB(17, 16, 18));
  ::FillRect(dc, &bounds, background);
  ::DeleteObject(background);
  const HWND hwnd = pane.hwnd;
  const LONG gap = Dp(hwnd, 12);
  const LONG left = gap * 2;
  const LONG right = bounds.right - left;
  const LONG bottom = bounds.bottom;
  constexpr UINT headline = DT_CENTER | DT_END_ELLIPSIS | DT_SINGLELINE | DT_VCENTER;
  const COLORREF primary = RGB(245, 240, 243);
  const COLORREF secondary = RGB(172, 163, 170);
  if (pane.kind == kLyrics) {
    Text(dc, line_, {left, gap, right, bottom * 2 / 3}, Dp(hwnd, 25),
         FW_SEMIBOLD, primary, DT_CENTER | DT_WORDBREAK | DT_END_ELLIPSIS);
    Text(dc, next_.empty() ? title_ : next_, {left, bottom * 2 / 3, right, bottom - gap},
         Dp(hwnd, 15), FW_NORMAL, secondary, headline);
  } else if (pane.kind == kMini) {
    Text(dc, title_, {left, gap, right, gap * 4}, Dp(hwnd, 20), FW_SEMIBOLD, primary, headline);
    Text(dc, artist_, {left, gap * 4, right, gap * 6}, Dp(hwnd, 15), FW_NORMAL, secondary, headline);
  } else {
    Text(dc, title_, {left, gap * 2, right, gap * 8}, Dp(hwnd, 40), FW_SEMIBOLD, primary, headline);
    Text(dc, artist_, {left, gap * 8, right, gap * 11}, Dp(hwnd, 20), FW_NORMAL, secondary, headline);
    const LONG baseline = std::max(gap * 12, bottom - gap * 7);
    const LONG width = std::max(0L, right - left);
    const LONG bands = static_cast<LONG>(levels_.size());
    HBRUSH bars = ::CreateSolidBrush(accent_);
    for (LONG i = 0; i < bands; ++i) {
      const LONG x = left + width * i / bands;
      const LONG h = std::max(2L, static_cast<LONG>(levels_[i] * (baseline - gap * 12)));
      const RECT bar{x, baseline - h, std::max(x + 1, left + width * (i + 1) / bands - gap / 3), baseline};
      ::FillRect(dc, &bar, bars);
    }
    ::DeleteObject(bars);
    Text(dc, stage_line_, {left, baseline + gap, right, bottom - gap * 2}, Dp(hwnd, 25),
         FW_SEMIBOLD, primary, headline);
  }
}

LRESULT CALLBACK DesktopSurfaces::WindowProc(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) {
  auto* pane = reinterpret_cast<Pane*>(::GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (message == WM_NCCREATE) {
    const auto* create = reinterpret_cast<CREATESTRUCTW*>(lparam);
    pane = static_cast<Pane*>(create->lpCreateParams);
    pane->hwnd = hwnd;
    ::SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(pane));
  }
  if (!pane) return ::DefWindowProcW(hwnd, message, wparam, lparam);
  auto& owner = *pane->owner;
  switch (message) {
    case WM_CLOSE:
      owner.Hide(*pane);
      return 0;
    case WM_ERASEBKGND:
      return 1;
    case WM_SIZE:
      Layout(*pane);
      return 0;
    case WM_DPICHANGED: {
      const auto* r = reinterpret_cast<RECT*>(lparam);
      ::SetWindowPos(hwnd, nullptr, r->left, r->top, r->right - r->left,
                     r->bottom - r->top, SWP_NOACTIVATE | SWP_NOZORDER);
      return 0;
    }
    case WM_GETMINMAXINFO: {
      auto* info = reinterpret_cast<MINMAXINFO*>(lparam);
      info->ptMinTrackSize = {Dp(hwnd, 320), Dp(hwnd, pane->kind == kStage ? 360 : 172)};
      break;
    }
    case WM_NCHITTEST:
      if (pane->kind == kLyrics && owner.locked_) {
        const auto hit = ::DefWindowProcW(hwnd, message, wparam, lparam);
        if (hit == HTCAPTION || (hit >= HTLEFT && hit <= HTBOTTOMRIGHT)) return HTCLIENT;
        return hit;
      }
      break;
    case WM_COMMAND:
      if (pane->kind == kMini && HIWORD(wparam) == BN_CLICKED &&
          LOWORD(wparam) >= kButton && LOWORD(wparam) < kButton + 3) {
        owner.channel_.InvokeMethod("command", std::make_unique<EncodableValue>(
            std::string(kTransport[LOWORD(wparam) - kButton])));
        return 0;
      }
      break;
    case WM_KEYDOWN:
      if (wparam == VK_ESCAPE) {
        owner.Hide(*pane);
        return 0;
      }
      break;
    case WM_PAINT: {
      PAINTSTRUCT paint{};
      HDC dc = ::BeginPaint(hwnd, &paint);
      RECT bounds{};
      ::GetClientRect(hwnd, &bounds);
      HDC memory = ::CreateCompatibleDC(dc);
      HBITMAP bitmap = memory ? ::CreateCompatibleBitmap(dc, bounds.right, bounds.bottom) : nullptr;
      if (bitmap) {
        const auto previous = ::SelectObject(memory, bitmap);
        owner.Paint(*pane, memory, bounds);
        ::BitBlt(dc, 0, 0, bounds.right, bounds.bottom, memory, 0, 0, SRCCOPY);
        ::SelectObject(memory, previous);
        ::DeleteObject(bitmap);
      } else owner.Paint(*pane, dc, bounds);
      if (memory) ::DeleteDC(memory);
      ::EndPaint(hwnd, &paint);
      return 0;
    }
    case WM_NCDESTROY:
      pane->hwnd = nullptr;
      ::SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
      break;
  }
  return ::DefWindowProcW(hwnd, message, wparam, lparam);
}

std::optional<LRESULT> DesktopSurfaces::HandleMessage(HWND, UINT message, WPARAM, LPARAM) {
  if (message == WM_DISPLAYCHANGE || message == WM_SETTINGCHANGE) {
    for (auto& pane : panes_) if (pane.hwnd && (pane.kind == kStage ||
        !::MonitorFromWindow(pane.hwnd, MONITOR_DEFAULTTONULL))) Position(pane);
    channel_.InvokeMethod("displays", nullptr);
  }
  return std::nullopt;
}
