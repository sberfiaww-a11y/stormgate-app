import 'dart:convert';

/// Что сервер говорит о доступе. Названия состояний те же, что в заголовке `x-stormgate-account`.
enum AccessState {
  active('active'),
  expired('expired'),
  paused('disabled'),
  deviceLimit('device_limit');

  const AccessState(this.wire);
  final String wire;

  static AccessState? parse(Object? value) {
    for (final state in values) {
      if (state.wire == value) return state;
    }
    return null;
  }
}

/// Тариф, срок и места. Сервер присылает их при входе и вместе с каждым обновлением профилей.
class Account {
  const Account({
    required this.state,
    required this.name,
    required this.tariff,
    required this.expiresAt,
    required this.unlimited,
    required this.devices,
    required this.deviceLimit,
  });

  final AccessState state;
  final String name;
  final String tariff;
  final DateTime expiresAt;
  final bool unlimited;
  final int devices;

  /// 0: число устройств не ограничено.
  final int deviceLimit;

  /// Последняя секунда, которую хранит `DateTime`. Число больше неё означает повреждённый ответ.
  static const int _lastMoment = 8640000000000;

  static Account? parse(Object? json) {
    if (json is! Map) return null;
    final state = AccessState.parse(json['state']);
    final expires = json['expires_at'], devices = json['devices'], limit = json['device_limit'];
    if (state == null || expires is! int || devices is! int || limit is! int) return null;
    if (expires < 0 || expires > _lastMoment) return null;
    return Account(
      state: state,
      name: '${json['name'] ?? ''}',
      tariff: '${json['tariff'] ?? ''}',
      expiresAt: DateTime.fromMillisecondsSinceEpoch(expires * 1000, isUtc: true),
      unlimited: json['unlimited'] == true,
      devices: devices,
      deviceLimit: limit,
    );
  }

  static Account? fromHeader(String? header) {
    if (header == null || header.isEmpty) return null;
    try {
      return parse(jsonDecode(utf8.decode(base64.decode(header))));
    } on FormatException {
      return null;
    }
  }

  Map<String, Object?> toJson() => {
        'state': state.wire,
        'name': name,
        'tariff': tariff,
        'expires_at': expiresAt.millisecondsSinceEpoch ~/ 1000,
        'unlimited': unlimited,
        'devices': devices,
        'device_limit': deviceLimit,
      };

  /// Доступ закончился и без ответа сервера: срок известен заранее.
  bool usable(DateTime now) => state == AccessState.active && (unlimited || expiresAt.isAfter(now));

  int daysLeft(DateTime now) {
    final left = expiresAt.difference(now);
    return left.isNegative ? 0 : (left.inSeconds / Duration.secondsPerDay).ceil();
  }
}
