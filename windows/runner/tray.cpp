#include "tray.h"

#include "resource.h"

namespace {

HICON SmallIcon(HINSTANCE instance, int id) {
  return static_cast<HICON>(::LoadImageW(instance, MAKEINTRESOURCEW(id), IMAGE_ICON, ::GetSystemMetrics(SM_CXSMICON),
                                         ::GetSystemMetrics(SM_CYSMICON), LR_DEFAULTCOLOR));
}

void AddItem(HMENU menu, TrayChoice choice, const std::wstring& text, bool enabled = true) {
  if (!text.empty()) ::AppendMenuW(menu, MF_STRING | (enabled ? 0 : MF_GRAYED), static_cast<UINT_PTR>(choice), text.c_str());
}

}  // namespace

bool Tray::Add(HINSTANCE instance, HWND window, UINT message) {
  window_ = window;
  message_ = message;
  on_ = SmallIcon(instance, IDI_TRAY_ON);
  off_ = SmallIcon(instance, IDI_TRAY_OFF);
  return Restore();
}

bool Tray::Restore() {
  if (window_ == nullptr || on_ == nullptr || off_ == nullptr) return false;
  NOTIFYICONDATAW data = Data();
  added_ = ::Shell_NotifyIconW(NIM_ADD, &data) != FALSE;
  // A previously added icon may have survived the Explorer message or retry.
  if (!added_) added_ = ::Shell_NotifyIconW(NIM_MODIFY, &data) != FALSE;
  if (added_ && !::Shell_NotifyIconW(NIM_SETVERSION, &data)) {
    // This runner interprets NOTIFYICON_VERSION_4 callbacks only. Don't hide the
    // user's only window if Windows cannot provide the corresponding tray target.
    ::Shell_NotifyIconW(NIM_DELETE, &data);
    added_ = false;
  }
  return added_;
}

void Tray::Remove() {
  if (window_ == nullptr) return;
  NOTIFYICONDATAW data = Data();
  ::Shell_NotifyIconW(NIM_DELETE, &data);
  added_ = false;
  window_ = nullptr;
  if (on_ != nullptr) ::DestroyIcon(on_);
  if (off_ != nullptr) ::DestroyIcon(off_);
  on_ = off_ = nullptr;
}

void Tray::Describe(const TrayLabels& labels) {
  labels_ = labels;
  if (window_ == nullptr) return;
  NOTIFYICONDATAW data = Data();
  added_ = ::Shell_NotifyIconW(NIM_MODIFY, &data) != FALSE;
  if (!added_) Restore();
}

void Tray::Remind() {
  if (window_ == nullptr || !added_ || labels_.hint.empty()) return;
  NOTIFYICONDATAW data = Data();
  data.uFlags |= NIF_INFO;
  data.dwInfoFlags = NIIF_RESPECT_QUIET_TIME;
  ::wcsncpy_s(data.szInfoTitle, L"StormGate", _TRUNCATE);
  ::wcsncpy_s(data.szInfo, labels_.hint.c_str(), _TRUNCATE);
  ::Shell_NotifyIconW(NIM_MODIFY, &data);
}

TrayChoice Tray::Ask(int x, int y) const {
  const HMENU menu = ::CreatePopupMenu();
  if (menu == nullptr) return TrayChoice::kNothing;
  if (!labels_.status.empty()) {
    const std::wstring state = labels_.location.empty() ? labels_.status : labels_.status + L" · " + labels_.location;
    ::AppendMenuW(menu, MF_STRING | MF_DISABLED, 0, state.c_str());
    ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  }
  AddItem(menu, TrayChoice::kToggle, labels_.toggle, labels_.toggle_enabled);
  AddItem(menu, TrayChoice::kOpen, labels_.open.empty() ? L"StormGate" : labels_.open);
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AddItem(menu, TrayChoice::kQuit, labels_.quit.empty() ? L"Quit" : labels_.quit);
  ::SetMenuDefaultItem(menu, static_cast<UINT>(TrayChoice::kOpen), FALSE);
  // Без активного окна меню не закрылось бы щелчком мимо него.
  ::SetForegroundWindow(window_);
  const UINT side = static_cast<UINT>(::GetSystemMetrics(SM_MENUDROPALIGNMENT) != 0 ? TPM_RIGHTALIGN : TPM_LEFTALIGN);
  const BOOL picked = ::TrackPopupMenuEx(menu, side | TPM_BOTTOMALIGN | TPM_RIGHTBUTTON | TPM_RETURNCMD | TPM_NONOTIFY, x, y, window_, nullptr);
  ::PostMessageW(window_, WM_NULL, 0, 0);
  ::DestroyMenu(menu);
  return static_cast<TrayChoice>(picked);
}

NOTIFYICONDATAW Tray::Data() const {
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = window_;
  data.uID = 1;
  data.uVersion = NOTIFYICON_VERSION_4;
  data.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  data.uCallbackMessage = message_;
  data.hIcon = labels_.on ? on_ : off_;
  std::wstring tip = L"StormGate";
  if (!labels_.status.empty()) tip += L" · " + labels_.status;
  if (labels_.active && !labels_.location.empty()) tip += L"\n" + labels_.location;
  ::wcsncpy_s(data.szTip, tip.c_str(), _TRUNCATE);
  return data;
}
