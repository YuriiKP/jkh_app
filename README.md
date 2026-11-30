# Jkh

**English:** [README.en.md](README.en.md)

**Jkh — жилищный канал хостинга.** VPN-клиент на Xray-core для Android и Windows.

## Что уже есть

- «Старая бумага»: лист пергамента с рваными краями и тенью лежит на дереве, сургучная печать вместо логотипа, печатный PT Serif для интерфейса и рукописный Marck Script для подписи, бумажные карточки-«наклейки». Палитра взята из `subscription/index.html` и разогрета под папирус; светлая и тёмная темы.
- Главный экран: состояние VPN, скорость ↓/↑, выбранный сервер (флаг + имя), кнопка «Подключиться», под ней «Автовыбор» (самый быстрый сервер из всех подписок), а ниже — серверы, разложенные по блокам провайдеров. У каждой подписки своя шапка (название из `Profile-Title`, объявление провайдера или ошибка, полоска израсходованного трафика из `Subscription-Userinfo`), свои кнопки пинга и обновления, свой поиск по общему полю и сворачивание. Внутри блока — всё, что отдала подписка, строкой на запись, без склейки и без отдельной категории служебных (включая заглушки провайдера `❗️ …` и `0.0.0.0`). Под именем сервера мелким шрифтом подписан протокол, транспорт и защита (`VLESS · TCP · REALITY`, `Hysteria2`, `Балансер`).
- Последний выбранный сервер и то, какие блоки провайдеров свёрнуты, сохраняются в настройках и восстанавливаются при следующем запуске.
- Подписки в формате **Xray JSON**: одна строка на профиль, как его прислал провайдер; профили с маршрутизацией (`rules`, `dns`, `balancers`) подключаются своим балансером («Автовыбор», «Торрент»). `sniffing` переносится на TUN, чтобы доменные правила (RU → direct) работали.
- User-Agent подписки — `Happ/3.0;Jkh/<версия>;<платформа>`: Pasarguard отдаёт Xray JSON только если строка начинается с `Happ`, иначе возвращает обычный список ссылок.
- Импорт: URL подписки (`https://…`), файл `.json`/`.txt`, буфер обмена, ручной ввод, диплинк `jkh://import?url=…`, `jkh://add/<ссылка>`, `jkh://import/<ссылка>` (принимаются и чужие схемы: `happ://`, `incy://`, `v2raytun://`).
- Просмотр JSON-конфига каждого сервера — кнопка `>` справа от сервера; оттуда же «Копировать ссылку»: сервер выгружается обратно в URI (`vless://`, `trojan://`, `hysteria2://`, `vmess://`, `ss://`), чтобы перенести его в другое приложение. У профилей-балансеров («Автовыбор», «Торрент») одной ссылки нет — кнопка скрыта.
- Настройки: группировка, тема, интервал обновления, маршрутизация отдельных приложений, провайдеры, проверка обновлений.
- Статический сайт для скачивания + подписанный фид обновлений.

## Структура

| Каталог | Назначение |
| --- | --- |
| `lib/` | Приложение: UI, парсер подписок, генерация конфига Xray, VPN-контракт. |
| `lib/app_theme.dart` | Палитра и тема «папирус»; `lib/paper.dart` — лист с рваными краями, сургучная печать, орнаменты. |
| `assets/fonts/` | Шрифты PT Serif (OFL; печатный серифный для интерфейса), Marck Script (OFL; подпись), JetBrains Mono. |
| `assets/textures/` | Текстуры пергамента и дерева (генерируются `tool/gen_textures.py`). |
| `assets/flags/` | Флаги стран (flag-icons, MIT). |
| `assets/update-public.pem` | Публичный ключ подписи манифеста (вшит в клиент). |
| `android/` | Android-клиент: `MainActivity` + `JkhVpnService` (VpnService + libXray). |
| `windows/runner/` | Windows-раннер, `Runner.rc`, манифест admin, бандлинг `xray/`. |
| `installer/` | Inno Setup скрипт установщика. |
| `scripts/` | Два входных скрипта: `build-windows-release.ps1`, `build-android-release.ps1`. Сервисные — в `scripts/lib/`: `fetch-core.ps1`, `release-feed.py`. |
| `website/`, `deploy/` | Страница загрузки и конфигурация хостинга (Caddy + systemd). |
| `secrets/` (вне git) | Приватные ключи: `update-private.pem`, keystore APK. |

## Подготовка

```powershell
flutter pub get
powershell -ExecutionPolicy Bypass -File scripts/lib/fetch-core.ps1 all  # ядро Xray
```

`fetch-core.ps1` скачивает `vendor/android/libXray.aar` + geodata для Android и
`vendor/windows/xray.exe` + `wintun.dll` + geodata для Windows. Эти файлы вне git —
без них нативная сборка не пройдёт.

