import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/platform/host_link.dart';

/// Разговор с помощником по настоящему локальному сокету: здесь помощника играет сам тест.
void main() {
  Future<ServerSocket> gate() => ServerSocket.bind(InternetAddress.loopbackIPv4, 0);

  test('помощник входит по ключу, получает конфигурацию целиком и команду остановки', () async {
    final server = await gate();
    final arrival = HostLink.accept(server, 'ключ', const Duration(seconds: 5));
    final helper = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    helper.add(utf8.encode('HELLO ключ\n'));
    final link = (await arrival)!;
    final heard = <int>[];
    final closed = helper.listen(heard.addAll).asFuture<void>();
    const config = '{"tag":"🇸🇪 Швеция · Основной ∞"}';
    link
      ..sendConfig(config)
      ..stop();
    final lines = link.lines.take(2).toList();
    helper.add(utf8.encode('STARTED\nLOG первая'));
    await helper.flush();
    helper.add(utf8.encode(' строка\n'));
    expect(await lines, ['STARTED', 'LOG первая строка']);
    link.close();
    await closed.catchError((Object _) {});
    final size = utf8.encode(config).length;
    expect(utf8.decode(heard), '$size\n${config}STOP\n');
    helper.destroy();
  });

  test('чужой процесс не входит и не мешает помощнику', () async {
    final server = await gate();
    final arrival = HostLink.accept(server, 'ключ', const Duration(seconds: 5));
    final stranger = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    stranger.add(utf8.encode('HELLO другой\n'));
    await stranger.listen((_) {}).asFuture<void>().catchError((Object _) {}); // его отключили
    final helper = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
    helper.add(utf8.encode('HELLO ключ\n'));
    final link = await arrival;
    expect(link, isNotNull);
    link!.close();
    stranger.destroy();
    helper.destroy();
  });

  test('без помощника ожидание заканчивается', () async {
    expect(await HostLink.accept(await gate(), 'ключ', const Duration(milliseconds: 50)), isNull);
  });

  test('ключи не повторяются, порт свободен', () async {
    expect({for (var i = 0; i < 50; i++) randomKey()}, hasLength(50));
    expect(randomKey(), matches(RegExp(r'^[0-9a-f]{48}$')));
    final port = await freePort();
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    expect(socket.port, port);
    await socket.close();
  });
}
