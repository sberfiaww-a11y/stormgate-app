import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:stormgate/core/core_api.dart';
import 'package:stormgate/core/core_config.dart';
import 'package:stormgate/core/http.dart';
import 'package:stormgate/core/profiles.dart';
import 'package:stormgate/core/settings.dart';
import 'package:stormgate/platform/engine.dart';
import 'package:stormgate/platform/vault.dart';
import 'package:stormgate/state/controller.dart';

/// Ответы сервера сняты с настоящего кода выдачи на учебных узлах.
Map<String, Object?> fixture(String name) =>
    (jsonDecode(File('test/fixtures/$name.json').readAsStringSync()) as Map).cast<String, Object?>();

HttpReply reply(String name) {
  final data = fixture(name);
  final body = data['body'];
  return HttpReply(
    data['status']! as int,
    body is String ? body : jsonEncode(body),
    ((data['headers'] ?? const <String, Object?>{}) as Map).cast<String, String>(),
  );
}

/// Сервер: очередь готовых ответов по пути. Последний ответ повторяется. `Completer` отвечает, когда разрешит тест.
class FakeServer {
  final Map<String, List<Object>> answers = {};
  final List<HttpAsk> asked = [];

  void on(String path, List<Object> replies) => answers[path] = [...replies];

  Future<HttpReply> send(HttpAsk ask) async {
    asked.add(ask);
    final queue = answers[ask.uri.path];
    if (queue == null) throw const NetworkFailure();
    final next = queue.length > 1 ? queue.removeAt(0) : queue.first;
    if (next is Exception) throw next;
    if (next is Completer<HttpReply>) return next.future;
    return next as HttpReply;
  }
}

class MemoryVault implements Vault {
  final Map<String, String> values = {};
  Completer<void>? holdRead;
  Completer<String?>? holdNextRead;
  final Map<String, Completer<void>> holdWrites = {};
  final List<String> writes = [];
  int clears = 0;
  bool failClear = false;

  @override
  Future<String?> read(String key) async {
    final pending = holdNextRead;
    holdNextRead = null;
    if (pending != null) return pending.future;
    await holdRead?.future;
    return values[key];
  }

  @override
  Future<void> write(String key, String value) async {
    writes.add(key);
    await holdWrites.remove(key)?.future;
    values[key] = value;
  }

  @override
  Future<void> clear() async {
    clears++;
    if (failClear) throw const NetworkFailure();
    values.clear();
  }
}

class MemorySettings implements SettingsStore {
  AppSettings value = const AppSettings();

  @override
  Future<AppSettings> load() async => value;

  @override
  Future<void> save(AppSettings settings, {bool durable = false}) async => value = settings;
}

class FakeCore implements CoreControl {
  final StreamController<Traffic> speed = StreamController.broadcast();
  final List<String> chosen = [];
  Map<String, int?> delays = {};
  int? fallbackDelay = 48;
  bool knowsProfile = true;
  bool closed = false;

  /// Держит ответы о задержке, пока тест не разрешит продолжить.
  Completer<void>? hold;

  @override
  Future<bool> ready() async {
    closed = false; // одно и то же ядро служит и следующему соединению
    return true;
  }

  @override
  Future<bool> select(String group, String tag) async {
    chosen.add(tag);
    return knowsProfile;
  }

  @override
  Future<int?> delay(String tag) async {
    await hold?.future;
    if (closed) return null;
    return delays.containsKey(tag) ? delays[tag] : fallbackDelay;
  }

  @override
  Stream<Traffic> traffic() => speed.stream;

  @override
  void close() => closed = true;
}

class FakeEngine implements VpnEngine {
  FakeEngine({this.system = CoreSystem.android});

  final CoreSystem system;
  final StreamController<EngineEvent> _events = StreamController.broadcast();
  final StreamController<String> _links = StreamController.broadcast();
  final StreamController<EngineCommand> _commands = StreamController.broadcast();
  final List<StartRequest> started = [];
  final List<(ControlPort, DateTime?, String, String, String)> remembered = [];
  bool rememberOk = true;
  final List<String> opened = [];
  final Map<Endpoint, int?> reachable = {};
  Map<String, String> described = {};
  String exported = '';
  String? firstLink;
  RunningTunnel? running;
  bool allowed = true;
  bool forgotten = false;
  int forgets = 0;
  Completer<void>? holdForget;
  int stops = 0;
  int exits = 0;
  int devices = 0;
  int attachments = 0;
  int linkReads = 0;
  Completer<void>? holdDevice;
  Completer<void>? holdAttach;
  Completer<void>? holdInitialLink;
  Completer<void>? holdStop;
  Completer<void>? holdAfterOn;
  bool failInitialLink = false;

  /// Держит запуск, пока тест не разрешит продолжить: так видно состояние «Подключение».
  Completer<void>? hold;

  /// То же для замера без соединения.
  Completer<void>? holdReach;

  /// Чем закончится следующий запуск. Пустая очередь: соединение установлено.
  final List<EngineFailure> failures = [];

