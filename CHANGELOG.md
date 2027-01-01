# Выпуски

Строки `ru` и `en` попадают в `latest.json`: приложение показывает их рядом с кнопкой обновления.
Перед выпуском добавьте сюда раздел с номером из `pubspec.yaml`, без него сборка остановится.

## 1.1.0

- ru: Новый интерфейс «Просвет»: светлая, тёмная или системная тема; локации, избранное, поиск и читаемые показатели. При запуске показаны реальные стадии подготовки, при ошибке доступен повтор. Подключение подтверждается ответом выбранного маршрута. В Windows закрытие окна сохраняет доступ через трей, явный выход сначала отключает VPN; Android отделяет экран от службы и сохраняет системное действие остановки. В профиле доступны управление устройствами и копирование обезличенной диагностики. Усилена проверка происхождения обновлений.
- en: New Prosvet interface with system, light or dark appearance, location search, favorites and readable metrics. Startup reflects actual preparation and offers retry on failure. A connection is confirmed only after the selected route answers. On Windows, closing the window keeps access through the tray and Quit requests disconnection first; Android separates its screen from its foreground service with a system Stop action. Device management and copying the redacted diagnostics are available in the profile. Update origin verification is stricter.

## 1.0.2

- ru: Надёжнее вход и соединение: прежний вход сохраняется, пока не принят новый код, подключение дожидается обновления подписки, замер задержки не зависает. Строже проверяются настройки соединения.
- en: More reliable sign-in and connection: the previous sign-in is kept until the new code is accepted, connecting waits for the subscription to refresh, and latency checks no longer get stuck. Connection settings are checked more strictly.

## 1.0.1

- ru: Усилена проверка обновлений и защита помощника Windows; исправлен холодный старт DNS и остановка службы на Android.
- en: Hardened update host verification and Windows helper config checks; fixed Android cold-start DNS race and service shutdown.

## 1.0.0

- ru: Первый выпуск: вход по коду из Telegram, четыре группы локаций и защищённое соединение на Android и Windows.
- en: First release: sign in with a Telegram code, four location groups and a protected connection on Android and Windows.
