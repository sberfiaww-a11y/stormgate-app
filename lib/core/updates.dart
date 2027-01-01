import 'http.dart';

// Настройка сборки: отдельный явно утверждённый HTTPS origin, если адрес файлов отличается от latest.json.
const _downloadOrigin = String.fromEnvironment('UPDATE_DOWNLOAD_ORIGIN');

class UpdateInfo {
  const UpdateInfo({required this.version, required this.url, required this.notes});

  final String version;
  final Uri url;
  final Map<String, String> notes;
}

/// Сравнение версий `1.2.3`. Хвост после `-` и `+` не учитывается.
int compareVersions(String first, String second) {
  List<int> parts(String version) => [for (final part in version.split(RegExp('[-+]')).first.split('.')) int.tryParse(part) ?? 0];
  final a = parts(first), b = parts(second);
  for (var i = 0; i < 3; i++) {
    final difference = (i < a.length ? a[i] : 0) - (i < b.length ? b[i] : 0);
    if (difference != 0) return difference.sign;
  }
  return 0;
}

bool _safeHttps(Uri uri) {
  try {
    final host = uri.host;
    return uri.scheme == 'https' &&
        uri.hasAuthority &&
        host.isNotEmpty &&
        !uri.authority.contains('@') &&
        !uri.hasFragment &&
        !host.startsWith('.') &&
        !host.endsWith('.') &&
        !host.contains('..') &&
        !RegExp(r'[%\\\s]').hasMatch(host) &&
        uri.port > 0 &&
        uri.port <= 65535 &&
        uri.pathSegments.every((part) => part != '.' && part != '..' && !RegExp(r'[/\\\x00-\x1f\x7f]').hasMatch(part));
  } on FormatException {
    return false;
  }
}

bool _sameOrigin(Uri target, Uri origin) => target.host.toLowerCase() == origin.host.toLowerCase() && target.port == origin.port;

bool _hostOrSubdomain(Uri target, Uri origin) {
  if (_sameOrigin(target, origin)) return true;
  // У буквального IP-адреса не может быть доверенных поддоменов.
  final host = origin.host.toLowerCase();
  return !host.contains(':') &&
      !RegExp(r'^[0-9.]+$').hasMatch(host) &&
      target.port == origin.port &&
      target.host.toLowerCase().endsWith('.$host');
}

/// URL выпуска GitHub должен указывать на один и тот же owner/repo, а не просто на общий хост.
List<String>? _githubRepo(Uri uri) {
  if (uri.host.toLowerCase() != 'github.com' || uri.port != 443) return null;
  final p = uri.pathSegments;
  final name = RegExp(r'^[a-zA-Z0-9_.-]+$');
  if (p.length < 6 || !name.hasMatch(p[0]) || !name.hasMatch(p[1]) || p[2] != 'releases') return null;
  if (p[3] != 'download' && !(p[3] == 'latest' && p[4] == 'download')) return null;
  if (p[4].isEmpty || p[5].isEmpty) return null;
  return [p[0].toLowerCase(), p[1].toLowerCase()];
}

const _githubAssetCdn = {'objects.githubusercontent.com', 'release-assets.githubusercontent.com'};

/// Не угадывает регистрируемый домен по двум последним меткам: соседний домен может принадлежать другому владельцу.
/// CDN GitHub разрешён только как редирект исходного URL выпуска, отдельный origin — только для ссылки на сборку.
bool isTrustedUpdateHost(Uri target, Uri? manifest, {Uri? downloadOrigin, bool githubCdn = false}) {
  if (manifest == null || !_safeHttps(manifest) || !_safeHttps(target)) return false;
  final origin = manifest.host.toLowerCase();
  final host = target.host.toLowerCase();
  if (origin == 'github.com') {
    final repo = _githubRepo(manifest);
    if (repo == null) return false;
    if (host == 'github.com') {
      final next = _githubRepo(target);
      return next != null && repo[0] == next[0] && repo[1] == next[1];
    }
    if (githubCdn && target.port == 443 && _githubAssetCdn.contains(host)) return true;
  } else if (host != 'github.com' && _hostOrSubdomain(target, manifest)) {
    return true;
  }
  // Для другого origin требуется явная настройка при сборке. Она не расширяет доверие на соседние хосты или CDN.
  return host != 'github.com' &&
      !_githubAssetCdn.contains(host) &&
      downloadOrigin != null &&
      _safeHttps(downloadOrigin) &&
      (downloadOrigin.path.isEmpty || downloadOrigin.path == '/') &&
      !downloadOrigin.hasQuery &&
      _sameOrigin(target, downloadOrigin);
}

/// Новая версия из `latest.json` или `null`. Приложение ничего не скачивает само: оно открывает ссылку в браузере.
UpdateInfo? parseUpdate(Object? json, {required String current, required String system, Uri? manifest, Uri? downloadOrigin}) {
  final build = _manifestBuild(json, system: system, manifest: manifest, downloadOrigin: downloadOrigin);
  return build != null && compareVersions(build.version, current) > 0 ? build : null;
}

UpdateInfo? _manifestBuild(Object? json, {required String system, Uri? manifest, Uri? downloadOrigin}) {
  if (json is! Map) return null;
  final version = json['version'], build = json[system];
  if (version is! String || !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version) || build is! Map) return null;
  final uri = Uri.tryParse('${build['url'] ?? ''}');
  if (uri == null || !isTrustedUpdateHost(uri, manifest, downloadOrigin: downloadOrigin)) {
    return null;
  }
  final notes = json['notes'];
  return UpdateInfo(
    version: version,
    url: uri,
    notes: {
      if (notes is Map)
        for (final entry in notes.entries) '${entry.key}': '${entry.value}',
    },
  );
}

class UpdateApi {
  const UpdateApi(this._send, this.manifest, {this.downloadOrigin = _downloadOrigin});

  final HttpSend _send;
  final String manifest;
  final String downloadOrigin;

  /// Ошибка сети бросает [NetworkFailure], отсутствие новой версии возвращает `null`.
  Future<UpdateInfo?> check({required String current, required String system}) async {
    final uri = Uri.tryParse(manifest);
    if (uri == null || !isTrustedUpdateHost(uri, uri)) throw const NetworkFailure();
    var reply = await _send(HttpAsk(uri));
    // Адрес выпуска GitHub отвечает переходом на хранилище файлов. Ключей в этом запросе нет.
    for (var hop = 0; hop < 3 && reply.status >= 300 && reply.status < 400; hop++) {
      final next = Uri.tryParse(reply.headers['location'] ?? '');
      if (next == null || !isTrustedUpdateHost(next, uri, githubCdn: true)) throw const NetworkFailure();
      reply = await _send(HttpAsk(next));
    }
    if (reply.status != 200) throw const NetworkFailure();
    final build = _manifestBuild(reply.json, system: system, manifest: uri, downloadOrigin: Uri.tryParse(downloadOrigin));
    if (build == null) throw const NetworkFailure();
    return compareVersions(build.version, current) > 0 ? build : null;
  }
}
