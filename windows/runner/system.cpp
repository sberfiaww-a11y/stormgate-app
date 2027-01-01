#include "system.h"

#include <commdlg.h>
#include <shellapi.h>
#include <shlobj.h>

#include <algorithm>
#include <cwchar>
#include <vector>

#include "shared/digest.h"

namespace {

constexpr wchar_t kOwn[] = L"Software\\StormGate";
constexpr wchar_t kSavedProxy[] = L"Software\\StormGate\\Proxy";
constexpr wchar_t kScheme[] = L"Software\\Classes\\stormgate";
constexpr wchar_t kRun[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr wchar_t kRunSwitch[] = L"Software\\Microsoft\\Windows\\CurrentVersion\\Explorer\\StartupApproved\\Run";
constexpr wchar_t kRunName[] = L"StormGate";
constexpr wchar_t kHelper[] = L"StormGateCore.exe";
constexpr size_t kLongPath = 32768;

std::wstring ReadText(HKEY root, const wchar_t* path, const wchar_t* name) {
  constexpr DWORD kFlags = RRF_RT_REG_SZ | RRF_SUBKEY_WOW6464KEY;
  DWORD bytes = 0;
  if (::RegGetValueW(root, path, name, kFlags, nullptr, nullptr, &bytes) != ERROR_SUCCESS || bytes == 0) return std::wstring();
  std::vector<wchar_t> buffer(bytes / sizeof(wchar_t) + 1, L'\0');
  if (::RegGetValueW(root, path, name, kFlags, nullptr, buffer.data(), &bytes) != ERROR_SUCCESS) return std::wstring();
  return std::wstring(buffer.data());
}

void WriteText(const std::wstring& path, const wchar_t* name, const std::wstring& value) {
  const DWORD bytes = static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t));
  ::RegSetKeyValueW(HKEY_CURRENT_USER, path.c_str(), name, REG_SZ, value.c_str(), bytes);
}

std::wstring OwnFile() {
  std::vector<wchar_t> buffer(kLongPath, L'\0');
  const DWORD length = ::GetModuleFileNameW(nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
  return std::wstring(buffer.data(), length);
}

std::wstring OwnFolder() {
  const std::wstring file = OwnFile();
  return file.substr(0, file.find_last_of(L'\\'));
}

std::wstring Quoted(const std::wstring& text) { return L"\"" + text + L"\""; }

std::wstring RunCommand() { return Quoted(OwnFile()) + L" --minimized"; }

bool Missing(DWORD error) { return error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND; }

bool RegularDirectory(const std::wstring& path) {
  const DWORD attributes = ::GetFileAttributesW(path.c_str());
  return attributes != INVALID_FILE_ATTRIBUTES && (attributes & FILE_ATTRIBUTE_DIRECTORY) != 0 &&
      (attributes & FILE_ATTRIBUTE_REPARSE_POINT) == 0;
}

// Remove only an explicitly named StormGate directory in the current user's
// known folder. Never follow a symlink or junction during recursive cleanup.
bool RemoveOwnTree(const std::wstring& path) {
  const DWORD attributes = ::GetFileAttributesW(path.c_str());
  if (attributes == INVALID_FILE_ATTRIBUTES) return Missing(::GetLastError());
  if ((attributes & FILE_ATTRIBUTE_REPARSE_POINT) != 0) return false;
  if ((attributes & FILE_ATTRIBUTE_DIRECTORY) == 0) return ::DeleteFileW(path.c_str()) != FALSE;
  WIN32_FIND_DATAW entry = {};
  const HANDLE entries = ::FindFirstFileW((path + L"\\*").c_str(), &entry);
  bool ok = true;
  if (entries != INVALID_HANDLE_VALUE) {
    do {
      const std::wstring name = entry.cFileName;
      if (name != L"." && name != L".." && !RemoveOwnTree(path + L"\\" + name)) ok = false;
    } while (::FindNextFileW(entries, &entry));
    if (::GetLastError() != ERROR_NO_MORE_FILES) ok = false;
    ::FindClose(entries);
  } else if (!Missing(::GetLastError())) {
    ok = false;
  }
  return ok && ::RemoveDirectoryW(path.c_str()) != FALSE;
}

bool RemoveUserStorage(REFKNOWNFOLDERID folder, const std::wstring& relative) {
  PWSTR raw = nullptr;
  if (FAILED(::SHGetKnownFolderPath(folder, KF_FLAG_DEFAULT, nullptr, &raw)) || raw == nullptr) return false;
  const std::wstring root(raw);
  ::CoTaskMemFree(raw);
  if (!RegularDirectory(root)) return false;
  const size_t slash = relative.find(L'\\');
  if (slash != std::wstring::npos) {
    const std::wstring parent = root + L"\\" + relative.substr(0, slash);
    const DWORD attrs = ::GetFileAttributesW(parent.c_str());
    if (attrs == INVALID_FILE_ATTRIBUTES) return Missing(::GetLastError());
    if (!RegularDirectory(parent)) return false;
  }
  return RemoveOwnTree(root + L"\\" + relative);
}

bool ElevatedOrUnknown() {
  HANDLE token = nullptr;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token)) return true;
  TOKEN_ELEVATION value = {};
  DWORD size = 0;
  const BOOL ok = ::GetTokenInformation(token, TokenElevation, &value, sizeof(value), &size);
  ::CloseHandle(token);
  return !ok || value.TokenIsElevated != 0;
}

