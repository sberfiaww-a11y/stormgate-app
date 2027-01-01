import 'dart:convert';
import 'dart:io' show gzip;

import 'account.dart';
import 'http.dart';
import 'profiles.dart';
import 'vless.dart';

enum RefreshError {
  /// Ссылку заменили или отозвали: нужен новый вход по коду.
  revoked,
  network,

  /// Сервер просит повторить позже. Прежние профили остаются в силе.
  busy,
  unreadable,
}

class RefreshFailure implements Exception {
  const RefreshFailure(this.error);
  final RefreshError error;
}

/// Ответ выдачи. [profiles] нет, когда доступ закрыт: вместо маршрутов сервер прислал пояснение [notice].
class SubscriptionReply {
  const SubscriptionReply({this.profiles, this.account, this.notice = const [], this.body = ''});

  final ProfileSet? profiles;
  final Account? account;
  final List<String> notice;
  final String body;
}

/// Знак, с которого сервер начинает строки состояния вместо профилей.
const String noticeMark = '🚨';

/// Разбирает тело подписки: набор маршрутов ядра или base64-список ссылок.
SubscriptionReply parseSubscription(String body, {Account? account}) {
  final List<Map<String, Object?>> outbounds;
  String? finalTag;
  final text = body.trim();
  if (text.startsWith('{')) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      throw const RefreshFailure(RefreshError.unreadable);
    }
    final list = json is Map ? json['outbounds'] : null;
    if (json is! Map || list is! List || list.any((item) => item is! Map)) {
      throw const RefreshFailure(RefreshError.unreadable);
    }
    outbounds = [for (final item in list) (item as Map).cast<String, Object?>()];
    final route = json['route'];
    final last = route is Map ? route['final'] : null;
    finalTag = last is String ? last : null;
  } else {
    outbounds = outboundsFromLinks(_links(text));
  }
  final notice = [
    for (final outbound in outbounds)
      if ('${outbound['tag']}'.startsWith(noticeMark)) '${outbound['tag']}'.substring(noticeMark.length).trim(),
  ];
  if (notice.isNotEmpty) return SubscriptionReply(account: account, notice: notice, body: body);
  final profiles = ProfileSet.fromOutbounds(outbounds, finalTag: finalTag);
  if (profiles == null) throw const RefreshFailure(RefreshError.unreadable);
  return SubscriptionReply(profiles: profiles, account: account, body: body);
}

List<String> _links(String text) {
  if (text.startsWith('vless://')) return const LineSplitter().convert(text);
  try {
    return const LineSplitter().convert(utf8.decode(base64.decode(base64.normalize(text.replaceAll(RegExp(r'\s'), '')))));
  } on FormatException {
    throw const RefreshFailure(RefreshError.unreadable);
  }
}

class SubscriptionApi {
  const SubscriptionApi(this._send);

  final HttpSend _send;

  /// [headers] описывают устройство: по ним сервер считает занятые места.
  Future<SubscriptionReply> fetch(Uri link, Map<String, String> headers) async {
    final HttpReply reply;
    try {
      reply = await _send(HttpAsk(link.replace(queryParameters: const {'format': 'singbox'}), headers: headers));
    } on NetworkFailure {
      throw const RefreshFailure(RefreshError.network);
    }
    switch (reply.status) {
      case 200:
        final account = Account.fromHeader(reply.headers['x-stormgate-account']);
        // An authoritative denial remains a denial even if the notice body is
        // malformed. An absent/unreadable account header is not such evidence.
        if (account != null && account.state != AccessState.active) {
          return SubscriptionReply(account: account, body: reply.body);
        }
        return parseSubscription(reply.body, account: account);
      case 404:
        throw const RefreshFailure(RefreshError.revoked);
      default:
        throw const RefreshFailure(RefreshError.busy);
    }
  }
}

/// Профили содержат ключи, поэтому хранятся рядом со ссылкой, в защищённом хранилище. Оно шифрует и переписывает
/// запись целиком, сжатие уменьшает её в несколько раз.
String packBody(String body) => base64.encode(gzip.encode(utf8.encode(body)));

/// A legacy raw packed body has no proven owner. Discard it instead of potentially using another account's route.
String packOwnedBody(String owner, String body) => packBody('$owner\n$body');

String? unpackOwnedBody(String owner, String? packed) {
  if (owner.isEmpty) return null;
  final raw = unpackBody(packed);
  final prefix = '$owner\n';
  return raw != null && raw.startsWith(prefix) ? raw.substring(prefix.length) : null;
}

String? unpackBody(String? packed) {
  if (packed == null || packed.isEmpty) return null;
  try {
    return utf8.decode(gzip.decode(base64.decode(packed)));
  } on FormatException {
    return null;
  }
}
