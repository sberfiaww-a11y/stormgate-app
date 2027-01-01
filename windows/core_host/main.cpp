// StormGateCore.exe: держит сетевое ядро, пока открыто приложение.
//
// Приложение запускает помощника с правами администратора для режима TUN или без них для системного прокси и ждёт его
// на локальном порту. Дальше они говорят строками:
//   помощник → приложение: HELLO ключ, LOG текст, STARTED, RETRY номер, FAILED причина (preflight), STOPPED [причина], STOP_UNCONFIRMED причина
//   приложение → помощник: длина конфигурации, сама конфигурация, STOP
//
// Канал служит и сигналом жизни. Приложение закрылось или упало, соединение разорвалось, и помощник сам останавливает
// ядро и возвращает прежний прокси. Если снимут самого помощника, ядро закроет Windows: оно состоит в его задании.
// Вместе с ядром исчезают адаптер и маршруты.

#include <winsock2.h>
#include <ws2tcpip.h>

#include <windows.h>

#include <iphlpapi.h>
#include <shellapi.h>

#include <algorithm>
#include <atomic>
#include <cstdlib>
#include <iterator>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "config_check.h"
#include "proxy.h"
#include "protocol.h"
#include "shared/digest.h"

namespace {

constexpr size_t kConfigLimit = 4 * 1024 * 1024;
constexpr DWORD kStartLimit = 20 * 1000;
constexpr DWORD kSteady = 60 * 1000;  // столько ядро должно проработать, чтобы счёт повторов начался заново
constexpr DWORD kPauses[] = {500, 1000, 2000, 5000, 10000};

// ---------- мелочи ----------
class Handle {
 public:
  Handle() = default;
  explicit Handle(HANDLE value) : value_(value) {}
  Handle(Handle&& other) noexcept : value_(std::exchange(other.value_, nullptr)) {}
  Handle& operator=(Handle&& other) noexcept {
    if (this != &other) {
      Close();
      value_ = std::exchange(other.value_, nullptr);
    }
    return *this;
  }
  Handle(const Handle&) = delete;
  Handle& operator=(const Handle&) = delete;
  ~Handle() { Close(); }

  void Close() {
    if (Valid()) ::CloseHandle(value_);
    value_ = nullptr;
  }
  bool Valid() const { return value_ != nullptr && value_ != INVALID_HANDLE_VALUE; }
  HANDLE Get() const { return value_; }
  HANDLE* Out() {
    Close();
    return &value_;
  }

 private:
  HANDLE value_ = nullptr;
};

struct Options {
  int port = 0;
  int control = 0;
  int proxy = 0;
  bool tun = false;
  bool lan = false;
  bool restore = false;
  bool check = false;
  std::string token;
};

std::string Narrow(const std::wstring& text) {
  std::string result;
  result.reserve(text.size());
  for (const wchar_t sign : text) result.push_back(sign < 128 ? static_cast<char>(sign) : '?');
  return result;
}

int Port(const std::wstring& text) {
  const int value = static_cast<int>(std::wcstol(text.c_str(), nullptr, 10));
  return value > 0 && value < 65536 ? value : 0;
}

Options ReadOptions() {
  Options options;
  int count = 0;
  wchar_t** items = ::CommandLineToArgvW(::GetCommandLineW(), &count);
  if (items == nullptr) return options;
  for (int i = 1; i < count; ++i) {
    const std::wstring item(items[i]);
    const size_t split = item.find(L'=');
    const std::wstring name = item.substr(0, split);
    const std::wstring value = split == std::wstring::npos ? std::wstring() : item.substr(split + 1);
    if (name == L"--port") options.port = Port(value);
    if (name == L"--control") options.control = Port(value);
    if (name == L"--proxy") options.proxy = Port(value);
    if (name == L"--token") options.token = Narrow(value);
    if (name == L"--mode") options.tun = value == L"tun";
    if (name == L"--lan") options.lan = value == L"1";
    if (name == L"--restore-proxy") options.restore = true;
    if (name == L"--check") options.check = true;
  }
  ::LocalFree(items);
  return options;
}

std::wstring OwnFolder() {
  std::vector<wchar_t> buffer(32768, L'\0');
  const DWORD length = ::GetModuleFileNameW(nullptr, buffer.data(), static_cast<DWORD>(buffer.size()));
  const std::wstring path(buffer.data(), length);
  return path.substr(0, path.find_last_of(L'\\'));
}

// ---------- канал с приложением ----------
class Link {
 public:
  Link() = default;
  Link(const Link&) = delete;
  Link& operator=(const Link&) = delete;
  ~Link() {
    if (socket_ != INVALID_SOCKET) ::closesocket(socket_);
  }

