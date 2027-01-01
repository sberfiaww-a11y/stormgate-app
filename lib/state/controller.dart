import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show PlatformException;

import '../config.dart' show appVersion;
import '../core/account.dart';
import '../core/auth_api.dart';
import '../core/core_api.dart';
import '../core/core_config.dart';
import '../core/http.dart';
import '../core/journal.dart';
import '../core/login_code.dart';
import '../core/profiles.dart';
import '../core/session.dart';
import '../core/settings.dart';
import '../core/subscription.dart';
import '../core/updates.dart';
import '../platform/engine.dart';
import '../platform/host_link.dart';
import '../platform/vault.dart';

class DiagnosticSnapshot {
  const DiagnosticSnapshot._(this.text);
  final String text;
}

/// The OS owns [LinkState]. Only a successful through-route probe can verify the selected route.
enum RoutePhase { none, checking, verified, silent, unavailable }

/// Cold start is local work, not a timer or a network connection.
enum BootStage { device, account, restore, ready, failed }

enum PingState { unknown, measuring, reached, silent }

class Ping {
  const Ping(this.state, [this.milliseconds = 0]);

  final PingState state;
  final int milliseconds;

  static const Ping unknown = Ping(PingState.unknown);
  static const Ping measuring = Ping(PingState.measuring);
  static const Ping silent = Ping(PingState.silent);
}

/// Состояние группы локаций. Без замера группу нельзя назвать недоступной.
enum GroupState { unknown, checking, online, offline }

enum NoticeCode {
  proxyFallback,
  refreshed,
  refreshNetwork,
  refreshBusy,
  refreshUnreadable,
  signedOut,
  noProfiles,
  accessExpired,
  accessPaused,
  accessDevices,
  permission,
  revoked,
  coreMissing,
  coreFailed,
  afterReconnect,
  notSaved,
  upToDate,
  updateFailed,
  exportFailed,
  replaceFailed,
}

class Notice {
  const Notice(this.code, {this.bad = false});

  final NoticeCode code;
  final bool bad;
}

/// Состояние приложения и все действия с ним. Экраны только читают его и вызывают методы.
class AppController extends ChangeNotifier {
  AppController({
    required this.engine,
    required this.vault,
    required HttpSend http,
    required String apiBase,
    String manifest = '',
    this.systemLanguage = 'ru',
    this._settingsStore = FileSettingsStore.new,
    CoreControl Function(ControlPort control) core = CoreApi.new,
    DateTime Function() clock = DateTime.now,
    this._port = freePort,
    this.settle = const Duration(seconds: 3),
  }) : _auth = AuthApi(http, apiBase),
       _subscriptions = SubscriptionApi(http),
       _updates = UpdateApi(http, manifest),
       _coreFor = core,
       _clock = clock,
       journal = Journal(clock: clock);

  final VpnEngine engine;
  final Vault vault;
  final String systemLanguage;
  final Journal journal;

  /// Пауза перед повторным вопросом серверу и перед проверкой нового маршрута.
  final Duration settle;

  final AuthApi _auth;
  final SubscriptionApi _subscriptions;
  final UpdateApi _updates;
  final SettingsStore Function(String directory) _settingsStore;
  final CoreControl Function(ControlPort control) _coreFor;
  final DateTime Function() _clock;
  final Future<int> Function() _port;

  static const String _sessionKey = 'session';
  static const String _profilesKey = 'profiles';

  SettingsStore? _store;
  DeviceInfo? _device;
  Session? _session;
  ProfileSet? _profiles;
  AppSettings _settings = const AppSettings();
  CoreControl? _core;
  ControlPort? _control;
  StreamSubscription<Traffic>? _speed;
  final List<StreamSubscription<Object?>> _subscriptionsToEngine = [];
  Timer? _patience;
  bool _visible = true;
  bool _gone = false;

  /// Номер попытки соединения. Ответ, который пришёл после отмены, узнаётся по устаревшему номеру.
  int _run = 0;
  int _probeEpoch = 0;
  int _attachmentEpoch = 0;
  RoutePhase _routePhase = RoutePhase.none;
  String? _routeTag;
  Future<bool>? _readiness;
  Future<bool> _selectorTail = Future.value(false);

  /// Обновление, которое уже идёт, и вход, для которого оно началось.
  (Session, Future<bool>)? _asking;

