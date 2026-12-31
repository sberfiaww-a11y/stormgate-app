import 'http.dart';

class UpdateInfo {
  const UpdateInfo({required this.version, required this.url, required this.notes});

  final String version;
  final Uri url;
  final Map<String, String> notes;
}

/// Сравнение версий `1.2.3`. Хвост после `-` и `+` не учитывается.
int compareVersions(String first, String second) {
  List<int> parts(String version) =>
      [for (final part in version.split(RegExp('[-+]')).first.split('.')) int.tryParse(part) ?? 0];
  final a = parts(first), b = parts(second);
  for (var i = 0; i < 3; i++) {
    final difference = (i < a.length ? a[i] : 0) - (i < b.length ? b[i] : 0);
    if (difference != 0) return difference.sign;
  }
  return 0;
}

/// Допускает только доверенный хост релиза: тот же домен, его поддомены или официальное хранилище GitHub.
bool isTrustedUpdateHost(Uri target, Uri? manifest) {
  if (target.scheme != 'https' || target.host.isEmpty) return false;
  if (manifest == null) return true;
  final host = target.host.toLowerCase();
  final origin = manifest.host.toLowerCase();
  if (host == origin) return true;
  if (origin == 'github.com' &&
      (host == 'github.com' || host.endsWith('.github.com') || host.endsWith('.githubusercontent.com'))) {
    return true;
  }
  final originParts = origin.split('.');
  final hostParts = host.split('.');
  if (originParts.length >= 2 && hostParts.length >= 2) {
    final base = originParts.sublist(originParts.length - 2).join('.');
    if (host == base || host.endsWith('.$base')) return true;
  }
  return false;
}

/// Новая версия из `latest.json` или `null`. Приложение ничего не скачивает само: оно открывает ссылку в браузере.
UpdateInfo? parseUpdate(Object? json, {required String current, required String system, Uri? manifest}) {
  if (json is! Map) return null;
  final version = json['version'], build = json[system];
  if (version is! String || !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version) || build is! Map) return null;
  final uri = Uri.tryParse('${build['url'] ?? ''}');
  if (uri == null || !isTrustedUpdateHost(uri, manifest) || compareVersions(version, current) <= 0) return null;
  final notes = json['notes'];
  return UpdateInfo(version: version, url: uri, notes: {
    if (notes is Map)
      for (final entry in notes.entries) '${entry.key}': '${entry.value}',
  });
}

class UpdateApi {
  const UpdateApi(this._send, this.manifest);

  final HttpSend _send;
  final String manifest;

  /// Ошибка сети бросает [NetworkFailure], отсутствие новой версии возвращает `null`.
  Future<UpdateInfo?> check({required String current, required String system}) async {
    final uri = Uri.tryParse(manifest);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return null;
    var reply = await _send(HttpAsk(uri));
    // Адрес выпуска GitHub отвечает переходом на хранилище файлов. Ключей в этом запросе нет.
    for (var hop = 0; hop < 3 && reply.status >= 300 && reply.status < 400; hop++) {
      final next = Uri.tryParse(reply.headers['location'] ?? '');
      if (next == null || !isTrustedUpdateHost(next, uri)) return null;
      reply = await _send(HttpAsk(next));
    }
    if (reply.status != 200) throw const NetworkFailure();
    return parseUpdate(reply.json, current: current, system: system, manifest: uri);
  }
}
