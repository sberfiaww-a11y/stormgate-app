#include "protocol.h"

#include <cstdlib>

int main() {
  // TUN controller can respond before the adapter is actually usable.
  if (NativeReady(true, true, false, true)) return EXIT_FAILURE;
  if (NativeReady(false, true, true, false)) return EXIT_FAILURE;
  if (!NativeReady(true, true, true, false)) return EXIT_FAILURE;
  if (NativeReady(true, false, true, false)) return EXIT_FAILURE;
  if (!NativeReady(true, false, false, true)) return EXIT_FAILURE;

  // Simulate a failed restore with a pending previous-user proxy snapshot.
  // Backup and Apply must not run; a partial apply must retry restoration.
  int backups = 0, modifies = 0, restores = 0;
  const auto failedRestore = [&]() { ++restores; return false; };
  const auto backup = [&]() { ++backups; return true; };
  const auto modify = [&]() { ++modifies; return false; };
  if (EnableProxyTransaction(failedRestore, backup, modify)) return EXIT_FAILURE;
  if (restores != 1 || backups != 0 || modifies != 0) return EXIT_FAILURE;
  const auto successfulRestore = [&]() { ++restores; return true; };
  if (EnableProxyTransaction(successfulRestore, backup, modify)) return EXIT_FAILURE;
  if (restores != 3 || backups != 1 || modifies != 1) return EXIT_FAILURE;

  // Never overwrite a user's replacement/disabled proxy or an ambiguous
  // same-server snapshot (including a legacy or modified bypass/flags/PAC).
  if (DecideProxyRestore(false, true, false, false, false, false) != ProxyRestoreDecision::kKeepUserChoice ||
      DecideProxyRestore(true, false, false, false, false, false) != ProxyRestoreDecision::kKeepUserChoice ||
      DecideProxyRestore(true, true, false, true, true, true) != ProxyRestoreDecision::kUnconfirmed ||
      DecideProxyRestore(true, true, true, false, true, true) != ProxyRestoreDecision::kUnconfirmed ||
      DecideProxyRestore(true, true, true, true, false, true) != ProxyRestoreDecision::kUnconfirmed ||
      DecideProxyRestore(true, true, true, true, true, false) != ProxyRestoreDecision::kUnconfirmed ||
      DecideProxyRestore(true, true, true, true, true, true) != ProxyRestoreDecision::kRestore) return EXIT_FAILURE;

  // Real cleanup semantics with synthetic callbacks only. Repeat STOP must
  // not report success, start a core, or overwrite a failed proxy backup.
  bool coreOff = false, proxyRestored = false;
  int stopCalls = 0, restoreCalls = 0;
  std::string acknowledgement;
  const auto stop = [&]() { ++stopCalls; return coreOff; };
  const auto restore = [&]() { ++restoreCalls; return proxyRestored; };
  const auto send = [&](const std::string& line) { acknowledgement = line; return true; };
  if (ConfirmStop(false, "", stop, restore, send) ||
      acknowledgement != "STOP_UNCONFIRMED core" || restoreCalls != 0) return EXIT_FAILURE;
  coreOff = true;
  if (ConfirmStop(false, "", stop, restore, send) ||
      acknowledgement != "STOP_UNCONFIRMED proxy" || restoreCalls != 1) return EXIT_FAILURE;
  proxyRestored = true;
  if (!ConfirmStop(false, "", stop, restore, send) ||
      acknowledgement != "STOPPED" || stopCalls != 3 || restoreCalls != 2) return EXIT_FAILURE;
  proxyRestored = false;
  if (!ConfirmStop(true, "core-start", stop, restore, send) ||
      acknowledgement != "STOPPED core-start" || restoreCalls != 2) return EXIT_FAILURE;

  StopCommandReader fragmented;
  if (fragmented.Consume("S") || fragmented.Consume("TO") ||
      fragmented.Consume("P") || !fragmented.Consume("\n")) return EXIT_FAILURE;
  StopCommandReader oversized;
  if (oversized.Consume("NOTSTOP\n" + std::string(10000, 'X') + "STOP\n")) return EXIT_FAILURE;
  if (!oversized.Consume("UNKNOWN\nSTOP\r\n")) return EXIT_FAILURE;
  StopCommandReader exact;
  if (exact.Consume("STOPPING\nSTOP!\n") || !exact.Consume("STOP\n")) return EXIT_FAILURE;
  // The peer keeps its link open after STOPPED; an idle poll must never
  // leave the watcher in a blocking read when the helper is shutting down.
  StopCommandReader watcher;
  bool closing = false;
  int polls = 0, reads = 0;
  const auto closed = [&]() { return closing; };
  const auto poll = [&]() {
    ++polls;
    if (polls == 3) closing = true;
    return polls == 1 ? 1 : 0;  // first STOP, then an open and idle link
  };
  const auto receive = [&](char* bytes, int capacity) {
    ++reads;
    if (capacity < 5) return -1;
    return static_cast<int>(std::string_view("STOP\n").copy(bytes, 5));
  };
  if (!AwaitStopCommand(watcher, closed, poll, receive) || reads != 1) return EXIT_FAILURE;
  if (AwaitStopCommand(watcher, closed, poll, receive) || polls != 3 || reads != 1) return EXIT_FAILURE;
  // Shutdown can also happen between a readiness signal and receive.
  closing = false;
  const auto closing_poll = [&]() { closing = true; return 1; };
  if (AwaitStopCommand(watcher, closed, closing_poll, receive) || reads != 1) return EXIT_FAILURE;
  return EXIT_SUCCESS;
}
