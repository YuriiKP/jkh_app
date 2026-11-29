import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:jkh_app/windows_firewall.dart';

/// Kill switch на Windows: правила брандмауэра ставятся на время обрыва.
void main() {
  final scripts = <String>[];
  var output = 'blocked';

  Future<ProcessResult> fake(String script) async {
    scripts.add(script);
    return ProcessResult(1, 0, output, '');
  }

  setUp(() {
    scripts.clear();
    output = 'blocked';
  });

  test('block() создаёт правило на исходящий трафик', () async {
    final firewall = WindowsFirewall(runner: fake);
    expect(await firewall.block(), isTrue);
    expect(scripts, hasLength(1));
    final script = scripts.single;
    expect(script, contains('New-NetFirewallRule'));
    expect(script, contains("-Direction Outbound"));
    expect(script, contains("-Action Block"));
    expect(script, contains(WindowsFirewall.ruleName));
  });

  test('block() возвращает false, если правило не создалось', () async {
    output = 'failed';
    final firewall = WindowsFirewall(runner: fake);
    expect(await firewall.block(), isFalse);
  });

  test('clear() удаляет правило', () async {
    final firewall = WindowsFirewall(runner: fake);
    await firewall.clear();
    expect(scripts.single, contains('Remove-NetFirewallRule'));
    expect(scripts.single, contains(WindowsFirewall.ruleName));
  });

  test('isBlocked() читает количество правил', () async {
    final firewall = WindowsFirewall(runner: fake);
    output = '2';
    expect(await firewall.isBlocked(), isTrue);
    output = '0';
    expect(await firewall.isBlocked(), isFalse);
    output = '';
    expect(await firewall.isBlocked(), isFalse);
  });
}
