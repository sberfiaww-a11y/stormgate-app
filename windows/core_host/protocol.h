#pragma once

#include <string>
#include <string_view>

// A responding local controller is not evidence that the requested OS
// transport exists. In TUN mode require the adapter, never a grace-period fallback.
inline bool NativeReady(bool controller, bool tun, bool adapter, bool proxy) {
  return controller && (tun ? adapter : proxy);
}

// Recover stale proxy state BEFORE taking a new backup. An unsuccessful
// recovery must not be treated as permission to overwrite the old snapshot.
template <typename Recover, typename Backup, typename Modify>
bool EnableProxyTransaction(Recover recover, Backup backup, Modify modify) {
  if (!recover() || !backup()) return false;
  if (modify()) return true;
  recover();
  return false;
}

// TCP preserves bytes, not message boundaries. Accept STOP only as a complete
// line, even if split across multiple recv calls. Bound retained data.
class StopCommandReader {
 public:
  bool Consume(std::string_view bytes) {
    for (const char ch : bytes) {
      if (ch == '\n') {
        const bool stop = !overflow_ && (prefix_ == "STOP" || prefix_ == "STOP\r");
        prefix_.clear();
        overflow_ = false;
        if (stop) return true;
      } else if (!overflow_) {
        if (prefix_.size() == 5) {
          prefix_.clear();
          overflow_ = true;
        } else {
          prefix_.push_back(ch);
        }
      }
    }
    return false;
  }

 private:
  std::string prefix_;
  bool overflow_ = false;
};