bool CoreAbsent() {
  HANDLE core = ::OpenMutexW(SYNCHRONIZE, FALSE, L"Local\\StormGate.Core");
  if (core == nullptr) return ::GetLastError() == ERROR_FILE_NOT_FOUND;
  ::CloseHandle(core);
  return false;
}

// Изготовители плат часто оставляют в этих полях заготовку.
bool Meaningful(const std::wstring& name) {
  if (name.empty()) return false;
  for (const wchar_t* stub : {L"O.E.M", L"System manufacturer", L"System Product", L"Default string", L"Not Applicable", L"INVALID"}) {
    if (name.find(stub) != std::wstring::npos) return false;
  }
  return true;
}

std::wstring Model() {
  constexpr wchar_t kBoard[] = L"HARDWARE\\DESCRIPTION\\System\\BIOS";
  const std::wstring maker = ReadText(HKEY_LOCAL_MACHINE, kBoard, L"SystemManufacturer");
  const std::wstring product = ReadText(HKEY_LOCAL_MACHINE, kBoard, L"SystemProductName");
  if (!Meaningful(product)) return Meaningful(maker) ? maker + L" PC" : L"PC";
  if (!Meaningful(maker) || product.find(maker) != std::wstring::npos) return product;
  return maker + L" " + product;
}

// Номер установки Windows постоянный: после переустановки приложения устройство не займёт второе место.
std::string Fingerprint() {
  std::wstring source = ReadText(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Microsoft\\Cryptography", L"MachineGuid");
  if (source.empty()) source = ReadText(HKEY_CURRENT_USER, kOwn, L"Device");
  if (source.empty()) {
    UCHAR random[16] = {};
    if (::BCryptGenRandom(nullptr, random, sizeof(random), BCRYPT_USE_SYSTEM_PREFERRED_RNG) != 0) return std::string();
    source = Wide(Sha256Hex(random, sizeof(random)));
    WriteText(kOwn, L"Device", source);
  }
  const std::string text = "stormgate:" + Utf8(source);
  return Sha256Hex(text.data(), static_cast<ULONG>(text.size())).substr(0, 32);
}

}  // namespace

std::wstring Wide(const std::string& text) {
  if (text.empty()) return std::wstring();
  const int length = ::MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
  std::wstring result(static_cast<size_t>(std::max(length, 0)), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), result.data(), length);
  return result;
}

std::string Utf8(const std::wstring& text) {
  if (text.empty()) return std::string();
  const int length = ::WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0, nullptr, nullptr);
  std::string result(static_cast<size_t>(std::max(length, 0)), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, text.data(), static_cast<int>(text.size()), result.data(), length, nullptr, nullptr);
  return result;
}