  bool booted = false;
  BootStage bootStage = BootStage.device;
  Future<void>? _opening;
  Future<void>? _stopping;
  Future<void>? _leaving;
  bool _quitting = false;
  bool refreshing = false;
  bool measuring = false;
  LinkState link = LinkState.off;
  DateTime? since;
  TunnelMode? activeMode;

  /// Independent of the last catalogue ping, which may have been measured without a tunnel.
  RoutePhase get routePhase {
    if (link != LinkState.on) return RoutePhase.none;
    if (_routeTag != selected?.tag) return RoutePhase.checking;
    return _routePhase;
  }

  bool get routeVerified => routePhase == RoutePhase.verified;
  bool get routeSilent => routePhase == RoutePhase.silent;
  bool reconnecting = false;
  NoticeCode? linkProblem;
  UpdateInfo? update;

  /// Код из ссылки, пока открыт экран входа.
  String? offeredCode;

  /// Код из ссылки при уже выполненном входе: заменять аккаунт без вопроса нельзя.
  String? replacementCode;

  final ValueNotifier<Traffic> traffic = ValueNotifier(Traffic.none);
  final ValueNotifier<Map<String, Ping>> pings = ValueNotifier(const {});
  final ValueNotifier<Notice?> notice = ValueNotifier(null);

  bool get signedIn => _session != null;
  Session? get session => _session;
  Account? get account => _session?.account;
  ProfileSet? get profiles => _profiles;
  AppSettings get settings => _settings;
  DeviceInfo? get device => _device;
  String get language => _settings.language.isEmpty ? systemLanguage : _settings.language;
  bool get russian => language == 'ru';
  ServerProfile? get selected => _profiles?.choose(_settings.selected);
  bool get hasAccess => account?.usable(_clock()) ?? false;
  DateTime now() => _clock();

  Ping pingOf(ServerProfile profile) => pings.value[profile.tag] ?? Ping.unknown;

  GroupState stateOf(LocationGroup group) {
    final states = {for (final profile in _profiles?.of(group) ?? const <ServerProfile>[]) pingOf(profile).state};
    if (states.contains(PingState.reached)) return GroupState.online;
    if (states.contains(PingState.measuring)) return GroupState.checking;
    if (states.isEmpty || states.contains(PingState.unknown)) return GroupState.unknown;
    return GroupState.offline;
  }

  void _changed() {
    if (!_gone) notifyListeners();
  }

  void _tell(NoticeCode code, {bool bad = false}) {
    if (!_gone) notice.value = Notice(code, bad: bad);
  }

  // ---------------- запуск ----------------
  Future<void> boot() {
    if (_gone || _quitting || booted) return Future.value();
    return _opening ??= _boot();
  }

  void _startup(BootStage stage) {
    if (_gone || _quitting) return;
    bootStage = stage;
    _changed();
  }

  Future<void> _boot() async {
    // Bound a non-responsive local platform call, but never delay a successful start.
    const localLimit = Duration(seconds: 15);
    try {
      _startup(BootStage.device);
      final device = await engine.device().timeout(localLimit);
      if (_gone || _quitting) return;
      _device = device;
      final store = _store = _settingsStore(device.dataDir);
      _startup(BootStage.account);
      _settings = await store.load().timeout(localLimit);
      if (_gone || _quitting) return;
      _session = Session.decode(await vault.read(_sessionKey).timeout(localLimit));
      if (_gone || _quitting) return;
      _profiles = null;
      if (_session != null) _restoreProfiles(await vault.read(_profilesKey).timeout(localLimit));
      if (_gone || _quitting) return;
      _startup(BootStage.restore);
      // Retrying initialization must not install duplicate engine listeners.
      if (_subscriptionsToEngine.isEmpty) {
        _subscriptionsToEngine
          ..add(engine.events.listen(_heard))
          ..add(engine.links.listen(openLink))
          ..add(engine.messages.listen(journal.add))
          ..add(
            engine.commands.listen((command) {
              switch (command) {
                case EngineCommand.shown:
                  setVisible(true);
                case EngineCommand.hidden:
                  setVisible(false);
                case EngineCommand.quit:
                  unawaited(quit());
                case EngineCommand.toggle:
                  if (booted && !_quitting) unawaited(toggle());
              }
            }),
          );
      }
      final running = _session == null ? null : await engine.attach().timeout(localLimit);
      if (_gone || _quitting) return;
      if (running != null) {
        _control = running.control;
        _heard(running.event);
      }
      final first = await engine.initialLink().timeout(localLimit);
      if (_gone || _quitting) return;
      if (first != null) openLink(first);
      booted = true;
      _startup(BootStage.ready);
      unawaited(_describe());
      // No internet work is on the cold-start critical path.
      unawaited(_settleIn());
    } on Exception {
      if (!_gone && !_quitting) {
        booted = false;
        _startup(BootStage.failed);
        unawaited(_describe());
      }
    } finally {
      _opening = null;
    }
  }

