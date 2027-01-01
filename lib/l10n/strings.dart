/// Тексты приложения. Каждая строка есть на обоих языках: иначе код не соберётся.
///
/// Стиль тот же, что у сервиса: нейтральный, о скорости, стабильности и защите соединения.
library;

import '../core/auth_api.dart';
import '../core/format.dart';
import '../core/profiles.dart';
import '../state/controller.dart';

class Strings {
  const Strings({
    required this.code,
    required this.newYear,
    required this.loginTitle,
    required this.loginText,
    required this.loginCode,
    required this.loginSubmit,
    required this.loginPaste,
    required this.loginGetCode,
    required this.loginSystems,
    required this.replaceTitle,
    required this.replaceText,
    required this.replaceYes,
    required this.cancel,
    required this.back,
    required this.connect,
    required this.disconnect,
    required this.stateOff,
    required this.stateConnecting,
    required this.stateOn,
    required this.stateStopping,
    required this.hintOff,
    required this.hintConnecting,
    required this.hintOn,
    required this.hintProxy,
    required this.hintSilent,
    required this.download,
    required this.upload,
    required this.locations,
    required this.connection,
    required this.currentLocation,
    required this.access,
    required this.accessTerm,
    required this.allLocations,
    required this.favorites,
    required this.saveLocation,
    required this.unsaveLocation,
    required this.noFavorites,
    required this.noFavoritesNote,
    required this.showAllLocations,
    required this.chooseLocation,
    required this.until,
    required this.unlimited,
    required this.active,
    required this.expired,
    required this.paused,
    required this.devices,
    required this.devicesOf,
    required this.devicesFull,
    required this.noProfiles,
    required this.measure,
    required this.measureLabel,
    required this.measuring,
    required this.measureNote,
    required this.online,
    required this.offline,
    required this.unknown,
    required this.checking,
    required this.milliseconds,
    required this.profile,
    required this.tariff,
    required this.refresh,
    required this.renew,
    required this.support,
    required this.settings,
    required this.autoConnect,
    required this.autoConnectNote,
    required this.lanDirect,
    required this.lanDirectNote,
    required this.mode,
    required this.modeTun,
    required this.modeTunNote,
    required this.modeProxy,
    required this.modeProxyNote,
    required this.launchAtLogin,
    required this.launchAtLoginNote,
    required this.languageTitle,
    required this.updates,
    required this.updateReady,
    required this.exportLog,
    required this.exportLogNote,
    required this.licenses,
    required this.licensesText,
    required this.sourceCode,
    required this.signOut,
    required this.signOutTitle,
    required this.signOutText,
    required this.version,
    required this.open,
    required this.quit,
    required this.channel,
    required this.trayHint,
    required this.login,
    required this.notices,
  });

  final String connection,
      currentLocation,
      access,
      accessTerm,
      allLocations,
      favorites,
      saveLocation,
      unsaveLocation,
      noFavorites,
      noFavoritesNote,
      showAllLocations;
  final String code;
  final String newYear;
  final String loginTitle, loginText, loginCode, loginSubmit, loginPaste, loginGetCode, loginSystems;
  final String replaceTitle, replaceText, replaceYes, cancel, back;
  final String connect, disconnect, stateOff, stateConnecting, stateOn, stateStopping;
  final String hintOff, hintConnecting, hintOn, hintProxy, hintSilent;
  final String download, upload, locations, chooseLocation;
  final String until, unlimited, active, expired, paused, devices, devicesOf, devicesFull, noProfiles;
  final String measure, measureLabel, measuring, measureNote, online, offline, unknown, checking, milliseconds;
  final String profile, tariff, refresh, renew, support, settings;
  final String autoConnect, autoConnectNote, lanDirect, lanDirectNote;
  final String mode, modeTun, modeTunNote, modeProxy, modeProxyNote, launchAtLogin, launchAtLoginNote;
  final String languageTitle, updates, updateReady, exportLog, exportLogNote;
  final String licenses, licensesText, sourceCode, signOut, signOutTitle, signOutText, version, open, quit, channel, trayHint;
  final Map<LoginError, String> login;
  final Map<NoticeCode, String> notices;

  static Strings of(String language) => language == 'ru' ? russian : english;

