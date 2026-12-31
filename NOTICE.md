# StormGate: компоненты и лицензии

Приложение StormGate включает сетевое ядро sing-box и поэтому распространяется на условиях GNU General Public License
версии 3 или более поздней. Полный текст лежит в файле LICENSE. Исходный код каждой выпущенной сборки доступен по адресу,
который указан в приложении: «Профиль», «Лицензии», «Исходный код».

StormGate is distributed under the GNU General Public License, version 3 or later, because it includes the sing-box core.
The source code of every released build is available at the address shown in the app: Profile, Licenses, Source code.

| Компонент | Версия | Лицензия | Где используется |
|---|---|---|---|
| [sing-box](https://github.com/SagerNet/sing-box) | 1.14.12 | GPL-3.0-or-later | сетевое ядро: `libbox.aar` на Android, `core/sing-box.exe` на Windows |
| [Wintun](https://www.wintun.net) | в составе ядра | Prebuilt Binaries License | виртуальный адаптер Windows |
| [Flutter](https://flutter.dev) | 3.50.4 | BSD-3-Clause | интерфейс |
| [flutter_secure_storage](https://pub.dev/packages/flutter_secure_storage) | 11.2.0 | BSD-3-Clause | хранение входа |

sing-box: Copyright (C) 2022 nekohasekai. Ядро входит в сборку без изменений. StormGate не связан с авторами sing-box
и не одобрен ими. Лицензии остальных пакетов показывает само приложение.