  bool Open(int port, const std::string& token) {
    // Ядро не должно унаследовать этот сокет: тогда разрыв связи с приложением остался бы незамеченным.
    // WSA_FLAG_OVERLAPPED нужен для одновременных recv и send из разных потоков на одном сокете.
    socket_ = ::WSASocketW(AF_INET, SOCK_STREAM, IPPROTO_TCP, nullptr, 0, WSA_FLAG_OVERLAPPED | WSA_FLAG_NO_HANDLE_INHERIT);
    if (socket_ == INVALID_SOCKET) return false;
    sockaddr_in address = {};
    address.sin_family = AF_INET;
    address.sin_port = ::htons(static_cast<u_short>(port));
    address.sin_addr.s_addr = ::htonl(INADDR_LOOPBACK);
    if (::connect(socket_, reinterpret_cast<const sockaddr*>(&address), sizeof(address)) != 0) return false;
    return Say("HELLO " + token);
  }

  // Строки идут из двух потоков: из основного и из читающего вывод ядра.
  bool Say(const std::string& line) {
    const std::lock_guard<std::mutex> guard(writing_);
    const std::string data = line + "\n";
    size_t sent = 0;
    while (sent < data.size()) {
      const int part = ::send(socket_, data.data() + sent, static_cast<int>(data.size() - sent), 0);
      if (part <= 0) return false;
      sent += static_cast<size_t>(part);
    }
    return true;
  }

  bool ReadConfig(std::string* config) {
    std::string digits;
    char sign = 0;
    while (Read(&sign, 1) && sign != '\n') {
      if (sign < '0' || sign > '9' || digits.size() > 7) return false;
      digits.push_back(sign);
    }
    const size_t size = digits.empty() ? 0 : std::strtoul(digits.c_str(), nullptr, 10);
    if (size == 0 || size > kConfigLimit) return false;
    config->resize(size);
    return Read(config->data(), size);
  }

  // true: complete STOP; false: EOF/error. Keep the socket open so another
  // STOP can retry a failed cleanup without ever launching a new core.
  bool WaitForStop() {
    // A retry watcher must stop even when the peer keeps the socket open
    // after STOPPED. Windows shutdown alone need not wake a pending recv.
    return AwaitStopCommand(commands_, [&]() { return closing_.load(); }, [&]() {
      fd_set ready;
      FD_ZERO(&ready);
      FD_SET(socket_, &ready);
      timeval interval = {0, 200000};
      return ::select(0, &ready, nullptr, nullptr, &interval);
    }, [&](char* bytes, int size) {
      return ::recv(socket_, bytes, size, 0);
    });
  }

  void Shut() {
    closing_.store(true);
    ::shutdown(socket_, SD_BOTH);
  }

 private:
  bool Read(char* data, size_t size) {
    size_t got = 0;
    while (got < size) {
      const int part = ::recv(socket_, data + got, static_cast<int>(std::min<size_t>(size - got, 65536)), 0);
      if (part <= 0) return false;
      got += static_cast<size_t>(part);
    }
    return true;
  }

  SOCKET socket_ = INVALID_SOCKET;
  std::mutex writing_;
  StopCommandReader commands_;
  std::atomic<bool> closing_{false};
};

// ---------- файл ядра ----------
// Файл сверяется с отпечатком из сборки и остаётся открытым без права записи, пока работает помощник:
// подменить его между проверкой и запуском нельзя.
bool HoldCore(const std::wstring& path, Handle* file) {
  *file = Handle(::CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr));
  LARGE_INTEGER size = {};
  if (!file->Valid() || !::GetFileSizeEx(file->Get(), &size) || size.QuadPart == 0 || size.QuadPart > MAXDWORD) return false;
  const std::string expected = CORE_SHA256;
  if (expected.empty()) return false;
  const Handle mapping(::CreateFileMappingW(file->Get(), nullptr, PAGE_READONLY, 0, 0, nullptr));
  if (!mapping.Valid()) return false;
  const void* view = ::MapViewOfFile(mapping.Get(), FILE_MAP_READ, 0, 0, 0);
  if (view == nullptr) return false;
  const std::string actual = Sha256Hex(view, static_cast<ULONG>(size.QuadPart));
  ::UnmapViewOfFile(view);
  return actual == expected;
}