  /// Restore and refresh in the background. A user's explicit Stop/Quit wins over
  /// an earlier automatic connection request while the subscription refreshes.
  Future<void> _settleIn() async {
    final run = _run;
    if (signedIn && !_quitting) {
      final automatic = _settings.autoConnect && link == LinkState.off && _profiles != null && hasAccess;
      if (automatic) await connect();
      if (_gone || _quitting) return;
      await refresh(quiet: true);
      if (!_gone &&
          !_quitting &&
          !automatic &&
          run == _run &&
          _settings.autoConnect &&
          link == LinkState.off &&
          _profiles != null &&
          hasAccess) {
        await connect();
      }
    }
    if (!_gone && !_quitting) await checkUpdate(quiet: true);
  }

  void _restoreProfiles(String? packed) {
    final body = unpackBody(packed);
    if (body == null) return;
    try {
      _profiles = parseSubscription(body).profiles;
    } on RefreshFailure {
      _profiles = null; // формат сменился, свежие профили придут при обновлении
    }
  }

  /// Экран скрыт: скорость не нужна, батарея дороже. Соединение при этом продолжает служба.
  void setVisible(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    if (!visible) {
      unawaited(_speed?.cancel());
      _speed = null;
    } else if (link == LinkState.on) {
      unawaited(recheckRoute());
    }
  }

  // ---------------- вход ----------------
  void openLink(String link) {
    final code = loginCodeFromLink(link);
    if (code == null) return;
    if (signedIn) {
      replacementCode = code;
    } else {
      offeredCode = code;
    }
    _changed();
  }

  void dropReplacement() {
    replacementCode = null;
    _changed();
  }

  /// `null`: вход выполнен. Прежний аккаунт остаётся на месте, пока сервер не принял новый код.
  Future<LoginFailure?> login(String code) async {
    final device = _device;
    offeredCode = null;
    if (device == null) return const LoginFailure(LoginError.server);
    final Session session;
    try {
      session = await _auth.exchange(
        code: code,
        hwid: device.id,
        system: device.system.name,
        model: device.model,
        headers: device.headers(language),
      );
    } on LoginFailure catch (failure) {
      journal.add('Вход: ${failure.error.name}');
      return failure;
    }
    if (signedIn) await signOut(quiet: true);
    journal.add('Вход выполнен');
    _session = session;
    _profiles = null;
    pings.value = const {};
    await _keep(_sessionKey, session.encode());
    _changed();
    await refresh(quiet: true);
    return null;
  }

  Future<LoginFailure?> replaceAccount() async {
    final code = replacementCode;
    dropReplacement();
    if (code == null) return null;
    final failure = await login(code);
    if (failure != null) _tell(NoticeCode.replaceFailed, bad: true);
    return failure;
  }

  Future<void> signOut({bool quiet = false}) async {
    await disconnect();
    _session = null;
    linkProblem = null;
    reconnecting = false;
    _profiles = null;
    pings.value = const {};
    _settings = _settings.copyWith(selected: '', favorites: {}, recent: [], pinned: '', lastConnected: '');
    await vault.clear();
    await engine.forget();
    await _store?.save(_settings);
    journal.clear();
    _changed();
    if (!quiet) unawaited(_describe());
  }

  Future<void> _keep(String key, String value) async {
    try {
      await vault.write(key, value);
    } on Exception {
      _tell(NoticeCode.notSaved, bad: true);
    }
  }

  // ---------------- подписка ----------------
  /// Одновременные просьбы ждут одного ответа. Ответ для прежнего входа новому не подходит, после него спрашиваем снова.
  Future<bool> refresh({bool quiet = false}) async {
    if (_asking case (final asked, final answer)?) {
      final same = identical(asked, _session);
      final done = await answer;
      if (same) return done;
    }
    final session = _session, device = _device;
    if (session == null || device == null || refreshing) return false;
    final answer = _refresh(session, device, quiet: quiet);
    _asking = (session, answer);
    try {
      return await answer;
    } finally {
      if (identical(_asking?.$2, answer)) _asking = null;
    }
  }

