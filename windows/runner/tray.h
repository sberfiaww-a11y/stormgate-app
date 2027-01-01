#pragma once

#include <windows.h>

#include <shellapi.h>

#include <string>

// Подписи приходят из приложения на выбранном языке.
struct TrayLabels {
  std::wstring location;
  std::wstring status;
  std::wstring toggle;
  std::wstring open;
  std::wstring quit;
  std::wstring hint;
  bool on = false;
  bool active = false;
  bool toggle_enabled = false;
};

enum class TrayChoice : UINT { kNothing = 0, kOpen = 1, kToggle = 2, kQuit = 3 };

// Значок рядом с часами: цвет показывает состояние, меню включает и выключает соединение.
class Tray {
 public:
  Tray() = default;
  Tray(const Tray&) = delete;
  Tray& operator=(const Tray&) = delete;
  ~Tray() { Remove(); }

  // Нажатия приходят окну window сообщением message.
  bool Add(HINSTANCE instance, HWND window, UINT message);
  // Проводник перезапустился и забыл все значки.
  bool Restore();
  bool Available() const { return added_; }
  void Remove();
  void Describe(const TrayLabels& labels);
  // Напоминание, что программа не закрылась.
  void Remind();
  TrayChoice Ask(int x, int y) const;

 private:
  NOTIFYICONDATAW Data() const;

  HWND window_ = nullptr;
  UINT message_ = 0;
  HICON on_ = nullptr;
  HICON off_ = nullptr;
  TrayLabels labels_;
  bool added_ = false;
};
