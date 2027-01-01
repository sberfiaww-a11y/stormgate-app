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
    Map<String, Object?>? attachment;
    messenger.setMockMethodCallHandler(events, (_) async => null);
    messenger.setMockMethodCallHandler(methods, (call) async {
      commands.add(call);
      return switch (call.method) {
        'rememberSelection' => true,
        'attach' => attachment,
        'link' => 'stormgate://auth?code=C7K9M2',
        _ => null,
      };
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

    // Native sticky recovery can already be CONNECTING before the activity
    // subscribes. This is not OFF, even though its endpoint is not known yet.
    attachment = {'state': 'connecting', 'networkRevision': 18};
    final restoring = await engine.attach();
    expect(restoring?.event.state, LinkState.connecting);
    expect(restoring?.control, isNull);
    attachment = {'state': 'on', 'networkRevision': 19,
      'since': since.millisecondsSinceEpoch, 'port': 0, 'secret': ''};
    final incomplete = await engine.attach();
    expect(incomplete?.event.state, LinkState.on);
    expect(incomplete?.control, isNull);
    attachment = {'state': 'on', 'networkRevision': 19, 'since': since.millisecondsSinceEpoch,
      'port': 41002, 'secret': 'new-session', 'configurationRevision': revision};
    final restored = await engine.attach();
    expect(restored?.control?.port, 41002);
    expect(restored?.event.configurationRevision, revision);
    attachment = {'state': 'off'};
    expect(await engine.attach(), isNull);

    // initialLink is the explicit native readiness/consumption handshake.
    final links = <String>[];
    final subscription = engine.links.listen(links.add);
    expect(await engine.initialLink(), 'stormgate://auth?code=C7K9M2');
    expect(commands.last.method, 'link');
    await messenger.handlePlatformMessage('stormgate/events', codec.encodeSuccessEnvelope({
      'type': 'link', 'url': 'stormgate://auth?code=K9M2C7',
    }), (_) {});
    await Future<void>.delayed(Duration.zero);
    expect(links, ['stormgate://auth?code=K9M2C7']);
    await subscription.cancel();
  });
}
