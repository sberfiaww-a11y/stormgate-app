import 'dart:convert';

import 'account.dart';

/// Ссылка подписки и сведения аккаунта. Хранится только в защищённом хранилище устройства.
class Session {
  const Session({required this.subscriptionUrl, required this.account, required this.botUrl, required this.supportUrl, this.cacheId = ''});

  final Uri subscriptionUrl;
  final Account account;
  final String botUrl;
  final String supportUrl;
  /// Generated locally per login; the secure profile cache is valid only for this owner.
  final String cacheId;

  /// Продление и вход ведут в бота. Параметр нужен, чтобы бот ответил и тому, кто его давно запускал.
  String get renewUrl => botUrl.isEmpty || account.unlimited || account.state == AccessState.paused || account.state == AccessState.deviceLimit ? '' : '$botUrl?start=app_renew';

  String get helpUrl => supportUrl.isNotEmpty ? supportUrl : botUrl;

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
      final json = jsonDecode(text);
      final session = parse(json);
      if (session == null) return null;
      final owner = json is Map ? json['cache_id'] : null;
      return owner is String && RegExp(r'^[a-f0-9]{48}$').hasMatch(owner) ? session.withCacheId(owner) : session;
    } on FormatException {
      return null;
    }
  }

  Session withAccount(Account account) =>
      Session(subscriptionUrl: subscriptionUrl, account: account, botUrl: botUrl, supportUrl: supportUrl, cacheId: cacheId);

  Session withCacheId(String id) =>
      Session(subscriptionUrl: subscriptionUrl, account: account, botUrl: botUrl, supportUrl: supportUrl, cacheId: id);

  String encode() => jsonEncode({
    'subscription_url': '$subscriptionUrl',
    'account': account.toJson(),
    'links': {'bot': botUrl, 'support': supportUrl},
    if (cacheId.isNotEmpty) 'cache_id': cacheId,
  });

  /// Открываем только https: ссылка приходит с сервера, но попадает в системный обработчик адресов.
  static String _link(Object? value) {
    final uri = Uri.tryParse('${value ?? ''}');
    return uri != null && uri.scheme == 'https' && uri.host.isNotEmpty ? '$uri' : '';
  }
}