## Дизайн и предпросмотр

Оформление — «письмо на старом пергаменте»: деревянный фон, рваный бумажный лист,
сургучная печать вместо логотипа, сепия и сургуч вместо чистого чёрного и алого.

```powershell
python tool/gen_textures.py      # перегенерировать assets/textures/{parchment,wood}.webp
flutter test tool/preview/design_preview_test.dart --plain-name light   # build/previews/home-light.png
flutter test tool/preview/design_preview_test.dart --plain-name dark    # build/previews/home-dark.png
```

Предпросмотр рендерит настоящий `HomeScreen` в тестовом движке (шрифты и текстуры
загружаются из проекта) и сохраняет PNG. Тест завершается через `exit(0)`: на Windows
в `flutter_test` остаются незавершённые IO-задачи запуска `xray.exe`, из-за которых
обычный teardown зависает. Для сравнения тем удобно открыть оба PNG рядом.

## Сборка для Android

### Debug (для разработки)

```powershell
flutter build apk --debug
```

Готовый APK: **`build/app/outputs/flutter-apk/app-debug.apk`**
(подписан debug-ключом, только для тестов; `flutter run` ставит его автоматически).

### Release

Требуется настроенная подпись в `android/key.properties` (см. ниже).

```powershell
powershell -ExecutionPolicy Bypass -File scripts/build-android-release.ps1
```

Скрипт: проверяет `android/key.properties` (без него падает с подсказкой) → при
необходимости качает `libXray.aar` → `flutter build apk --release` → кладёт
**`dist/Jkh-<версия>-Android.apk`** (имя, которое ждёт `scripts/lib/release-feed.py`).
Флаг `-Clean` — сначала `flutter clean`.

Ручная сборка без скрипта: `flutter build apk --release`, готовый APK —
`build/app/outputs/flutter-apk/app-release.apk`.

APK собирается только под **arm64-v8a** (x86_64/armeabi-v7a исключены ради размера),
нативные `.so` лежат в APK несжатыми (`useLegacyPackaging = false`) — APK от этого
больше, зато при установке они не распаковываются в `/data/app` и занятое место на
устройстве примерно равно размеру APK. `geoip.dat`/`geosite.dat` упакованы в
`assets/` для маршрутизации.

### Настройка подписи APK (один раз)

1. Keystore:
   ```powershell
   keytool -genkeypair -v -keystore secrets/jkh-release.jks -alias jkh `
     -keyalg RSA -keysize 4096 -validity 10000
   ```
2. `android/key.properties` (вне git):
   ```properties
   storeFile=../../secrets/jkh-release.jks
   storePassword=…
   keyAlias=jkh
   keyPassword=…
   ```
3. Проверка:
   ```powershell
   apksigner verify --print-certs build/app/outputs/flutter-apk/app-release.apk
   ```
4. Отпечаток сертификата (SHA-256) впишите в `website/.well-known/assetlinks.json`
   (вместо `REPLACE_WITH_APK_SIGNING_CERT_SHA256`), чтобы работали ссылки
   `https://app.jkh.example/import?…`.

## Сборка для Windows

Закрытие окна крестиком сворачивает приложение в трей (`Shell_NotifyIcon` в
`windows/runner/flutter_window.cpp`): VPN продолжает работать. Вернуть окно —
клик по иконке в трее, выйти совсем — правый клик → «Выход».

### Debug (для разработки)

```powershell
flutter build windows --debug
```

Готовое приложение: **`build/windows/x64/runner/Debug/jkh_app.exe`**
(рядом — `data/` и `xray/`, запускать из этой папки). Или `flutter run -d windows`.

### Release

```powershell
flutter build windows --release
```

Готовое приложение: **`build/windows/x64/runner/Release/jkh_app.exe`**
(рядом `flutter_windows.dll`, `data/`, `xray/` — раздаётся вся папка `Release/`).

Приложение собрано с `requireAdministrator` (нужно для TUN/Wintun) — при запуске
Windows запросит подтверждение администратора.

### Установщик `.exe` (Inno Setup)

