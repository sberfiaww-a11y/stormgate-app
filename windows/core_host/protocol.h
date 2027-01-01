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

// Restore only the exact proxy we wrote. If the user has replaced or
// disabled it, keep their choice. If its server is still ours but other
// fields differ or a legacy snapshot lacks those fields, fail closed.
enum class ProxyRestoreDecision { kRestore, kKeepUserChoice, kUnconfirmed };

inline ProxyRestoreDecision DecideProxyRestore(bool sameServer, bool proxyEnabled, bool snapshotPresent,
                                               bool sameFlags, bool sameBypass, bool sameScript) {
  if (!sameServer || !proxyEnabled) return ProxyRestoreDecision::kKeepUserChoice;
  return snapshotPresent && sameFlags && sameBypass && sameScript
      ? ProxyRestoreDecision::kRestore : ProxyRestoreDecision::kUnconfirmed;
}

// Finish the owned core before touching the saved user proxy. STOPPED is
// evidence of both operations; on a failed restore, keep the backup and
// retry only cleanup, never start a fresh core.
template <typename StopCore, typename Restore, typename Send>
bool ConfirmStop(bool tun, const std::string& failure, StopCore stop, Restore restore, Send send) {
  if (!stop()) {
    send("STOP_UNCONFIRMED core");
    return false;
  }
  if (!tun && !restore()) {
    send("STOP_UNCONFIRMED proxy");
    return false;
  }
  send(failure.empty() ? "STOPPED" : "STOPPED " + failure);
  return true;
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

// Poll with a bounded interval rather than leaving an uncancellable recv
// outstanding across final acknowledgement. A readable socket has only one
// reader, so receive is called only when data/EOF is ready.
template <typename Closing, typename Poll, typename Receive>
bool AwaitStopCommand(StopCommandReader& commands, Closing closing, Poll poll, Receive receive) {
  char buffer[64];
  while (!closing()) {
    const int ready = poll();
    if (ready < 0) return false;
    if (ready == 0) continue;
    if (closing()) return false;
    const int got = receive(buffer, static_cast<int>(sizeof(buffer)));
    if (got <= 0) return false;
    if (commands.Consume(std::string_view(buffer, static_cast<std::size_t>(got)))) return true;
  }
  return false;
}
