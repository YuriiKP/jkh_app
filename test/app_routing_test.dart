import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jkh_app/app_routing.dart';
import 'package:jkh_app/store.dart';

/// Маршрутизация отдельных приложений: режимы, выбор и сохранение настроек.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('ru.jkh.vpn/native'), (
      call,
    ) async {
      if (call.method == 'packages') {
        return <Map<String, Object>>[
          {'package': 'com.telegram', 'label': 'Telegram', 'system': false},
          {
            'package': 'com.android.settings',
            'label': 'Настройки',
            'system': true,
          },
        ];
      }
      return null;
    });
  });

  testWidgets('режим и выбранные приложения возвращаются из окна', (
    tester,
  ) async {
    // Окно побольше, чтобы список приложений целиком влезал в диалог.
    tester.view.physicalSize = const Size(900, 1200);
    tester.view.devicePixelRatio = 1;
    AppSettings? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () async {
                  result = await showAppRouting(context, const AppSettings());
                },
                child: const Text('открыть'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('открыть'));
    await tester.pumpAndSettle();

    // Список загрузился, системные приложения по умолчанию скрыты.
    expect(find.text('Telegram'), findsOneWidget);
    expect(find.text('Настройки'), findsNothing);

    await tester.tap(find.text('Только выбранные'));
    await tester.pump();
    await tester.tap(find.text('Telegram'));
    await tester.pump();

    await tester.tap(find.text('Показывать системные'));
    await tester.pump();
    expect(find.text('Настройки'), findsOneWidget);

    await tester.tap(find.text('Сохранить'));
    await tester.pumpAndSettle();

    expect(result?.splitMode, SplitMode.only);
    expect(result?.splitApps, ['com.telegram']);
  });

  testWidgets('поиск фильтрует приложения', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showAppRouting(context, const AppSettings()),
              child: const Text('открыть'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('открыть'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'tele');
    await tester.pump();
    expect(find.text('Telegram'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'нет такого');
    await tester.pump();
    expect(find.text('Ничего не найдено'), findsOneWidget);
  });

  test('настройки сплит-туннеля сохраняются', () async {
    final store = SettingsStore();
    await store.save(
      const AppSettings(
        splitMode: SplitMode.except,
        splitApps: ['a.b', 'c.d'],
      ),
    );

    final loaded = await store.load();
    expect(loaded.splitMode, SplitMode.except);
    expect(loaded.splitApps, ['a.b', 'c.d']);
  });
}
