// StormGateCore.exe: держит сетевое ядро, пока открыто приложение.
//
// Приложение запускает помощника с правами администратора для режима TUN или без них для системного прокси и ждёт его
// на локальном порту. Дальше они говорят строками:
//   помощник → приложение: HELLO ключ, LOG текст, STARTED, RETRY номер, FAILED причина, STOPPED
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
#include <cctype>
#include <cstdlib>
#include <iterator>
#include <mutex>
#include <string>
#include <thread>
#include <utility>
#include <vector>

#include "proxy.h"
#include "shared/digest.h"

namespace {

constexpr size_t kConfigLimit = 4 * 1024 * 1024;
constexpr DWORD kStartLimit = 20 * 1000;
constexpr DWORD kAdapterLimit = 8 * 1000;  // дольше состояния адаптера не ждём: ядро с ошибкой TUN само завершается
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

  // Возвращается, когда приложение попросило остановиться или исчезло.
  void WaitForStop() {
    char buffer[64];
    while (true) {
      const int got = ::recv(socket_, buffer, static_cast<int>(sizeof(buffer)), 0);
      if (got <= 0) return;
      if (std::string(buffer, static_cast<size_t>(got)).find("STOP") != std::string::npos) return;
    }
  }

  void Shut() { ::shutdown(socket_, SD_BOTH); }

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
  ~Core() { Stop(); }

  bool Start() {
    Stop();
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

  void Stop() {
    if (job_.Valid()) ::TerminateJobObject(job_.Get(), 0);
    if (process_.Valid()) ::WaitForSingleObject(process_.Get(), 5000);
    if (reader_.joinable()) reader_.join();
    process_.Close();
    job_.Close();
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
    if (options.tun ? AdapterUp() || core.Uptime() > kAdapterLimit : Listening(options.proxy)) return Outcome::kReady;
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
void Run(const Options& options, const std::wstring& path, const std::string& config, Link* link, HANDLE stop) {
  Core core(path, config, link);
  size_t failures = 0;
  // Ядро, которое ни разу не заработало, вряд ли оживёт с пятой попытки: человек узнаёт об этом сразу.
  size_t patience = 2;
  while (true) {
    Outcome outcome = core.Start() ? WaitUntilReady(core, options, stop) : Outcome::kDied;
    if (outcome == Outcome::kReady) {
      if (!options.tun && !EnableProxy(L"127.0.0.1:" + std::to_wstring(options.proxy), Bypass(options.lan))) {
        link->Say("FAILED proxy");
        return;
      }
      link->Say("STARTED");
      patience = std::size(kPauses);
      const HANDLE events[] = {stop, core.Process()};
      outcome = ::WaitForMultipleObjects(2, events, FALSE, INFINITE) == WAIT_OBJECT_0 ? Outcome::kStopped : Outcome::kDied;
      // Без ядра прокси указывал бы в пустоту, и страницы не открывались бы вовсе.
      if (!options.tun) RestoreProxy();
      if (core.Uptime() > kSteady) failures = 0;
    }
    if (outcome == Outcome::kStopped) return;
    core.Stop();
    if (failures >= patience) {
      link->Say("FAILED core-start");
      return;
    }
    const DWORD pause = kPauses[failures++];
    link->Say("RETRY " + std::to_string(failures));
    if (::WaitForSingleObject(stop, pause) == WAIT_OBJECT_0) return;
  }
}

// Проверяет, что повышенному ядру не переданы ключи записи файлов или загрузки внешнего интерфейса.
bool SafeConfig(const std::string& config) {
  if (config.empty() || config.find('\0') != std::string::npos) return false;
  auto trim_space = [](char c) { return c == ' ' || c == '\t' || c == '\r' || c == '\n'; };
  size_t first = 0, last = config.size();
  while (first < last && trim_space(config[first])) ++first;
  while (last > first && trim_space(config[last - 1])) --last;
  if (last - first < 2 || config[first] != '{' || config[last - 1] != '}') return false;

  static const std::string kForbidden[] = {
      "output", "cache_file", "external_ui", "external_ui_download_url", "store_rdrc", "store_fakeip",
  };
  for (size_t i = first; i < last; ++i) {
    if (config[i] != '"') continue;
    std::string token;
    bool has_unicode_escape = false;
    ++i;
    while (i < last && config[i] != '"') {
      if (config[i] == '\\') {
        if (i + 1 >= last) return false;
        if (config[i + 1] == 'u' || config[i + 1] == 'U') has_unicode_escape = true;
        token.push_back(config[i + 1]);
        i += 2;
      } else {
        token.push_back(static_cast<char>(std::tolower(static_cast<unsigned char>(config[i]))));
        ++i;
      }
    }
    if (i >= last) return false;
    size_t after = i + 1;
    while (after < last && trim_space(config[after])) ++after;
    if (after < last && config[after] == ':') {
      if (has_unicode_escape) return false;
      for (const std::string& bad : kForbidden) {
        if (token == bad) return false;
      }
    }
  }
  return true;
}

int Serve(const Options& options) {
  Link link;
  if (!link.Open(options.port, options.token)) return EXIT_FAILURE;
  std::string config;
  if (!link.ReadConfig(&config)) return EXIT_FAILURE;

  if (!SafeConfig(config)) {
    link.Say("FAILED core-config");
    return EXIT_FAILURE;
  }
  if (options.tun && !Elevated()) {
    link.Say("FAILED rights");
    return EXIT_FAILURE;
  }
  const std::wstring path = OwnFolder() + L"\\core\\sing-box.exe";
  Handle held;
  if (!HoldCore(path, &held)) {
    link.Say("FAILED core-file");
    return EXIT_FAILURE;
  }
  const Handle stop(::CreateEventW(nullptr, TRUE, FALSE, nullptr));
  if (!stop.Valid()) return EXIT_FAILURE;
  std::thread watcher([&link, &stop]() {
    link.WaitForStop();
    ::SetEvent(stop.Get());
  });
  Run(options, path, config, &link, stop.Get());
  if (!options.tun) RestoreProxy();
  std::fill(config.begin(), config.end(), '\0');
  link.Say("STOPPED");
  link.Shut();
  watcher.join();
  return EXIT_SUCCESS;
}

}  // namespace

int APIENTRY wWinMain(HINSTANCE, HINSTANCE, wchar_t*, int) {
  ::SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32);
  const Options options = ReadOptions();
  if (options.restore) {
    RestoreProxy();
    return EXIT_SUCCESS;
  }
  if (options.port == 0 || options.control == 0 || options.token.size() < 32 || (!options.tun && options.proxy == 0)) return EXIT_FAILURE;
  // По этому имени установщик узнаёт, что файлы ещё заняты. Windows освободит его вместе с процессом.
  const Handle presence(::CreateMutexW(nullptr, FALSE, L"Local\\StormGate.Core"));
  WSADATA data = {};
  if (::WSAStartup(MAKEWORD(2, 2), &data) != 0) return EXIT_FAILURE;
  const int result = Serve(options);
  ::WSACleanup();
  return result;
}
