#include "proxy.h"

#include <windows.h>
#include <wininet.h>

#include <vector>

namespace {

constexpr wchar_t kSaved[] = L"Software\\StormGate\\Proxy";
constexpr wchar_t kRunOnce[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\RunOnce";
constexpr wchar_t kRunOnceName[] = L"StormGateProxy";

struct ProxySettings {
  DWORD flags = PROXY_TYPE_DIRECT;
  std::wstring server;
  std::wstring bypass;
  std::wstring script;
};

std::wstring TakeString(wchar_t* text) {
  if (text == nullptr) return std::wstring();
  std::wstring copy(text);
  ::GlobalFree(text);
  return copy;
}

bool Query(ProxySettings* settings) {
  INTERNET_PER_CONN_OPTIONW options[4] = {};
  options[0].dwOption = INTERNET_PER_CONN_FLAGS_UI;
  options[1].dwOption = INTERNET_PER_CONN_PROXY_SERVER;
  options[2].dwOption = INTERNET_PER_CONN_PROXY_BYPASS;
  options[3].dwOption = INTERNET_PER_CONN_AUTOCONFIG_URL;
  INTERNET_PER_CONN_OPTION_LISTW list = {};
  list.dwSize = sizeof(list);
  list.dwOptionCount = 4;
  list.pOptions = options;
  DWORD size = sizeof(list);
  if (!::InternetQueryOptionW(nullptr, INTERNET_OPTION_PER_CONNECTION_OPTION, &list, &size)) return false;
  settings->flags = options[0].Value.dwValue;
  settings->server = TakeString(options[1].Value.pszValue);
  settings->bypass = TakeString(options[2].Value.pszValue);
  settings->script = TakeString(options[3].Value.pszValue);
  return true;
}

bool Apply(ProxySettings settings) {
  INTERNET_PER_CONN_OPTIONW options[4] = {};
  options[0].dwOption = INTERNET_PER_CONN_FLAGS;
  options[0].Value.dwValue = settings.flags;
  options[1].dwOption = INTERNET_PER_CONN_PROXY_SERVER;
  options[1].Value.pszValue = settings.server.data();
  options[2].dwOption = INTERNET_PER_CONN_PROXY_BYPASS;
  options[2].Value.pszValue = settings.bypass.data();
  options[3].dwOption = INTERNET_PER_CONN_AUTOCONFIG_URL;
  options[3].Value.pszValue = settings.script.data();
  INTERNET_PER_CONN_OPTION_LISTW list = {};
  list.dwSize = sizeof(list);
  list.dwOptionCount = 4;
  list.pOptions = options;
  if (!::InternetSetOptionW(nullptr, INTERNET_OPTION_PER_CONNECTION_OPTION, &list, sizeof(list))) return false;
  // Открытые программы узнают о перемене сразу, без перезапуска.
  ::InternetSetOptionW(nullptr, INTERNET_OPTION_SETTINGS_CHANGED, nullptr, 0);
  ::InternetSetOptionW(nullptr, INTERNET_OPTION_REFRESH, nullptr, 0);
  return true;
}

bool WriteText(HKEY key, const wchar_t* name, const std::wstring& value) {
  const DWORD bytes = static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t));
  return ::RegSetValueExW(key, name, 0, REG_SZ, reinterpret_cast<const BYTE*>(value.c_str()), bytes) == ERROR_SUCCESS;
}

std::wstring ReadText(HKEY root, const wchar_t* path, const wchar_t* name) {
  DWORD bytes = 0;
  if (::RegGetValueW(root, path, name, RRF_RT_REG_SZ, nullptr, nullptr, &bytes) != ERROR_SUCCESS || bytes == 0) return std::wstring();
  std::vector<wchar_t> buffer(bytes / sizeof(wchar_t) + 1, L'\0');
  if (::RegGetValueW(root, path, name, RRF_RT_REG_SZ, nullptr, buffer.data(), &bytes) != ERROR_SUCCESS) return std::wstring();
  return std::wstring(buffer.data());
}

std::wstring OwnPath() {
  std::vector<wchar_t> buffer(32768, L'\0');
  const DWORD length = ::GetModuleFileNameW(nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
  return std::wstring(buffer.data(), length);
}

bool Save(const ProxySettings& settings, const std::wstring& ours) {
  HKEY key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, kSaved, 0, nullptr, 0, KEY_SET_VALUE, nullptr, &key, nullptr) != ERROR_SUCCESS) return false;
  const bool saved = ::RegSetValueExW(key, L"Flags", 0, REG_DWORD, reinterpret_cast<const BYTE*>(&settings.flags), sizeof(DWORD)) == ERROR_SUCCESS &&
                     WriteText(key, L"Server", settings.server) && WriteText(key, L"Bypass", settings.bypass) &&
                     WriteText(key, L"Script", settings.script) && WriteText(key, L"Ours", ours);
  ::RegCloseKey(key);
  if (!saved) return false;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, kRunOnce, 0, nullptr, 0, KEY_SET_VALUE, nullptr, &key, nullptr) == ERROR_SUCCESS) {
    WriteText(key, kRunOnceName, L"\"" + OwnPath() + L"\" --restore-proxy");
    ::RegCloseKey(key);
  }
  return true;
}

void Forget() {
  ::RegDeleteKeyValueW(HKEY_CURRENT_USER, kRunOnce, kRunOnceName);
  ::RegDeleteKeyW(HKEY_CURRENT_USER, kSaved);
}

}  // namespace

bool EnableProxy(const std::wstring& server, const std::wstring& bypass) {
  RestoreProxy();  // след прошлого сбоя нельзя принять за настройки человека
  ProxySettings before;
  if (!Query(&before) || !Save(before, server)) return false;
  ProxySettings ours;
  ours.flags = PROXY_TYPE_DIRECT | PROXY_TYPE_PROXY;
  ours.server = server;
  ours.bypass = bypass;
  if (Apply(ours)) return true;
  RestoreProxy();
  return false;
}

void RestoreProxy() {
  const std::wstring ours = ReadText(HKEY_CURRENT_USER, kSaved, L"Ours");
  if (ours.empty()) return;
  ProxySettings now;
  if (!Query(&now)) return;  // система не ответила: запись остаётся, иначе вернуть прежний прокси было бы нечем
  // Человек мог сам сменить прокси, пока приложение работало. Его выбор не трогаем.
  if (now.server == ours) {
    ProxySettings before;
    DWORD size = sizeof(DWORD);
    if (::RegGetValueW(HKEY_CURRENT_USER, kSaved, L"Flags", RRF_RT_REG_DWORD, nullptr, &before.flags, &size) != ERROR_SUCCESS) {
      before.flags = PROXY_TYPE_DIRECT;
    }
    before.server = ReadText(HKEY_CURRENT_USER, kSaved, L"Server");
    before.bypass = ReadText(HKEY_CURRENT_USER, kSaved, L"Bypass");
    before.script = ReadText(HKEY_CURRENT_USER, kSaved, L"Script");
    if (!Apply(before)) return;  // запись остаётся, следующая попытка будет при входе в Windows
  }
  Forget();
}