  Future<bool> _refresh(Session session, DeviceInfo device, {required bool quiet}) async {
    refreshing = true;
    _changed();
    try {
      final reply = await _ask(session, device);
      if (!identical(session, _session)) return false; // вышли, пока сервер отвечал
      await _accept(session, reply);
      journal.add('Подписка обновлена, профилей: ${reply.profiles?.profiles.length ?? 0}');
      if (!quiet) _tell(NoticeCode.refreshed);
      return true;
    } on RefreshFailure catch (failure) {
      journal.add('Подписка не обновлена: ${failure.error.name}');
      if (!identical(session, _session)) return false;
      switch (failure.error) {
        case RefreshError.revoked:
          await signOut();
          _tell(NoticeCode.signedOut, bad: true);
        case RefreshError.network:
          if (!quiet) _tell(NoticeCode.refreshNetwork, bad: true);
        case RefreshError.busy:
          if (!quiet) _tell(NoticeCode.refreshBusy, bad: true);
        case RefreshError.unreadable:
          if (!quiet) _tell(NoticeCode.refreshUnreadable, bad: true);
      }
      return false;
    } finally {
      refreshing = false;
      _changed();
    }
  }

  /// Отказ «ссылки нет» переспрашиваем: он бывает и тогда, когда устройство удалили из списка во время ответа.
  Future<SubscriptionReply> _ask(Session session, DeviceInfo device) async {
    try {
      return await _subscriptions.fetch(session.subscriptionUrl, device.headers(language));
    } on RefreshFailure catch (failure) {
      if (failure.error != RefreshError.revoked) rethrow;
    }
    await Future<void>.delayed(settle);
    return _subscriptions.fetch(session.subscriptionUrl, device.headers(language));
  }

  Future<void> _accept(Session session, SubscriptionReply reply) async {
    final account = reply.account, profiles = reply.profiles;
    if (account != null) {
      final updated = _session = session.withAccount(account);
      await _keep(_sessionKey, updated.encode());
    }
    if (profiles != null) {
      final previousGroup = _profiles?.mainTag, previousChoice = selected?.tag;
      _profiles = profiles;
      if (link == LinkState.on && (previousGroup != profiles.mainTag || previousChoice != selected?.tag)) {
        final core = _core;
        unawaited(core == null ? _useControl(refresh: true) : _synchronize(core, restartOnMissing: true));
      }
      await _keep(_profilesKey, packBody(reply.body));
    }
  }

  // ---------------- соединение ----------------
  Future<void> toggle() async {
    if (!booted || _quitting || link == LinkState.stopping) return;
    if (link == LinkState.off) {
      await connect();
    } else {
      await disconnect();
    }
  }

  Future<void> connect() async {
    if (!booted || _quitting || link != LinkState.off || !signedIn) return;
    final run = ++_run;
    linkProblem = null;
    link = LinkState.connecting;
    _changed();
    unawaited(_describe());
    if (_profiles == null || !hasAccess) {
      await refresh(quiet: true);
      if (run != _run) return;
    }
    final obstacle = _obstacle();
    if (obstacle != null) {
      linkProblem = obstacle;
      _off();
      _tell(obstacle, bad: true);
      return;
    }
    _patience?.cancel();
    // Запрос прав администратора может ждать ответа долго, остальное занимает секунды.
    _patience = Timer(const Duration(minutes: 3), () {
      if (run == _run && link == LinkState.connecting) {
        linkProblem = NoticeCode.coreFailed;
        unawaited(disconnect());
        _tell(NoticeCode.coreFailed, bad: true);
      }
    });
    await _start(run, engine.modes.contains(_settings.mode) ? _settings.mode : engine.modes.first);
  }

  NoticeCode? _obstacle() {
    if (_profiles != null && hasAccess) return null;
    return switch (account?.state) {
      AccessState.paused => NoticeCode.accessPaused,
      AccessState.deviceLimit => NoticeCode.accessDevices,
      AccessState.active when hasAccess => NoticeCode.noProfiles,
      _ => NoticeCode.accessExpired,
    };
  }

