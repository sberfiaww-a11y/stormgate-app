#include "app.h"

#include <dwmapi.h>
#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>
#include <windowsx.h>

#include <algorithm>
#include <cwchar>
#include <optional>
#include <thread>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"
#include "system.h"

namespace {

constexpr UINT kActionMessage = WM_APP + 1;
constexpr UINT kTrayMessage = WM_APP + 2;
constexpr UINT_PTR kShowTimer = 1;
constexpr UINT_PTR kLeaveTimer = 2;
constexpr UINT_PTR kTrayRetryTimer = 3;
constexpr UINT_PTR kProofTimer = 4;
constexpr ULONGLONG kProofLifetimeMs = 120000;
constexpr UINT kTrayRetryLimit = 2000;
constexpr UINT kShowLimit = 6000;    // окно покажется, даже если первый кадр задержался
constexpr UINT kLeaveLimit = 12000;  // столько ждём, пока приложение снимет соединение перед выходом
constexpr DWORD kLinkLimit = 1024;

constexpr COLORREF kNight = RGB(8, 12, 18);
constexpr COLORREF kSnow = RGB(238, 244, 255);
constexpr int kWidth = 420;
constexpr int kHeight = 800;
constexpr int kLeastWidth = 360;
constexpr int kLeastHeight = 600;

int Scale(int size, UINT dpi) { return ::MulDiv(size, static_cast<int>(dpi), USER_DEFAULT_SCREEN_DPI); }

// Match the first native frame to Flutter's platform brightness.
bool LightAppearance() {
  DWORD light = 0;
  DWORD size = sizeof(light);
  return ::RegGetValueW(HKEY_CURRENT_USER,
      L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
      L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &size) == ERROR_SUCCESS && light != 0;
}

void PaintFrame(HWND window, std::optional<bool> appearance = std::nullopt) {
  constexpr DWORD kDarkMode = 20;
  constexpr DWORD kCaptionColor = 35;
  constexpr DWORD kTextColor = 36;
  const bool light = appearance.value_or(LightAppearance());
  const BOOL dark = light ? FALSE : TRUE;
  const COLORREF caption = light ? RGB(228, 232, 237) : kNight;
  const COLORREF text = light ? RGB(10, 21, 36) : kSnow;
  ::DwmSetWindowAttribute(window, kDarkMode, &dark, sizeof(dark));
  ::DwmSetWindowAttribute(window, kCaptionColor, &caption, sizeof(caption));
  ::DwmSetWindowAttribute(window, kTextColor, &text, sizeof(text));
}

const flutter::EncodableValue* Find(const flutter::EncodableValue* map, const char* key) {
  const auto* items = map == nullptr ? nullptr : std::get_if<flutter::EncodableMap>(map);
  if (items == nullptr) return nullptr;
  const auto found = items->find(flutter::EncodableValue(key));
  return found == items->end() ? nullptr : &found->second;
}

std::wstring Text(const flutter::EncodableValue* value) {
  const auto* text = value == nullptr ? nullptr : std::get_if<std::string>(value);
  return text == nullptr ? std::wstring() : Wide(*text);
}

// A stale Flutter label must not keep the tray green while the isolate is asleep or hung.
UINT ProofRemaining(const std::wstring& raw) {
  if (raw.empty()) return 0;
  wchar_t* end = nullptr;
  const ULONGLONG checked = std::wcstoull(raw.c_str(), &end, 10);
  if (checked == 0 || end == nullptr || *end != L'\0') return 0;
  FILETIME file_time;
  ::GetSystemTimeAsFileTime(&file_time);
  ULARGE_INTEGER ticks;
  ticks.LowPart = file_time.dwLowDateTime;
  ticks.HighPart = file_time.dwHighDateTime;
  constexpr ULONGLONG kEpochOffsetMs = 11644473600000ULL;
  const ULONGLONG now = ticks.QuadPart / 10000ULL - kEpochOffsetMs;
  if (checked > now || now - checked >= kProofLifetimeMs) return 0;
  return static_cast<UINT>(kProofLifetimeMs - (now - checked));
}

bool Flag(const flutter::EncodableValue* value) {
  const auto* flag = value == nullptr ? nullptr : std::get_if<bool>(value);
  return flag != nullptr && *flag;
}

}  // namespace