  static const Strings russian = Strings(
    code: 'ru',
    connection: 'Соединение',
    currentLocation: 'Текущая локация',
    access: 'Подписка',
    accessTerm: 'Доступ',
    allLocations: 'Все локации',
    favorites: 'Избранное',
    saveLocation: 'В избранное',
    unsaveLocation: 'Убрать из избранного',
    noFavorites: 'Здесь будут ваши локации',
    noFavoritesNote: 'Нажмите на закладку рядом с локацией, чтобы быстро найти её в следующий раз.',
    showAllLocations: 'Посмотреть все локации',
    newYear: 'С Новым годом!',
    loginTitle: 'Вход по коду',
    loginText: 'Откройте Telegram-бота, получите код из шести знаков и введите его здесь.',
    loginCode: 'Код входа',
    loginSubmit: 'Войти',
    loginPaste: 'Вставить код',
    loginGetCode: 'Получить код в Telegram-боте',
    loginSystems: 'Приложение для Android и Windows. На iPhone, iPad и Mac подключайтесь через Happ.',
    replaceTitle: 'Войти с новым кодом?',
    replaceText: 'На этом устройстве уже выполнен вход. Текущая подписка будет заменена.',
    replaceYes: 'Войти с новым кодом',
    cancel: 'Отменить',
    back: 'Назад',
    connect: 'Подключить',
    disconnect: 'Отключить',
    stateOff: 'Отключено',
    stateConnecting: 'Подключение…',
    stateOn: 'Подключено',
    stateStopping: 'Отключение…',
    hintOff: 'Трафик не идёт через StormGate',
    hintConnecting: 'Устанавливаем защищённое соединение',
    hintOn: 'Соединение защищено',
    hintProxy: 'Работает системный прокси',
    hintSilent: 'Туннель включён, но ответа нет. Выберите другую локацию.',
    download: 'Загрузка',
    upload: 'Отдача',
    locations: 'Локации',
    chooseLocation: 'Выбрать локацию',
    until: 'до {date}',
    unlimited: 'Без срока',
    active: 'Активна',
    expired: 'Подписка истекла',
    paused: 'Подписка приостановлена',
    devices: 'Устройства',
    devicesOf: '{used} из {limit}',
    devicesFull: 'Все места заняты',
    noProfiles: 'Маршруты ещё не загружены. Обновите подписку.',
    measure: 'Измерить',
    measureLabel: 'Измерить задержку',
    measuring: 'Измеряем…',
    measureNote: 'Без подключения показана задержка до сервера, при включённом соединении — полный путь через него.',
    online: 'Онлайн',
    offline: 'Недоступен',
    unknown: 'Статус неизвестен',
    checking: 'Проверка…',
    milliseconds: '{value} мс',
    profile: 'Профиль',
    tariff: 'Тариф',
    refresh: 'Обновить подписку',
    renew: 'Продлить в Telegram',
    support: 'Поддержка',
    settings: 'Настройки',
    autoConnect: 'Подключаться при запуске',
    autoConnectNote: 'Соединение включится, как только откроется приложение',
    lanDirect: 'Домашняя сеть напрямую',
    lanDirectNote: 'Принтер, телевизор и роутер остаются доступны',
    mode: 'Режим соединения',
    modeTun: 'Весь трафик',
    modeTunNote: 'Все программы. Windows спросит права администратора.',
    modeProxy: 'Прокси',
    modeProxyNote: 'Браузеры и программы с системным прокси. Права не нужны.',
    launchAtLogin: 'Запускать вместе с Windows',
    launchAtLoginNote: 'Приложение откроется в трее',
    languageTitle: 'Язык',
    updates: 'Проверить обновления',
    updateReady: 'Доступна версия {version}',
    exportLog: 'Сохранить журнал',
    exportLogNote: 'Без адресов, ключей и личных данных',
    licenses: 'Лицензии',
    licensesText: 'Сетевое ядро: sing-box, лицензия GPL-3.0-or-later. Приложение распространяется на тех же условиях.',
    sourceCode: 'Исходный код',
    signOut: 'Выйти',
    signOutTitle: 'Выйти из аккаунта?',
    signOutText: 'Соединение завершится, ссылка и профили удалятся с устройства. Для входа понадобится новый код.',
    version: 'Версия {version}',
    open: 'Открыть StormGate',
    quit: 'Выход',
    channel: 'Состояние соединения',
    trayHint: 'StormGate рядом с часами. Закрытие окна не отключает VPN. Откройте меню значка для выхода.',
    login: {
      LoginError.invalidCode: 'Код не подошёл или истёк. Получите новый в боте.',
      LoginError.tooMany: 'Слишком много попыток. Повторите через {minutes} мин.',
      LoginError.missing: 'Подписки пока нет. Оформите её в боте.',
      LoginError.expired: 'Подписка истекла. Продлите её в боте.',
      LoginError.paused: 'Подписка приостановлена. Подробности в боте.',
      LoginError.deviceLimit: 'Все места для устройств заняты. Удалите лишнее устройство в боте.',
      LoginError.network: 'Нет связи с сервером. Проверьте интернет и повторите.',
      LoginError.server: 'Сервер временно не отвечает. Повторите через минуту.',
      LoginError.notConfigured: 'В этой сборке не задан адрес сервиса.',
    },
    notices: {
      NoticeCode.proxyFallback: 'Без прав администратора включён системный прокси',
      NoticeCode.refreshed: 'Подписка обновлена',
      NoticeCode.refreshNetwork: 'Нет связи с сервером. Работают прежние профили.',
      NoticeCode.refreshBusy: 'Сервер просит подождать. Работают прежние профили.',
      NoticeCode.refreshUnreadable: 'Ответ сервера не распознан. Проверьте обновление приложения.',
      NoticeCode.signedOut: 'Ссылка заменена или отозвана. Войдите по новому коду.',
      NoticeCode.noProfiles: 'Профили не загружены. Обновите подписку.',
      NoticeCode.accessExpired: 'Подписка истекла. Продлите её в Telegram.',
      NoticeCode.accessPaused: 'Подписка приостановлена. Подробности в Telegram.',
      NoticeCode.accessDevices: 'Все места заняты. Удалите лишнее устройство в боте.',
      NoticeCode.permission: 'Для соединения нужно разрешение системы',
      NoticeCode.revoked: 'Соединение отключила система или другое приложение',
      NoticeCode.coreMissing: 'Файл сетевого ядра не найден. Переустановите приложение.',
      NoticeCode.coreFailed: 'Не удалось подключиться. Попробуйте ещё раз.',
      NoticeCode.stopUnconfirmed: 'Не удалось подтвердить отключение. Попробуйте ещё раз.',
      NoticeCode.afterReconnect: 'Настройка подействует после переподключения',
      NoticeCode.notSaved: 'Не удалось сохранить данные входа. После перезапуска понадобится новый код.',
      NoticeCode.routeNotSaved: 'Не удалось сохранить выбранную локацию для восстановления соединения.',
      NoticeCode.signOutFailed: 'Не удалось завершить выход. Повторите вход или перезапустите приложение для завершения очистки.',
      NoticeCode.upToDate: 'Установлена последняя версия',
      NoticeCode.updateFailed: 'Не удалось проверить обновления',
      NoticeCode.exportFailed: 'Не удалось сохранить журнал',
      NoticeCode.replaceFailed: 'Войти с новым кодом не удалось. Прежний вход сохранён.',
    },
  );

