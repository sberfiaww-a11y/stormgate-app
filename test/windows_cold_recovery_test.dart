import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/platform/engine.dart';
import 'package:stormgate/platform/windows_engine.dart';
import 'package:stormgate/state/controller.dart';

import 'support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('stormgate/windows');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('a failed cold-start cleanup is not OFF; retry only cleans up before enabling a new connection', () async {
    var recovered = false, retry = 0, launches = 0;
    final tray = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'device':
          // Post-startup native snapshot: an unresolved owned proxy record remains.
          return <String, String>{
            'id': 'fixture',
            'version': '11',
            'model': 'test',
            'stopPending': 'true',
          };
        case 'recoverStop':
          retry++;
          return recovered;
        case 'tray':
          tray.add((call.arguments as Map)['state'] as String);
          return null;
        case 'launch':
          launches++;
          return 'failed';
        default:
          return null;
      }
    });
    final vault = MemoryVault()
      ..values['session'] = jsonEncode(fixture('exchange_ok')['body']);
    final settings = MemorySettings();
    final server = FakeServer();
    final controller = AppController(
      engine: WindowsEngine(),
      vault: vault,
      http: server.send,
      apiBase: 'https://stormgate.test',
      settingsStore: (_) => settings,
      clock: () => DateTime.utc(2026, 12, 31, 12, 0, 9),
      settle: Duration.zero,
    );
    addTearDown(controller.dispose);
    await controller.boot();
    await Bench.calm();
    expect(controller.booted, isTrue);
    expect(controller.signedIn, isTrue);
    expect(
      controller.link,
      LinkState.stopping,
      reason: 'Do not report OFF when startup recovery failed.',
    );
    expect(controller.canRetryStop, isTrue);
    expect(tray.last, 'stopping');
    await controller.connect();
    expect(launches, 0);
    expect(await controller.disconnect(), isFalse);
    expect(retry, 1);
    expect(controller.canRetryStop, isTrue);
    recovered = true;
    expect(await controller.disconnect(), isTrue);
    await Bench.calm();
    expect(retry, 2);
    expect(controller.link, LinkState.off);
    expect(controller.canRetryStop, isFalse);
    expect(tray.last, 'off');
    expect(launches, 0);
  });
  test('a clean Windows startup reports OFF without running cleanup or touching a manual proxy', () async {
    var recoveries = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'device') {
        return <String, String>{'id': 'fixture', 'stopPending': 'false'};
      }
      if (call.method == 'recoverStop') recoveries++;
      return null;
    });
    final engine = WindowsEngine();
    final device = await engine.device();
    expect(device.stopPending, isFalse);
    expect(await engine.attach(), isNull);
    await engine.stop();
    expect(recoveries, 0);
  });

  test(
    'missing Windows cleanup status is not affirmative evidence of OFF',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'device') return <String, String>{'id': 'fixture'};
        if (call.method == 'recoverStop') return true;
        return null;
      });
      final engine = WindowsEngine();
      expect((await engine.device()).stopPending, isTrue);
      await engine.stop();
    },
  );
}
