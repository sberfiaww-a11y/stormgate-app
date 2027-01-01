#include "proxy.h"
#include "protocol.h"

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

LSTATUS ReadText(HKEY root, const wchar_t* path, const wchar_t* name, std::wstring* value) {
  DWORD bytes = 0;
  const LSTATUS measured = ::RegGetValueW(root, path, name, RRF_RT_REG_SZ, nullptr, nullptr, &bytes);
  if (measured != ERROR_SUCCESS) return measured;
  if (bytes < sizeof(wchar_t)) return ERROR_INVALID_DATA;
  std::vector<wchar_t> buffer(bytes / sizeof(wchar_t) + 1, L'\0');
  const LSTATUS read = ::RegGetValueW(root, path, name, RRF_RT_REG_SZ, nullptr, buffer.data(), &bytes);
  if (read == ERROR_SUCCESS) *value = buffer.data();
  return read;
}

std::wstring OwnPath() {
  std::vector<wchar_t> buffer(32768, L'\0');
  const DWORD length = ::GetModuleFileNameW(nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
  return std::wstring(buffer.data(), length);
}

bool Forget();

bool Save(const ProxySettings& settings, const std::wstring& ours, const std::wstring& oursBypass) {
  HKEY key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, kSaved, 0, nullptr, 0, KEY_SET_VALUE, nullptr, &key, nullptr) != ERROR_SUCCESS) return false;
  const bool saved = ::RegSetValueExW(key, L"Flags", 0, REG_DWORD, reinterpret_cast<const BYTE*>(&settings.flags), sizeof(DWORD)) == ERROR_SUCCESS &&
                     WriteText(key, L"Server", settings.server) && WriteText(key, L"Bypass", settings.bypass) &&
                     WriteText(key, L"Script", settings.script) && WriteText(key, L"OursBypass", oursBypass) &&
                     WriteText(key, L"Ours", ours);
  ::RegCloseKey(key);
  if (!saved) {
    Forget();  // Apply has not run; this is a new, incomplete backup.
    return false;
  }
  bool recoverable = false;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, kRunOnce, 0, nullptr, 0, KEY_SET_VALUE, nullptr, &key, nullptr) == ERROR_SUCCESS) {
    recoverable = WriteText(key, kRunOnceName, L"\"" + OwnPath() + L"\" --restore-proxy");
    ::RegCloseKey(key);
  }
  if (!recoverable) Forget();
  return recoverable;
}

bool Forget() {
  const LSTATUS removed = ::RegDeleteKeyW(HKEY_CURRENT_USER, kSaved);
  if (removed != ERROR_SUCCESS && removed != ERROR_FILE_NOT_FOUND && removed != ERROR_PATH_NOT_FOUND) return false;
  ::RegDeleteKeyValueW(HKEY_CURRENT_USER, kRunOnce, kRunOnceName);
  return true;
}

}  // namespace

bool EnableProxy(const std::wstring& server, const std::wstring& bypass) {
  return EnableProxyTransaction(
      RestoreProxy,
      [&]() {
        ProxySettings before;
        return Query(&before) && Save(before, server, bypass);
      },
      [&]() {
        ProxySettings ours;
        ours.flags = PROXY_TYPE_DIRECT | PROXY_TYPE_PROXY;
        ours.server = server;
        ours.bypass = bypass;
        return Apply(ours);
      });
}

bool RestoreProxy() {
  std::wstring ours;
  const LSTATUS found = ReadText(HKEY_CURRENT_USER, kSaved, L"Ours", &ours);
  if (found == ERROR_FILE_NOT_FOUND || found == ERROR_PATH_NOT_FOUND) return true;
  if (found != ERROR_SUCCESS || ours.empty()) return false;
  ProxySettings now;
  if (!Query(&now)) return false;  // Keep the original backup for a later retry.
  // The user's replacement/disabled proxy is never overwritten. The same
  // server with changed flags, bypass or PAC is ambiguous; retain the saved
  // snapshot and do not claim restoration. Legacy snapshots lack OursBypass.
  std::wstring oursBypass;
  const bool snapshotPresent = ReadText(HKEY_CURRENT_USER, kSaved, L"OursBypass", &oursBypass) == ERROR_SUCCESS;
  const auto decision = DecideProxyRestore(now.server == ours, (now.flags & PROXY_TYPE_PROXY) != 0, snapshotPresent,
      now.flags == (PROXY_TYPE_DIRECT | PROXY_TYPE_PROXY), now.bypass == oursBypass, now.script.empty());
  if (decision == ProxyRestoreDecision::kUnconfirmed) return false;
  if (decision == ProxyRestoreDecision::kRestore) {
    ProxySettings before;
    DWORD size = sizeof(DWORD);
    if (::RegGetValueW(HKEY_CURRENT_USER, kSaved, L"Flags", RRF_RT_REG_DWORD, nullptr, &before.flags, &size) != ERROR_SUCCESS ||
        ReadText(HKEY_CURRENT_USER, kSaved, L"Server", &before.server) != ERROR_SUCCESS ||
        ReadText(HKEY_CURRENT_USER, kSaved, L"Bypass", &before.bypass) != ERROR_SUCCESS ||
        ReadText(HKEY_CURRENT_USER, kSaved, L"Script", &before.script) != ERROR_SUCCESS ||
        !Apply(before)) return false;
  }
  return Forget();
}