  static const Strings english = Strings(
    code: 'en',
    connection: 'Connection',
    currentLocation: 'Current location',
    access: 'Subscription',
    accessTerm: 'Access',
    allLocations: 'All locations',
    favorites: 'Favorites',
    saveLocation: 'Save to favorites',
    unsaveLocation: 'Remove from favorites',
    noFavorites: 'Your saved locations go here',
    noFavoritesNote: 'Tap the bookmark beside a location to find it here next time.',
    showAllLocations: 'Browse all locations',
    newYear: 'Happy New Year!',
    loginTitle: 'Sign in with a code',
    loginText: 'Open the Telegram bot, get a six-character code and enter it here.',
    loginCode: 'Sign-in code',
    loginSubmit: 'Sign in',
    loginPaste: 'Paste the code',
    loginGetCode: 'Get a code in the Telegram bot',
    loginSystems: 'The app is for Android and Windows. On iPhone, iPad and Mac, connect with Happ.',
    replaceTitle: 'Sign in with the new code?',
    replaceText: 'You are already signed in on this device. The current subscription will be replaced.',
    replaceYes: 'Use the new code',
    cancel: 'Cancel',
    back: 'Back',
    connect: 'Connect',
    disconnect: 'Disconnect',
    stateOff: 'Disconnected',
    stateConnecting: 'Connecting…',
    stateOn: 'Connected',
    stateStopping: 'Disconnecting…',
    hintOff: 'Traffic is not routed through StormGate',
    hintConnecting: 'Setting up a protected connection',
    hintOn: 'Your connection is protected',
    hintProxy: 'The system proxy is on',
    hintSilent: 'The tunnel is on, but there is no reply. Choose another location.',
    download: 'Download',
    upload: 'Upload',
    locations: 'Locations',
    chooseLocation: 'Choose a location',
    until: 'until {date}',
    unlimited: 'No end date',
    active: 'Active',
    expired: 'The subscription has expired',
    paused: 'The subscription is paused',
    devices: 'Devices',
    devicesOf: '{used} of {limit}',
    devicesFull: 'All device slots are taken',
    noProfiles: 'No routes yet. Refresh the subscription.',
    measure: 'Measure',
    measureLabel: 'Measure latency',
    measuring: 'Measuring…',
    measureNote: 'When disconnected, this is the latency to the server. When connected, it is the full path through it.',
    online: 'Online',
    offline: 'Unavailable',
    unknown: 'Status unknown',
    checking: 'Checking…',
    milliseconds: '{value} ms',
    profile: 'Profile',
    tariff: 'Plan',
    refresh: 'Refresh subscription',
    renew: 'Renew in Telegram',
    support: 'Support',
    settings: 'Settings',
    autoConnect: 'Connect on launch',
    autoConnectNote: 'The connection starts as soon as the app opens',
    lanDirect: 'Home network directly',
    lanDirectNote: 'Your printer, TV and router stay reachable',
    mode: 'Connection mode',
    modeTun: 'All traffic',
    modeTunNote: 'Every program. Windows asks for administrator rights.',
    modeProxy: 'Proxy',
    modeProxyNote: 'Browsers and programs that use the system proxy. No rights needed.',
    launchAtLogin: 'Start with Windows',
    launchAtLoginNote: 'The app opens in the tray',
    languageTitle: 'Language',
    updates: 'Check for updates',
    updateReady: 'Version {version} is available',
    exportLog: 'Save the log',
    exportLogNote: 'No addresses, keys or personal data',
    licenses: 'Licenses',
    licensesText: 'Network core: sing-box, licensed under GPL-3.0-or-later. The app is distributed on the same terms.',
    sourceCode: 'Source code',
    signOut: 'Sign out',
    signOutTitle: 'Sign out?',
    signOutText: 'The connection ends, and the link and profiles are removed from this device. You will need a new code to sign in.',
    version: 'Version {version}',
    open: 'Open StormGate',
    quit: 'Quit',
    channel: 'Connection status',
    trayHint: 'StormGate stays by the clock. Closing the window does not disconnect VPN. Use the icon menu to quit.',
    login: {
      LoginError.invalidCode: 'The code is wrong or has expired. Get a new one in the bot.',
      LoginError.tooMany: 'Too many attempts. Try again in {minutes} min.',
      LoginError.missing: 'There is no subscription yet. Get one in the bot.',
      LoginError.expired: 'The subscription has expired. Renew it in the bot.',
      LoginError.paused: 'The subscription is paused. See the bot for details.',
      LoginError.deviceLimit: 'All device slots are taken. Remove a device in the bot.',
      LoginError.network: 'No connection to the server. Check the internet and try again.',
      LoginError.server: 'The server is temporarily unavailable. Try again in a minute.',
      LoginError.notConfigured: 'This build has no service address.',
    },
    notices: {
      NoticeCode.proxyFallback: 'No administrator rights, so the system proxy is used',
      NoticeCode.refreshed: 'The subscription is up to date',
      NoticeCode.refreshNetwork: 'No connection to the server. The previous profiles still work.',
      NoticeCode.refreshBusy: 'The server asks to wait. The previous profiles still work.',
      NoticeCode.refreshUnreadable: 'The server reply was not recognised. Check for an app update.',
      NoticeCode.signedOut: 'The link was replaced or revoked. Sign in with a new code.',
      NoticeCode.noProfiles: 'No profiles loaded. Refresh the subscription.',
      NoticeCode.accessExpired: 'The subscription has expired. Renew it in Telegram.',
      NoticeCode.accessPaused: 'The subscription is paused. See Telegram for details.',
      NoticeCode.accessDevices: 'All slots are taken. Remove a device in the bot.',
      NoticeCode.permission: 'The connection needs permission from the system',
      NoticeCode.revoked: 'The system or another app turned the connection off',
      NoticeCode.coreMissing: 'The network core file is missing. Reinstall the app.',
      NoticeCode.coreFailed: 'Could not connect. Please try again.',
      NoticeCode.stopUnconfirmed: 'Disconnect was not confirmed. Please try again.',
      NoticeCode.afterReconnect: 'The setting applies after you reconnect',
      NoticeCode.notSaved: 'Could not save the sign-in data. You will need a new code after a restart.',
      NoticeCode.routeNotSaved: 'Could not save the selected route for connection recovery.',
      NoticeCode.signOutFailed: 'Could not complete sign-out. Retry sign-in or restart to finish cleanup.',
      NoticeCode.upToDate: 'You have the latest version',
      NoticeCode.updateFailed: 'Could not check for updates',
      NoticeCode.exportFailed: 'Could not save the log',
      NoticeCode.replaceFailed: 'Could not sign in with the new code. The previous sign-in is kept.',
    },
  );
}

