/// Расшифровка ошибок ядра Xray в понятную фразу.
///
/// Ничего не скрываем: если ошибка незнакомая, показываем её текст как есть.
library;

/// Пояснение к ошибке старта Xray.
String explainCoreError(String raw) {
  final segments = raw
      .split('>')
      .map((part) => part.trim())
      .where((part) => part.isNotEmpty && part != 'EOF')
      .toList();
  final text = segments.join(' > ');

  final geosite = RegExp(
    r'illegal domain rule: geosite:([A-Za-z0-9!_-]+)',
  ).firstMatch(text);
  if (geosite != null) {
    final code = geosite.group(1)!;
    return 'в правилах подписки есть geosite:$code, '
        'но категории «$code» нет в geosite.dat';
  }
  final geoip = RegExp(
    r'illegal ip rule: geoip:([A-Za-z0-9!_-]+)',
  ).firstMatch(text);
  if (geoip != null) {
    final code = geoip.group(1)!;
    return 'в правилах подписки есть geoip:$code, '
        'но категории «$code» нет в geoip.dat';
  }
  if (text.contains('without TLS')) {
    return 'провайдер выдал VLESS без TLS/шифрования — '
        'Xray такое соединение не разрешает';
  }
  if (text.contains('address already in use')) {
    return 'нужный порт уже занят другой программой';
  }
  if (text.contains('no such host') || text.contains('lookup ')) {
    return 'не удалось разрешить адрес сервера';
  }
  if (text.contains('failed to open geosite.dat') ||
      text.contains('failed to open geoip.dat')) {
    return 'Xray не нашёл файлы гео-баз (geosite.dat/geoip.dat)';
  }
  // Незнакомая ошибка — показываем текст ядра целиком.
  return text.isEmpty ? raw.trim() : text;
}