bool App::Open(HINSTANCE instance, const flutter::DartProject& project, bool hidden) {
  taskbar_created_ = ::RegisterWindowMessageW(L"TaskbarCreated");

  WNDCLASSEXW type = {};
  type.cbSize = sizeof(type);
  type.style = CS_HREDRAW | CS_VREDRAW;
  type.lpfnWndProc = App::Receive;
  type.hInstance = instance;
  type.hIcon = ::LoadIconW(instance, MAKEINTRESOURCEW(IDI_APP_ICON));
  type.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
  type.hbrBackground = ::CreateSolidBrush(LightAppearance() ? RGB(228, 232, 237) : kNight);
  type.lpszClassName = kWindowClass;
  if (::RegisterClassExW(&type) == 0) return false;

  // Высокое узкое окно посередине основного экрана. На низком экране оно ниже, но целиком помещается.
  const HMONITOR monitor = ::MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO screen = {};
  screen.cbSize = sizeof(screen);
  ::GetMonitorInfoW(monitor, &screen);
  const UINT dpi = ::FlutterDesktopGetDpiForMonitor(monitor);
  RECT frame = {0, 0, Scale(kWidth, dpi), Scale(kHeight, dpi)};
  ::AdjustWindowRectExForDpi(&frame, WS_OVERLAPPEDWINDOW, FALSE, 0, dpi);
  const int free_width = screen.rcWork.right - screen.rcWork.left;
  const int free_height = screen.rcWork.bottom - screen.rcWork.top;
  const int width = std::min<int>(frame.right - frame.left, free_width);
  const int height = std::min<int>(frame.bottom - frame.top, free_height - Scale(24, dpi));
  const int left = screen.rcWork.left + (free_width - width) / 2;
  const int top = screen.rcWork.top + (free_height - height) / 2;
  if (::CreateWindowExW(0, kWindowClass, L"StormGate", WS_OVERLAPPEDWINDOW, left, top, width, height, nullptr, nullptr, instance, this) == nullptr) {
    return false;
  }
  PaintFrame(window_);

  RECT area = {};
  ::GetClientRect(window_, &area);
  controller_ = std::make_unique<flutter::FlutterViewController>(area.right, area.bottom, project);
  if (controller_->engine() == nullptr || controller_->view() == nullptr) return false;
  RegisterPlugins(controller_->engine());
  channel_ = std::make_unique<flutter::MethodChannel<Value>>(controller_->engine()->messenger(), "stormgate/windows",
                                                             &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const Call& call, Result result) { Answer(call, std::move(result)); });
  content_ = controller_->view()->GetNativeWindow();
  ::SetParent(content_, window_);
  ::MoveWindow(content_, 0, 0, area.right, area.bottom, TRUE);

  const bool available = tray_.Add(instance, window_, kTrayMessage);
  awake_ = !hidden || !available;
  if (!available) ::SetTimer(window_, kTrayRetryTimer, kTrayRetryLimit, nullptr);
  if (awake_) {
    // Окно появляется вместе с первым кадром: пустого тёмного прямоугольника человек не видит.
    controller_->engine()->SetNextFrameCallback([this]() { if (awake_) Show(); });
    controller_->ForceRedraw();
    ::SetTimer(window_, kShowTimer, kShowLimit, nullptr);
  }
  return true;
}

// ---------- окно ----------
LRESULT CALLBACK App::Receive(HWND window, UINT message, WPARAM wparam, LPARAM lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto* created = reinterpret_cast<App*>(reinterpret_cast<const CREATESTRUCTW*>(lparam)->lpCreateParams);
    ::SetWindowLongPtrW(window, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(created));
    created->window_ = window;
  }
  auto* app = reinterpret_cast<App*>(::GetWindowLongPtrW(window, GWLP_USERDATA));
  return app == nullptr ? ::DefWindowProcW(window, message, wparam, lparam) : app->Handle(window, message, wparam, lparam);
}

void App::Post(HWND window, std::function<void()> action) {
  auto parcel = std::make_unique<std::function<void()>>(std::move(action));
  if (::PostMessageW(window, kActionMessage, 0, reinterpret_cast<LPARAM>(parcel.get()))) parcel.release();
}