// ---------- ядро ----------
class Core {
 public:
  Core(const std::wstring& path, const std::string& config, Link* link) : path_(path), config_(config), link_(link) {}
  Core(const Core&) = delete;
  Core& operator=(const Core&) = delete;
  ~Core() {
    if (!Stop()) {
      // Last resort on channel loss. The job owns only the process created
      // here, never an unrelated process found by name or PID.
      job_.Close();
      if (process_.Valid()) ::WaitForSingleObject(process_.Get(), INFINITE);
      if (reader_.joinable()) reader_.join();
    }
  }

  bool Start() {
    if (!Stop()) return false;
    job_ = Handle(::CreateJobObjectW(nullptr, nullptr));
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits = {};
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!job_.Valid() || !::SetInformationJobObject(job_.Get(), JobObjectExtendedLimitInformation, &limits, sizeof(limits))) return false;

    SECURITY_ATTRIBUTES inherit = {sizeof(inherit), nullptr, TRUE};
    Handle input_read, input_write, output_read, output_write;
    if (!::CreatePipe(input_read.Out(), input_write.Out(), &inherit, 0) || !::CreatePipe(output_read.Out(), output_write.Out(), &inherit, 0)) return false;
    ::SetHandleInformation(input_write.Get(), HANDLE_FLAG_INHERIT, 0);
    ::SetHandleInformation(output_read.Get(), HANDLE_FLAG_INHERIT, 0);

    STARTUPINFOW startup = {};
    startup.cb = sizeof(startup);
    startup.dwFlags = STARTF_USESTDHANDLES;
    startup.hStdInput = input_read.Get();
    startup.hStdOutput = output_write.Get();
    startup.hStdError = output_write.Get();
    PROCESS_INFORMATION process = {};
    // Конфигурация передаётся через стандартный ввод: на диск и в командную строку ключи не попадают.
    std::wstring command = L"\"" + path_ + L"\" run -c stdin --disable-color";
    const std::wstring folder = path_.substr(0, path_.find_last_of(L'\\'));
    if (!::CreateProcessW(path_.c_str(), command.data(), nullptr, nullptr, TRUE, CREATE_NO_WINDOW | CREATE_SUSPENDED, nullptr, folder.c_str(),
                          &startup, &process)) {
      return false;
    }
    process_ = Handle(process.hProcess);
    const Handle thread(process.hThread);
    if (!::AssignProcessToJobObject(job_.Get(), process_.Get())) {
      ::TerminateProcess(process_.Get(), 1);
      return false;
    }
    ::ResumeThread(thread.Get());
    input_read.Close();
    output_write.Close();
    started_ = ::GetTickCount64();
    reader_ = std::thread([this, pipe = std::move(output_read)]() { Listen(pipe.Get()); });

    size_t written = 0;
    while (written < config_.size()) {
      DWORD part = 0;
      const DWORD want = static_cast<DWORD>(std::min<size_t>(config_.size() - written, 65536));
      if (!::WriteFile(input_write.Get(), config_.data() + written, want, &part, nullptr) || part == 0) return false;
      written += part;
    }
    return true;
  }

  bool Stop() {
    if (job_.Valid()) ::TerminateJobObject(job_.Get(), 0);
    // A failed wait is not proof of exit. Retain the owned handles for retry.
    if (process_.Valid() && ::WaitForSingleObject(process_.Get(), 5000) != WAIT_OBJECT_0) return false;
    // The owned job may include descendants. Do not acknowledge cleanup
    // before Windows reports that none of them is active.
    JOBOBJECT_BASIC_ACCOUNTING_INFORMATION accounting = {};
    if (job_.Valid() &&
        (!::QueryInformationJobObject(job_.Get(), JobObjectBasicAccountingInformation,
                                     &accounting, sizeof(accounting), nullptr) ||
         accounting.ActiveProcesses != 0)) return false;
    if (reader_.joinable()) reader_.join();
    process_.Close();
    job_.Close();
    return true;
  }

  HANDLE Process() const { return process_.Get(); }
  ULONGLONG Uptime() const { return ::GetTickCount64() - started_; }

 private:
  void Listen(HANDLE pipe) {
    std::string pending;
    char buffer[4096];
    DWORD got = 0;
    while (::ReadFile(pipe, buffer, sizeof(buffer), &got, nullptr) && got > 0) {
      pending.append(buffer, got);
      size_t end = 0;
      while ((end = pending.find('\n')) != std::string::npos) {
        std::string line = pending.substr(0, end);
        pending.erase(0, end + 1);
        while (!line.empty() && line.back() == '\r') line.pop_back();
        if (!line.empty()) link_->Say("LOG " + line);
      }
      if (pending.size() > 16384) pending.clear();
    }
  }

  std::wstring path_;
  std::string config_;
  Link* link_;
  Handle job_;
  Handle process_;
  std::thread reader_;
  ULONGLONG started_ = 0;
};

