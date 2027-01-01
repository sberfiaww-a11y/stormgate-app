import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/core/core_config.dart';
import 'package:stormgate/platform/android_engine.dart';
import 'package:stormgate/platform/engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Android bridge sends only session-bound recovery selection and accepts native network invalidation', () async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const methods = MethodChannel('stormgate/engine'), events = MethodChannel('stormgate/events');
    const codec = StandardMethodCodec();
    final commands = <MethodCall>[];
    messenger.setMockMethodCallHandler(events, (_) async => null);
    messenger.setMockMethodCallHandler(methods, (call) async {
      commands.add(call);
      return call.method == 'rememberSelection' ? true : null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockMethodCallHandler(events, null);
    });

    final engine = AndroidEngine();
    final since = DateTime.utc(2027, 1, 1, 1);
    const control = ControlPort(41001, 'synthetic-secret');
    expect(await engine.rememberSelection(control: control, since: since,
      group: 'main', tag: 'finland', title: 'Finland'), isTrue);
    expect(commands.single.method, 'rememberSelection');
    expect(commands.single.arguments, {
      'port': 41001, 'secret': 'synthetic-secret', 'sessionStart': since.millisecondsSinceEpoch,
      'group': 'main', 'tag': 'finland', 'title': 'Finland',
    });
    final revision = 'a' * 64;
    await engine.start(StartRequest(config: const {'synthetic': true}, configurationRevision: revision,
      mode: TunnelMode.tun, control: control, title: 'Finland', lanDirect: false));
    expect(commands.last.method, 'start');
    expect((commands.last.arguments as Map)['configurationRevision'], revision);
    final next = engine.events.first;
    await messenger.handlePlatformMessage('stormgate/events', codec.encodeSuccessEnvelope({
      'type':'network', 'state':'on', 'since': since.millisecondsSinceEpoch,
      'networkRevision': 17, 'port':41001, 'secret':'synthetic-secret', 'configurationRevision':revision,
    }), (_) {});
    final event = await next.timeout(const Duration(seconds: 2));
    expect(event.state, LinkState.on);
    expect(event.since?.millisecondsSinceEpoch, since.millisecondsSinceEpoch);
    expect(event.networkRevision, 17);
    expect(event.routeInvalidated, isTrue);
    expect(event.configurationRevision, revision);
  });
}