  Future<void> _start(int run, TunnelMode mode) async {
    final profiles = _profiles!;
    final profile = profiles.choose(_settings.selected);
    try {
      if (!await engine.prepare(mode)) throw const EngineException(EngineFailure.permission);
      if (run != _run) return;
      final control = ControlPort(await _port(), randomKey());
      final proxyPort = mode == TunnelMode.proxy ? await _port() : null;
      if (run != _run || _gone) return;
      _control = control;
      activeMode = mode;
      journal.add('Соединение: режим ${mode.name}, ${profile.title}');
      await engine.start(
        StartRequest(
          config: buildCoreConfig(
            profiles: profiles,
            selected: profile.tag,
            mode: mode,
            system: _device!.system,
            lanDirect: _settings.lanDirect,
            control: control,
            proxyPort: proxyPort,
          ),
          mode: mode,
          control: control,
          title: profile.title,
          lanDirect: _settings.lanDirect,
          proxyPort: proxyPort,
        ),
      );
    } on EngineException catch (error) {
      if (run != _run) return;
      if (error.failure == EngineFailure.declined && mode == TunnelMode.tun && engine.modes.contains(TunnelMode.proxy)) {
        _tell(NoticeCode.proxyFallback);
        return _start(run, TunnelMode.proxy);
      }
      journal.add('Соединение не установлено: ${error.failure.name}');
      _off();
      _tellFailure(error.failure);
    }
  }

  Future<void> disconnect() {
    if (link == LinkState.off) return Future.value();
    return _stopping ??= _disconnect().whenComplete(() => _stopping = null);
  }

  Future<void> _disconnect() async {
    _run++;
    link = LinkState.stopping;
    reconnecting = false;
    _changed();
    unawaited(_describe());
    await engine.stop();
    // Служба сообщит об остановке событием. Если соединение не успело начаться, события не будет.
    await Future<void>.delayed(Duration.zero);
    if (link == LinkState.stopping) _off();
  }

  void _heard(EngineEvent event) {
    switch (event.state) {
      case LinkState.on:
        unawaited(_opened(event));
      case LinkState.connecting:
        if (link == LinkState.stopping) return;
        if (link == LinkState.on) reconnecting = true;
        _dropCore();
        since = null;
        link = LinkState.connecting;
        _changed();
        unawaited(_describe());
      case LinkState.stopping:
        link = LinkState.stopping;
        _dropCore();
        _changed();
        unawaited(_describe());
      case LinkState.off:
        final failure = event.failure;
        // Подтверждение остановки прежнего соединения не должно отменить новое.
        if (failure == null && link == LinkState.connecting) return;
        journal.add(failure == null ? 'Соединение завершено' : 'Соединение прервано: ${failure.name}');
        _off();
        if (failure != null) _tellFailure(failure);
    }
  }

  Future<void> _opened(EngineEvent event) async {
    if (_gone || !signedIn || link == LinkState.stopping || (link == LinkState.off && _control == null)) return;
    final reacquire = _control == null || (reconnecting && _device?.system == CoreSystem.android);
    _patience?.cancel();
    _dropCore();
    link = LinkState.on;
    reconnecting = false;
    linkProblem = null;
    since = event.since ?? _clock();
    activeMode ??= engine.modes.first;
    await _useControl(refresh: reacquire);
  }

  /// Android may restore a service on a different local port while Flutter was away.
  /// Looking up that existing handle never starts another tunnel. Windows retains the
  /// same helper channel across its native retry and has no attach endpoint.
  Future<void> _useControl({bool refresh = false}) async {
    var control = _control;
    if (refresh || control == null) {
      if (_core != null) _dropCore();
      final ticket = ++_attachmentEpoch;
      _phase(RoutePhase.checking, selected?.tag);
      RunningTunnel? snapshot;
      try {
        snapshot = await engine.attach();
      } on Exception {
        // The service may still be publishing its handle; the stop/retry controls stay available.
      }
      if (_gone || !signedIn || ticket != _attachmentEpoch || link != LinkState.on) return;
      if (snapshot != null && snapshot.event.state != LinkState.on) {
        _phase(RoutePhase.unavailable, selected?.tag);
        return;
      }
      if (snapshot != null) {
        control = _control = snapshot.control;
        since = snapshot.event.since ?? since;
      }
    }
    if (control == null) {
      _phase(RoutePhase.unavailable, selected?.tag);
      return;
    }
    final core = _core ??= _coreFor(control);
    await _synchronize(core);
  }

  void _followSpeed(CoreControl core) {
    if (!_visible || _speed != null) return;
    _speed = core.traffic().listen(
      (value) {
        if (!_gone && _visible && identical(_core, core)) traffic.value = value;
      },
      onError: (Object error) {
        if (!_gone && identical(_core, core)) traffic.value = Traffic.none;
      },
      onDone: () {
        if (!_gone && identical(_core, core)) {
          _speed = null;
          traffic.value = Traffic.none;
        }
      },
    );
  }

