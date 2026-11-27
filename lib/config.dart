/// Общие константы брендинга и адреса.
///
/// Все ссылки и домены собраны здесь, чтобы их было легко заменить
/// на боевые значения без правок по всему коду.
library;

import 'package:flutter/foundation.dart';

const String kBrandName = 'Jkh';
const String kBrandTagline = 'жилищный канал хостинга';

/// Схема диплинков: `jkh://import?url=...` и `jkh://add/...`.
const String kAppScheme = 'jkh';

/// Домен, на котором будет жить сайт и фид обновлений.
///
/// TODO(брендинг): заменить на реальный домен (например `app.jkh.example`
/// — заглушка, которую использует Caddyfile и assetlinks.json).
const String kWebHost = 'app.jkh.example';

/// Версия приложения. Держится вручную в паре с `pubspec.yaml` (`version:`).
/// TODO(релиз): получать через package_info_plus вместо дублирования.
const String kAppVersion = '1.0.0';

/// Версия Xray-core. Появится после интеграции ядра (libXray/xray.exe).
const String kCoreVersion = '—';

/// Happ первым токеном: Pasarguard отдаёт Xray JSON только если UA
/// начинается с `Happ`, иначе возвращает обычный список ссылок.
const String kHappUserAgent = 'Happ/4.8.3';

/// User-Agent подписки: Happ (его узнаёт провайдер), наш продукт, устройство.
String userAgent() =>
    '$kHappUserAgent;Jkh/$kAppVersion;${defaultTargetPlatform.name.toLowerCase()}';

/// Точка фида обновлений (подписанный манифест).
const String kUpdateFeedUrl = 'https://$kWebHost/api/latest.json';
