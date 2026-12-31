import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class HttpAsk {
  const HttpAsk(this.uri, {this.method = 'GET', this.headers = const {}, this.body});

  final Uri uri;
  final String method;
  final Map<String, String> headers;
  final Object? body;
}

class HttpReply {
  const HttpReply(this.status, this.body, [this.headers = const {}]);

  final int status;
  final String body;

  /// Имена в нижнем регистре.
  final Map<String, String> headers;

  Object? get json {
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }
}

/// Ответа нет: сеть, имя узла, TLS или время ожидания. Подробности не показываем и не записываем: в них есть адрес.
class NetworkFailure implements Exception {
  const NetworkFailure();
}

/// Отправка запроса. В тестах её заменяет функция с готовыми ответами.
typedef HttpSend = Future<HttpReply> Function(HttpAsk ask);

class HttpTransport {
  HttpTransport() {
    _client
      ..connectionTimeout = const Duration(seconds: 10)
      ..idleTimeout = const Duration(seconds: 15);
  }

  static const int _limit = 2 * 1024 * 1024;
  final HttpClient _client = HttpClient();

  Future<HttpReply> send(HttpAsk ask) async {
    try {
      return await _exchange(ask).timeout(const Duration(seconds: 25));
    } on NetworkFailure {
      rethrow;
    } on Exception {
      throw const NetworkFailure();
    }
  }

  Future<HttpReply> _exchange(HttpAsk ask) async {
    if (ask.uri.scheme != 'https') throw const NetworkFailure();
    final request = await _client.openUrl(ask.method, ask.uri);
    // Ссылка подписки служит ключом: на другой адрес её не переносим.
    request.followRedirects = false;
    ask.headers.forEach(request.headers.set);
    if (ask.body != null) {
      final bytes = utf8.encode(jsonEncode(ask.body));
      request.headers.contentType = ContentType.json;
      request.contentLength = bytes.length;
      request.add(bytes);
    }
    final response = await request.close();
    final bytes = BytesBuilder(copy: false);
    await for (final part in response) {
      bytes.add(part);
      if (bytes.length > _limit) throw const NetworkFailure();
    }
    final headers = <String, String>{};
    response.headers.forEach((name, values) => headers[name.toLowerCase()] = values.join(', '));
    return HttpReply(response.statusCode, utf8.decode(bytes.takeBytes(), allowMalformed: true), headers);
  }

  void close() => _client.close(force: true);
}
