#pragma once

#include <windows.h>

#include <string>

// Всё, что приложение берёт у Windows: сведения об устройстве, реестр, запуск помощника, сохранение файла.

std::wstring Wide(const std::string& text);
std::string Utf8(const std::wstring& text);

struct Device {
  std::string id;       // отпечаток, исходный номер из него не восстановить
  std::string version;  // 10 или 11
  std::string model;
};
Device ReadDevice();

// Запускает StormGateCore.exe. При elevated Windows спрашивает права администратора, поэтому вызов может ждать ответа
// человека. Результат: ok, declined, missing или failed.
std::string LaunchHelper(HWND owner, bool elevated, const std::wstring& arguments, bool wait = false);

// Explicit normal-user cleanup before removing the machine-wide installation.
bool PrepareUserRemoval();

// Возвращает прежний прокси, если прошлый раз завершился сбоем.
void RepairProxy();

// Confirm absence of the owned helper and restore only StormGate's own
// saved proxy snapshot. Never terminate a process by name or PID.
bool RecoverStoppedProxy();

// Read-only startup status. No saved settings or user proxy are modified.
bool HasUnconfirmedStop();

// Привязывает ссылки stormgate:// и запись автозапуска к этому файлу: переносную версию могли переместить.
void RegisterApp();

bool StartsWithWindows();
void SetStartsWithWindows(bool enabled);

// true только в первый раз за всё время: для подсказок, которые незачем повторять.
bool FirstTime(const wchar_t* name);

// Открывает страницу в браузере. Другие виды адресов не открываются.
void OpenPage(const std::wstring& address);

// Спрашивает место и сохраняет текст. false: записать не удалось. Отмена не считается ошибкой.
bool SaveText(HWND owner, const std::wstring& name, const std::string& text);
