import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jkh_app/home_screen.dart';
import 'package:jkh_app/main.dart';
import 'package:jkh_app/parser.dart';
import 'package:jkh_app/store.dart';

/// Состояние интерфейса (последний выбранный сервер, свёрнутые провайдеры)
/// должно переживать перезапуск приложения.
void main() {
  const first = '''
vless://11111111-1111-1111-1111-111111111111@a1.example.com:443?security=tls&type=tcp#🇩🇪 Первый А
vless://22222222-2222-2222-2222-222222222222@a2.example.com:443?security=tls&type=tcp#🇳🇱 Первый Б
''';
  const second = '''
vless://33333333-3333-3333-3333-333333333333@b1.example.com:443?security=tls&type=tcp#🇸🇪 Второй А
''';

  setUp(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in [
      'com.llfbandit.app_links/messages',
      'com.llfbandit.app_links/events',
    ]) {
      messenger.setMockMethodCallHandler(
        MethodChannel(name),
        (call) async => null,
      );
    }
  });

  test('настройки сохраняют выбор и свёрнутые блоки', () async {
    SharedPreferences.setMockInitialValues({});
    final store = SettingsStore();
    final saved = (await store.load()).copyWith(
      selectedServerKey: 'key-42',
      collapsedProviders: const ['https://provider.example/sub/1'],
    );
    await store.save(saved);

    final restored = await store.load();
    expect(restored.selectedServerKey, 'key-42');
    expect(restored.collapsedProviders, ['https://provider.example/sub/1']);

    // Правка других настроек не затирает сохранённое состояние списка.
    final changed = restored.copyWith(grouped: true);
    expect(changed.selectedServerKey, 'key-42');
    expect(changed.collapsedProviders, ['https://provider.example/sub/1']);
  });

  test('выбор из настроек перекрывает «первую строку» списка', () {
    final servers = parseSubscription(first);
    // Второй сервер сохранён — после запуска выбран именно он.
    final picked = nextSelection(
      servers,
      null,
      connected: false,
      savedKey: servers[1].key,
    );
    expect(picked?.key, servers[1].key);

    // Сохранённого сервера больше нет — падаем на первый настоящий.
    final fallback = nextSelection(
      servers,
      null,
      connected: false,
      savedKey: 'удалённый-ключ',
    );
    expect(fallback?.key, servers.first.key);
  });

  testWidgets('свёрнутый провайдер остаётся свёрнутым после перезапуска', (
    tester,
  ) async {
    // Высокий вьюпорт: весь список провайдеров помещается на экран.
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({
      'sources': [first, second],
      'collapsedProviders': [first],
    });
    await tester.pumpWidget(const JkhApp());
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    Finder inBlock(String source, String text) => find.descendant(
      of: find.byKey(ValueKey('provider:$source')),
      matching: find.text(text),
    );

    // Первый провайдер свёрнут, второй — открыт.
    expect(inBlock(first, 'Первый А'), findsNothing);
    expect(inBlock(second, 'Второй А'), findsOneWidget);

    // Разворачиваем — состояние сохраняется в настройках.
    await tester.tap(find.byTooltip('Развернуть подписку'));
    await tester.pump();
    expect(inBlock(first, 'Первый А'), findsOneWidget);
    var prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('collapsedProviders'), isEmpty);

    // Сворачиваем обратно — в настройки попадает источник.
    await tester.tap(find.byTooltip('Свернуть подписку').first);
    await tester.pump();
    prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('collapsedProviders'), [first]);

    // Перезапуск (новая сборка дерева с теми же prefs) — блок снова свёрнут.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(const JkhApp());
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(inBlock(first, 'Первый А'), findsNothing);

    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 2)),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  });

  testWidgets('последний выбранный сервер восстанавливается после перезапуска', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final servers = parseSubscription(first);
    final selected = servers[1];
    SharedPreferences.setMockInitialValues({
      'sources': [first],
      'selectedServerKey': selected.key,
    });
    await tester.pumpWidget(const JkhApp());
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // В карточке подключения — сохранённый сервер, а не первая строка списка.
    expect(find.text('Первый Б'), findsNWidgets(2));
    expect(find.text('Первый А'), findsOneWidget);

    // Явный выбор другого сервера запоминается.
    await tester.tap(find.text('Первый А').first);
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 1)),
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('selectedServerKey'), servers.first.key);

    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 2)),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 300));
    }
  });
}
