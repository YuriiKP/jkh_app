import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jkh_app/store.dart';

/// HWID должен быть в привычном панелям формате UUID v4: часть провайдеров
/// проверяет формат и иначе отдаёт заглушку «HWID не найден».
void main() {
  final uuidV4 = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  test('HWID — UUID v4', () async {
    SharedPreferences.setMockInitialValues({});
    final id = await SettingsStore().providerId('https://a.example');

    expect(id, matches(uuidV4));
  });

  test('HWID стабилен на установку и свой для каждого провайдера', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();

    final first = await store.providerId('https://a.example');
    final same = await store.providerId('https://a.example');
    final other = await store.providerId('https://b.example');

    expect(same, first, reason: 'повторный запрос — тот же HWID');
    expect(other, isNot(first), reason: 'разные провайдеры не коррелируют');
    expect(other, matches(uuidV4));
  });

  test('уже известный провайдер сохраняет прежний hex-HWID', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();

    await store.keepLegacyHwid('https://old.example');
    final migrated = await store.providerId('https://old.example');

    expect(
      migrated,
      matches(RegExp(r'^[0-9a-f]{64}$')),
      reason: 'обновление не должно менять устройство у провайдера',
    );
    // Повторный вызов не перезаписывает сохранённое значение.
    await store.keepLegacyHwid('https://old.example');
    expect(await store.providerId('https://old.example'), migrated);
    // Новый провайдер рядом получает уже UUID.
    expect(await store.providerId('https://new.example'), matches(uuidV4));
  });
}