/// Короткие подписи экранов парами. Имена, которые прислала подписка, остаются как есть.
extension ScreenCopy on Strings {
  String say(String ru, String en) => code == 'ru' ? ru : en;

  /// Перевод есть только у восьми штатных имён сервиса. Чужие имена и метки выбора не меняются никогда.
  String routeName(ServerProfile profile) {
    final title = code == 'ru' ? profile.title : const {
          '🇪🇺 ⚡ Автовыбор ∞': 'Automatic ∞',
          '🇷🇺 Россия · Автовыбор ∞': 'Russia · Automatic ∞',
          '🇸🇪 Швеция · Основной ∞': 'Sweden · Primary ∞',
          '🇸🇪 Швеция · Резерв ∞': 'Sweden · Reserve ∞',
          '🇫🇮 Финляндия · Основной ∞': 'Finland · Primary ∞',
          '🇫🇮 Финляндия · Резерв ∞': 'Finland · Reserve ∞',
          '🇷🇺 Россия · Финляндия ∞': 'Russia · Finland ∞',
          '🇷🇺 Россия · Швеция ∞': 'Russia · Sweden ∞',
        }[profile.tag] ??
        profile.title;
    // Only the presentation joins the symbol. The engine still selects by the original tag.
    return title.replaceFirst(RegExp(r' ∞$'), '\u00a0∞');
  }

