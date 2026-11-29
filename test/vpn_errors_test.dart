import 'package:flutter_test/flutter_test.dart';

import 'package:jkh_app/vpn_errors.dart';

/// Ошибки ядра показываем явно: непонятные — как есть, знакомые — по-русски.
void main() {
  const geositeError =
      'main: failed to load config files: [build/x.json] > infra/conf: '
      'failed to build routing configuration > infra/conf: invalid field rule > '
      'common/geodata: illegal domain rule: geosite:win-spy > '
      'common/geodata: failed to check code WIN-SPY from geosite.dat > EOF';

  test('отсутствующая категория geosite названа по имени', () {
    expect(
      explainCoreError(geositeError),
      'в правилах подписки есть geosite:win-spy, '
      'но категории «win-spy» нет в geosite.dat',
    );
  });

  test('отсутствующая категория geoip названа по имени', () {
    final error =
        'infra/conf: invalid field rule > common/geodata: '
        'illegal ip rule: geoip:direct > EOF';
    expect(
      explainCoreError(error),
      contains('geoip:direct'),
    );
  });

  test('VLESS без TLS объясняется', () {
    const error =
        'infra/conf: vless without TLS or other encryption is prohibited '
        'unless the server address is a private IP or domain';
    expect(explainCoreError(error), contains('без TLS'));
  });

  test('незнакомая ошибка остаётся текстом ядра', () {
    const error = 'infra/conf: something completely new happened';
    expect(explainCoreError(error), error);
  });
}
