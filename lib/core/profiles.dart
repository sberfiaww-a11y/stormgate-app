/// Профили подписки и четыре группы локаций в порядке, который закреплён регламентом сервиса.
library;

import 'outbounds.dart';

enum LocationGroup {
  auto('🇪🇺', '⚡️ Авто'),
  russia('🇷🇺', 'Россия ⚡️'),
  sweden('🇸🇪', 'Швеция ⚡️'),
  finland('🇫🇮', 'Финляндия ⚡️');

  const LocationGroup(this.flag, this.title);

  /// С этого флага начинается имя профиля, которое присылает сервер.
  final String flag;

  /// Название группы одинаково на всех языках, как и в остальных интерфейсах сервиса.
  final String title;

  static LocationGroup of(String tag) => values.firstWhere((group) => tag.startsWith(group.flag), orElse: () => auto);
}

class Endpoint {
  const Endpoint(this.host, this.port);

  final String host;
  final int port;

  @override
  bool operator ==(Object other) => other is Endpoint && other.host == host && other.port == port;

  @override
  int get hashCode => Object.hash(host, port);
}

class ServerProfile {
  const ServerProfile({required this.tag, required this.group, required this.automatic, required this.endpoints});

  /// Имя в точности как у сервера. По нему профиль выбирается внутри ядра.
  final String tag;
  final LocationGroup group;

  /// Автовыбор: ядро само держит лучший маршрут из нескольких.
  final bool automatic;

  /// Куда идёт первое соединение. По этим адресам измеряется задержка без подключения.
  final List<Endpoint> endpoints;

  /// Имя без флага и знака молнии: их рисует интерфейс.
  String get title => tag.replaceFirst(RegExp(r'^[\u{1F1E6}-\u{1F1FF}]{2}\s*(?:⚡\uFE0F?\s*)?', unicode: true), '');
}

/// Набор маршрутов подписки. В [outbounds] лежат только известные приложению узлы и поля, см. `outbounds.dart`.
class ProfileSet {
  ProfileSet._(this.outbounds, this.mainTag, this.profiles);

  final List<Map<String, Object?>> outbounds;

  /// Группа выбора, в которой лежат все профили.
  final String mainTag;
  final List<ServerProfile> profiles;

  static const Set<String> _groups = {'selector', 'urltest'};

  /// `null`, если в наборе нет ни одного пригодного профиля.
  static ProfileSet? fromOutbounds(List<Object?> source, {String? finalTag}) {
    final given = <Map<String, Object?>>[];
    final tags = <String>{};
    for (final item in source) {
      if (item is! Map) return null;
      final outbound = item.cast<String, Object?>();
      final tag = outbound['tag'];
      if (tag is! String || tag.isEmpty || outbound['type'] is! String || !tags.add(tag)) return null;
      given.add(outbound);
    }
    final outbounds = knownOutbounds(given);
    final byTag = {for (final outbound in outbounds) outbound['tag']! as String: outbound};
    final selectors = outbounds.where((outbound) => outbound['type'] == 'selector');
    if (selectors.isEmpty) return null;
    final main = byTag[finalTag]?['type'] == 'selector' ? byTag[finalTag]! : selectors.first;

    List<Endpoint> reach(String tag, [int depth = 0]) {
      final outbound = byTag[tag];
      if (outbound == null || depth > 4) return const [];
      if (_groups.contains(outbound['type'])) {
        return <Endpoint>{for (final member in _names(outbound)) ...reach(member, depth + 1)}.toList();
      }
      // Профиль с промежуточным входом соединяется сначала с ним, а не с конечным адресом.
      final detour = outbound['detour'];
      if (detour is String && detour.isNotEmpty) return reach(detour, depth + 1);
      final host = outbound['server'], port = outbound['server_port'];
      return host is String && host.isNotEmpty && port is int ? [Endpoint(host, port)] : const [];
    }

    final profiles = <ServerProfile>[];
    for (final tag in _names(main)) {
      final outbound = byTag[tag];
      if (outbound == null) return null;
      final endpoints = reach(tag);
      if (endpoints.isEmpty) continue;
      profiles.add(ServerProfile(
        tag: tag,
        group: LocationGroup.of(tag),
        automatic: _groups.contains(outbound['type']),
        endpoints: endpoints,
      ));
    }
    return profiles.isEmpty ? null : ProfileSet._(outbounds, main['tag']! as String, List.unmodifiable(profiles));
  }

  static Iterable<String> _names(Map<String, Object?> outbound) {
    final names = outbound['outbounds'];
    return names is List ? names.whereType<String>() : const [];
  }

  List<ServerProfile> of(LocationGroup group) => [
        for (final profile in profiles)
          if (profile.group == group) profile,
      ];

  ServerProfile? find(String? tag) {
    for (final profile in profiles) {
      if (profile.tag == tag) return profile;
    }
    return null;
  }

  /// Выбор клиента, если он ещё есть в подписке, иначе первый профиль: у сервиса это автовыбор.
  ServerProfile choose(String? tag) => find(tag) ?? profiles.first;
}