Device ReadDevice() {
  const std::wstring build = ReadText(HKEY_LOCAL_MACHINE, L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion", L"CurrentBuildNumber");
  Device device;
  device.id = Fingerprint();
  device.version = std::wcstol(build.c_str(), nullptr, 10) >= 22000 ? "11" : "10";
  device.model = Utf8(Model());
  return device;
}

std::string LaunchHelper(HWND owner, bool elevated, const std::wstring& arguments, bool wait) {
  const std::wstring folder = OwnFolder();
  const std::wstring file = folder + L"\\" + kHelper;
  if (::GetFileAttributesW(file.c_str()) == INVALID_FILE_ATTRIBUTES) return "missing";
  if (!elevated) {
    std::wstring command = Quoted(file) + L" " + arguments;
    STARTUPINFOW startup = {};
    startup.cb = sizeof(startup);
    PROCESS_INFORMATION process = {};
    if (!::CreateProcessW(file.c_str(), command.data(), nullptr, nullptr, FALSE, 0, nullptr, folder.c_str(), &startup, &process)) return "failed";
    ::CloseHandle(process.hThread);
    bool success = true;
    if (wait) {
      DWORD code = 1;
      success = ::WaitForSingleObject(process.hProcess, 15000) == WAIT_OBJECT_0 &&
          ::GetExitCodeProcess(process.hProcess, &code) && code == 0;
    }
    ::CloseHandle(process.hProcess);
    return success ? "ok" : "failed";
  }
  SHELLEXECUTEINFOW request = {};
  request.cbSize = sizeof(request);
  request.fMask = SEE_MASK_NOASYNC;
  request.hwnd = owner;
  request.lpVerb = L"runas";
  request.lpFile = file.c_str();
  request.lpParameters = arguments.c_str();
  request.lpDirectory = folder.c_str();
  request.nShow = SW_HIDE;
  if (::ShellExecuteExW(&request)) return "ok";
  return ::GetLastError() == ERROR_CANCELLED ? "declined" : "failed";
}

bool RecoverStoppedProxy() {
  return CoreAbsent() && LaunchHelper(nullptr, false, L"--restore-proxy", true) == "ok" && CoreAbsent();
}

bool HasUnconfirmedStop() {
  // Probe only for our marker, never for the user's active proxy settings.
  // Inaccessible or malformed records are not proof of successful cleanup.
  DWORD bytes = 0;
  const LSTATUS record = ::RegGetValueW(HKEY_CURRENT_USER, kSavedProxy, L"Ours",
      RRF_RT_REG_SZ | RRF_SUBKEY_WOW6464KEY, nullptr, nullptr, &bytes);
  return !Missing(record) || !CoreAbsent();
}

void RepairProxy() {
  if (!ReadText(HKEY_CURRENT_USER, kSavedProxy, L"Ours").empty()) (void)RecoverStoppedProxy();
}

bool PrepareUserRemoval() {
  // Inno's administrative uninstaller has no ExecAsOriginalUser at uninstall
  // time. This explicit shortcut must be run by the account being cleaned.
  if (ElevatedOrUnknown() || !CoreAbsent()) {
    ::MessageBoxW(nullptr, L"Close StormGate through its tray and run this shortcut without administrator rights.\n\n"
        L"Закройте StormGate через трей и запустите этот ярлык без прав администратора.",
        L"StormGate", MB_ICONERROR);
    return false;
  }
  if (::MessageBoxW(nullptr, L"Remove this Windows user's StormGate login, preferences and startup entry?\n\n"
      L"Удалить вход, настройки и автозапуск StormGate для текущего пользователя Windows?",
      L"StormGate", MB_YESNO | MB_DEFBUTTON2 | MB_ICONQUESTION) != IDYES) return false;
  // Do not remove the recovery record unless restoration has actually succeeded.
  if (LaunchHelper(nullptr, false, L"--restore-proxy", true) != "ok") {
    ::MessageBoxW(nullptr, L"StormGate could not restore the saved proxy. Retry before uninstalling.\n\n"
        L"Не удалось вернуть исходный прокси. Повторите попытку до удаления программы.",
        L"StormGate", MB_ICONERROR);
    return false;
  }
  const auto deleteValue = [](const wchar_t* path, const wchar_t* name) {
    const LSTATUS status = ::RegDeleteKeyValueW(HKEY_CURRENT_USER, path, name);
    return status == ERROR_SUCCESS || Missing(static_cast<DWORD>(status));
  };
  bool ok = deleteValue(kRun, kRunName);
  ok = deleteValue(kRunSwitch, kRunName) && ok;
  // Avoid removing a protocol handler that was deliberately changed to another copy.
  if (ReadText(HKEY_CURRENT_USER, (std::wstring(kScheme) + L"\\shell\\open\\command").c_str(), nullptr) ==
      Quoted(OwnFile()) + L" \"%1\"") {
    const LSTATUS status = ::RegDeleteTreeW(HKEY_CURRENT_USER, kScheme);
    ok = (status == ERROR_SUCCESS || Missing(static_cast<DWORD>(status))) && ok;
  }
  const LSTATUS removed = ::RegDeleteTreeW(HKEY_CURRENT_USER, kOwn);
  ok = (removed == ERROR_SUCCESS || Missing(static_cast<DWORD>(removed))) && ok;
  ok = RemoveUserStorage(FOLDERID_LocalAppData, L"StormGateApp") && ok;
  ok = RemoveUserStorage(FOLDERID_RoamingAppData, L"StormGate\\StormGate") && ok;
  ::MessageBoxW(nullptr, ok ? L"Personal data removed. You can now uninstall StormGate.\n\n"
      L"Личные данные удалены. Теперь можно удалить StormGate." :
      L"Some personal data could not be removed. Retry or contact support.\n\n"
      L"Не удалось удалить часть личных данных. Повторите попытку или обратитесь в поддержку.",
      L"StormGate", ok ? MB_ICONINFORMATION : MB_ICONERROR);
  return ok;
}

void RegisterApp() {
  const std::wstring scheme(kScheme);
  WriteText(scheme, nullptr, L"URL:StormGate");
  WriteText(scheme, L"URL Protocol", L"");
  WriteText(scheme + L"\\DefaultIcon", nullptr, Quoted(OwnFile()) + L",0");
  WriteText(scheme + L"\\shell\\open\\command", nullptr, Quoted(OwnFile()) + L" \"%1\"");
  if (!ReadText(HKEY_CURRENT_USER, kRun, kRunName).empty()) WriteText(kRun, kRunName, RunCommand());
}

bool StartsWithWindows() {
  if (ReadText(HKEY_CURRENT_USER, kRun, kRunName) != RunCommand()) return false;
  // Диспетчер задач не удаляет запись, а выключает её: нечётный первый байт.
  BYTE state[16] = {};
  DWORD size = sizeof(state);
  const LSTATUS found = ::RegGetValueW(HKEY_CURRENT_USER, kRunSwitch, kRunName, RRF_RT_REG_BINARY, nullptr, state, &size);
  return found != ERROR_SUCCESS || (state[0] & 1) == 0;
}

void SetStartsWithWindows(bool enabled) {
  ::RegDeleteKeyValueW(HKEY_CURRENT_USER, kRunSwitch, kRunName);
  if (enabled) {
    WriteText(kRun, kRunName, RunCommand());
  } else {
    ::RegDeleteKeyValueW(HKEY_CURRENT_USER, kRun, kRunName);
  }
}

bool FirstTime(const wchar_t* name) {
  if (!ReadText(HKEY_CURRENT_USER, kOwn, name).empty()) return false;
  WriteText(kOwn, name, L"1");
  return true;
}

void OpenPage(const std::wstring& address) {
  if (address.rfind(L"https://", 0) != 0 && address.rfind(L"tg://", 0) != 0) return;
  SHELLEXECUTEINFOW request = {};
  request.cbSize = sizeof(request);
  request.lpVerb = L"open";
  request.lpFile = address.c_str();
  request.nShow = SW_SHOWNORMAL;
  ::ShellExecuteExW(&request);
}

bool SaveText(HWND owner, const std::wstring& name, const std::string& text) {
  std::vector<wchar_t> path(kLongPath, L'\0');
  std::copy_n(name.begin(), std::min(name.size(), path.size() - 1), path.begin());
  OPENFILENAMEW dialog = {};
  dialog.lStructSize = sizeof(dialog);
  dialog.hwndOwner = owner;
  dialog.lpstrFilter = L"TXT\0*.txt\0";
  dialog.lpstrFile = path.data();
  dialog.nMaxFile = static_cast<DWORD>(path.size());
  dialog.lpstrDefExt = L"txt";
  dialog.Flags = OFN_OVERWRITEPROMPT | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR | OFN_HIDEREADONLY;
  if (!::GetSaveFileNameW(&dialog)) return ::CommDlgExtendedError() == 0;
  const HANDLE file = ::CreateFileW(path.data(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return false;
  DWORD written = 0;
  const BOOL saved = ::WriteFile(file, text.data(), static_cast<DWORD>(text.size()), &written, nullptr);
  ::CloseHandle(file);
  return saved && written == text.size();
}