bool Listening(int port) {
  const SOCKET probe = ::WSASocketW(AF_INET, SOCK_STREAM, IPPROTO_TCP, nullptr, 0, WSA_FLAG_OVERLAPPED | WSA_FLAG_NO_HANDLE_INHERIT);
  if (probe == INVALID_SOCKET) return false;
  sockaddr_in address = {};
  address.sin_family = AF_INET;
  address.sin_port = ::htons(static_cast<u_short>(port));
  address.sin_addr.s_addr = ::htonl(INADDR_LOOPBACK);
  const bool open = ::connect(probe, reinterpret_cast<const sockaddr*>(&address), sizeof(address)) == 0;
  ::closesocket(probe);
  return open;
}

bool AdapterUp() {
  NET_LUID id = {};
  if (::ConvertInterfaceAliasToLuid(L"StormGate", &id) != NO_ERROR) return false;
  MIB_IF_ROW2 row = {};
  row.InterfaceLuid = id;
  return ::GetIfEntry2(&row) == NO_ERROR && row.OperStatus == IfOperStatusUp;
}

// Если контроль учётных записей выключен, Windows запускает помощника с обычными правами без вопроса.
bool Elevated() {
  Handle token;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, token.Out())) return false;
  TOKEN_ELEVATION elevation = {};
  DWORD size = 0;
  return ::GetTokenInformation(token.Get(), TokenElevation, &elevation, sizeof(elevation), &size) && elevation.TokenIsElevated != 0;
}

enum class Outcome { kReady, kStopped, kDied };

// Ждёт не просто запуска процесса, а работающего туннеля или прокси.
Outcome WaitUntilReady(const Core& core, const Options& options, HANDLE stop) {
  const HANDLE events[] = {stop, core.Process()};
  while (core.Uptime() < kStartLimit) {
    const DWORD signal = ::WaitForMultipleObjects(2, events, FALSE, 80);
    if (signal == WAIT_OBJECT_0) return Outcome::kStopped;
    if (signal == WAIT_OBJECT_0 + 1) return Outcome::kDied;
    if (!Listening(options.control)) continue;
    const bool adapter = options.tun && AdapterUp();
    const bool proxy = !options.tun && Listening(options.proxy);
    if (NativeReady(true, options.tun, adapter, proxy)) return Outcome::kReady;
  }
  return Outcome::kDied;
}

std::wstring Bypass(bool lan) {
  std::wstring list = L"<local>;localhost;127.*";
  if (!lan) return list;
  list += L";10.*;192.168.*;169.254.*";
  for (int second = 16; second < 32; ++second) list += L";172." + std::to_wstring(second) + L".*";
  return list;
}

// Держит ядро до просьбы остановиться. Упавшее ядро поднимает снова, без второго запроса прав.
std::string Run(const Options& options, Core& core, Link* link, HANDLE stop) {
  size_t failures = 0;
  // Ядро, которое ни разу не заработало, вряд ли оживёт с пятой попытки: человек узнаёт об этом сразу.
  size_t patience = 2;
  while (true) {
    if (::WaitForSingleObject(stop, 0) == WAIT_OBJECT_0) return "";
    Outcome outcome = core.Start() ? WaitUntilReady(core, options, stop) : Outcome::kDied;
    if (outcome == Outcome::kReady) {
      if (!options.tun && !EnableProxy(L"127.0.0.1:" + std::to_wstring(options.proxy), Bypass(options.lan))) {
        return "proxy";
      }
      link->Say("STARTED");
      patience = std::size(kPauses);
      const HANDLE events[] = {stop, core.Process()};
      outcome = ::WaitForMultipleObjects(2, events, FALSE, INFINITE) == WAIT_OBJECT_0 ? Outcome::kStopped : Outcome::kDied;
      if (core.Uptime() > kSteady) failures = 0;
    }
    if (outcome == Outcome::kStopped) return "";
    // Never restart after unconfirmed exit or a failed restoration.
    if (!core.Stop()) return "core-stop";
    if (!options.tun && !RestoreProxy()) return "proxy";
    if (failures >= patience) return "core-start";
    const DWORD pause = kPauses[failures++];
    link->Say("RETRY " + std::to_string(failures));
    if (::WaitForSingleObject(stop, pause) == WAIT_OBJECT_0) return "";
  }
}

