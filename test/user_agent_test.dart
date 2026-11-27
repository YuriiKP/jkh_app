import 'package:flutter_test/flutter_test.dart';

import 'package:jkh_app/config.dart';

/// Провайдеры узнают клиента по первому слову UA (разбирают по пробелам) и
/// отдают Xray JSON только для Happ. С разделителем `;` часть панелей отвечает
/// 503 «Subscription temporarily unavailable».
void main() {
  test('user agent: Happ первым словом, дальше наш продукт и устройство', () {
    final parts = userAgent().split(' ');
    expect(parts, hasLength(3));
    expect(parts[0], startsWith('Happ/'));
    expect(parts[1], 'Jkh/$kAppVersion');
    expect(parts[2], isNotEmpty);
  });

  test('в UA нет точки с запятой — панели разбирают его по пробелам', () {
    expect(userAgent(), isNot(contains(';')));
  });
}
