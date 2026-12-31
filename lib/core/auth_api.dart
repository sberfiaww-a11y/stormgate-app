import 'account.dart';
import 'http.dart';
import 'session.dart';

enum LoginError {
  invalidCode,
  tooMany,
  missing,
  expired,
  paused,
  deviceLimit,
  network,
  server,

  /// В сборке нет адреса сервиса.
  notConfigured,
}

class LoginFailure implements Exception {
  const LoginFailure(this.error, {this.retryAfter});

  final LoginError error;
  final Duration? retryAfter;
}

/// Обмен одноразового кода на подписку. Код живёт только в этом запросе: он не сохраняется и не попадает в журнал.
class AuthApi {
  const AuthApi(this._send, this.base);

  final HttpSend _send;
  final String base;

  static const Map<String, LoginError> _reasons = {
    'invalid_code': LoginError.invalidCode,
    'too_many_attempts': LoginError.tooMany,
    'subscription_missing': LoginError.missing,
    'subscription_expired': LoginError.expired,
    'subscription_paused': LoginError.paused,
    'device_limit': LoginError.deviceLimit,
  };

  Future<Session> exchange({
    required String code,
    required String hwid,
    required String system,
    required String model,
    required Map<String, String> headers,
  }) async {
    final root = Uri.tryParse(base);
    if (root == null || root.scheme != 'https' || root.host.isEmpty) throw const LoginFailure(LoginError.notConfigured);
    final HttpReply reply;
    try {
      reply = await _send(HttpAsk(
        root.replace(path: '/api/app/exchange'),
        method: 'POST',
        headers: headers,
        body: {'code': code, 'hwid': hwid, 'os': system, 'model': model},
      ));
    } on NetworkFailure {
      throw const LoginFailure(LoginError.network);
    }
    final json = reply.json;
    if (reply.status == 200) {
      final session = Session.parse(json);
      if (session != null && session.account.state == AccessState.active) return session;
      throw const LoginFailure(LoginError.server);
    }
    final wait = json is Map ? json['retry_after'] : null;
    throw LoginFailure(
      _reasons[json is Map ? json['reason'] : null] ?? (reply.status == 429 ? LoginError.tooMany : LoginError.server),
      retryAfter: wait is int ? Duration(seconds: wait) : null,
    );
  }
}
