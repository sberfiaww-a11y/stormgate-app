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
  stopUnconfirmed,
  afterReconnect,
  notSaved,
  routeNotSaved,
  signOutFailed,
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
    this.routeRecheckInterval = const Duration(minutes: 1),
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
  final Duration routeRecheckInterval;
  static const routeEvidenceTtl = Duration(minutes: 2);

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
  String? _runningRevision;
  bool _legacyWithoutCatalogue = false;
  bool _restartAgain = false;

  String? get _desiredRevision {
    final profiles = _profiles;
    return profiles == null ? null : configurationRevision(profiles);
  }

  bool get _runningMatches => _runningRevision != null && _runningRevision == _desiredRevision;
  bool get _knownMismatch => _runningRevision != null && _desiredRevision != null && !_runningMatches;
  AppSettings _settings = const AppSettings();
  CoreControl? _core;
  ControlPort? _control;
  StreamSubscription<Traffic>? _speed;
  final List<StreamSubscription<Object?>> _subscriptionsToEngine = [];
  Timer? _patience;
  Timer? _routeRecheck;
  DateTime? _routeCheckedAt;
  String? _appliedTag;
  int _networkRevision = 0;
  int? _restartOwner;
  bool get _restartPending => _restartOwner == _accountEpoch;
  bool _visible = true;
  bool _nativeRestoreAllowed = true;
  bool _gone = false;

  /// Номер попытки соединения. Ответ, который пришёл после отмены, узнаётся по устаревшему номеру.
  int _run = 0;
  int? _localStartRun;
  int _probeEpoch = 0;
  int _attachmentEpoch = 0;
  RoutePhase _routePhase = RoutePhase.none;
  String? _routeTag;
  Future<bool>? _readiness;
  Future<bool> _selectorTail = Future.value(false);
  // Selector uncertainty belongs to this native tunnel, not to a Dart
  // request or CoreApi instance. Only confirmed OFF clears it.
  bool _selectorUncertain = false;
  (int, int, Object)? _selectorFlight;

  /// Обновление, которое уже идёт, и вход, для которого оно началось.
  (int, Future<bool>)? _asking;
  int _accountEpoch = 0;
  int _loginIntent = 0;
  Future<bool>? _signingOut;
  Future<bool>? _blockingAccess;
  int? _pendingForgetEpoch;
  Future<void>? _forgetting;
  Future<void>? _vaultTail;

  bool _ownsAccount(int epoch, Uri subscription) =>
      !_gone && !_quitting && epoch == _accountEpoch && _session?.subscriptionUrl == subscription;

  bool _ownsLogin(int intent) => !_gone && !_quitting && intent == _loginIntent;

  Future<T> _vaultOp<T>(Future<T> Function() action) {
    final previous = _vaultTail;
    final next = previous == null ? Future<T>.sync(action) : previous.then((_) => action());
    // A failed operation must not poison subsequent account clear or write.
    final tail = next.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    _vaultTail = tail;
    unawaited(tail.whenComplete(() {
      if (identical(_vaultTail, tail)) _vaultTail = null;
    }));
    return next;
  }

  bool booted = false;
  BootStage bootStage = BootStage.device;
  Future<void>? _opening;
  Future<bool>? _stopping;
  bool _stopUnconfirmed = false;
  int _nativeStopAttempt = 0;
  bool _nativeStopPending = false;
  bool get awaitingStopAck => link == LinkState.off && _nativeStopPending;
  bool get canRetryStop => _stopUnconfirmed && (link == LinkState.stopping || awaitingStopAck);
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
    if (!hasAccess || _selectorUncertain) return RoutePhase.unavailable;
    if (_routeTag != selected?.tag) return RoutePhase.checking;
    final checked = _routeCheckedAt;
    final age = checked == null ? null : _clock().difference(checked);
    if (_routePhase == RoutePhase.verified && (age == null || age.isNegative || age >= routeEvidenceTtl)) {
      return RoutePhase.unavailable;
    }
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
  int _replacementIntent = 0;
  int get replacementIntent => _replacementIntent;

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
    final accountEpoch = _accountEpoch;
    try {
      _startup(BootStage.device);
      final device = await engine.device().timeout(localLimit);
      if (_gone || _quitting) return;
      _device = device;
      if (device.stopPending) {
        // Survive an app restart even with no account yet. Only a confirmed
        // native stop may unlock Start or make the UI and tray report OFF.
        _nativeRestoreAllowed = false;
        link = LinkState.stopping;
        _markStopUnconfirmed();
      }
      final store = _store = _settingsStore(device.dataDir);
      _startup(BootStage.account);
      _settings = await store.load().timeout(localLimit);
      if (_gone || _quitting) return;
      if (_settings.logoutPending) {
        if (!await _clearAccount(quiet: true).timeout(localLimit)) throw const NetworkFailure();
      }
      // Non-mutating reads must not queue behind a timed-out read. Account epoch and
      // the bounded result guard prevent a late response from restoring old state.
      final restored = Session.decode(await vault.read(_sessionKey).timeout(localLimit));
      if (_gone || _quitting) return;
      if (accountEpoch == _accountEpoch) {
        _session = restored;
        _profiles = null;
        if (restored != null) {
          if (restored.account.usable(_clock())) {
            final packed = await vault.read(_profilesKey).timeout(localLimit);
            if (_ownsAccount(accountEpoch, restored.subscriptionUrl)) _restoreProfiles(restored, packed);
          }
        }
      }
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
                case EngineCommand.connect:
                  if (booted && !_quitting) unawaited(connect());
                case EngineCommand.disconnect:
                  if (booted && !_quitting) unawaited(disconnect());
                case EngineCommand.toggle:
                  if (booted && !_quitting) unawaited(toggle());
              }
            }),
          );
      }
      final attachedSession = _session;
      final attachedEpoch = _accountEpoch;
      if (attachedSession == null && device.system == CoreSystem.android) {
        // The process may have died after vault deletion but before the native
        // sticky service was stopped. Without an authenticated session, stop
        // ONLY our own engine and remove its dormant restoration plan.
        await engine.stop().timeout(localLimit);
        if (_gone || _quitting) return;
        if (attachedEpoch == _accountEpoch && _session == null) await _forgetNative().timeout(localLimit);
      } else if (attachedSession != null && !hasAccess) {
        if (!await _stopForNoAccess().timeout(localLimit)) throw const NetworkFailure();
      } else if (attachedSession != null) {
        final attachment = _attachmentEpoch;
        final running = await engine.attach().timeout(localLimit);
        if (_gone || _quitting) return;
        if (running != null && attachment == _attachmentEpoch && _ownsAccount(attachedEpoch, attachedSession.subscriptionUrl)) {
          _control = running.control;
          if (running.event.state == LinkState.on && running.control == null) {
            link = LinkState.connecting; // ON resnapshot may still need its local handle.
          }
          _heard(running.event);
        }
      }
      final first = await engine.initialLink().timeout(localLimit);
      if (_gone || _quitting) return;
      if (first != null) openLink(first);
      booted = true;
      _startup(BootStage.ready);
      // An attached plan may be stale, but do not stop it before the App can start
      // its replacement. A slow initial-link read is not permission to lose a tunnel.
      if (link == LinkState.on && _profiles != null && !_runningMatches &&
          (_runningRevision != null || !_legacyWithoutCatalogue)) {
        unawaited(_restartForConfiguration());
      }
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

  void _restoreProfiles(Session owner, String? packed) {
    final body = unpackOwnedBody(owner.cacheId, packed);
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
      unawaited(recheckRoute(explicit: false));
    }
  }

  // ---------------- вход ----------------
  void openLink(String link) {
    final code = loginCodeFromLink(link);
    if (code == null) return;
    if (signedIn) {
      if (replacementCode == code) return;
      ++_replacementIntent;
      replacementCode = code;
    } else {
      offeredCode = code;
    }
    _changed();
  }

  void dropReplacement(int intent) {
    if (intent != _replacementIntent) return;
    replacementCode = null;
    _changed();
  }

  /// `null`: вход выполнен. Прежний аккаунт остаётся на месте, пока сервер не принял новый код.
  Future<LoginFailure?> login(String code) async {
    final device = _device;
    final intent = ++_loginIntent;
    offeredCode = null;
    if (device == null || !booted) return const LoginFailure(LoginError.server);
    if (_settings.logoutPending && !await _clearAccount(quiet: true)) return const LoginFailure(LoginError.server);
    if (!_ownsLogin(intent)) return const LoginFailure(LoginError.server);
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
      if (!_ownsLogin(intent)) return const LoginFailure(LoginError.server);
      journal.add('Вход: ${failure.error.name}');
      return failure;
    }
    if (!_ownsLogin(intent)) return const LoginFailure(LoginError.server);
    if (await _signingOut == false) return const LoginFailure(LoginError.server);
    if (!_ownsLogin(intent)) return const LoginFailure(LoginError.server);
    if (signedIn && !await _clearAccount(quiet: true)) return const LoginFailure(LoginError.server);
    if (!_ownsLogin(intent)) return const LoginFailure(LoginError.server);
    final epoch = ++_accountEpoch;
    journal.add('Вход выполнен');
    final owned = session.withCacheId(randomKey());
    _session = owned;
    _profiles = null;
    pings.value = const {};
    await _keep(epoch, owned.subscriptionUrl, _sessionKey, owned.encode());
    if (!_ownsAccount(epoch, owned.subscriptionUrl)) {
      return const LoginFailure(LoginError.server);
    }
    _changed();
    await refresh(quiet: true);
    return _ownsAccount(epoch, session.subscriptionUrl) ? null : const LoginFailure(LoginError.server);
  }

  Future<LoginFailure?> replaceAccount(int replacementIntent) async {
    final code = replacementCode;
    if (code == null || replacementIntent != _replacementIntent || !signedIn) return null;
    dropReplacement(replacementIntent);
    final intent = _loginIntent + 1;
    final failure = await login(code);
    if (failure != null && _ownsLogin(intent) && !_settings.logoutPending) _tell(NoticeCode.replaceFailed, bad: true);
    return failure;
  }

  Future<bool> signOut({bool quiet = false}) {
    ++_loginIntent; // Explicit logout also cancels exchange requests still in flight.
    return _clearAccount(quiet: quiet);
  }

  Future<bool> _clearAccount({bool quiet = false}) {
    if (_signingOut != null) return _signingOut!;
    final epoch = ++_accountEpoch;
    // A confirmation for a previous signed-in account cannot survive its removal.
    ++_replacementIntent;
    replacementCode = null;
    _pendingForgetEpoch = null; // Account cleanup now owns Stop + Forget.
    _restartOwner = null;
    _restartAgain = false;
    ++_run; // Invalidate pending launches and automatic restarts before awaiting native stop.
    _nativeRestoreAllowed = false;
    ++_probeEpoch;
    ++_attachmentEpoch;
    _session = null;
    _profiles = null;
    refreshing = false;
    linkProblem = null;
    reconnecting = false;
    pings.value = const {};
    _settings = _settings.copyWith(logoutPending: true, selected: '', favorites: {}, recent: [], pinned: '', lastConnected: '');
    journal.clear();
    // Reserve the clear's place synchronously after existing writes, but do not
    // delete durable account credentials while the old native sticky plan can
    // still run. A later replacement waits for Stop, Forget and clear.
    final nativeClean = Completer<bool>();
    final clearing = _vaultOp(() async {
      if (await nativeClean.future) await vault.clear();
    });
    final transition = Future<bool>.microtask(() async {
      try {
        // Save the marker before touching native state or credentials. Even if
        // deletion fails halfway, boot will retry cleanup rather than sign in.
        try {
          await _store?.save(_settings, durable: true);
        } on Exception {
          // Still try to stop and clear; a successful clear is the safer fallback.
        }
        if (_device?.system == CoreSystem.android && link == LinkState.off) {
          await engine.stop(); // Native service may still own a tunnel not yet observed by Dart.
        } else {
          if (!await disconnect()) throw const EngineException(EngineFailure.coreFailed);
        }
        await _forgetNative();
        nativeClean.complete(true);
        await clearing;
        final completed = _settings.copyWith(logoutPending: false);
        await _store?.save(completed, durable: true);
        _settings = completed;
        if (!_gone && epoch == _accountEpoch) {
          journal.clear();
          _changed();
          if (!quiet) unawaited(_describe());
        }
        return true;
      } on Exception {
        if (!nativeClean.isCompleted) nativeClean.complete(false);
        // Preserve the pending marker and never authorize replacement when cleanup failed.
        if (!_gone && epoch == _accountEpoch) {
          _tell(NoticeCode.signOutFailed, bad: true);
          _changed();
        }
        return false;
      }
    });
    _signingOut = transition.whenComplete(() => _signingOut = null);
    _changed();
    return _signingOut!;
  }

  Future<bool> _keep(int epoch, Uri subscription, String key, String value) async {
    if (!_ownsAccount(epoch, subscription)) return false;
    try {
      await _vaultOp(() async {
        if (_ownsAccount(epoch, subscription)) await vault.write(key, value);
      });
    } on Exception {
      if (_ownsAccount(epoch, subscription)) _tell(NoticeCode.notSaved, bad: true);
      return false;
    }
    return _ownsAccount(epoch, subscription);
  }

  // ---------------- подписка ----------------
  /// Одновременные просьбы ждут одного ответа. Ответ для прежнего входа новому не подходит, после него спрашиваем снова.
  Future<bool> refresh({bool quiet = false}) async {
    final session = _session, device = _device;
    final epoch = _accountEpoch;
    if (session == null || device == null || _signingOut != null || _gone || _quitting) return false;
    if (_asking case (final asked, final answer)? when asked == epoch) return answer;
    final answer = _refresh(session, device, epoch, quiet: quiet);
    _asking = (epoch, answer);
    try {
      return await answer;
    } finally {
      if (identical(_asking?.$2, answer)) _asking = null;
    }
  }

  Future<bool> _refresh(Session session, DeviceInfo device, int epoch, {required bool quiet}) async {
    final subscription = session.subscriptionUrl;
    refreshing = true;
    _changed();
    try {
      final reply = await _ask(session, device, epoch);
      if (reply == null || !_ownsAccount(epoch, subscription)) return false;
      if (!await _accept(session, reply, epoch) || !_ownsAccount(epoch, subscription)) return false;
      journal.add('Подписка обновлена, профилей: ${reply.profiles?.profiles.length ?? 0}');
      if (!quiet && hasAccess) _tell(NoticeCode.refreshed);
      return true;
    } on RefreshFailure catch (failure) {
      if (!_ownsAccount(epoch, subscription)) return false;
      journal.add('Подписка не обновлена: ${failure.error.name}');
      switch (failure.error) {
        case RefreshError.revoked:
          final clearedEpoch = _accountEpoch + 1;
          final cleared = await _clearAccount();
          if (cleared && !_gone && _accountEpoch == clearedEpoch && _session == null) _tell(NoticeCode.signedOut, bad: true);
        case RefreshError.network:
          if (!quiet) _tell(NoticeCode.refreshNetwork, bad: true);
        case RefreshError.busy:
          if (!quiet) _tell(NoticeCode.refreshBusy, bad: true);
        case RefreshError.unreadable:
          if (!quiet) _tell(NoticeCode.refreshUnreadable, bad: true);
      }
      return false;
    } finally {
      // An old account must not end another account's refresh indicator.
      if (_ownsAccount(epoch, subscription)) {
        refreshing = false;
        _changed();
      }
    }
  }

  Future<SubscriptionReply?> _ask(Session session, DeviceInfo device, int epoch) async {
    try {
      return await _subscriptions.fetch(session.subscriptionUrl, device.headers(language));
    } on RefreshFailure catch (failure) {
      if (failure.error != RefreshError.revoked) rethrow;
    }
    await Future<void>.delayed(settle);
    if (!_ownsAccount(epoch, session.subscriptionUrl)) return null;
    return _subscriptions.fetch(session.subscriptionUrl, device.headers(language));
  }

  Future<bool> _accept(Session session, SubscriptionReply reply, int epoch) async {
    final subscription = session.subscriptionUrl;
    if (!_ownsAccount(epoch, subscription)) return false;
    final account = reply.account, profiles = reply.profiles;
    var updated = account == null ? session : session.withAccount(account);
    if (updated.cacheId.isEmpty) updated = updated.withCacheId(randomKey());
    _session = updated;
    // A valid authoritative refusal is not a transient fetch error. Stop the
    // active route and delete its native recovery plan even if secure storage fails.
    if (account != null && !account.usable(_clock())) {
      if (session.account.usable(_clock())) {
        updated = updated.withCacheId(randomKey());
        _session = updated; // Never allow a prior active catalogue to return after a denial.
      }
      final wasConnecting = link == LinkState.connecting;
      _profiles = null;
      pings.value = const {};
      ++_probeEpoch;
      _changed();
      final stopping = _stopForNoAccess();
      await _keep(epoch, subscription, _sessionKey, updated.encode());
      final stopped = await stopping;
      if (stopped && wasConnecting && _ownsAccount(epoch, subscription)) {
        final obstacle = _obstacle();
        if (obstacle != null) {
          linkProblem = obstacle;
          _tell(obstacle, bad: true);
        }
      }
      return stopped && _ownsAccount(epoch, subscription);
    }
    final saved = await _keep(epoch, subscription, _sessionKey, updated.encode());
    if (!_ownsAccount(epoch, subscription)) return false;
    if (profiles != null && updated.account.usable(_clock())) {
      if (saved) await _keep(epoch, subscription, _profilesKey, packOwnedBody(updated.cacheId, reply.body));
      if (!_ownsAccount(epoch, subscription)) return false;
      final previousGroup = _profiles?.mainTag, previousChoice = selected?.tag;
      final beforeRevision = _desiredRevision;
      _profiles = profiles;
      if (beforeRevision != _desiredRevision) pings.value = const {};
      // A stable tag is not a stable configuration: compare the native plan revision,
      // not a cache that could have been written immediately before an interrupted restart.
      if (link == LinkState.on && !_runningMatches) {
        ++_probeEpoch;
        if (_runningRevision == null && _legacyWithoutCatalogue) {
          // Legacy session with no preceding local catalogue: leave the user's live
          // native VPN alone, but do not invent proof. Explicit Retry can reconnect it.
          _phase(RoutePhase.unavailable, selected?.tag);
        } else {
          _phase(RoutePhase.checking, selected?.tag);
          unawaited(_restartForConfiguration());
        }
      } else if (link == LinkState.on && (previousGroup != profiles.mainTag || previousChoice != selected?.tag)) {
        final core = _core;
        unawaited(core == null ? _useControl(refresh: true) : _synchronize(core, restartOnMissing: true));
      }
    }
    return _ownsAccount(epoch, subscription);
  }

  // A replacement account must join a still-running native deletion before
  // it can start a new plan. Never schedule a deletion for a stale account.
  Future<void> _forgetNative() =>
      _forgetting ??= Future<void>.sync(engine.forget).whenComplete(() => _forgetting = null);

  Future<bool> _finishDeniedForget(int epoch) async {
    if (_gone || _accountEpoch != epoch || _pendingForgetEpoch != epoch) return true;
    if (link != LinkState.off) return false;
    try {
      await _forgetNative();
      if (_pendingForgetEpoch == epoch && _accountEpoch == epoch) _pendingForgetEpoch = null;
      return true;
    } on Exception {
      if (!_gone && _pendingForgetEpoch == epoch && _accountEpoch == epoch) _tell(NoticeCode.notSaved, bad: true);
      return false;
    }
  }

  Future<bool> _stopForNoAccess() => _blockingAccess ??= _blockAccess().whenComplete(() => _blockingAccess = null);

  Future<bool> _blockAccess() async {
    final epoch = _accountEpoch;
    _pendingForgetEpoch = epoch;
    ++_probeEpoch;
    _restartAgain = false;
    ++_run; // Cancel in-flight starts and automatic restarts.
    _nativeRestoreAllowed = false;
    if (link == LinkState.on) _phase(RoutePhase.unavailable, selected?.tag);
    try {
      if (link != LinkState.off) {
        if (!await disconnect()) return false;
      } else if (_device?.system == CoreSystem.android) {
        await engine.stop();
      }
      return await _finishDeniedForget(epoch);
    } on Exception {
      linkProblem = NoticeCode.coreFailed;
      _phase(RoutePhase.unavailable, selected?.tag);
      _tell(NoticeCode.coreFailed, bad: true);
      return false;
    }
  }

  // ---------------- соединение ----------------
  Future<void> toggle() async {
    if (!booted || _quitting || (link == LinkState.stopping && !canRetryStop)) return;
    if (awaitingStopAck) {
      if (canRetryStop) await disconnect();
    } else if (link == LinkState.off) {
      await connect();
    } else {
      await disconnect();
    }
  }

  bool get _canBeginConnect => booted && !_gone && !_quitting && signedIn && link == LinkState.off &&
      _blockingAccess == null && _stopping == null && !_nativeStopPending && _forgetting == null;

  Future<void> connect() async {
    if (!_canBeginConnect) return;
    final owner = _accountEpoch, generation = _run;
    if (_pendingForgetEpoch == owner) {
      if (!await _finishDeniedForget(owner) || owner != _accountEpoch || generation != _run || !_canBeginConnect) return;
    }
    final run = ++_run;
    _localStartRun = run;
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
    var nativeStartRequested = false;
    try {
      if (!await engine.prepare(mode)) throw const EngineException(EngineFailure.permission);
      if (run != _run) return;
      final control = ControlPort(await _port(), randomKey());
      final proxyPort = mode == TunnelMode.proxy ? await _port() : null;
      if (run != _run || _gone) return;
      final obstacle = _obstacle();
      if (obstacle != null) {
        linkProblem = obstacle;
        _off();
        _tell(obstacle, bad: true);
        return;
      }
      // Refresh may have completed while native permissions were open.
      final profiles = _profiles!;
      final profile = profiles.choose(_settings.selected);
      _runningRevision = configurationRevision(profiles);
      _legacyWithoutCatalogue = false;
      _control = control;
      activeMode = mode;
      journal.add('Соединение: режим ${mode.name}, ${profile.title}');
      nativeStartRequested = true;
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
          configurationRevision: _runningRevision!,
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
    } on Exception {
      if (run != _run || _gone) return;
      journal.add('Не удалось запустить соединение');
      if (nativeStartRequested) {
        // The bridge threw without a typed preflight failure. Stop and wait
        // for native cleanup rather than assuming the tunnel is already OFF.
        if (await disconnect() && !_gone && link == LinkState.off) _tellFailure(EngineFailure.coreFailed);
      } else {
        _off();
        _tellFailure(EngineFailure.coreFailed);
      }
    }
  }

  Future<bool> disconnect() {
    _nativeRestoreAllowed = false;
    if (link == LinkState.off && !_nativeStopPending) return _stopping ?? _finishDeniedForget(_accountEpoch);
    if (_restartPending && _stopping != null) ++_run; // An explicit Stop wins over automatic restart.
    return _stopping ??= _disconnect().whenComplete(() => _stopping = null);
  }

  Future<void> _requestNativeStop() async {
    final attempt = ++_nativeStopAttempt;
    _nativeStopPending = true;
    try {
      await engine.stop();
    } finally {
      // A timeout does not cancel native I/O. Only the newest operation may
      // release the start barrier; a previously timed-out completion is stale.
      if (attempt == _nativeStopAttempt) {
        _nativeStopPending = false;
        if (!_gone && link == LinkState.off) {
          _stopUnconfirmed = false;
          if (linkProblem == NoticeCode.stopUnconfirmed) linkProblem = null;
          _changed();
          unawaited(_describe());
        }
      }
    }
  }

  Future<bool> _disconnect() async {
    final owner = _accountEpoch;
    _run++;
    _stopUnconfirmed = false;
    if (linkProblem == NoticeCode.stopUnconfirmed) linkProblem = null;
    link = LinkState.stopping;
    reconnecting = false;
    _changed();
    unawaited(_describe());
    try {
      await _requestNativeStop().timeout(const Duration(seconds: 15));
    } on Exception {
      // An error is not evidence of OFF (nor of a still-healthy ON).
      // A late native OFF remains authoritative. Do not start a replacement.
      if (!_gone && (link == LinkState.stopping || awaitingStopAck)) {
        _markStopUnconfirmed();
      } else if (!_gone && link == LinkState.off) {
        // Native cleanup may already have finished but failed to persist opt-out.
        _tell(NoticeCode.notSaved, bad: true);
      }
      return false;
    }
    // Служба сообщит об остановке событием. Если соединение не успело начаться, события не будет.
    await Future<void>.delayed(Duration.zero);
    if (link == LinkState.stopping) _off();
    return _finishDeniedForget(owner);
  }

  void _markStopUnconfirmed() {
    if (_stopUnconfirmed) return;
    _stopUnconfirmed = true;
    linkProblem = NoticeCode.stopUnconfirmed;
    _tell(NoticeCode.stopUnconfirmed, bad: true);
    _changed();
    unawaited(_describe());
  }

  void _heard(EngineEvent event) {
    if (event.routeInvalidated) {
      if (link == LinkState.on && event.since != null && since != null && event.since!.isAtSameMomentAs(since!) && event.networkRevision > _networkRevision) {
        _networkRevision = event.networkRevision;
        unawaited(_repeatEvidence());
      }
      return;
    }
    switch (event.state) {
      case LinkState.on:
        unawaited(_opened(event));
      case LinkState.connecting:
        if (!signedIn || link == LinkState.stopping || (link == LinkState.off && !_nativeRestoreAllowed)) return;
        if (link == LinkState.on) reconnecting = true;
        _dropCore();
        since = null;
        link = LinkState.connecting;
        _changed();
        unawaited(_describe());
      case LinkState.stopping:
        link = LinkState.stopping;
        _dropCore();
        if (event.failure != null) {
          _markStopUnconfirmed();
          return;
        }
        _changed();
        unawaited(_describe());
      case LinkState.off:
        final failure = event.failure;
        // A late normal stop from the previous *local* attempt must not cancel
        // a new launch. Native cold restore/recovery has no such launch to protect.
        if (failure == null && link == LinkState.connecting && _localStartRun == _run) return;
        journal.add(failure == null ? 'Соединение завершено' : 'Соединение прервано: ${failure.name}');
        _off();
        if (failure != null) _tellFailure(failure);
    }
  }

  Future<void> _opened(EngineEvent event) async {
    if (_gone || !signedIn || link == LinkState.stopping) return;
    if (link == LinkState.off && _control == null) {
      if (_device?.system != CoreSystem.android || !_nativeRestoreAllowed) return;
      // Android may have finished a native restore before Flutter subscribed.
      // Verify a fresh native snapshot before accepting an otherwise stale ON.
      final ticket = ++_attachmentEpoch, epoch = _accountEpoch, run = _run;
      RunningTunnel? snapshot;
      try {
        snapshot = await engine.attach().timeout(const Duration(seconds: 5));
      } on Exception {
        return;
      }
      if (_gone || !signedIn || ticket != _attachmentEpoch || epoch != _accountEpoch || run != _run ||
          link != LinkState.off || snapshot == null || snapshot.event.state != LinkState.on ||
          (event.since != null && snapshot.event.since != event.since)) {
        return;
      }
      _control = snapshot.control;
      event = snapshot.event;
    }
    if (!hasAccess) {
      await _stopForNoAccess();
      return;
    }
    final reacquire = _control == null || (reconnecting && _device?.system == CoreSystem.android);
    _localStartRun = null;
    _patience?.cancel();
    _dropCore();
    link = LinkState.on;
    _networkRevision = event.networkRevision;
    reconnecting = false;
    linkProblem = null;
    since = event.since ?? _clock();
    activeMode ??= engine.modes.first;
    if (event.configurationRevision != null || (reacquire && _device?.system == CoreSystem.android)) {
      _runningRevision = event.configurationRevision;
    }
    if (_runningRevision != null) {
      _legacyWithoutCatalogue = false;
    } else if (_profiles == null) {
      _legacyWithoutCatalogue = true;
    }
    if (_knownMismatch) {
      await _restartForConfiguration();
      return;
    }
    await _useControl(refresh: reacquire);
  }

  /// Android may restore a service on a different local port while Flutter was away.
  /// Looking up that existing handle never starts another tunnel. Windows retains the
  /// same helper channel across its native retry and has no attach endpoint.
  Future<void> _useControl({bool refresh = false}) async {
    if (_selectorUncertain) {
      _phase(RoutePhase.unavailable, selected?.tag);
      return;
    }
    var control = _control;
    if (refresh || control == null) {
      if (_core != null) _dropCore();
      final ticket = ++_attachmentEpoch;
      _phase(RoutePhase.checking, selected?.tag);
      RunningTunnel? snapshot;
      try {
        snapshot = await engine.attach().timeout(const Duration(seconds: 5));
      } on Exception {
        // The service may still be publishing its handle; the stop/retry controls stay available.
      }
      if (_gone || !signedIn || ticket != _attachmentEpoch || link != LinkState.on) return;
      if ((snapshot == null && _device?.system == CoreSystem.android) ||
          (snapshot != null && (snapshot.event.state != LinkState.on || snapshot.event.networkRevision < _networkRevision))) {
        if (_device?.system == CoreSystem.android) _control = null;
        _phase(RoutePhase.unavailable, selected?.tag);
        return;
      }
      if (snapshot != null) {
        control = _control = snapshot.control;
        since = snapshot.event.since ?? since;
        if (snapshot.event.networkRevision > _networkRevision) _networkRevision = snapshot.event.networkRevision;
        _runningRevision = snapshot.event.configurationRevision;
        if (_runningRevision != null) _legacyWithoutCatalogue = false;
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
  Future<void> recheckRoute({bool explicit = true}) async {
    if (!signedIn || _gone || _quitting || link != LinkState.on) return;
    if (!hasAccess) {
      await _stopForNoAccess();
      return;
    }
    if (_selectorUncertain) {
      if (explicit) {
        await _restartForConfiguration();
      } else {
        _phase(RoutePhase.unavailable, selected?.tag);
      }
      return;
    }
    if (explicit && _legacyWithoutCatalogue && _runningRevision == null && _profiles != null && _control != null) {
      await _restartForConfiguration();
      return;
    }
    final reacquire = _core == null || (routePhase == RoutePhase.unavailable && _device?.system == CoreSystem.android);
    await _useControl(refresh: reacquire);
  }

  Future<void> _repeatEvidence() async {
    if (_gone || _quitting || !signedIn || link != LinkState.on) return;
    if (!hasAccess) {
      await _stopForNoAccess();
      return;
    }
    final core = _core, tag = selected?.tag;
    if (core != null && tag != null && tag == _appliedTag && _runningMatches) {
      final epoch = ++_probeEpoch;
      _phase(RoutePhase.checking, tag);
      await _probeRoute(core, tag, epoch);
    } else {
      await recheckRoute(explicit: false);
    }
  }

  void _phase(RoutePhase phase, String? tag) {
    _routeTag = tag;
    _routePhase = phase;
    _routeCheckedAt = phase == RoutePhase.verified ? _clock() : null;
    _routeRecheck?.cancel();
    if (!_gone && !_quitting && link == LinkState.on &&
        (phase == RoutePhase.verified || phase == RoutePhase.silent || phase == RoutePhase.unavailable)) {
      // A finite proof lifetime also covers loss of connectivity without a native restart.
      _routeRecheck = Timer(routeRecheckInterval, () => unawaited(_repeatEvidence()));
    }
    _changed();
    unawaited(_describe());
  }

  Future<void> _restartForConfiguration() async {
    final subscription = _session?.subscriptionUrl, accountEpoch = _accountEpoch;
    if (subscription == null || !_ownsAccount(accountEpoch, subscription) || link != LinkState.on || !hasAccess) return;
    ++_probeEpoch;
    if (!booted) {
      _phase(RoutePhase.unavailable, selected?.tag);
      return;
    }
    _phase(RoutePhase.checking, selected?.tag);
    if (!_ownsAccount(accountEpoch, subscription) || link != LinkState.on) return;
    if (_restartPending) {
      _restartAgain = true;
      return;
    }
    final stopRun = _run + 1;
    int? startRun;
    _restartOwner = accountEpoch;
    try {
      if (!await disconnect()) return;
      if (!_ownsAccount(accountEpoch, subscription) || _run != stopRun || link != LinkState.off) return;
      reconnecting = true;
      startRun = _run + 1;
      await connect();
    } finally {
      if (_restartOwner == accountEpoch) {
        final again = _restartAgain;
        _restartAgain = false;
        _restartOwner = null;
        // An ON event can arrive before the native start method returns. A newer
        // catalogue arriving in that window must not strand ON without any proof.
        if (again && startRun != null && _run == startRun && _ownsAccount(accountEpoch, subscription) &&
            link == LinkState.on) {
          if (_runningMatches) {
            // A subsequent refresh may have reverted to the plan that just came ON.
            // It still needs an attached control and fresh proof, not another restart.
            unawaited(_useControl(refresh: _device?.system == CoreSystem.android));
          } else {
            unawaited(_restartForConfiguration());
          }
        }
      }
    }
  }

  bool _current(int epoch, CoreControl core, String? tag) {
    // Check the operation's owner first: an old callback must never stop a newer tunnel.
    if (_gone || _quitting || !signedIn || _selectorUncertain || epoch != _probeEpoch || !identical(core, _core) ||
        link != LinkState.on || selected?.tag != tag) {
      return false;
    }
    if (hasAccess) return true;
    // Checking temporarily disarms the periodic timer. If access expired during
    // native I/O, complete cleanup instead of abandoning the checking phase.
    unawaited(_stopForNoAccess());
    return false;
  }

  Future<bool> _ready(CoreControl core) async {
    try {
      return await core.ready();
    } on Exception {
      return false;
    }
  }

  void _markSelectorUncertain(int run, int owner) {
    if (_gone || _quitting || run != _run || owner != _accountEpoch ||
        (link != LinkState.on && link != LinkState.connecting)) {
      return;
    }
    if (_selectorUncertain) return;
    _selectorUncertain = true;
    _appliedTag = null;
    ++_probeEpoch;
    if (link == LinkState.on) _phase(RoutePhase.unavailable, selected?.tag);
  }

  /// Serialize selector writes, not route probes. A transport timeout can end
  /// the Future before the native write ends: do not certify another route in
  /// that same native session after such an uncertain mutation.
  Future<void> _synchronize(CoreControl core, {bool restartOnMissing = false}) async {
    if (_gone || _quitting || !signedIn || !identical(core, _core) || link != LinkState.on) return;
    if (!hasAccess) {
      await _stopForNoAccess();
      return;
    }
    if (_selectorUncertain) {
      _phase(RoutePhase.unavailable, selected?.tag);
      return;
    }
    if (!_runningMatches) {
      if (_profiles == null || (_runningRevision == null && _legacyWithoutCatalogue)) {
        _phase(RoutePhase.unavailable, selected?.tag);
      } else {
        await _restartForConfiguration();
      }
      return;
    }
    final epoch = ++_probeEpoch;
    _appliedTag = null;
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
      final flight = (_run, _accountEpoch, Object());
      _selectorFlight = flight;
      try {
        final applied = await core.select(group, tag);
        if (applied && _current(epoch, core, tag)) {
          // Persist only a selector acknowledged by THIS running native session.
          final control = _control;
          if (control != null && _device?.system == CoreSystem.android) {
            var saved = false;
            try {
              saved = await engine.rememberSelection(control: control, since: since,
                group: group, tag: tag, title: selected?.title ?? '');
            } on Exception {
              // The live route can still be measured, but recovery was not saved.
            }
            if (!saved && _current(epoch, core, tag)) _tell(NoticeCode.routeNotSaved, bad: true);
          }
        }
        return applied;
      } on SelectorUncertain {
        // The initiating probe epoch may already be stale because the user
        // selected another route. The native session is still the same owner.
        _markSelectorUncertain(flight.$1, flight.$2);
        return false;
      } on Exception {
        return false;
      } finally {
        if (identical(_selectorFlight?.$3, flight.$3)) _selectorFlight = null;
      }
    });
    _selectorTail = write;
    final applied = await write;
    if (!_current(epoch, core, tag)) return;
    if (!applied) {
      if (restartOnMissing) {
        // The refreshed subscription may contain a profile that isn't in the running core.
        await _restartForConfiguration();
      } else {
        _phase(RoutePhase.unavailable, tag);
      }
      return;
    }
    _appliedTag = tag;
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
    final flight = _selectorFlight;
    if (flight != null && flight.$1 == _run && flight.$2 == _accountEpoch &&
        (link == LinkState.on || link == LinkState.connecting)) {
      // Reacquiring the Dart control does not prove an in-flight mutation of
      // the same native plan has finished. Preserve the barrier until OFF.
      _selectorUncertain = true;
    }
    _selectorFlight = null;
    _attachmentEpoch++;
    _probeEpoch++;
    _routePhase = RoutePhase.none;
    _routeTag = null;
    _routeCheckedAt = null;
    _appliedTag = null;
    _routeRecheck?.cancel();
    _routeRecheck = null;
    _readiness = null;
    _selectorTail = Future.value(false);
    unawaited(_speed?.cancel());
    _speed = null;
    _core?.close();
    _core = null;
    traffic.value = Traffic.none;
  }

  void _off() {
    if (!_nativeStopPending) {
      _stopUnconfirmed = false;
      if (linkProblem == NoticeCode.stopUnconfirmed) linkProblem = null;
    }
    _localStartRun = null;
    _patience?.cancel();
    _dropCore();
    _selectorUncertain = false;
    _control = null;
    _runningRevision = null;
    _legacyWithoutCatalogue = false;
    _networkRevision = 0;
    link = LinkState.off;
    reconnecting = false;
    since = null;
    activeMode = null;
    final pending = _pendingForgetEpoch;
    if (pending != null) unawaited(_finishDeniedForget(pending));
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
        unawaited(recheckRoute(explicit: false));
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
    _settings = settings.copyWith(logoutPending: _settings.logoutPending);
    _changed();
    await _store?.save(_settings);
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
        if (canRetryStop && labels['stopUnknown'] != null) 'stopping': labels['stopUnknown']!,
        'retryStop': '$canRetryStop',
        if (awaitingStopAck && labels['stopWaiting'] != null) 'stopping': labels['stopWaiting']!,
        'state': awaitingStopAck ? 'stopping' : link.name, // Native on must still allow disconnect while the route is pending.
        'ready': '${booted && !_quitting}',
        'signedIn': '$signedIn',
        'appearance': _settings.appearance.name,
        'route': phase.name,
        'sessionStart': since?.millisecondsSinceEpoch.toString() ?? '',
        'networkRevision': '$_networkRevision',
        'routeCheckedAt': _routeCheckedAt?.millisecondsSinceEpoch.toString() ?? '',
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
      update = null;
      if (!quiet) _tell(NoticeCode.updateFailed, bad: true);
      _changed();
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
