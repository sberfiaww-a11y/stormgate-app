/// Что приложение берёт из набора маршрутов сервера.
///
/// Набор попадает в сетевое ядро, а на Windows оно может работать с правами администратора. Поэтому берутся только виды
/// узлов, которыми пользуется сервис, и только их известные поля. Незнакомое поле пропускается, узел незнакомого вида
/// пропускается вместе со ссылками на него: после перемен на сервере прежние версии приложения продолжают работать.
///
/// Те же имена проверяет помощник Windows, `windows/core_host/config_check.cpp`. Новое поле нужно добавить в оба места.
library;

enum _Field { text, number, flag, names }

const Map<String, Object> _vless = {
  'type': _Field.text,
  'tag': _Field.text,
  'server': _Field.text,
  'server_port': _Field.number,
  'uuid': _Field.text,
  'flow': _Field.text,
  'detour': _Field.text,
  'tls': <String, Object>{
    'enabled': _Field.flag,
    'server_name': _Field.text,
    'utls': <String, Object>{'enabled': _Field.flag, 'fingerprint': _Field.text},
    'reality': <String, Object>{'enabled': _Field.flag, 'public_key': _Field.text, 'short_id': _Field.text},
  },
  'transport': <String, Object>{'type': _Field.text, 'service_name': _Field.text},
};

const Map<String, Object> _selector = {
  'type': _Field.text,
  'tag': _Field.text,
  'outbounds': _Field.names,
  'default': _Field.text,
  'interrupt_exist_connections': _Field.flag,
};

const Map<String, Object> _urltest = {
  'type': _Field.text,
  'tag': _Field.text,
  'outbounds': _Field.names,
  'url': _Field.text,
  'interval': _Field.text,
  'tolerance': _Field.number,
  'idle_timeout': _Field.text,
  'interrupt_exist_connections': _Field.flag,
};

const Map<String, Map<String, Object>> _kinds = {'vless': _vless, 'selector': _selector, 'urltest': _urltest};

/// Имена всех полей, которые могут попасть в ядро из ответа сервера. По ним тест сверяет список помощника Windows.
Set<String> outboundFieldNames() {
  Iterable<String> names(Map<String, Object> shape) sync* {
    for (final MapEntry(:key, :value) in shape.entries) {
      yield key;
      if (value is Map<String, Object>) yield* names(value);
    }
  }

  return {for (final shape in _kinds.values) ...names(shape)};
}

/// Узлы, с которыми приложение умеет работать. Ссылок на пропущенные узлы в наборе не остаётся.
List<Map<String, Object?>> knownOutbounds(Iterable<Map<String, Object?>> source) {
  var kept = <Map<String, Object?>>[
    for (final outbound in source)
      if (_accept(outbound) case final accepted?) accepted,
  ];
  while (true) {
    final tags = {for (final outbound in kept) outbound['tag']};
    final linked = <Map<String, Object?>>[
      for (final outbound in kept)
        if (_link(outbound, tags) case final whole?) whole,
    ];
    if (linked.length == kept.length) return linked;
    kept = linked; // узел выпал: на него могли ссылаться другие
  }
}

Map<String, Object?>? _accept(Map<String, Object?> source) {
  final shape = _kinds[source['type']];
  final outbound = shape == null ? null : _known(source, shape);
  if (outbound == null || outbound['type'] != 'vless') return outbound;
  final host = outbound['server'], port = outbound['server_port'], transport = outbound['transport'];
  if (host is! String || host.isEmpty || port is! int || port < 1 || port > 65535) return null;
  return transport is Map && transport['type'] != 'grpc' ? null : outbound;
}

/// Известные поля узла. `null`: в известном поле лежит значение чужого вида, такой узел повреждён.
Map<String, Object?>? _known(Map<Object?, Object?> source, Map<String, Object> shape) {
  final result = <String, Object?>{};
  for (final MapEntry(key: name, value: kind) in shape.entries) {
    final value = source[name];
    if (value == null) continue;
    final Object? taken = switch (kind) {
      _Field.text => value is String ? value : null,
      _Field.number => value is int ? value : null,
      _Field.flag => value is bool ? value : null,
      _Field.names => value is List && value.every((item) => item is String) ? value : null,
      final Map<String, Object> inner => value is Map ? _known(value, inner) : null,
      _ => null,
    };
    if (taken == null) return null;
    result[name] = taken;
  }
  return result;
}

/// Узел без ссылок на то, чего в наборе нет. `null`: без пропавшего узла он не работает.
Map<String, Object?>? _link(Map<String, Object?> outbound, Set<Object?> tags) {
  final detour = outbound['detour'], members = outbound['outbounds'];
  if (detour != null && !tags.contains(detour)) return null;
  if (members is! List) return outbound['type'] == 'vless' ? outbound : null;
  final alive = <Object?>[
    for (final member in members)
      if (tags.contains(member)) member,
  ];
  if (alive.isEmpty) return null;
  final result = {...outbound, 'outbounds': alive};
  if (!alive.contains(result['default'])) result.remove('default');
  return result;
}