  /// Recheck the active session locally. A negative readiness result is not a negative route probe.
  Future<void> recheckRoute() async {
    if (link != LinkState.on) return;
    final reacquire = _core == null || (routePhase == RoutePhase.unavailable && _device?.system == CoreSystem.android);
    await _useControl(refresh: reacquire);
  }

  void _phase(RoutePhase phase, String? tag) {
    _routeTag = tag;
    _routePhase = phase;
    _changed();
    unawaited(_describe());
  }

  bool _current(int epoch, CoreControl core, String? tag) =>
      !_gone && epoch == _probeEpoch && identical(core, _core) && link == LinkState.on && selected?.tag == tag;

  Future<bool> _ready(CoreControl core) async {
    try {
      return await core.ready();
    } on Exception {
      return false;
    }
  }

  /// Serialize selector writes, not route probes. Even if an old native write takes longer,
  /// the latest selected route is applied last. Discard its predecessor's late probe entirely.
  Future<void> _synchronize(CoreControl core, {bool restartOnMissing = false}) async {
    final epoch = ++_probeEpoch;
    final tag = selected?.tag, group = _profiles?.mainTag;
    _phase(RoutePhase.checking, tag);
    final ready = _readiness ??= _ready(core);
    final available = await ready;
    if (!_current(epoch, core, tag)) return;
    if (!available || tag == null || group == null) {
      if (!available) _readiness = null;
      _phase(RoutePhase.unavailable, tag);
      return;
    }
    _followSpeed(core);
    final write = _selectorTail.then((_) async {
      if (!_current(epoch, core, tag)) return false;
      try {
        return await core.select(group, tag);
      } on Exception {
        return false;
      }
    });
    _selectorTail = write;
    final applied = await write;
    if (!_current(epoch, core, tag)) return;
    if (!applied) {
      if (restartOnMissing) {
        // The refreshed subscription may contain a profile that isn't in the running core.
        final stopRun = _run + 1;
        await disconnect();
        if (_gone || _run != stopRun || !signedIn || selected?.tag != tag || link != LinkState.off) return;
        reconnecting = true;
        await connect();
      } else {
        _phase(RoutePhase.unavailable, tag);
      }
      return;
    }
    await _probeRoute(core, tag, epoch);
  }

