/// Всё, что меняется от сборки к сборке. Адресов и имени бота в коде нет: их передаёт сборка через `--dart-define`.
library;

/// Новогодний слой: шапка Метели, снег и поздравление. После праздников замените здесь `true` на `false`
/// или задайте переменную репозитория `SEASON_WINTER=false`.
const bool seasonWinter = bool.fromEnvironment('SEASON_WINTER', defaultValue: true);

const String appVersion = String.fromEnvironment('APP_VERSION', defaultValue: '1.0.0');

/// `https://домен` выдачи подписок, без пути. По нему приложение обменивает код на подписку.
const String apiBase = String.fromEnvironment('API_BASE');

/// Имя бота без `@`. Нужно до входа, когда ссылок от сервера ещё нет.
const String botUsername = String.fromEnvironment('BOT_USERNAME');

/// Адрес `latest.json`. Пусто: проверка обновлений выключена.
const String updateManifest = String.fromEnvironment('UPDATE_MANIFEST');

/// Где получить исходный код этой сборки. Лицензия ядра требует сообщать об этом каждому, кто получил приложение.
const String sourceUrl = String.fromEnvironment('SOURCE_URL');

/// Код в боте выдаётся по этой ссылке: бот сразу открывает экран приложения.
String botLoginLink(String username) => username.isEmpty ? '' : 'https://t.me/$username?start=app_login';
