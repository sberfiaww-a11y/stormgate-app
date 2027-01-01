import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/core/core_config.dart';
import 'package:stormgate/platform/engine.dart';
import 'package:stormgate/platform/windows_engine.dart';

const channel = MethodChannel('stormgate/windows');

// No native helper or proxy/adapter access. The fake runner authenticates
// an ordinary local socket; the test decides precisely what the helper says.
class FakeRunner {
  final sockets = <Socket>[];
  Socket? socket;
  int stops = 0;
  int recoveries = 0;
  bool recover = false;
  String first = 'STARTED';
  Completer<void> changed = Completer<void>();

  static const request = StartRequest(
    config: {}, configurationRevision: 'fixture', mode: TunnelMode.proxy,
    control: ControlPort(21001, 'fixture'), title: 'fixture', lanDirect: false, proxyPort: 21002,
  );

  Future<Object?> call(MethodCall call) async {
    if (call.method == 'recoverStop') {
      recoveries++;
      return recover;
    }
    expect(call.method, 'launch');
    final args = (call.arguments as Map)['arguments'] as List;
    String arg(String prefix) => (args.firstWhere((v) => (v as String).startsWith(prefix)) as String).substring(prefix.length);
    final host = await Socket.connect(InternetAddress.loopbackIPv4, int.parse(arg('--port=')));
    socket = host;
    sockets.add(host);
    String buffer = '';
    var configured = false;
    host.listen((bytes) {
      buffer += utf8.decode(bytes);
      if (!configured && buffer.startsWith('2\n{}')) {
        buffer = buffer.substring(4);
        configured = true;
        host.add(utf8.encode('$first\n'));
      }
      while (configured && buffer.startsWith('STOP\n')) {
        buffer = buffer.substring(5);
        stops++;
        changed.complete();
        changed = Completer<void>();
      }
    }, onError: (Object _) {});
    host.add(utf8.encode('HELLO ${arg('--token=')}\n'));
    return 'ok';
  }

  Future<void> waitStops(int count) async {
    while (stops < count) {
      await changed.future.timeout(const Duration(seconds: 3));
    }
  }

  Future<void> say(String line) async {
    socket!.add(utf8.encode('$line\n'));
    await socket!.flush();
  }

  void close() {
    for (final socket in sockets) {
      socket.destroy();
    }
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeRunner runner;
  late WindowsEngine engine;
  late List<EngineEvent> events;
  late StreamSubscription<EngineEvent> listening;

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 30));
  Future<void> online() async {
    await engine.start(FakeRunner.request);
    await settle();
    expect(events.last.state, LinkState.on);
  }

  setUp(() {
    runner = FakeRunner();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, runner.call);
    engine = WindowsEngine(stopTimeout: const Duration(milliseconds: 350));
    events = [];
    listening = engine.events.listen(events.add);
  });

  tearDown(() async {
    runner.close();
    await listening.cancel();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test('uncertain proxy restoration stays stopping and retries only cleanup', () async {
    await online();
    final stop = engine.stop();
    final failed = expectLater(stop, throwsA(isA<EngineException>()));
    await runner.waitStops(1);
    await runner.say('STOP_UNCONFIRMED proxy');
    await failed;
    expect(events.where((event) => event.state == LinkState.off), isEmpty);
    final retry = engine.stop();
    await runner.waitStops(2);
    await runner.say('STARTED');
    await runner.say('RETRY 1');
    await settle();
    expect(events.last.state, LinkState.stopping);
    await runner.say('STOPPED');
    await retry;
    await settle();
    expect(events.last.state, LinkState.off);
    expect(events.where((event) => event.state == LinkState.on), hasLength(1));
  });

  test('silent helper times out without closing channel or inventing OFF; late STOPPED is authoritative', () async {
    await online();
    final failed = expectLater(engine.stop(), throwsA(isA<TimeoutException>()));
    await runner.waitStops(1);
    await failed;
    await settle();
    expect(events.last.state, LinkState.stopping);
    expect(events.where((e) => e.state == LinkState.off), isEmpty);
    await runner.say('STOPPED');
    await settle();
    expect(events.last.state, LinkState.off);
  });

  test('EOF is not STOPPED; guarded offline recovery must succeed before a new launch', () async {
    await online();
    final failed = expectLater(engine.stop(), throwsA(isA<EngineException>()));
    await runner.waitStops(1);
    runner.socket!.destroy();
    await failed;
    await settle();
    expect(events.last.state, LinkState.stopping);
    await expectLater(engine.start(FakeRunner.request), throwsA(isA<EngineException>()));
    await expectLater(engine.stop(), throwsA(isA<EngineException>()));
    expect(runner.recoveries, 1);
    expect(events.where((e) => e.state == LinkState.off), isEmpty);
    runner.recover = true;
    await engine.stop();
    await settle();
    expect(events.last.state, LinkState.off);
    expect(runner.recoveries, 2);
    await online();
    expect(events.where((e) => e.state == LinkState.on), hasLength(2));
  });

  test('a preflight rights failure is distinct from unconfirmed native cleanup', () async {
    runner.first = 'FAILED rights';
    await expectLater(engine.start(FakeRunner.request), throwsA(isA<EngineException>()
      .having((e) => e.failure, 'failure', EngineFailure.declined)));
    await settle();
    expect(events, isEmpty);
  });

  test('native failure is OFF only after final cleanup acknowledgement', () async {
    await online();
    await runner.say('STOPPED core-start');
    await settle();
    expect(events.last.state, LinkState.off);
    expect(events.last.failure, EngineFailure.coreFailed);
  });
}