LRESULT App::Handle(HWND window, UINT message, WPARAM wparam, LPARAM lparam) noexcept {
  // Закрытие, трей и ссылки разбираются до Flutter: он закрыл бы программу вместе с соединением.
  switch (message) {
    case kActionMessage: {
      const std::unique_ptr<std::function<void()>> action(reinterpret_cast<std::function<void()>*>(lparam));
      (*action)();
      return 0;
    }
    case kTrayMessage:
      FromTray(LOWORD(lparam), GET_X_LPARAM(wparam), GET_Y_LPARAM(wparam));
      return 0;
    case kLeave:
      Leave();
      return 0;
    case WM_COPYDATA:
      TakeLink(reinterpret_cast<const COPYDATASTRUCT*>(lparam));
      return TRUE;
    case WM_CLOSE:
      if (leaving_) return 0;
      // Closing a window is not quitting the VPN. A reachable tray entry is
      // mandatory before hiding it. If Explorer is unavailable, keep explicit exit.
      if (tray_.Restore()) {
        Hide();
        if (FirstTime(L"TrayHintV2")) tray_.Remind();
      } else {
        const int answer = ::MessageBoxW(window, L"StormGate cannot show its tray icon. Disconnect and exit instead?\n\n"
            L"Значок StormGate недоступен. Отключиться и выйти?", L"StormGate", MB_ICONQUESTION | MB_YESNO | MB_DEFBUTTON2);
        if (answer == IDYES) Leave();
      }
      return 0;
    case WM_ENDSESSION:
      // Завершение работы Windows. Помощник увидит обрыв канала и вернёт прокси.
      if (wparam != FALSE) ::DestroyWindow(window);
      return 0;
    case WM_TIMER:
      ::KillTimer(window, wparam);
      if (wparam == kShowTimer && awake_) Show();
      if (wparam == kLeaveTimer) ::DestroyWindow(window);
      if (wparam == kProofTimer) ExpireRoute();
      if (wparam == kTrayRetryTimer && !tray_.Restore()) {
        if (!awake_) Show();
        ::SetTimer(window, kTrayRetryTimer, kTrayRetryLimit, nullptr);
      }
      return 0;
    case WM_GETMINMAXINFO: {
      const UINT dpi = ::GetDpiForWindow(window);
      auto* limits = reinterpret_cast<MINMAXINFO*>(lparam);
      limits->ptMinTrackSize = {Scale(kLeastWidth, dpi), Scale(kLeastHeight, dpi)};
      return 0;
    }
    case WM_DESTROY:
      tray_.Remove();
      channel_ = nullptr;
      controller_ = nullptr;
      content_ = nullptr;
      ::PostQuitMessage(0);
      return 0;
    default:
      break;
  }
  if (taskbar_created_ != 0 && message == taskbar_created_) {
    if (!tray_.Restore()) {
      if (!awake_) Show();
      ::SetTimer(window, kTrayRetryTimer, kTrayRetryLimit, nullptr);
    }
    return 0;
  }
  if (controller_ != nullptr) {
    const std::optional<LRESULT> answer = controller_->HandleTopLevelWindowProc(window, message, wparam, lparam);
    if (answer.has_value()) return *answer;
  }
  switch (message) {
    case WM_SETTINGCHANGE:
    case WM_THEMECHANGED:
      PaintFrame(window, appearance_);
      break;
    case WM_FONTCHANGE:
      if (controller_ != nullptr) controller_->engine()->ReloadSystemFonts();
      break;
    case WM_SIZE:
      Stretch();
      return 0;
    case WM_ACTIVATE:
      if (content_ != nullptr && LOWORD(wparam) != WA_INACTIVE) ::SetFocus(content_);
      return 0;
    case WM_DPICHANGED: {
      const auto* place = reinterpret_cast<const RECT*>(lparam);
      ::SetWindowPos(window, nullptr, place->left, place->top, place->right - place->left, place->bottom - place->top,
                     SWP_NOZORDER | SWP_NOACTIVATE);
      return 0;
    }
    default:
      break;
  }
  return ::DefWindowProcW(window, message, wparam, lparam);
}

// Flutter перестаёт рисовать, только когда у содержимого нет размера: так он узнаёт о свёрнутом окне. Спрятанному
// в трей окну размер убираем сами, иначе анимации работали бы впустую.
void App::Stretch() {
  if (content_ == nullptr) return;
  RECT area = {};
  if (awake_) ::GetClientRect(window_, &area);
  ::MoveWindow(content_, 0, 0, area.right, area.bottom, TRUE);
}

