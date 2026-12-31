# StormGate ⚡ для Android и Windows

<img src="docs/icon.png" width="96" alt="Знак StormGate">

Собственный клиент сервиса StormGate. Вход по одноразовому коду из Telegram-бота, четыре группы локаций, соединение
в один тап. Работает только на Android 7.0 и новее и на Windows 10 (1809) и 11, 64 бита. На iPhone, iPad и Mac клиенты
подключаются через Happ.

Внутри открытое сетевое ядро [sing-box](https://github.com/SagerNet/sing-box) 1.14.12 без изменений. Интерфейс написан
на Flutter 3.50.4.

## Что где лежит

| Путь | Содержание |
|---|---|
| `lib/core/` | подписка, вход по коду, конфигурация ядра, скорость и задержка, журнал, обновления; без Flutter |
| `lib/platform/` | мосты к Android и Windows за общим интерфейсом `VpnEngine` |
| `lib/state/controller.dart` | состояние приложения и все действия |
| `lib/ui/` | четыре экрана и собственный набор деталей интерфейса |
| `android/` | служба VPN на Kotlin |
| `windows/runner/` | окно, трей, автозапуск, ссылки `stormgate://` |
| `windows/core_host/` | помощник, который держит ядро и системный прокси |
| `windows/installer/` | установщик Inno Setup |
| `tool/` | сборка ядра, подготовка выпуска, проверки |
| `test/` | тесты; ответы сервера в `test/fixtures` сняты с настоящего кода выдачи на учебных узлах |

Устройство приложения описано в [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), выпуск и список того, что нужно
от владельца, в [docs/RELEASE.md](docs/RELEASE.md).

## Сборка на своём компьютере

Обычно собирать у себя не нужно: это делает GitHub Actions. Для разработки понадобится Flutter 3.50.4. Для Windows ещё
Visual Studio 2022 с компонентами «Разработка классических приложений на C++» и ATL, для Android ещё Android SDK, JDK 17
и собранное ядро.

```powershell
flutter pub get
```

```powershell
flutter test
```

```powershell
powershell -ExecutionPolicy RemoteSigned -File tool\fetch_core.ps1
```

```powershell
flutter run -d windows --dart-define=API_BASE=https://sub.example.com --dart-define=BOT_USERNAME=example_bot
```

Для Android ядро собирает `tool/build_libbox.sh` в Linux, macOS или WSL. Готовый `libbox.aar` можно взять и из сборки
GitHub Actions: он лежит в её файлах под именем `libbox`.

## Новогодний слой

Шапка Метели, снег и поздравление включены одним флагом `SEASON_WINTER`. После праздников задайте переменную репозитория
`SEASON_WINTER=false` или замените `true` на `false` в `lib/config.dart`. Больше ничего менять не нужно.

## Правила

- Адреса сервиса и имя бота в коде не хранятся, их передаёт сборка.
- Ключи подписи живут только в секретах GitHub Actions. Файлы ключей и `key.properties` исключены в `.gitignore`.
- Тексты нейтральные: о скорости, стабильности и защите соединения. Порядок групп и имена профилей задаёт сервис.
- Лицензия GPL-3.0-or-later, см. [LICENSE](LICENSE) и [NOTICE.md](NOTICE.md).
