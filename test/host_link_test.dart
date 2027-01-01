import 'dart:async';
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
    const config = '{"tag":"🇸🇪 Швеция · Основной ∞"}';
    final size = utf8.encode(config).length;
    final packet = '$size\n${config}STOP\n';
    final expectedLength = utf8.encode(packet).length;
    final heard = <int>[], readCommands = Completer<void>();
    final closed = helper.listen((chunk) {
      heard.addAll(chunk);
      if (heard.length >= expectedLength && !readCommands.isCompleted) readCommands.complete();
    }).asFuture<void>();
    link
      ..sendConfig(config)
      ..stop();
    final lines = link.lines.take(2).toList();
    helper.add(utf8.encode('STARTED\nLOG первая'));
    await helper.flush();
    helper.add(utf8.encode(' строка\n'));
    expect(await lines, ['STARTED', 'LOG первая строка']);
    // close() is an emergency socket abort, not a write flush. The real host acknowledges STOP.
    // Wait for the loopback fixture to read both commands before testing its observed payload.
    await readCommands.future.timeout(const Duration(seconds: 5));
    link.close();
    await closed.catchError((Object _) {});
    expect(utf8.decode(heard), packet);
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