  String groupName(LocationGroup group) => code == 'ru'
      ? group.title
      : switch (group) {
          LocationGroup.auto => 'Auto',
          LocationGroup.russia => 'Russia',
          LocationGroup.sweden => 'Sweden',
          LocationGroup.finland => 'Finland',
        };

  /// `1 маршрут`, `2 маршрута`, `5 маршрутов`.
  String routes(int count) => code == 'ru'
      ? '$count ${plural(count, 'маршрут', 'маршрута', 'маршрутов')}'
      : count == 1
      ? '1 route'
      : '$count routes';

  /// Слово под крупным числом дней.
  String daysLeft(int days) => code == 'ru'
      ? '${plural(days, 'день', 'дня', 'дней')} ${plural(days, 'остался', 'осталось', 'осталось')}'
      : days == 1
      ? 'day left'
      : 'days left';

  // Состояния соединения.
  String get reconnect => say('Восстанавливаем', 'Reconnecting');
  String get hintReconnect => say('Соединение прервалось, пробуем снова', 'The connection dropped, trying again');
  String get error => say('Не удалось подключиться', 'Could not connect');
  String get interrupted => say('Соединение прервано', 'Connection ended');
  String get finishing => say('Завершаем…', 'Finishing…');
  String get stopWaiting => say('Ждём подтверждения системы', 'Waiting for the system to finish');
  String get stopUnknown => say('Нет ответа', 'No response');
  String get retry => say('Повторить', 'Try again');

