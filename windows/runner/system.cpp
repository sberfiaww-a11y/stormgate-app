#include "system.h"

#include <commdlg.h>
#include <shellapi.h>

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

std::string LaunchHelper(HWND owner, bool elevated, const std::wstring& arguments) {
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
    ::CloseHandle(process.hProcess);
    return "ok";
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

void RepairProxy() {
  if (!ReadText(HKEY_CURRENT_USER, kSavedProxy, L"Ours").empty()) LaunchHelper(nullptr, false, L"--restore-proxy");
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
