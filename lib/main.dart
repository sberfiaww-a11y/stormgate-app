import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'app.dart';
import 'config.dart';
import 'core/http.dart';
import 'l10n/strings.dart';
import 'platform/android_engine.dart';
import 'platform/vault.dart';
import 'platform/windows_engine.dart';
import 'state/controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  LicenseRegistry.addLicense(_bundledLicenses);
  // Paint the application immediately. Edge-to-edge is a display preference, not startup work.
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge).catchError((Object _) {}));
  await _open();
}

Future<void> _open() async {
  final controller =
      AppController(
          engine: Platform.isWindows ? WindowsEngine() : AndroidEngine(),
          vault: SecureVault(),
          http: HttpTransport().send,
          apiBase: apiBase,
          manifest: updateManifest,
          systemLanguage: _systemLanguage(),
        )
        ..systemLabels = (language) {
          final strings = Strings.of(language);
          return {
            'connect': strings.connect,
            'disconnect': strings.disconnect,
            'open': strings.open,
            'quit': strings.quit,
            'channel': strings.channel,
            'hint': strings.trayHint,
            'on': strings.stateOn,
            'checking': strings.routeChecking,
            'unavailable': strings.routeUnverified,
            'silent': strings.stateSilent,
            'off': strings.stateOff,
            'connecting': strings.stateConnecting,
            'stopping': strings.stateStopping,
            'stopUnknown': strings.stopUnknown,
            'stopWaiting': strings.stopWaiting,
          };
        };
  runApp(StormGateApp(controller: controller));
  await controller.boot(); // Errors and retry stay in the same app/engine, never create a second bridge.
}

/// Ядро и шрифт входят в сборку отдельно от пакетов Dart, поэтому их лицензии добавляем сами.
Stream<LicenseEntry> _bundledLicenses() async* {
  yield LicenseEntryWithLineBreaks(const ['sing-box', 'StormGate'], await rootBundle.loadString('LICENSE'));
  yield LicenseEntryWithLineBreaks(const ['Geologica'], await rootBundle.loadString('fonts/OFL.txt'));
}

/// То же правило, что на сервере: русский для языков, где его понимают, иначе английский.
String _systemLanguage() {
  final code = WidgetsBinding.instance.platformDispatcher.locale.languageCode;
  return const {'ru', 'be', 'uk', 'kk'}.contains(code) ? 'ru' : 'en';
}
