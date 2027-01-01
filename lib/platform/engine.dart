import '../config.dart';
import '../core/core_config.dart';
import '../core/profiles.dart';

enum LinkState { off, connecting, on, stopping }

/// Почему соединение не состоялось или прервалось. Текст для каждого случая лежит в `l10n/strings.dart`.
enum EngineFailure {
  /// Клиент не разрешил создать VPN на Android.
  permission,

  /// Клиент отказал в правах администратора: включаем системный прокси.
  declined,

  /// Другая программа заняла VPN или система отозвала разрешение.
  revoked,

  /// Файл ядра отсутствует или не совпадает с тем, что вошёл в сборку.
  coreMissing,
  coreFailed,
}

class EngineEvent {
  const EngineEvent(this.state, {this.since, this.failure, this.networkRevision = 0, this.routeInvalidated = false, this.configurationRevision});

  final LinkState state;

  /// Начало соединения. Его хранит служба, поэтому таймер переживает закрытие экрана.
  final DateTime? since;
  final EngineFailure? failure;
  final int networkRevision;
  /// A native underlying-network change invalidates evidence, not the native tunnel.
  final bool routeInvalidated;
  /// Opaque catalogue digest of the running native plan, unavailable for legacy plans.
  final String? configurationRevision;
}

class StartRequest {
  const StartRequest({
    required this.config,
    required this.configurationRevision,
    required this.mode,
    required this.control,
    required this.title,
    required this.lanDirect,
    this.proxyPort,
  });

  final Map<String, Object?> config;
  final String configurationRevision;
  final TunnelMode mode;
  final ControlPort control;

  /// Имя профиля для уведомления и подсказки в трее.
  final String title;
  final bool lanDirect;
  final int? proxyPort;
}

/// Состояние нативной службы при открытии экрана; во время восстановления
/// порт управления может ещё не существовать.
class RunningTunnel {
  const RunningTunnel({required this.event, required this.control});

  final EngineEvent event;
  final ControlPort? control;
}

/// Действия, которые приходят не с экрана приложения: значок в трее и уведомление.
enum EngineCommand { toggle, connect, disconnect, quit, shown, hidden }

class DeviceInfo {
  const DeviceInfo({required this.id, required this.system, required this.version, required this.model, required this.dataDir, this.stopPending = false});

  /// Отпечаток устройства. Исходный системный номер из него не восстановить.
  final String id;
  final CoreSystem system;
  final String version;
  final String model;
  final String dataDir;
  // A native helper or an owned proxy record still needs confirmed cleanup.
  final bool stopPending;

  String get systemName => system == CoreSystem.windows ? 'Windows' : 'Android';

  /// Заголовки, по которым сервер узнаёт устройство и считает занятые места.
  Map<String, String> headers(String language) => {
    'User-Agent': 'StormGateApp/$appVersion',
    'Accept': 'application/json',
    'Accept-Language': language,
    'x-hwid': id,
    'x-device-os': systemName,
    'x-ver-os': _plain(version),
    'x-device-model': _plain(model),
  };

  /// Заголовок HTTP передаёт только печатные знаки ASCII.
  static String _plain(String text) {
    final plain = text.replaceAll(RegExp('[^ -~]'), '').trim();
    return plain.length > 60 ? plain.substring(0, 60) : plain;
  }
}

/// Всё, что приложение просит у системы. Экран и логика не знают, Android это или Windows.
abstract interface class VpnEngine {
  /// Какие режимы есть в этой системе. На Android всегда один.
  List<TunnelMode> get modes;

  Stream<EngineEvent> get events;

  /// Ссылки `stormgate://`, которыми открыли уже запущенное приложение.
  Stream<String> get links;
  Stream<EngineCommand> get commands;

  /// Сообщения службы и ядра для журнала.
  Stream<String> get messages;

  Future<DeviceInfo> device();
  Future<String?> initialLink();
  Future<RunningTunnel?> attach();

  /// Разрешение системы. `false`: клиент отказал.
  Future<bool> prepare(TunnelMode mode);
  Future<void> start(StartRequest request);
  Future<void> stop();

  /// Remember an acknowledged selector in the current native recovery plan.
  /// Non-persistent engines need do nothing.
  Future<bool> rememberSelection({required ControlPort control, required DateTime? since,
    required String group, required String tag, required String title});

  /// Подписи уведомления и трея после смены языка или профиля.
  Future<void> describe({required String title, required Map<String, String> labels});

  /// Время установки соединения с узлом, в миллисекундах. `null`: узел не ответил. Только без туннеля:
  /// при включённом задержку измеряет само ядро.
  Future<int?> reach(Endpoint endpoint, Duration within);

  Future<void> open(String url);
  Future<void> export(String name, String text);

  /// `null`: в этой системе такой настройки нет.
  Future<bool?> launchAtLogin();
  Future<void> setLaunchAtLogin(bool enabled);

  /// Выход из аккаунта: служба забывает последнюю конфигурацию.
  Future<void> forget();

  /// Закрывает приложение. На Android этим занимается система.
  Future<void> quit();
}

/// Ошибка запуска с причиной, которую поймёт экран.
class EngineException implements Exception {
  const EngineException(this.failure);
  final EngineFailure failure;
}
