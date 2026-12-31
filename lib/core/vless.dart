/// Запасной разбор подписки из ссылок `vless://`, если сервер ответил не готовым набором, а списком.
library;

const String mainGroup = '🚀 StormGate⚡';
const String autoProfile = '🇪🇺 ⚡ Автовыбор ∞';
const String relayAutoProfile = '🇷🇺 Россия · Автовыбор ∞';
const String _probe = 'https://www.gstatic.com/generate_204';

/// Маршрут ядра из ссылки. `null`: ссылка повреждена или её транспорт ядро не поддерживает (XHTTP).
Map<String, Object?>? vlessOutbound(String link) {
  final uri = Uri.tryParse(link.trim());
  if (uri == null || uri.scheme != 'vless' || uri.userInfo.isEmpty || uri.host.isEmpty || !uri.hasPort) return null;
  final Map<String, String> query;
  final String tag;
  try {
    query = uri.queryParameters;
    tag = Uri.decodeComponent(uri.fragment);
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
  final network = query['type'] ?? 'tcp';
  if (tag.isEmpty || (network != 'tcp' && network != 'grpc')) return null;
  final flow = query['flow'] ?? '';
  return {
    'type': 'vless',
    'tag': tag,
    'server': uri.host,
    'server_port': uri.port,
    'uuid': uri.userInfo,
    if (query['security'] == 'reality')
      'tls': {
        'enabled': true,
        'server_name': query['sni'] ?? '',
        'utls': {'enabled': true, 'fingerprint': (query['fp'] ?? '').isEmpty ? 'chrome' : query['fp']},
        'reality': {'enabled': true, 'public_key': query['pbk'] ?? '', 'short_id': query['sid'] ?? ''},
      },
    // Vision работает только поверх TCP.
    if (network == 'tcp' && flow.isNotEmpty) 'flow': flow,
    if (network == 'grpc') 'transport': {'type': 'grpc', 'service_name': query['serviceName'] ?? ''},
  };
}

/// Набор с теми же группами, какие собирает сервер: автовыбор по прямым маршрутам и отдельный по российским.
List<Map<String, Object?>> outboundsFromLinks(Iterable<String> links) {
  final nodes = <String, Map<String, Object?>>{};
  for (final link in links) {
    final node = vlessOutbound(link);
    final tag = node?['tag'];
    if (node == null || tag == autoProfile || tag == relayAutoProfile) continue;
    nodes.putIfAbsent(tag! as String, () => node);
  }
  if (nodes.isEmpty) return const [];
  final relays = nodes.keys.where((tag) => tag.startsWith('🇷🇺')).toList();
  final direct = nodes.keys.where((tag) => !tag.startsWith('🇷🇺')).toList();
  Map<String, Object?> best(String tag, List<String> members) =>
      {'type': 'urltest', 'tag': tag, 'outbounds': members, 'url': _probe, 'interval': '3m'};
  final groups = [
    best(autoProfile, direct.isEmpty ? relays : direct),
    if (relays.length > 1) best(relayAutoProfile, relays),
  ];
  return [
    {
      'type': 'selector',
      'tag': mainGroup,
      'outbounds': [for (final group in groups) group['tag'], ...nodes.keys],
    },
    ...groups,
    ...nodes.values,
  ];
}
