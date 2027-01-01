import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../core/core_config.dart';
import '../core/profiles.dart';
import 'engine.dart';
import 'host_link.dart';

/// Windows: окно и трей обслуживает `runner`, ядром управляет отдельный помощник. Права администратора получает
/// только он и только в режиме TUN, само приложение всегда работает с обычными правами.
class WindowsEngine implements VpnEngine {
  WindowsEngine() {
    _channel.setMethodCallHandler(_receive);
  }

  static const MethodChannel _channel = MethodChannel('stormgate/windows');

  final StreamController<EngineEvent> _states = StreamController.broadcast();
  final StreamController<String> _links = StreamController.broadcast();
  final StreamController<EngineCommand> _commands = StreamController.broadcast();
  final StreamController<String> _messages = StreamController.broadcast();

  HostLink? _host;
  StreamSubscription<String>? _reading;
  bool _stopping = false;
  Completer<void>? _stopped;

  /// Номер запуска. Клиент мог отменить соединение, пока на экране запрос прав администратора.
  int _run = 0;

  @override
  List<TunnelMode> get modes => TunnelMode.values;

  @override
  Stream<EngineEvent> get events => _states.stream;

  @override
  Stream<String> get links => _links.stream;

  @override
  Stream<EngineCommand> get commands => _commands.stream;

  @override
  Stream<String> get messages => _messages.stream;

  Future<Object?> _receive(MethodCall call) async {
    switch (call.method) {
      case 'link':
        _links.add('${call.arguments}');
      case 'connect':
        _commands.add(EngineCommand.connect);
      case 'disconnect':
        _commands.add(EngineCommand.disconnect);
      case 'toggle':
        _commands.add(EngineCommand.toggle);
      case 'quit':
        _commands.add(EngineCommand.quit);
      case 'visibility':
        _commands.add(call.arguments == 'hidden' ? EngineCommand.hidden : EngineCommand.shown);
    }
    return null;
  }

  @override
  Future<DeviceInfo> device() async {
    final info = await _channel.invokeMapMethod<String, String>('device') ?? const {};
    final base = Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
    return DeviceInfo(
      id: info['id'] ?? '',
      system: CoreSystem.windows,
      version: info['version'] ?? '',
      model: info['model'] ?? '',
      dataDir: '$base\\StormGateApp',
    );
  }

  @override
  Future<String?> initialLink() => _channel.invokeMethod<String>('link');

  /// Помощник закрывается вместе с приложением, поэтому прежнего соединения быть не может.
  @override
  Future<RunningTunnel?> attach() async => null;

  /// Права администратора система спросит в [start], когда запустит помощника.
  @override
  Future<bool> prepare(TunnelMode mode) async => true;

  @override
  Future<void> start(StartRequest request) async {
    await _release();
    _stopping = false;
    final run = ++_run;
    final gate = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final token = randomKey();
    final arrival = HostLink.accept(gate, token, const Duration(minutes: 2));
    final outcome = await _channel.invokeMethod<String>('launch', {
      'elevated': request.mode == TunnelMode.tun,
      'arguments': [
        '--port=${gate.port}',
        '--token=$token',
        '--mode=${request.mode.name}',
        '--control=${request.control.port}',
        if (request.mode == TunnelMode.proxy) ...['--proxy=${request.proxyPort}', '--lan=${request.lanDirect ? 1 : 0}'],
      ],
    });
    if (outcome != 'ok') {
      await gate.close();
      throw EngineException(switch (outcome) {
        'declined' => EngineFailure.declined,
        'missing' => EngineFailure.coreMissing,
        _ => EngineFailure.coreFailed,
      });
    }
    // Окно с запросом прав уже закрыто, помощник запущен: ждать его дольше нескольких секунд незачем.
    final host = await arrival.timeout(const Duration(seconds: 15), onTimeout: () => null);
    if (host == null) {
      await gate.close();
      throw const EngineException(EngineFailure.coreFailed);
    }
    if (run != _run) {
      host.close(); // отменено, помощник уберёт за собой сам
      return;
    }
    _host = host;
    final started = Completer<void>();
    _reading = host.lines.listen((line) => _hear(line, started), onDone: () => _lost(started));
    host.sendConfig(jsonEncode(request.config));
    try {
      await started.future.timeout(const Duration(seconds: 25));
    } on TimeoutException {
      await _release(); // иначе помощник включил бы соединение позже, уже без ведома экрана
      throw const EngineException(EngineFailure.coreFailed);
    }
  }

