#include <flutter/dart_project.h>

#include <windows.h>

#include <shellapi.h>

#include <cstdlib>
#include <string>
#include <utility>

#include "app.h"
#include "system.h"

namespace {

struct Start {
  std::wstring link;
  bool minimized = false;
};

Start ReadStart() {
  Start start;
  int count = 0;
  wchar_t** items = ::CommandLineToArgvW(::GetCommandLineW(), &count);
  if (items == nullptr) return start;
  for (int i = 1; i < count; ++i) {
    const std::wstring item(items[i]);
    if (item == L"--minimized") start.minimized = true;
    if (item.rfind(L"stormgate:", 0) == 0 && item.size() < 256) start.link = item;
  }
  ::LocalFree(items);
  return start;
}

// Программа уже открыта: передаём ей ссылку или просим показать окно. Первая копия могла ещё не создать своё окно.
void HandOver(const Start& start) {
  for (int attempt = 0; attempt < 50; ++attempt) {
    const HWND window = ::FindWindowW(App::kWindowClass, nullptr);
    if (window != nullptr) {
      DWORD process = 0;
      ::GetWindowThreadProcessId(window, &process);
      ::AllowSetForegroundWindow(process);
      COPYDATASTRUCT data = {};
      data.dwData = App::kLinkData;
      data.cbData = static_cast<DWORD>(start.link.size() * sizeof(wchar_t));
      data.lpData = const_cast<wchar_t*>(start.link.data());
      DWORD_PTR answer = 0;
      ::SendMessageTimeoutW(window, WM_COPYDATA, 0, reinterpret_cast<LPARAM>(&data), SMTO_ABORTIFHUNG, 5000, &answer);
      return;
    }
    ::Sleep(100);
  }
}

}  // namespace

int APIENTRY wWinMain(HINSTANCE instance, HINSTANCE, wchar_t*, int) {
  const Start start = ReadStart();
  // Имя знает и установщик: пока программа открыта, её файлы он не заменяет.
  const HANDLE single = ::CreateMutexW(nullptr, FALSE, L"Local\\StormGate.App");
  if (single != nullptr && ::GetLastError() == ERROR_ALREADY_EXISTS) {
    if (!start.minimized) HandOver(start);
    ::CloseHandle(single);
    return EXIT_SUCCESS;
  }
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
  RepairProxy();
  RegisterApp();

  int result = EXIT_FAILURE;
  {
    const flutter::DartProject project(L"data");
    App app(start.link);
    if (app.Open(instance, project, start.minimized)) {
      MSG message = {};
      while (::GetMessageW(&message, nullptr, 0, 0) > 0) {
        ::TranslateMessage(&message);
        ::DispatchMessageW(&message);
      }
      result = EXIT_SUCCESS;
    }
  }
  ::CoUninitialize();
  if (single != nullptr) ::CloseHandle(single);
  return result;
}
