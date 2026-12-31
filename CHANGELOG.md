# Выпуски

Строки `ru` и `en` попадают в `latest.json`: приложение показывает их рядом с кнопкой обновления.
Перед выпуском добавьте сюда раздел с номером из `pubspec.yaml`, без него сборка остановится.

## 1.0.2

- ru: Надёжнее вход и соединение: прежний вход сохраняется, пока не принят новый код, подключение дожидается обновления подписки, замер задержки не зависает. Строже проверяются настройки соединения.
- en: More reliable sign-in and connection: the previous sign-in is kept until the new code is accepted, connecting waits for the subscription to refresh, and latency checks no longer get stuck. Connection settings are checked more strictly.

## 1.0.1

- ru: Усилена проверка обновлений и защита помощника Windows; исправлен холодный старт DNS и остановка службы на Android.
- en: Hardened update host verification and Windows helper config checks; fixed Android cold-start DNS race and service shutdown.

## 1.0.0

- ru: Первый выпуск: вход по коду из Telegram, четыре группы локаций и защищённое соединение на Android и Windows.
- en: First release: sign in with a Telegram code, four location groups and a protected connection on Android and Windows.
