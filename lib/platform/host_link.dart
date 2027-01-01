import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Разговор с помощником `StormGateCore.exe` через локальный адрес.
///
/// Помощник держит ядро и системный прокси. Канал служит и сигналом жизни: если приложение закрылось или упало,
/// соединение рвётся, и помощник сам убирает прокси, маршруты и адаптер.
///
/// Приложение ждёт на случайном порту и пускает только того, кто первой строкой назвал одноразовый ключ.
class HostLink {
  HostLink._(this._socket, this.lines);

  static const Duration _greeting = Duration(seconds: 5);

  final Socket _socket;

  /// Строки помощника: `STARTED`, `RETRY n`, `LOG текст`, preflight `FAILED причина`,
  /// `STOPPED [причина]` (cleanup confirmed), `STOP_UNCONFIRMED причина`.
  final Stream<String> lines;

  /// Ждёт помощника. `null`: за отведённое время он не пришёл.
  static Future<HostLink?> accept(ServerSocket gate, String token, Duration within) async {
    final found = Completer<HostLink?>();
    final timer = Timer(within, () {
      if (!found.isCompleted) found.complete(null);
    });
    final waiting = gate.listen((socket) async {
      final link = await _greet(socket, token);
      if (link == null) {
        socket.destroy();
      } else if (found.isCompleted) {
        link.close();
      } else {
        found.complete(link);
      }
    }, onError: (Object _) {});
    final link = await found.future;
    timer.cancel();
    await waiting.cancel();
    await gate.close();
    return link;
  }

  static Future<HostLink?> _greet(Socket socket, String token) async {
    socket.setOption(SocketOption.tcpNoDelay, true);
    // Запись в закрытый канал сообщает об ошибке здесь. О самом обрыве скажет поток строк.
    unawaited(socket.done.then((_) {}, onError: (Object _) {}));
    final lines = socket
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .handleError((Object _) {})
        .asBroadcastStream();
    try {
      final first = await lines.first.timeout(_greeting);
      return _same(first, 'HELLO $token') ? HostLink._(socket, lines) : null;
    } on Exception {
      return null;
    } on StateError {
      return null; // соединение закрыли, не представившись
    }
  }

  /// Длина и содержимое сравниваются целиком: время ответа не подсказывает ключ.
  static bool _same(String given, String expected) {
    var difference = given.length ^ expected.length;
    for (var i = 0; i < given.length && i < expected.length; i++) {
      difference |= given.codeUnitAt(i) ^ expected.codeUnitAt(i);
    }
    return difference == 0;
  }

  /// Конфигурация передаётся по каналу и на диск не попадает: в ней ключи подписки.
  void sendConfig(String json) {
    final bytes = utf8.encode(json);
    _socket
      ..add(ascii.encode('${bytes.length}\n'))
      ..add(bytes);
  }

  void stop() => _socket.add(ascii.encode('STOP\n'));

  void close() => _socket.destroy();
}

String randomKey([int bytes = 24]) {
  final random = Random.secure();
  return [for (var i = 0; i < bytes; i++) random.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
}

/// Свободный порт локального адреса.
Future<int> freePort() async {
  final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final port = socket.port;
  await socket.close();
  return port;
}