// Проверка формы без запуска ядра, для сборки: конфигурация приходит через стандартный ввод, ответ в коде завершения.
int Check() {
  std::string config;
  char buffer[4096];
  DWORD got = 0;
  const HANDLE input = ::GetStdHandle(STD_INPUT_HANDLE);
  while (config.size() <= kConfigLimit && ::ReadFile(input, buffer, sizeof(buffer), &got, nullptr) && got > 0) config.append(buffer, got);
  return config.size() <= kConfigLimit && SafeConfig(config) ? EXIT_SUCCESS : EXIT_FAILURE;
}

int Serve(const Options& options, Handle* presence) {
  Link link;
  if (!link.Open(options.port, options.token)) return EXIT_FAILURE;
  std::string config;
  if (!link.ReadConfig(&config)) return EXIT_FAILURE;

  if (!SafeConfig(config)) {
    // No core or proxy was touched; release before the terminal response.
    presence->Close();
    link.Say("FAILED core-config");
    return EXIT_FAILURE;
  }
  if (options.tun && !Elevated()) {
    presence->Close();
    link.Say("FAILED rights");
    return EXIT_FAILURE;
  }
  const std::wstring path = OwnFolder() + L"\\core\\sing-box.exe";
  Handle held;
  if (!HoldCore(path, &held)) {
    presence->Close();
    link.Say("FAILED core-file");
    return EXIT_FAILURE;
  }
  const Handle stop(::CreateEventW(nullptr, TRUE, FALSE, nullptr));
  const Handle retry(::CreateEventW(nullptr, FALSE, FALSE, nullptr));
  if (!stop.Valid() || !retry.Valid()) return EXIT_FAILURE;
  std::atomic<bool> disconnected(false);
  std::thread watcher([&]() {
    while (link.WaitForStop()) {
      ::SetEvent(stop.Get());
      ::SetEvent(retry.Get());
    }
    disconnected.store(true);
    ::SetEvent(stop.Get());
    ::SetEvent(retry.Get());
  });
  Core core(path, config, &link);
  const std::string failure = Run(options, core, &link, stop.Get());
  std::fill(config.begin(), config.end(), '\0');
  bool confirmed = false;
  do {
    ::ResetEvent(retry.Get());
    confirmed = ConfirmStop(options.tun, failure, [&]() { return core.Stop(); }, RestoreProxy,
                            [&](const std::string& line) {
      // Once STOPPED is selected, the owned job and proxy are already
      // cleaned up. No next launch should race the old helper's socket exit.
      if (line == "STOPPED" || line.rfind("STOPPED ", 0) == 0) presence->Close();
      return link.Say(line);
    });
    if (confirmed || disconnected.load()) break;
    // STOP_UNCONFIRMED: remain attached and wait for another STOP. EOF
    // releases the wait too; a failed proxy restore retains its backup.
    if (::WaitForSingleObject(retry.Get(), INFINITE) != WAIT_OBJECT_0) break;
  } while (true);
  link.Shut();
  watcher.join();
  return confirmed ? EXIT_SUCCESS : EXIT_FAILURE;
}

}  // namespace

int APIENTRY wWinMain(HINSTANCE, HINSTANCE, wchar_t*, int) {
  ::SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32);
  const Options options = ReadOptions();
  if (options.check) return Check();
  if (!options.restore && (options.port == 0 || options.control == 0 ||
      options.token.size() < 32 || (!options.tun && options.proxy == 0))) return EXIT_FAILURE;
  // Neither a new runner nor offline recovery may touch the proxy while a
  // different helper still owns the core. Release the marker only after
  // certified cleanup/preflight failure or finally on process exit.
  Handle presence(::CreateMutexW(nullptr, FALSE, L"Local\\StormGate.Core"));
  if (!presence.Valid() || ::GetLastError() == ERROR_ALREADY_EXISTS) return EXIT_FAILURE;
  if (options.restore) return RestoreProxy() ? EXIT_SUCCESS : EXIT_FAILURE;
  WSADATA data = {};
  if (::WSAStartup(MAKEWORD(2, 2), &data) != 0) return EXIT_FAILURE;
  const int result = Serve(options, &presence);
  ::WSACleanup();
  return result;
}
