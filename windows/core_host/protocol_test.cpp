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

  StopCommandReader fragmented;
  if (fragmented.Consume("S") || fragmented.Consume("TO") ||
      fragmented.Consume("P") || !fragmented.Consume("\n")) return EXIT_FAILURE;
  StopCommandReader oversized;
  if (oversized.Consume("NOTSTOP\n" + std::string(10000, 'X') + "STOP\n")) return EXIT_FAILURE;
  if (!oversized.Consume("UNKNOWN\nSTOP\r\n")) return EXIT_FAILURE;
  StopCommandReader exact;
  if (exact.Consume("STOPPING\nSTOP!\n") || !exact.Consume("STOP\n")) return EXIT_FAILURE;
  return EXIT_SUCCESS;
}
