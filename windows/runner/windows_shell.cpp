#include "windows_shell.h"

#include <commctrl.h>
#include <shellapi.h>
#include <shlobj.h>
#include <wrl/client.h>

#include <string>

#include "utils.h"

namespace {
constexpr ULONG_PTR kFileBatch = 0x424C4D46;
constexpr size_t kMaxBytes = 128 * 1024;
constexpr UINT kMaxFiles = 2048;
constexpr UINT_PTR kDropSubclass = 1;

std::wstring WidePath(const std::string& utf8) {
  if (utf8.empty() || utf8.size() > kMaxBytes ||
      utf8.find('\0') != std::string::npos) return {};
  const int length = static_cast<int>(utf8.size());
  const int count = ::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS,
                                          utf8.data(), length, nullptr, 0);
  if (count == 0) return {};
  std::wstring wide(static_cast<size_t>(count), L'\0');
  if (!::MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, utf8.data(),
                             length, wide.data(), count)) return {};
  // Shell actions only accept fully qualified local drive paths.
  if (wide.size() < 3 || wide[1] != L':' ||
      (wide[2] != L'\\' && wide[2] != L'/') ||
      wide.find(L':', 2) != std::wstring::npos) return {};
  const DWORD capacity = ::GetFullPathNameW(wide.c_str(), 0, nullptr, nullptr);
  if (!capacity) return {};
  std::wstring path(capacity, L'\0');
  const DWORD written = ::GetFullPathNameW(wide.c_str(), capacity,
                                          path.data(), nullptr);
  if (!written || written >= capacity) return {};
  path.resize(written);
  return path;
}

bool Reveal(const std::wstring& path) {
  PIDLIST_ABSOLUTE item = nullptr;
  if (FAILED(::SHParseDisplayName(path.c_str(), nullptr, &item, 0, nullptr))) {
    return false;
  }
  const HRESULT result = ::SHOpenFolderAndSelectItems(item, 0, nullptr, 0);
  ::CoTaskMemFree(item);
  return SUCCEEDED(result);
}

bool Recycle(const std::wstring& path) {
  const DWORD attributes = ::GetFileAttributesW(path.c_str());
  const std::wstring root = path.substr(0, 3);
  if (attributes == INVALID_FILE_ATTRIBUTES ||
      (attributes & (FILE_ATTRIBUTE_DIRECTORY | FILE_ATTRIBUTE_REPARSE_POINT)) ||
      ::GetDriveTypeW(root.c_str()) != DRIVE_FIXED) return false;

  Microsoft::WRL::ComPtr<IFileOperation> operation;
  Microsoft::WRL::ComPtr<IShellItem> item;
  if (FAILED(::CoCreateInstance(CLSID_FileOperation, nullptr, CLSCTX_INPROC_SERVER,
                               IID_PPV_ARGS(operation.GetAddressOf()))) ||
      FAILED(::SHCreateItemFromParsingName(path.c_str(), nullptr,
                                          IID_PPV_ARGS(item.GetAddressOf())))) {
    return false;
  }
  // Keep the shell's warning/confirmation UI for items that cannot be recycled.
  // There is no permanent-delete fallback in the app.
  if (FAILED(operation->SetOperationFlags(FOF_ALLOWUNDO | FOFX_RECYCLEONDELETE)) ||
      FAILED(operation->DeleteItem(item.Get(), nullptr)) ||
      FAILED(operation->PerformOperations())) return false;
  BOOL aborted = FALSE;
  return SUCCEEDED(operation->GetAnyOperationsAborted(&aborted)) && !aborted &&
      ::GetFileAttributesW(path.c_str()) == INVALID_FILE_ATTRIBUTES;
}
}  // namespace

WindowsShell::WindowsShell(HWND child, flutter::BinaryMessenger* messenger)
    : child_(child),
      drop_enabled_(::SetWindowSubclass(child, DropProc, kDropSubclass,
                                         reinterpret_cast<DWORD_PTR>(this)) != FALSE),
      channel_(messenger, "ls.bloomee/windows",
               &flutter::StandardMethodCodec::GetInstance()) {
  if (drop_enabled_) ::DragAcceptFiles(child_, TRUE);
  channel_.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "ready") {
      ready_ = true;
      result->Success();
      auto batches = std::move(pending_);
      pending_.clear();
      for (auto& batch : batches) Deliver(std::move(batch));
      return;
    }
    const bool reveal = call.method_name() == "reveal";
    if (!reveal && call.method_name() != "recycle") {
      result->NotImplemented();
      return;
    }
    const auto* arguments = call.arguments();
    const auto* value = arguments ? std::get_if<std::string>(arguments) : nullptr;
    const auto path = value ? WidePath(*value) : std::wstring();
    result->Success(flutter::EncodableValue(
        !path.empty() && (reveal ? Reveal(path) : Recycle(path))));
  });
}