  void _hear(String line, Completer<void> started) {
    final space = line.indexOf(' ');
    final word = space < 0 ? line : line.substring(0, space);
    final rest = space < 0 ? '' : line.substring(space + 1);
    switch (word) {
      case 'STARTED':
        if (!started.isCompleted) started.complete();
        _states.add(EngineEvent(LinkState.on, since: DateTime.now()));
      case 'RETRY':
        _messages.add('Ядро остановилось, повторный запуск $rest');
        _states.add(const EngineEvent(LinkState.connecting));
      case 'LOG':
        _messages.add(rest);
      case 'FAILED':
        _messages.add('Помощник: $rest');
        final failure = switch (rest) {
          'core-file' => EngineFailure.coreMissing,
          'rights' => EngineFailure.declined, // Windows запустила помощника без прав администратора
          _ => EngineFailure.coreFailed,
        };
        if (started.isCompleted) {
          _states.add(EngineEvent(LinkState.off, failure: failure));
        } else {
          started.completeError(EngineException(failure));
        }
        unawaited(_release());
    }
  }

  /// Канал закрылся: помощник завершился. Если его об этом не просили, соединение оборвалось.
  void _lost(Completer<void> started) {
    _host = null;
    _reading = null;
    final stopped = _stopped;
    _stopped = null;
    if (stopped != null && !stopped.isCompleted) stopped.complete();
    if (!started.isCompleted) {
      started.completeError(const EngineException(EngineFailure.coreFailed));
    } else {
      _states.add(EngineEvent(LinkState.off, failure: _stopping ? null : EngineFailure.coreFailed));
    }
  }

  @override
  Future<void> stop() async {
    _run++;
    final host = _host;
    if (host == null) {
      _states.add(const EngineEvent(LinkState.off));
      return;
    }
    _stopping = true;
    _states.add(const EngineEvent(LinkState.stopping));
    final stopped = _stopped = Completer<void>();
    host.stop();
    // Помощник снимает прокси и маршруты сам. Молчащего отключаем: разрыв канала запускает ту же уборку.
    await stopped.future.timeout(const Duration(seconds: 8), onTimeout: host.close);
  }

  Future<void> _release() async {
    final host = _host;
    final current = _reading;
    _host = null;
    await _reading?.cancel();
    if (identical(_reading, current)) _reading = null;
    host?.close();
  }

  @override
  Future<bool> rememberSelection({required ControlPort control, required DateTime? since,
    required String group, required String tag, required String title}) async => true;

  @override
  Future<void> describe({required String title, required Map<String, String> labels}) =>
      _channel.invokeMethod<void>('tray', {'title': title, ...labels});

  @override
  Future<int?> reach(Endpoint endpoint, Duration within) async {
    final watch = Stopwatch()..start();
    Socket? socket;
    try {
      socket = await Socket.connect(endpoint.host, endpoint.port, timeout: within);
      watch.stop();
      return watch.elapsedMilliseconds < 1 ? 1 : watch.elapsedMilliseconds;
    } on SocketException {
      return null;
    } finally {
      socket?.destroy();
    }
  }

  @override
  Future<void> open(String url) => _channel.invokeMethod<void>('open', url);

  @override
  Future<void> export(String name, String text) => _channel.invokeMethod<void>('save', {'name': name, 'text': text});

  @override
  Future<bool?> launchAtLogin() => _channel.invokeMethod<bool>('autostart');

  @override
  Future<void> setLaunchAtLogin(bool enabled) => _channel.invokeMethod<void>('setAutostart', enabled);

  @override
  Future<void> forget() async {}

  /// Закрывает окно и убирает значок из трея.
  @override
  Future<void> quit() => _channel.invokeMethod<void>('quit');
}
