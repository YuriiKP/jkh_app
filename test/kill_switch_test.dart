import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jkh_app/store.dart';

/// Kill switch по умолчанию выключен: включает пользователь в настройках.
void main() {
  test('по умолчанию выключен', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore().load();
    expect(settings.killSwitch, isFalse);
  });

  test('выключенный пользователем остаётся выключенным', () async {
    SharedPreferences.setMockInitialValues({'killSwitch': false});
    final settings = await SettingsStore().load();
    expect(settings.killSwitch, isFalse);
  });

  test('включённый явно — включён', () async {
    SharedPreferences.setMockInitialValues({'killSwitch': true});
    final settings = await SettingsStore().load();
    expect(settings.killSwitch, isTrue);
  });
}