WindowsShell::~WindowsShell() {
  if (drop_enabled_ && ::IsWindow(child_)) {
    ::DragAcceptFiles(child_, FALSE);
    ::RemoveWindowSubclass(child_, DropProc, kDropSubclass);
  }
  channel_.SetMethodCallHandler(nullptr);
}

bool WindowsShell::ForwardCommandLine(HWND target) {
  int argc = 0;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (!argv) return false;
  std::wstring batch;
  for (int i = 1; i < argc; ++i) {
    std::wstring argument(argv[i]);
    if (argument.empty()) continue;
    if (argument.rfind(L"--", 0) != 0 && argument.rfind(L"file:", 0) != 0) {
      const DWORD capacity = ::GetFullPathNameW(argument.c_str(), 0, nullptr, nullptr);
      if (!capacity) continue;
      std::wstring path(capacity, L'\0');
      const DWORD written = ::GetFullPathNameW(argument.c_str(), capacity,
                                               path.data(), nullptr);
      if (!written || written >= capacity) continue;
      path.resize(written);
      argument = std::move(path);
    }
    batch.append(argument);
    batch.push_back(L'\0');
  }
  ::LocalFree(argv);
  const size_t bytes = batch.size() * sizeof(wchar_t);
  if (!bytes) return true;
  if (bytes > kMaxBytes) return false;
  COPYDATASTRUCT message{kFileBatch, static_cast<DWORD>(bytes), batch.data()};
  DWORD_PTR received = 0;
  return ::SendMessageTimeoutW(target, WM_COPYDATA, 0,
      reinterpret_cast<LPARAM>(&message), SMTO_ABORTIFHUNG | SMTO_BLOCK,
      2000, &received) && received;
}

std::optional<LRESULT> WindowsShell::HandleMessage(UINT message, LPARAM lparam) {
  if (message != WM_COPYDATA) return std::nullopt;
  const auto* data = reinterpret_cast<const COPYDATASTRUCT*>(lparam);
  if (!data || data->dwData != kFileBatch) return std::nullopt;
  if (!data->lpData || !data->cbData || data->cbData > kMaxBytes ||
      data->cbData % sizeof(wchar_t) != 0) return FALSE;
  const auto* text = static_cast<const wchar_t*>(data->lpData);
  const size_t length = data->cbData / sizeof(wchar_t);
  flutter::EncodableList files;
  size_t start = 0;
  for (size_t i = 0; i < length; ++i) {
    if (text[i] != L'\0') continue;
    if (i > start) files.emplace_back(Utf8FromUtf16(text + start));
    if (files.size() > kMaxFiles) return FALSE;
    start = i + 1;
  }
  if (start != length) return FALSE;
  return Deliver(std::move(files)) ? TRUE : FALSE;
}

LRESULT CALLBACK WindowsShell::DropProc(HWND hwnd, UINT message, WPARAM wparam,
                                       LPARAM lparam, UINT_PTR, DWORD_PTR data) {
  if (message != WM_DROPFILES) return ::DefSubclassProc(hwnd, message, wparam, lparam);
  const auto drop = reinterpret_cast<HDROP>(wparam);
  const UINT count = ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  flutter::EncodableList paths;
  for (UINT i = 0; i < count && i < kMaxFiles; ++i) {
    const UINT size = ::DragQueryFileW(drop, i, nullptr, 0);
    if (!size || size > 32767) continue;
    std::wstring path(size + 1, L'\0');
    if (::DragQueryFileW(drop, i, path.data(), size + 1)) {
      paths.emplace_back(Utf8FromUtf16(path.c_str()));
    }
  }
  ::DragFinish(drop);
  static_cast<WindowsShell*>(reinterpret_cast<void*>(data))->Deliver(std::move(paths));
  return 0;
}

bool WindowsShell::Deliver(flutter::EncodableList files) {
  if (files.empty()) return false;
  if (!ready_) {
    if (pending_.size() >= 32) return false;
    pending_.push_back(std::move(files));
  } else {
    channel_.InvokeMethod("files", std::make_unique<flutter::EncodableValue>(std::move(files)));
  }
  return true;
}
