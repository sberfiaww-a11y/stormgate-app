import 'dart:convert';

import 'account.dart';

/// Ссылка подписки и сведения аккаунта. Хранится только в защищённом хранилище устройства.
class Session {
  const Session({required this.subscriptionUrl, required this.account, required this.botUrl, required this.supportUrl});

  final Uri subscriptionUrl;
  final Account account;
  final String botUrl;
  final String supportUrl;

  /// Продление и вход ведут в бота. Параметр нужен, чтобы бот ответил и тому, кто его давно запускал.
  String get renewUrl => botUrl.isEmpty ? '' : '$botUrl?start=app_renew';

  String get devicesUrl => botUrl.isEmpty ? '' : '$botUrl?start=app_devices';

  static Session? parse(Object? json) {
    if (json is! Map) return null;
    final url = Uri.tryParse('${json['subscription_url'] ?? ''}');
    final account = Account.parse(json['account']);
    final links = json['links'];
    if (url == null || url.scheme != 'https' || url.host.isEmpty || url.pathSegments.isEmpty || account == null) return null;
    return Session(
      subscriptionUrl: url,
      account: account,
      botUrl: _link(links is Map ? links['bot'] : null),
      supportUrl: _link(links is Map ? links['support'] : null),
    );
  }

  static Session? decode(String? text) {
    if (text == null) return null;
    try {
      return parse(jsonDecode(text));
    } on FormatException {
      return null;
    }
  }

  Session withAccount(Account account) =>
      Session(subscriptionUrl: subscriptionUrl, account: account, botUrl: botUrl, supportUrl: supportUrl);

  String encode() => jsonEncode({
    'subscription_url': '$subscriptionUrl',
    'account': account.toJson(),
    'links': {'bot': botUrl, 'support': supportUrl},
  });

  /// Открываем только https: ссылка приходит с сервера, но попадает в системный обработчик адресов.
  static String _link(Object? value) {
    final uri = Uri.tryParse('${value ?? ''}');
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty ? '$uri' : '';
  }
}