void App::Show() {
  ::KillTimer(window_, kShowTimer);
  awake_ = true;
  Stretch();
  ::ShowWindow(window_, ::IsIconic(window_) ? SW_RESTORE : SW_SHOW);
  ::SetForegroundWindow(window_);
  if (listening_) Tell("visibility", L"shown");
}

void App::Hide() {
  ::KillTimer(window_, kShowTimer);
  awake_ = false;
  ::ShowWindow(window_, SW_HIDE);
  Stretch();
  if (listening_) Tell("visibility", L"hidden");
}

// Перед выходом приложение снимает соединение. Если оно не отвечает, помощник уберёт всё сам, когда исчезнет канал.
void App::Leave() {
  if (leaving_) return;
  leaving_ = true;
  if (!listening_) {
    // Dart has not acquired its session yet; no Windows tunnel can have started.
    ::DestroyWindow(window_);
    return;
  }
  // Keep the shutdown observable. In particular never hide before the user can
  // see that accepting Quit stops the active connection.
  if (busy_ && !awake_) Show();
  toggle_enabled_ = false;
  ::SetTimer(window_, kLeaveTimer, kLeaveLimit, nullptr);
  Tell("quit", std::wstring());
}

void App::FromTray(UINT event, int x, int y) {
  if (event == NIN_SELECT || event == NIN_KEYSELECT) Show();
  if (event != WM_CONTEXTMENU) return;
  // Preserve the displayed action through the nested popup message loop.
  const bool was_stop = busy_;
  switch (tray_.Ask(x, y)) {
    case TrayChoice::kOpen:
      Show();
      break;
    case TrayChoice::kToggle:
      if (!leaving_ && toggle_enabled_) Tell(was_stop ? "disconnect" : "connect", std::wstring());
      break;
    case TrayChoice::kQuit:
      Leave();
      break;
    case TrayChoice::kNothing:
      break;
  }
}

void App::TakeLink(const COPYDATASTRUCT* data) {
  if (data == nullptr || data->dwData != kLinkData || data->cbData > kLinkLimit) return;
  Show();
  if (data->lpData == nullptr || data->cbData < sizeof(wchar_t)) return;
  const std::wstring link(static_cast<const wchar_t*>(data->lpData), data->cbData / sizeof(wchar_t));
  if (listening_) {
    Tell("link", link);
  } else {
    link_ = link;
  }
}

// ---------- канал ----------
void App::Tell(const char* event, const std::wstring& text) {
  if (channel_ != nullptr) channel_->InvokeMethod(event, std::make_unique<Value>(Utf8(text)));
}

void App::Answer(const Call& call, Result result) {
  const std::string& name = call.method_name();
  const Value* argument = call.arguments();
  if (name == "device") {
    const Device device = ReadDevice();
    result->Success(Value(flutter::EncodableMap{
        {Value("id"), Value(device.id)},
        {Value("version"), Value(device.version)},
        {Value("model"), Value(device.model)},
        {Value("stopPending"), Value(HasUnconfirmedStop() ? "true" : "false")},
    }));
  } else if (name == "link") {
    listening_ = true;
    if (!awake_) Stretch();
    Tell("visibility", awake_ ? L"shown" : L"hidden");  // раньше сообщать Flutter о скрытом окне бесполезно: он ещё не слушал
    if (link_.empty()) {
      result->Success();
    } else {
      result->Success(Value(Utf8(link_)));
      link_.clear();
    }
  } else if (name == "launch") {
    Launch(argument, std::move(result));
  } else if (name == "recoverStop") {
    const HWND window = window_;
    const std::shared_ptr<flutter::MethodResult<Value>> reply = std::move(result);
    std::thread([window, reply]() {
      const bool recovered = RecoverStoppedProxy();
      Post(window, [reply, recovered]() { reply->Success(Value(recovered)); });
    }).detach();
  } else if (name == "tray") {
    Describe(argument);
    result->Success();
  } else if (name == "open") {
    OpenPage(Text(argument));
    result->Success();
  } else if (name == "save") {
    Save(argument, std::move(result));
  } else if (name == "autostart") {
    result->Success(Value(StartsWithWindows()));
  } else if (name == "setAutostart") {
    SetStartsWithWindows(Flag(argument));
    result->Success();
  } else if (name == "quit") {
    result->Success();
    // Не сразу: сейчас выполняется обращение самого Flutter, разрушать его в этот момент нельзя.
    const HWND window = window_;
    Post(window, [window]() { ::DestroyWindow(window); });
  } else {
    result->NotImplemented();
  }
}