  Future<void> _probeRoute(CoreControl core, String tag, int epoch) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      int? delay;
      try {
        delay = await core.delay(tag);
      } on Exception {
        // A failed measurement is never a positive acknowledgement.
      }
      if (!_current(epoch, core, tag)) return;
      if (delay != null && delay > 0) {
        pings.value = {...pings.value, tag: Ping(PingState.reached, delay)};
        journal.add('Соединение установлено');
        _phase(RoutePhase.verified, tag);
        if (_settings.lastConnected != tag) {
          _settings = _settings.copyWith(lastConnected: tag);
          await _store?.save(_settings);
        }
        return;
      }
      if (attempt < 2) {
        await Future<void>.delayed(settle);
        if (!_current(epoch, core, tag)) return;
      }
    }
    pings.value = {...pings.value, tag: Ping.silent};
    journal.add('Маршрут не отвечает');
    _phase(RoutePhase.silent, tag);
  }

  void _dropCore() {
    _attachmentEpoch++;
    _probeEpoch++;
    _routePhase = RoutePhase.none;
    _routeTag = null;
    _readiness = null;
    _selectorTail = Future.value(false);
    unawaited(_speed?.cancel());
    _speed = null;
    _core?.close();
    _core = null;
    traffic.value = Traffic.none;
  }

  void _off() {
    _patience?.cancel();
    _dropCore();
    _control = null;
    link = LinkState.off;
    reconnecting = false;
    since = null;
    activeMode = null;
    _changed();
    unawaited(_describe());
  }

  void _tellFailure(EngineFailure failure) {
    linkProblem = switch (failure) {
      EngineFailure.permission || EngineFailure.declined => NoticeCode.permission,
      EngineFailure.revoked => NoticeCode.revoked,
      EngineFailure.coreMissing => NoticeCode.coreMissing,
      EngineFailure.coreFailed => NoticeCode.coreFailed,
    };
    _tell(linkProblem!, bad: true);
    _changed();
  }

  // ---------------- локации ----------------
  Future<void> toggleFavorite(ServerProfile profile) async {
    if (_profiles?.find(profile.tag) == null) return;
    final next = {..._settings.favorites};
    if (!next.remove(profile.tag)) next.add(profile.tag);
    await configure(_settings.copyWith(favorites: next, pinned: next.contains(_settings.pinned) ? _settings.pinned : ''));
  }

  /// Use a previously verified route only if it still belongs to the current subscription.
  Future<void> connectLast() async {
    final profile = _profiles?.find(_settings.lastConnected);
    if (profile == null || !signedIn || link != LinkState.off || !hasAccess) return;
    await select(profile);
    if (selected?.tag == profile.tag && signedIn && link == LinkState.off) await connect();
  }

  Future<void> pin(ServerProfile profile) async {
    if (_profiles?.find(profile.tag) == null || !_settings.favorites.contains(profile.tag)) return;
    await configure(_settings.copyWith(pinned: _settings.pinned == profile.tag ? '' : profile.tag));
  }

  ServerProfile? get alternative {
    final current = selected;
    if (current == null || current.group == LocationGroup.auto) return null;
    if (link == LinkState.on ? !routeSilent : pingOf(current).state != PingState.silent) return null;
    final options = (_profiles?.of(current.group) ?? []).where((p) => p.tag != current.tag && pingOf(p).state == PingState.reached).toList()
      ..sort((a, b) => pingOf(a).milliseconds.compareTo(pingOf(b).milliseconds));
    return options.isEmpty ? null : options.first;
  }

  Future<void> select(ServerProfile profile) async {
    final group = _profiles?.mainTag;
    if (group == null || _profiles?.find(profile.tag) == null || profile.tag == selected?.tag) return;
    ++_probeEpoch; // Invalidate even A → B → A before any asynchronous store activity.
    _settings = _settings.copyWith(selected: profile.tag, recent: [profile.tag, ..._settings.recent.where((tag) => tag != profile.tag)]);
    final core = _core;
    if (link == LinkState.on) {
      unawaited(core == null ? _useControl(refresh: true) : _synchronize(core, restartOnMissing: true));
    } else {
      _changed();
      unawaited(_describe());
    }
    await _store?.save(_settings);
  }

  /// Без туннеля измеряется путь до узла, с туннелем полный путь через профиль.
  Future<void> measure() async {
    final profiles = _profiles;
    if (profiles == null || measuring) return;
    measuring = true;
    pings.value = {for (final profile in profiles.profiles) profile.tag: Ping.measuring};
    _changed();
    CoreControl? through() => link == LinkState.on ? _core : null;
    final core = through();
    final routeEpoch = _probeEpoch, run = _run, routeTag = selected?.tag;
    // Подписка обновилась или соединение включили либо выключили: начатый замер уже ни о чём не говорит.
    bool stale() => _gone || run != _run || !identical(profiles, _profiles) || !identical(core, through());
    final queue = [...profiles.profiles];
    Future<void> worker() async {
      while (queue.isNotEmpty && !stale()) {
        final profile = queue.removeAt(0);
        final delay = core == null ? await _reach(profile) : await core.delay(profile.tag);
        if (stale()) return;
        pings.value = {...pings.value, profile.tag: delay == null ? Ping.silent : Ping(PingState.reached, delay)};
        _changed();
      }
    }

    try {
      await Future.wait([worker(), worker(), worker()]);
    } finally {
      measuring = false;
      _changed();
    }
    if (stale()) {
      if (!_gone) await measure();
    } else if (core != null && routeTag != null && _current(routeEpoch, core, routeTag)) {
      // Catalogue results are not themselves a selector acknowledgement. If the session's
      // last evidence no longer agrees with the new full-path sample, recheck that route.
      final sample = pings.value[routeTag]?.state;
      if ((routeVerified && sample == PingState.silent) || (routeSilent && sample == PingState.reached)) {
        unawaited(recheckRoute());
      }
    }
  }

  /// Лучший из адресов профиля. Первая попытка включает поиск имени, поэтому считаем по двум.
  Future<int?> _reach(ServerProfile profile) async {
    const within = Duration(seconds: 4);
    int? best;
    for (var attempt = 0; attempt < 2; attempt++) {
      final answers = await Future.wait([for (final endpoint in profile.endpoints) engine.reach(endpoint, within)]);
      for (final answer in answers.nonNulls) {
        if (best == null || answer < best) best = answer;
      }
      if (best == null) return null;
    }
    return best;
  }

  // ---------------- настройки ----------------
  Future<void> configure(AppSettings settings) async {
    final restart = settings.lanDirect != _settings.lanDirect || settings.mode != _settings.mode;
    final spoken = settings.language != _settings.language || settings.appearance != _settings.appearance;
    _settings = settings;
    _changed();
    await _store?.save(settings);
    if (restart && link != LinkState.off) _tell(NoticeCode.afterReconnect);
    if (spoken) unawaited(_describe());
  }

  /// Подписи, которые показывает система: уведомление на Android и меню значка в трее на Windows.
  Map<String, String> Function(String language)? systemLabels;

  Future<void> _describe() async {
    final labels = systemLabels?.call(language) ?? const {};
    final phase = routePhase;
    final pending = switch (phase) {
      RoutePhase.checking => labels['checking'] ?? (russian ? 'Проверяем маршрут' : 'Checking route'),
      RoutePhase.unavailable => labels['unavailable'] ?? (russian ? 'Маршрут не проверен' : 'Route not verified'),
      RoutePhase.silent => labels['silent'] ?? (russian ? 'Маршрут не отвечает' : 'Route not responding'),
      _ => null,
    };
    await engine.describe(
      title: selected?.title ?? '',
      labels: {
        ...labels,
        'on': ?pending,
        'state': link.name, // Native on must still allow disconnect while the route is pending.
        'ready': '${booted && !_quitting}',
        'signedIn': '$signedIn',
        'appearance': _settings.appearance.name,
        'route': phase.name,
        'sessionStart': since?.millisecondsSinceEpoch.toString() ?? '',
      },
    );
  }

  Future<void> checkUpdate({bool quiet = false}) async {
    final device = _device;
    if (device == null) return;
    try {
      update = await _updates.check(current: appVersion, system: device.system.name);
      if (update == null && !quiet) _tell(NoticeCode.upToDate);
      _changed();
    } on NetworkFailure {
      if (!quiet) _tell(NoticeCode.updateFailed, bad: true);
    }
  }

  Future<void> exportJournal([DiagnosticSnapshot? preview]) async {
    try {
      await engine.export('stormgate-log.txt', (preview ?? diagnosticReport()).text);
    } on PlatformException {
      _tell(NoticeCode.exportFailed, bad: true);
    }
  }

  /// A small allowlisted diagnostic snapshot. Never include engine messages, URLs, profile names, device IDs or tokens.
  DiagnosticSnapshot diagnosticReport() {
    final device = _device;
    final safeVersion = (RegExp(r'^[0-9.]{1,18}$').hasMatch(device?.version ?? '')) ? device!.version : '–';
    final summary = {
      'StormGate': appVersion,
      'system': '${device?.systemName ?? '–'} $safeVersion',
      'state': link.name,
      'mode': activeMode?.name ?? '-',
      'lan_direct': '${_settings.lanDirect}',
      'route': switch (routePhase) {
        RoutePhase.none => 'not_checked',
        RoutePhase.checking => 'checking',
        RoutePhase.verified => 'reached',
        RoutePhase.silent => 'unreachable',
        RoutePhase.unavailable => 'unverified',
      },
      'last_error': linkProblem?.name ?? 'none',
      'profiles': '${_profiles?.profiles.length ?? 0}',
    }.entries.map((e) => '${e.key}: ${e.value}').join('\n');
    return DiagnosticSnapshot._([summary, '', ...journal.safeMilestones].join('\n').trimRight());
  }

  Future<void> open(String url) async {
    if (url.isNotEmpty) await engine.open(url);
  }

  Future<void> quit() {
    if (_leaving != null) return _leaving!;
    _quitting = true;
    _run++; // Also invalidate a launch waiting for local permissions.
    unawaited(_describe());
    return _leaving = _quit();
  }

  Future<void> _quit() async {
    try {
      await disconnect();
    } finally {
      // A Windows helper cleans up on channel loss as a last resort; native exit
      // happens only after the stop request has finished or failed.
      await engine.quit();
    }
  }

  @override
  void dispose() {
    _gone = true;
    _patience?.cancel();
    for (final subscription in _subscriptionsToEngine) {
      unawaited(subscription.cancel());
    }
    _dropCore();
    traffic.dispose();
    pings.dispose();
    notice.dispose();
    super.dispose();
  }
}
