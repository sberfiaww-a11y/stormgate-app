import 'dart:convert';
import 'dart:io';

import 'core_config.dart';

class Traffic {
  const Traffic(this.up, this.down);

  /// Байт в секунду.
  final int up;
  final int down;

  static const Traffic none = Traffic(0, 0);
}

/// Управление работающим ядром: скорость, смена маршрута без разрыва туннеля и проверка задержки.
abstract interface class CoreControl {
  /// Ждёт, пока ядро начнёт отвечать. `false`: за отведённое время не ответило.
  Future<bool> ready();

  /// Меняет маршрут на ходу. `false`: ядро отказало в выборе; [SelectorUncertain]: нет ответа о записи.
  Future<bool> select(String group, String tag);

  /// Задержка полного пути через профиль. `null`: маршрут не ответил.
  Future<int?> delay(String tag);

  /// Скорость раз в секунду. Поток заканчивается вместе с ядром.
  Stream<Traffic> traffic();
  void close();
}

/// A timed-out or interrupted mutation is not a negative acknowledgement.
/// The old request may still change the native selector after the Dart Future ends.
class SelectorUncertain implements Exception {
  const SelectorUncertain();
}

/// Один и тот же код служит Android и Windows: ядро отвечает на локальном порту с одноразовым ключом.
class CoreApi implements CoreControl {
  CoreApi(this.control) {
    // Системный прокси указывает на само ядро, к его управлению обращаемся всегда напрямую.
    _client.findProxy = (_) => 'DIRECT';
    _client.connectionTimeout = const Duration(seconds: 2);
  }

  /// Проверочный адрес: короткий ответ без содержимого.
  static const String probe = 'https://www.gstatic.com/generate_204';

  final ControlPort control;
  final HttpClient _client = HttpClient();
  bool _closed = false;

  Future<(int, String)> _call(String method, List<String> path, {Map<String, String>? query, Object? body, Duration? wait}) async {
    final uri = Uri(scheme: 'http', host: '127.0.0.1', port: control.port, pathSegments: path, queryParameters: query);
    Future<(int, String)> exchange() async {
      final response = await (await _open(method, uri, body)).close();
      return (response.statusCode, await utf8.decodeStream(response));
    }

    return exchange().timeout(wait ?? const Duration(seconds: 3));
  }

  Future<HttpClientRequest> _open(String method, Uri uri, Object? body) async {
    final request = await _client.openUrl(method, uri);
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${control.secret}');
    if (body != null) {
      final bytes = utf8.encode(jsonEncode(body));
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    return request;
  }

  @override
  Future<bool> ready({Duration within = const Duration(seconds: 12)}) async {
    final watch = Stopwatch()..start();
    while (!_closed && watch.elapsed < within) {
      try {
        final (status, _) = await _call('GET', ['version'], wait: const Duration(seconds: 1));
        if (status == HttpStatus.ok) return true;
      } on Exception {
        // Ядро ещё запускается.
      }
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    return false;
  }

  @override
  Future<bool> select(String group, String tag) async {
    try {
      final (status, _) = await _call('PUT', ['proxies', group], body: {'name': tag});
      return status == HttpStatus.noContent;
    } on Exception {
      // Future.timeout does not cancel the underlying server-side PUT.
      throw const SelectorUncertain();
    }
  }

  @override
  Future<int?> delay(String tag, {Duration within = const Duration(seconds: 5)}) async {
    try {
      final (status, body) = await _call('GET', ['proxies', tag, 'delay'],
          query: {'timeout': '${within.inMilliseconds}', 'url': probe}, wait: within + const Duration(seconds: 2));
      if (status != HttpStatus.ok) return null;
      final json = jsonDecode(body);
      final value = json is Map ? json['delay'] : null;
      return value is int && value > 0 ? value : null;
    } on Exception {
      return null;
    }
  }

  @override
  Stream<Traffic> traffic() async* {
    final uri = Uri(scheme: 'http', host: '127.0.0.1', port: control.port, path: 'traffic');
    final HttpClientResponse response;
    try {
      response = await (await _open('GET', uri, null)).close();
      if (response.statusCode != HttpStatus.ok) return;
    } on Exception {
      return;
    }
    try {
      await for (final line in response.transform(utf8.decoder).transform(const LineSplitter())) {
        final json = jsonDecode(line);
        if (json is Map && json['up'] is int && json['down'] is int) {
          yield Traffic(json['up'] as int, json['down'] as int);
        }
      }
    } on Exception {
      return;
    }
  }

  @override
  void close() {
    _closed = true;
    _client.close(force: true);
  }
}
