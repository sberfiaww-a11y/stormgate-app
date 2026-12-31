#include "config_check.h"

#include <algorithm>
#include <cstddef>
#include <iterator>
#include <string_view>
#include <vector>

namespace {

using std::string_view;

constexpr int kDepth = 16;  // своя конфигурация укладывается в семь уровней
constexpr string_view kLocal = "127.0.0.1";

// Поля, которые пишет приложение: lib/core/core_config.dart и lib/core/outbounds.dart. Списки сверяет
// test/core_config_test.dart, новое поле нужно добавить и туда, и сюда.
constexpr string_view kNames[] = {
    "action", "address", "auto_detect_interface", "auto_route",
    "clash_api", "default", "default_domain_resolver", "detour",
    "dns", "dns_mode", "enabled", "experimental",
    "external_controller", "final", "fingerprint", "flow",
    "idle_timeout", "inbounds", "interface_name", "interrupt_exist_connections",
    "interval", "ip_is_private", "level", "listen",
    "listen_port", "log", "outbound", "outbounds",
    "protocol", "public_key", "reality", "route",
    "route_exclude_address", "rules", "secret", "server",
    "server_name", "server_port", "servers", "service_name",
    "short_id", "stack", "strategy", "strict_route",
    "tag", "timestamp", "tls", "tolerance",
    "transport", "type", "url", "utls",
    "uuid",
};
constexpr string_view kTypes[] = {"direct", "grpc", "https", "local", "mixed", "selector", "tun", "urltest", "vless"};

template <size_t N>
bool Contains(const string_view (&list)[N], string_view item) {
  return std::find(std::begin(list), std::end(list), item) != std::end(list);
}

// Строгое чтение JSON. Комментарии, повторы полей, лишние запятые и экранированные имена отклоняются: ядро прочитало бы
// их иначе, чем эта проверка.
class Reader {
 public:
  explicit Reader(string_view text) : text_(text) {}

  bool Document() {
    Skip();
    if (!Object(1)) return false;
    Skip();
    return place_ == text_.size();
  }

 private:
  char Next() const { return place_ < text_.size() ? text_[place_] : '\0'; }

  bool Take(char sign) {
    if (Next() != sign) return false;
    ++place_;
    return true;
  }

  void Skip() {
    while (Next() == ' ' || Next() == '\t' || Next() == '\r' || Next() == '\n') ++place_;
  }

  bool Object(int depth) {
    if (depth > kDepth || !Take('{')) return false;
    std::vector<string_view> seen;
    Skip();
    if (Take('}')) return true;
    do {
      Skip();
      string_view name;
      bool plain = false;
      if (!String(&name, &plain) || !plain || !Contains(kNames, name)) return false;
      if (std::find(seen.begin(), seen.end(), name) != seen.end()) return false;
      seen.push_back(name);
      Skip();
      if (!Take(':')) return false;
      Skip();
      if (!Value(name, depth)) return false;
      Skip();
    } while (Take(','));
    return Take('}');
  }

  bool Array(string_view name, int depth) {
    if (depth > kDepth || !Take('[')) return false;
    Skip();
    if (Take(']')) return true;
    do {
      Skip();
      if (!Value(name, depth)) return false;
      Skip();
    } while (Take(','));
    return Take(']');
  }

  // name: поле, которому принадлежит значение. У элементов списка оно то же, что у самого списка.
  bool Value(string_view name, int depth) {
    const char first = Next();
    if (first == '"') {
      string_view text;
      bool plain = false;
      return String(&text, &plain) && Allowed(name, text, plain);
    }
    if (Fixed(name)) return false;
    if (first == '{') return Object(depth + 1);
    if (first == '[') return Array(name, depth + 1);
    if (first == 't') return Word("true");
    if (first == 'f') return Word("false");
    return Number();
  }

  // Поля, у которых проверяется и само значение.
  static bool Fixed(string_view name) { return name == "type" || name == "listen" || name == "external_controller"; }

  static bool Allowed(string_view name, string_view text, bool plain) {
    if (!Fixed(name)) return true;
    if (!plain) return false;
    if (name == "type") return Contains(kTypes, text);
    if (name == "listen") return text == kLocal;
    if (text.substr(0, kLocal.size()) != kLocal) return false;
    const string_view port = text.substr(kLocal.size());
    if (port.size() < 2 || port.size() > 6 || port[0] != ':') return false;
    const string_view digits = port.substr(1);
    return std::all_of(digits.begin(), digits.end(), Digit);
  }

  static bool Digit(char sign) { return sign >= '0' && sign <= '9'; }
  static bool Hex(char sign) { return Digit(sign) || (sign >= 'a' && sign <= 'f') || (sign >= 'A' && sign <= 'F'); }

  // plain: в строке нет экранирования, ядро прочитает её точно так же.
  bool String(string_view* text, bool* plain) {
    if (!Take('"')) return false;
    const size_t start = place_;
    *plain = true;
    while (place_ < text_.size()) {
      const char sign = text_[place_++];
      if (sign == '"') {
        *text = text_.substr(start, place_ - start - 1);
        return true;
      }
      if (static_cast<unsigned char>(sign) < 0x20) return false;
      if (sign == '\\' && !Escape()) return false;
      if (sign == '\\') *plain = false;
    }
    return false;
  }

  bool Escape() {
    if (Take('u')) {
      for (int i = 0; i < 4; ++i) {
        if (!Hex(Next())) return false;
        ++place_;
      }
      return true;
    }
    for (const char sign : string_view("\"\\/bfnrt")) {
      if (Take(sign)) return true;
    }
    return false;
  }

  bool Digits() {
    const size_t start = place_;
    while (Digit(Next())) ++place_;
    return place_ > start;
  }

  bool Number() {
    Take('-');
    if (!Take('0') && !Digits()) return false;
    if (Take('.') && !Digits()) return false;
    if (!Take('e') && !Take('E')) return true;
    if (!Take('+')) Take('-');
    return Digits();
  }

  bool Word(string_view word) {
    if (text_.substr(place_, word.size()) != word) return false;
    place_ += word.size();
    return true;
  }

  string_view text_;
  size_t place_ = 0;
};

}  // namespace

bool SafeConfig(const std::string& config) { return Reader(config).Document(); }
