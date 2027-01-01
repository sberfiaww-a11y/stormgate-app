#pragma once

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <windows.h>

#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <utility>

#include "tray.h"

// Окно, значок в трее и канал stormgate/windows. Соединением управляет код на Dart, здесь только то, что умеет система.
class App {
 public:
  static constexpr wchar_t kWindowClass[] = L"StormGateWindow";
  // Вид данных WM_COPYDATA: ссылка от второй копии программы. Пустая ссылка просит показать окно.
  static constexpr ULONG_PTR kLinkData = 0x53474C4B;
  // Просьба закрыться, которую присылает установщик.
  static constexpr UINT kLeave = WM_APP + 3;

  explicit App(std::wstring link) : link_(std::move(link)) {}
  App(const App&) = delete;
  App& operator=(const App&) = delete;

  // hidden: запуск вместе с Windows, виден только значок в трее.
  bool Open(HINSTANCE instance, const flutter::DartProject& project, bool hidden);

 private:
  using Value = flutter::EncodableValue;
  using Call = flutter::MethodCall<Value>;
  using Result = std::unique_ptr<flutter::MethodResult<Value>>;

  static LRESULT CALLBACK Receive(HWND window, UINT message, WPARAM wparam, LPARAM lparam) noexcept;
  // Выполняет действие в главном потоке после текущего сообщения.
  static void Post(HWND window, std::function<void()> action);

  LRESULT Handle(HWND window, UINT message, WPARAM wparam, LPARAM lparam) noexcept;
  void Answer(const Call& call, Result result);
  void Launch(const Value* arguments, Result result);
  void Save(const Value* arguments, Result result);
  void Describe(const Value* arguments);
  void ExpireRoute();
  void Tell(const char* event, const std::wstring& text);
  void FromTray(UINT event, int x, int y);
  void TakeLink(const COPYDATASTRUCT* data);
  void Stretch();
  void Show();
  void Hide();
  void Leave();

  HWND window_ = nullptr;
  HWND content_ = nullptr;
  UINT taskbar_created_ = 0;
  Tray tray_;
  TrayLabels last_tray_labels_;
  std::wstring route_unavailable_;
  std::wstring proof_checked_at_;
  std::unique_ptr<flutter::FlutterViewController> controller_;
  std::unique_ptr<flutter::MethodChannel<Value>> channel_;
  // Ссылка, которой открыли программу. Код на Dart заберёт её, когда будет готов слушать.
  std::wstring link_;
  bool listening_ = false;
  // Окно на экране или вот-вот появится.
  bool awake_ = true;
  bool busy_ = false;
  bool leaving_ = false;
  std::optional<bool> appearance_;
  bool toggle_enabled_ = false;
};