  void emit(EngineEvent event) => _events.add(event);
  void openLink(String link) => _links.add(link);
  void command(EngineCommand command) => _commands.add(command);

  @override
  List<TunnelMode> get modes => system == CoreSystem.windows ? TunnelMode.values : const [TunnelMode.tun];

  @override
  Stream<EngineEvent> get events => _events.stream;

  @override
  Stream<String> get links => _links.stream;

  @override
  Stream<EngineCommand> get commands => _commands.stream;

  @override
  Stream<String> get messages => const Stream.empty();

  @override
  Future<DeviceInfo> device() async {
    devices++;
    await holdDevice?.future;
    return DeviceInfo(id: '0123456789abcdef', system: system, version: '15', model: 'Pixel 8 Про', dataDir: 'unused');
  }

  @override
  Future<String?> initialLink() async {
    linkReads++;
    await holdInitialLink?.future;
    if (failInitialLink) throw const NetworkFailure();
    return firstLink;
  }

  @override
  Future<RunningTunnel?> attach() async {
    attachments++;
    await holdAttach?.future;
    return running;
  }

  @override
  Future<bool> prepare(TunnelMode mode) async => allowed;

  @override
  Future<void> start(StartRequest request) async {
    started.add(request);
    await hold?.future;
    if (failures.isNotEmpty) throw EngineException(failures.removeAt(0));
    final event = EngineEvent(LinkState.on, since: DateTime.utc(2026, 12, 31, 12),
      configurationRevision: request.configurationRevision);
    if (system == CoreSystem.android) running = RunningTunnel(event: event, control: request.control);
    emit(event);
    await holdAfterOn?.future;
  }

  @override
  Future<void> stop() async {
    stops++;
    await holdStop?.future;
    running = null;
    emit(const EngineEvent(LinkState.off));
  }

  @override
  Future<bool> rememberSelection({required ControlPort control, required DateTime? since,
    required String group, required String tag, required String title}) async {
    remembered.add((control, since, group, tag, title));
    return rememberOk;
  }

  @override
  Future<void> describe({required String title, required Map<String, String> labels}) async => described = {'title': title, ...labels};

  @override
  Future<int?> reach(Endpoint endpoint, Duration within) async {
    await holdReach?.future;
    return reachable.containsKey(endpoint) ? reachable[endpoint] : 40;
  }

  @override
  Future<void> open(String url) async => opened.add(url);

  @override
  Future<void> export(String name, String text) async => exported = text;

  @override
  Future<bool?> launchAtLogin() async => system == CoreSystem.windows ? false : null;

  @override
  Future<void> setLaunchAtLogin(bool enabled) async {}

  @override
  Future<void> forget() async {
    forgets++;
    await holdForget?.future;
    forgotten = true;
  }

  @override
  Future<void> quit() async {
    exits++;
  }
}

const String link = 'https://sub.stormgate.test/fixture-token-1';

/// Приложение целиком, без сети и системы.
class Bench {
  Bench({CoreSystem system = CoreSystem.android, this.signedIn = true, String systemLanguage = "ru", String manifest = "", Duration routeRecheckInterval = const Duration(minutes: 1)})
    : engine = FakeEngine(system: system) {
    server
      ..on('/api/app/exchange', [reply('exchange_ok')])
      ..on('/fixture-token-1', [reply('subscription_full')]);
    if (signedIn) vault.values['session'] = jsonEncode(fixture('exchange_ok')['body']);
    controller = AppController(
      engine: engine,
      vault: vault,
      http: server.send,
      apiBase: 'https://sub.stormgate.test',
      manifest: manifest,
      routeRecheckInterval: routeRecheckInterval,
      systemLanguage: systemLanguage,
      settingsStore: (_) => settings,
      core: (control) {
        boundPorts.add(control.port);
        return cores.last;
      },
      clock: () => now,
      port: () async => 40000 + _port++,
      settle: Duration.zero,
    );
  }

  final FakeEngine engine;
  final bool signedIn;
  final FakeServer server = FakeServer();
  final MemoryVault vault = MemoryVault();
  final MemorySettings settings = MemorySettings();
  final List<FakeCore> cores = [FakeCore()];
  final List<int> boundPorts = [];
  late final AppController controller;
  DateTime now = DateTime.utc(2026, 12, 31, 12, 0, 9);
  int _port = 0;

  FakeCore get core => cores.last;

  Future<void> boot() async {
    await controller.boot();
    await calm();
  }

  /// Дать выполниться всем уже готовым ответам.
  static Future<void> calm() async {
    for (var i = 0; i < 60; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }
}

/// Экран телефона. Движение выключено: иначе бесконечные анимации не дали бы тесту закончиться.
Future<void> show(WidgetTester tester, Widget screen, {Size size = const Size(390, 844)}) async {
  tester.view
    ..physicalSize = size * 3
    ..devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(size: size, disableAnimations: true),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: DefaultTextStyle(
          style: const TextStyle(fontSize: 16),
          child: Navigator(onGenerateRoute: (_) => PageRouteBuilder<void>(pageBuilder: (_, _, _) => screen)),
        ),
      ),
    ),
  );
  await tester.pump();
}