// Запрос прав администратора ждёт ответа человека, поэтому окно в это время работает как обычно.
void App::Launch(const Value* arguments, Result result) {
  const bool elevated = Flag(Find(arguments, "elevated"));
  std::wstring line;
  const Value* list = Find(arguments, "arguments");
  if (const auto* items = list == nullptr ? nullptr : std::get_if<flutter::EncodableList>(list)) {
    for (const Value& item : *items) line += (line.empty() ? L"" : L" ") + Text(&item);
  }
  const HWND window = window_;
  const std::shared_ptr<flutter::MethodResult<Value>> reply = std::move(result);
  std::thread([window, elevated, line, reply]() {
    const HRESULT ready = ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    const std::string outcome = LaunchHelper(window, elevated, line);
    if (SUCCEEDED(ready)) ::CoUninitialize();
    Post(window, [reply, outcome]() { reply->Success(Value(outcome)); });
  }).detach();
}

// Диалог открывается после обращения Flutter, а не внутри него: пока он открыт, программу могут закрыть.
void App::Save(const Value* arguments, Result result) {
  const std::wstring name = Text(Find(arguments, "name"));
  const std::string text = Utf8(Text(Find(arguments, "text")));
  const std::shared_ptr<flutter::MethodResult<Value>> reply = std::move(result);
  Post(window_, [this, name, text, reply]() {
    const bool saved = SaveText(window_, name, text);
    if (channel_ == nullptr) return;
    if (saved) {
      reply->Success();
    } else {
      reply->Error("save", "The file was not written");
    }
  });
}

void App::ExpireRoute() {
  ::KillTimer(window_, kProofTimer);
  if (last_tray_labels_.on) {
    // A queued WM_TIMER from the previous proof must not invalidate a newer one.
    const UINT remaining = ProofRemaining(proof_checked_at_);
    if (remaining > 0 && ::SetTimer(window_, kProofTimer, remaining, nullptr) != 0) return;
    last_tray_labels_.on = false;
    last_tray_labels_.status = route_unavailable_;
    tray_.Describe(last_tray_labels_);
  }
}

void App::Describe(const Value* arguments) {
  const std::wstring state = Text(Find(arguments, "state"));
  busy_ = !state.empty() && state != L"off";
  TrayLabels labels;
  const bool running = state == L"on";
  const std::wstring appearance = Text(Find(arguments, "appearance"));
  appearance_ = appearance == L"day" ? std::optional<bool>(true) :
      appearance == L"night" ? std::optional<bool>(false) : std::nullopt;
  PaintFrame(window_, appearance_);
  const bool ready = Text(Find(arguments, "ready")) == L"true";
  toggle_enabled_ = ready && !leaving_ && (state != L"stopping" || Text(Find(arguments, "retryStop")) == L"true") &&
      (busy_ || Text(Find(arguments, "signedIn")) == L"true");
  const bool claims_verified = running && Text(Find(arguments, "route")) == L"verified";
  proof_checked_at_ = Text(Find(arguments, "routeCheckedAt"));
  const UINT remaining = claims_verified ? ProofRemaining(proof_checked_at_) : 0;
  labels.on = remaining > 0;
  labels.active = busy_;
  labels.toggle_enabled = toggle_enabled_;
  labels.location = Text(Find(arguments, "title"));
  labels.status = Text(Find(arguments, state == L"stopping" ? "stopping" : running ? "on" : busy_ ? "connecting" : "off"));
  labels.toggle = Text(Find(arguments, busy_ ? "disconnect" : "connect"));
  labels.open = Text(Find(arguments, "open"));
  labels.quit = Text(Find(arguments, "quit"));
  labels.hint = Text(Find(arguments, "hint"));
  route_unavailable_ = Text(Find(arguments, "unavailable"));
  if (claims_verified && !labels.on) labels.status = route_unavailable_;
  ::KillTimer(window_, kProofTimer);
  if (labels.on && ::SetTimer(window_, kProofTimer, remaining, nullptr) == 0) {
    labels.on = false;
    labels.status = route_unavailable_;
  }
  last_tray_labels_ = labels;
  tray_.Describe(labels);
  if (!tray_.Available()) {
    if (!awake_) Show();
    ::SetTimer(window_, kTrayRetryTimer, kTrayRetryLimit, nullptr);
  }
}
