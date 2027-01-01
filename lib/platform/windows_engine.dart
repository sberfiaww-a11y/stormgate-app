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
  WindowsEngine({this.stopTimeout = const Duration(seconds: 10)}) {
    _channel.setMethodCallHandler(_receive);
  }

  static const MethodChannel _channel = MethodChannel('stormgate/windows');
  final Duration stopTimeout;

  final StreamController<EngineEvent> _states = StreamController.broadcast();
  final StreamController<String> _links = StreamController.broadcast();
  final StreamController<EngineCommand> _commands = StreamController.broadcast();
  final StreamController<String> _messages = StreamController.broadcast();

  HostLink? _host;
  StreamSubscription<String>? _reading;
  bool _stopping = false;
  bool _uncertain = false;
  Completer<void>? _stopped;
  Future<void>? _recovering;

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
    // The first runner recovery is best-effort. A remaining marker, an active
    // helper, or an unknown status must not be presented as a clean stop.
    if (info['stopPending'] != 'false') {
      _stopping = true;
      _uncertain = true;
    }
    final base = Platform.environment['LOCALAPPDATA'] ?? Directory.systemTemp.path;
    return DeviceInfo(
      id: info['id'] ?? '',
      system: CoreSystem.windows,
      stopPending: _uncertain,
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
    if (_host != null || _uncertain || _recovering != null) {
      throw const EngineException(EngineFailure.coreFailed);
    }
    _stopping = false;
    final run = ++_run;
    final gate = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    if (run != _run) {
      await gate.close();
      return;
    }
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
    _reading = host.lines.listen((line) => _hear(host, line, started), onDone: () => _lost(host, started));
    try {
      host.sendConfig(jsonEncode(request.config));
    } on Object {
      _unconfirmed(started);
      return;
    }
    try {
      await started.future.timeout(const Duration(seconds: 25));
    } on TimeoutException {
      // Closing the socket is NOT proof that the helper completed cleanup.
      if (identical(_host, host)) {
        try {
          await stop();
        } on Exception {
          // The stopping/failure event leaves the stop-only retry available.
          return;
        }
      } else if (_uncertain) {
        return;
      }
      throw const EngineException(EngineFailure.coreFailed);
    }
  }

  EngineFailure _failure(String reason) => switch (reason) {
    'core-file' => EngineFailure.coreMissing,
    'rights' => EngineFailure.declined,
    _ => EngineFailure.coreFailed,
  };

  void _hear(HostLink host, String line, Completer<void> started) {
    if (!identical(_host, host)) return;
    final space = line.indexOf(' ');
    final word = space < 0 ? line : line.substring(0, space);
    final rest = space < 0 ? '' : line.substring(space + 1);
    switch (word) {
      case 'STARTED':
        if (!started.isCompleted) started.complete();
        if (!_stopping) _states.add(EngineEvent(LinkState.on, since: DateTime.now()));
      case 'RETRY':
        if (!_stopping) {
          _messages.add('Ядро остановилось, повторный запуск $rest');
          _states.add(const EngineEvent(LinkState.connecting));
        }
      case 'LOG':
        _messages.add(rest);
      case 'FAILED':
        // Only preflight failures (before touching native state) use FAILED.
        // A failure after STARTED is not proof of cleanup.
        if (started.isCompleted) {
          _unconfirmed(started);
          return;
        }
        _confirmed(host, started, _failure(rest));
      case 'STOP_UNCONFIRMED':
        _messages.add('Помощник: отключение не подтверждено');
        _unconfirmed(started);
      case 'STOPPED':
        _confirmed(host, started, rest.isEmpty ? null : _failure(rest));
    }
  }

  void _failStop() {
    final stopped = _stopped;
    if (stopped != null && !stopped.isCompleted) {
      stopped.completeError(const EngineException(EngineFailure.coreFailed));
    }
  }

  void _unconfirmed(Completer<void> started) {
    _stopping = true;
    _uncertain = true;
    // Resolve the start without an exception: the controller must not invent OFF.
    if (!started.isCompleted) started.complete();
    _states.add(const EngineEvent(LinkState.stopping, failure: EngineFailure.coreFailed));
    _failStop();
  }

  void _confirmed(HostLink host, Completer<void> started, EngineFailure? failure) {
    final requested = _stopping;
    _uncertain = false;
    _stopping = false;
    _release(host);
    final stopped = _stopped;
    if (stopped != null && !stopped.isCompleted) stopped.complete();
    if (!started.isCompleted) {
      if (requested) {
        started.complete();
      } else {
        // Let the controller process the initial failure (including TUN
        // permission fallback) without a racing OFF event.
        started.completeError(EngineException(failure ?? EngineFailure.coreFailed));
        return;
      }
    }
    _states.add(EngineEvent(LinkState.off, failure: requested ? null : failure));
  }

  // EOF only tells us that the channel is gone, not that the helper and proxy
  // have cleaned up. Retry after EOF via the runner's guarded recovery method.
  void _lost(HostLink host, Completer<void> started) {
    if (!identical(_host, host)) return;
    _release(host);
    _unconfirmed(started);
  }

  @override
  Future<void> stop() async {
    _run++;
    final host = _host;
    if (host == null) {
      if (_uncertain) {
        await (_recovering ??= _recoverStopped().whenComplete(() => _recovering = null));
      } else {
        _states.add(const EngineEvent(LinkState.off));
      }
      return;
    }
    _stopping = true;
    _states.add(const EngineEvent(LinkState.stopping));
    final current = _stopped;
    if (current != null && !current.isCompleted) {
      await current.future.timeout(stopTimeout);
      return;
    }
    final stopped = _stopped = Completer<void>();
    try {
      // Install the acknowledgement wait before sending, even on a write failure.
      final pending = stopped.future.timeout(stopTimeout);
      try {
        host.stop();
      } on Object {
        _failStop();
      }
      await pending;
    } on Exception {
      if (identical(_host, host)) {
        _uncertain = true;
        _states.add(const EngineEvent(LinkState.stopping, failure: EngineFailure.coreFailed));
      }
      rethrow;
    } finally {
      if (identical(_stopped, stopped)) _stopped = null;
    }
  }

  Future<void> _recoverStopped() async {
    final recovered = await _channel.invokeMethod<bool>('recoverStop');
    if (recovered != true) throw const EngineException(EngineFailure.coreFailed);
    _uncertain = false;
    _stopping = false;
    _states.add(const EngineEvent(LinkState.off));
  }

  void _release(HostLink host) {
    if (!identical(_host, host)) return;
    _host = null;
    unawaited(_reading?.cancel());
    _reading = null;
    host.close();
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
