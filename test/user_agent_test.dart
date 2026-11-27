import 'package:flutter_test/flutter_test.dart';

import 'package:jkh_app/config.dart';

/// Провайдер (Pasarguard) отдаёт Xray JSON только если UA начинается с
/// `Happ`; остальное — обычный список ссылок.
void main() {
  test('user agent: Happ первым, дальше наш продукт и устройство', () {
    final parts = userAgent().split(';');
    expect(parts, hasLength(3));
    expect(parts[0], startsWith('Happ/'));
    expect(parts[1], 'Jkh/$kAppVersion');
    expect(parts[2], isNotEmpty);
  });
}