  /// Что случилось и что делать. Общую причину дополняет совет: название сбоя уже стоит заголовком.
  String problemNote(NoticeCode code) => code == NoticeCode.coreFailed
      ? say('Проверьте интернет или выберите другую локацию', 'Check the internet or choose another location')
      : notices[code] ?? '';
  String get appearanceTitle => say('Оформление', 'Appearance');
  String get appearanceSystem => say('Система', 'System');
  String get appearanceDay => say('Светлое', 'Light');
  String get appearanceNight => say('Тёмное', 'Dark');
  String get copyReport => say('Скопировать отчёт', 'Copy report');
  String get reportCopied => say('Отчёт скопирован', 'Report copied');
  String get reportCopyFailed => say('Не удалось скопировать. Можно сохранить файл.', 'Could not copy. You can save the report instead.');
  String get refreshAccessNote => say('Обновите подписку, чтобы проверить статус доступа', 'Refresh the subscription to check your access');
  String get nextMonth => say('Ближайшие 30 дней', 'The next 30 days');
  String coveredDays(int days) =>
      say('Доступ действует ${days.clamp(0, 30)} из ближайших 30 дней', 'Access covers ${days.clamp(0, 30)} of the next 30 days');
  String get routeChecking => say('Проверяем маршрут', 'Checking route');
  String get proxyRouteCheckingNote => say('Прокси запущен. Ждём ответа от локации', 'Proxy started. Waiting for the location to reply');
  String get proxyRouteUnverifiedNote =>
      say('Прокси запущен, но маршрут не подтверждён', 'The proxy is running, but its route is not verified');
  String get proxyRouteSilentNote => say(
    'Прокси запущен, но ответа нет. Выберите другую локацию.',
    'The proxy is running, but there is no reply. Choose another location.',
  );
  String get routeCheckingNote => say('Туннель запущен. Ждём ответа от локации', 'Tunnel started. Waiting for the location to reply');
  String get routeUnverified => say('Маршрут не проверен', 'Route not verified');
  String get routeUnverifiedNote =>
      say('Туннель запущен, но подтвердить маршрут не удалось', 'The tunnel is running, but the route could not be verified');
  String get retryRoute => say('Проверить маршрут', 'Check route');
  String get botNotSet => say(
    'Ссылка на бота не задана в этой сборке. Если код уже есть, введите его выше.',
    'This build has no bot link. If you already have a code, enter it above.',
  );
  String get stateSilent => say('Маршрут не отвечает', 'Route not responding');
  String get sessionDetails => say('Подробности сеанса', 'Session details');

  // Доступ закончился: что сделать, чтобы он вернулся.
  String get expiredNote => say('Продлите её в Telegram и обновите здесь', 'Renew it in Telegram, then refresh here');
  String get pausedNote => say('Подробности и возобновление в Telegram', 'See Telegram for details and to resume');
  String get devicesFullNote => say('Освободите место в списке устройств', 'Free a slot in the list of devices');
  String get manageDevices => say('Устройства в Telegram', 'Devices in Telegram');

  // Маршруты.
  String get all => say('Все', 'All');
  String get recent => say('Недавние', 'Recent');
  String get automaticNote => say(
    'Приложение само выбирает маршрут из вашей подписки и держит лучший.',
    'The app picks a route from your subscription and keeps the best one.',
  );
  String get searchRoutes => say('Найти страну или маршрут', 'Find a country or route');
  String get clearSearch => say('Очистить поиск', 'Clear search');
  String get noRecent => say('Здесь появятся выбранные маршруты', 'Routes you choose will appear here');
  String get noResults => say('Ничего не найдено', 'No routes found');
  String get sort => say('Порядок маршрутов', 'Route order');
  String get sortDelay => say('Сначала быстрые', 'Fastest first');
  String get sortDefault => say('В порядке подписки', 'Subscription order');
  String get noData => say('Нет данных', 'No data');
  String get pin => say('Закрепить на главной', 'Pin to home');
  String get unpin => say('Открепить', 'Unpin');
  String get pinned => say('Закреплённый маршрут', 'Pinned route');
  String get connectLast => say('Подключить последний маршрут', 'Connect to last route');
  String get alternativeNote => say('Отвечает сейчас', 'Responding now');

  // Диагностика.
  String get diagnosticTitle => say('Диагностика', 'Diagnostics');
  String get diagnosticNote => say(
    'Предпросмотр отчёта. Ссылки, адреса, названия профилей, сообщения ядра и идентификаторы не включены.',
    'Report preview. Links, addresses, profile names, engine logs and identifiers are excluded.',
  );
  String get saveReport => say('Сохранить отчёт', 'Save report');
}
