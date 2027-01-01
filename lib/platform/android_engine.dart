import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../core/core_config.dart';
import '../core/profiles.dart';
import 'engine.dart';

/// Мост к службе `TunnelService`. Туннель живёт в службе, экран только отдаёт команды и слушает события.
class AndroidEngine implements VpnEngine {
  AndroidEngine() {
    _events.receiveBroadcastStream().listen(_receive, onError: (Object _) {});
  }

  static const MethodChannel _channel = MethodChannel('stormgate/engine');
  static const EventChannel _events = EventChannel('stormgate/events');

  final StreamController<EngineEvent> _states = StreamController.broadcast();
  final StreamController<String> _links = StreamController.broadcast();
  final StreamController<String> _messages = StreamController.broadcast();

  @override
  List<TunnelMode> get modes => const [TunnelMode.tun];

  @override
  Stream<EngineEvent> get events => _states.stream;

  @override
  Stream<String> get links => _links.stream;

  @override
  Stream<EngineCommand> get commands => const Stream.empty();

  @override
  Stream<String> get messages => _messages.stream;

  void _receive(Object? event) {
    if (event is! Map) return;
    switch (event['type']) {
      case 'state':
      case 'network':
        _states.add(_event(event));
      case 'link':
        _links.add('${event['url']}');
      case 'log':
        _messages.add('${event['text']}');
    }
  }

  static EngineEvent _event(Map<Object?, Object?> map) {
    final since = map['since'];
    return EngineEvent(
      LinkState.values.firstWhere((state) => state.name == map['state'], orElse: () => LinkState.off),
      since: since is int && since > 0 ? DateTime.fromMillisecondsSinceEpoch(since) : null,
      failure: _failure(map['failure']),
      networkRevision: map['networkRevision'] is int ? map['networkRevision'] as int : 0,
      routeInvalidated: map['type'] == 'network',
      configurationRevision: map['configurationRevision'] is String &&
        RegExp(r'^[a-f0-9]{64}$').hasMatch(map['configurationRevision'] as String)
        ? map['configurationRevision'] as String : null,
    );
  }

  static EngineFailure? _failure(Object? name) {
    for (final failure in EngineFailure.values) {
      if (failure.name == name) return failure;
    }
    return null;
  }

  @override
  Future<DeviceInfo> device() async {
    final info = await _channel.invokeMapMethod<String, String>('device') ?? const {};
    return DeviceInfo(
      id: info['id'] ?? '',
      system: CoreSystem.android,
      version: info['version'] ?? '',
      model: info['model'] ?? '',
      dataDir: info['dir'] ?? '',
    );
  }

  @override
  Future<String?> initialLink() => _channel.invokeMethod<String>('link');

  @override
  Future<RunningTunnel?> attach() async {
    final map = await _channel.invokeMapMethod<Object?, Object?>('attach');
    if (map == null) return null;
    final event = _event(map);
    if (event.state == LinkState.off) return null;
    final port = map['port'], secret = map['secret'];
    final control = port is int && port > 0 && port <= 65535 && secret is String && secret.isNotEmpty
        ? ControlPort(port, secret) : null;
    // Sticky restoration publishes CONNECTING before it reads the encrypted
    // plan. Preserve that phase; there is no valid endpoint until ON.
    return RunningTunnel(event: event, control: control);
  }

  @override
  Future<bool> prepare(TunnelMode mode) async => await _channel.invokeMethod<bool>('prepare') ?? false;

  @override
  Future<void> start(StartRequest request) async {
    try {
      await _channel.invokeMethod<void>('start', {
        'config': jsonEncode(request.config),
        'configurationRevision': request.configurationRevision,
        'title': request.title,
        'port': request.control.port,
        'secret': request.control.secret,
      });
    } on PlatformException catch (error) {
      throw EngineException(_failure(error.code) ?? EngineFailure.coreFailed);
    }
  }

  @override
  Future<void> stop() => _channel.invokeMethod<void>('stop');

  @override
  Future<bool> rememberSelection({required ControlPort control, required DateTime? since,
    required String group, required String tag, required String title}) async =>
      await _channel.invokeMethod<bool>('rememberSelection', {
        'port': control.port, 'secret': control.secret,
        'sessionStart': since?.millisecondsSinceEpoch, 'group': group, 'tag': tag, 'title': title,
      }) ?? false;

  @override
  Future<void> describe({required String title, required Map<String, String> labels}) =>
      _channel.invokeMethod<void>('describe', {'title': title, ...labels});

  @override
  Future<int?> reach(Endpoint endpoint, Duration within) => _channel.invokeMethod<int>(
      'reach', {'host': endpoint.host, 'port': endpoint.port, 'timeout': within.inMilliseconds});

  @override
  Future<void> open(String url) => _channel.invokeMethod<void>('open', {'url': url});

  @override
  Future<void> export(String name, String text) => _channel.invokeMethod<void>('export', {'name': name, 'text': text});

  @override
  Future<bool?> launchAtLogin() async => null;

  @override
  Future<void> setLaunchAtLogin(bool enabled) async {}

  @override
  Future<void> forget() => _channel.invokeMethod<void>('forget');

  @override
  Future<void> quit() async {}
}