1. Установить **Inno Setup 7** (или 6) — https://jrsoftware.org/isdl.php.
2. Собрать релиз целиком:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/build-windows-release.ps1
```

Скрипт выполнит: `fetch-core` (если нет ядра) → `flutter build windows --release` →
Inno Setup → скопирует установщик в `dist/Jkh-<версия>-Windows-x64.exe` (имя, которое
ждёт `scripts/lib/release-feed.py`). Флаги: `-Clean` (сначала `flutter clean`),
`-SkipInstaller` (только `Release/`, без установщика), `-Iscc <путь к ISCC.exe>`
(или переменная `JKH_ISCC`), если установщик Inno Setup стоит нестандартно.

`ISCC.exe` ищется сам: сначала в реестре (`InstallLocation` любой версии Inno Setup —
6, 7, …), потом в стандартных папках `Program Files`/`Program Files (x86)`/
`%LOCALAPPDATA%\Programs`. Версия не важна: `installer/jkh.iss` собирается и в 7.1.1.

Результат: **`installer/Output/Jkh-<версия>-Setup.exe`** и копия для фида в `dist/`.
Если Inno Setup не найден — скрипт не падает, предупреждает и оставляет `Release/`.

Подпись кода (Authenticode) не настраивается: для обновлений она не нужна — клиент
проверяет подпись манифеста RSA-ключом и SHA-256 скачанного файла. SmartScreen без
платного сертификата всё равно предупреждает, так что это отложено.

Скрипт установщика — `installer/jkh.iss`: копирует `Release/` в `Program Files\Jkh`,
создаёт ярлыки, регистрирует протокол `jkh://`, ставит деинсталлятор, требует админа.

## Сайт и раздача файлов

Caddy отдаёт статику из двух каталогов на сервере:

```
/srv/jkh-app/web/        ← website/*, latest.json, latest.apk, latest.exe, .well-known/
/srv/jkh-app/releases/   ← Jkh-<версия>-Android.apk, Jkh-<версия>-Windows-x64.exe
```

Деплой вручную (rsync/scp), порядок важен: сначала установщики, потом
`latest.apk`/`latest.exe`, последним — `latest.json`. Подробности в
`deploy/Caddyfile` и `deploy/jkh-app.service`.

## Публикация обновления

1. Собрать оба установщика: `scripts/build-windows-release.ps1` и
   `scripts/build-android-release.ps1` — они сами кладут файлы с нужными именами в `dist/`.
2. `python scripts/lib/release-feed.py --key secrets/update-private.pem --version 1.0.1 --android-code 2 --dist dist --output dist/latest.json`
   (требуется `pip install cryptography`).
3. Выложить файлы и `latest.json` (порядок выше).

Клиент проверяет подпись `payload` и SHA-256 установщика.

## Иконки и изображения для замены

Сейчас используются заглушки; замените на фирменные:

| Где | Что заменить |
| --- | --- |
| `website/mark.svg` | Логотип сайта (сейчас простая буква «J» в рамке). |
| `android/app/src/main/res/mipmap-{mdpi,hdpi,xhdpi,xxhdpi,xxxhdpi}/ic_launcher.png` | Иконка Android-лаунчера (5 размеров). |
| `windows/runner/resources/app_icon.ico` | Иконка Windows-приложения. |
| `ios/Runner/Assets.xcassets/AppIcon.appiconset/*` | Иконка iOS. |
| `macos/Runner/Assets.xcassets/AppIcon.appiconset/*` | Иконка macOS (если нужна). |
| `web/favicon.png`, `web/icons/Icon-*.png` | Иконки веб-сборки Flutter (опционально). |
| `lib/home_screen.dart` → `_BrandMark` | Внутриигровой логотип (сейчас буква «J»). |

Флаги стран берутся из `assets/flags/*.webp` (набор flag-icons, скопирован из
примера; лицензия в `assets/flags/LICENSE-flag-icons.txt`).

## Что требует внешних артефактов

- **Бинари Xray** скачиваются `scripts/lib/fetch-core.ps1` (libXray.aar для Android,
  xray.exe + wintun.dll + geodata для Windows). Они вне git — без них нативная
  сборка не пройдёт.
- **Windows**: приложение собрано с `requireAdministrator` (манифест) — при запуске
  один запрос UAC, дальше туннель работает без повторных подтверждений.

Реализовано: генерация конфигурации Xray ([lib/vpn_config.dart](lib/vpn_config.dart)),
нативная VPN-служба ([JkhVpnService.kt](android/app/src/main/kotlin/ru/jkh/vpn/JkhVpnService.kt)
+ libXray), запуск Xray на Windows ([lib/windows_tunnel.dart](lib/windows_tunnel.dart)),
проверка подписи манифеста (RSA-SHA256, [lib/update_service.dart](lib/update_service.dart)),
диплинки `jkh://import`, `jkh://routing/onadd/<base64>` (профиль маршрутизации с геофайлами провайдера) и `jkh://routing/off`, загрузка/установка обновлений, метрики скорости. На Android служба VPN показывается постоянным уведомлением в
шторке: имя сервера, скорость ↓/↑ и кнопка «Отключить». Сборки Android и Windows
проверены (`flutter build`).

## Брендинг

Все адреса и имена собраны в `lib/config.dart` (`kWebHost`, `kAppScheme`,
`kBrandName`). Домен `app.jkh.example` — заглушка; замените на реальный
(в `config.dart`, `deploy/Caddyfile`, `website/` и AndroidManifest).
