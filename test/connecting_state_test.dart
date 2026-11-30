import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jkh_app/main.dart';
import 'package:jkh_app/models.dart';
import 'package:jkh_app/vpn_service.dart';

/// Переходы подключения: бейдж и кнопка показывают «Подключение…»/
/// «Отключение…», пока нативная часть не отчитается об успехе или ошибке.
/// Опрос статуса раз в 1,1 с отдаёт прошлое состояние натива (Windows
/// запускает ядро, Android ждёт разрешения) — это не должно сбрасывать надпись.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const link =
      'vless://11111111-1111-1111-1111-111111111111@de.example.com:443'
      '?security=tls&type=tcp#🇩🇪 Тест';
  const vpnChannel = MethodChannel('ru.jkh.vpn/native');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    // На хосте Windows VpnController иначе уйдёт в WindowsTunnel (xray.exe).
    debugWindowsVpn = false;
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

  tearDown(() {
    debugWindowsVpn = null;
    messenger.setMockMethodCallHandler(vpnChannel, null);
  });

  test('нативный «idle» во время подключения не откатывает статус', () async {
    final connect = Completer<Map<String, Object?>>();
    messenger.setMockMethodCallHandler(vpnChannel, (call) async {
      switch (call.method) {
        case 'status':
          return <String, Object?>{'state': 'idle'};
        case 'connect':
          return connect.future;
      }
      return null;
    });

    final vpn = VpnController();
    final server = Server(
      name: 'Тест',
      country: 'DE',
      outbound: const {},
      key: 'тест',
    );
    final pending = vpn.connect(server);
    await Future<void>.delayed(Duration.zero);
    expect(vpn.status.state, VpnState.connecting);

    // Натив ещё не начал старт и отдаёт «idle» — статус остаётся «connecting».
    await vpn.refreshStatus();
    expect(vpn.status.state, VpnState.connecting);

    connect.complete({'state': 'connected', 'serverName': 'Тест'});
    await pending;
    expect(vpn.status.state, VpnState.connected);
  });

  test(
    'нативный «connected» во время отключения не откатывает статус',
    () async {
      final disconnect = Completer<Map<String, Object?>>();
      messenger.setMockMethodCallHandler(vpnChannel, (call) async {
        switch (call.method) {
          case 'status':
            // Натив ещё не остановил туннель и продолжает отвечать «connected».
            return <String, Object?>{'state': 'connected'};
          case 'connect':
            return <String, Object?>{
              'state': 'connected',
              'serverName': 'Тест',
            };
          case 'disconnect':
            return disconnect.future;
        }
        return null;
      });

      final vpn = VpnController();
      await vpn.connect(
        Server(name: 'Тест', country: 'DE', outbound: const {}, key: 'тест'),
      );
      expect(vpn.status.state, VpnState.connected);

      final stopping = vpn.disconnect();
      await Future<void>.delayed(Duration.zero);
      expect(vpn.status.state, VpnState.disconnecting);
      await vpn.refreshStatus();
      expect(vpn.status.state, VpnState.disconnecting);

      disconnect.complete({'state': 'idle'});
      await stopping;
      expect(vpn.status.state, VpnState.idle);
    },
  );

  test('ошибка от нативной части завершает подключение', () async {
    final connect = Completer<Map<String, Object?>>();
    Map<String, Object?>? native;
    messenger.setMockMethodCallHandler(vpnChannel, (call) async {
      switch (call.method) {
        case 'status':
          return native;
        case 'connect':
          return connect.future;
      }
      return null;
    });

    final vpn = VpnController();
    final server = Server(
      name: 'Тест',
      country: 'DE',
      outbound: const {},
      key: 'тест',
    );
    final pending = vpn.connect(server);
    await Future<void>.delayed(Duration.zero);
    expect(vpn.status.state, VpnState.connecting);

    native = {
      'state': 'idle',
      'error': 'Подключение отменено: нет разрешения на VPN.',
    };
    await vpn.refreshStatus();
    expect(vpn.status.state, VpnState.idle);
    expect(vpn.status.error, contains('отменено'));

    connect.complete(native);
    await pending;
  });

  testWidgets('во время подключения бейдж и кнопка не мигают', (tester) async {
    final calls = <String>[];
    final connect = Completer<Map<String, Object?>>();
    var nativeState = 'idle';

    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    messenger.setMockMethodCallHandler(vpnChannel, (call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'status':
          return {'state': nativeState};
        case 'connect':
          return connect.future;
        case 'metrics':
          return {'downloadBps': 0, 'uploadBps': 0};
        case 'coreVersion':
          return '26.11.9';
      }
      return null;
    });
    SharedPreferences.setMockInitialValues({
      'sources': [link],
    });

    await tester.pumpWidget(const JkhApp());
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('VPN ВЫКЛЮЧЕН'), findsOneWidget);
    final start = find.widgetWithText(FilledButton, 'ПОДКЛЮЧИТЬСЯ');
    expect(tester.widget<FilledButton>(start).onPressed, isNotNull);

    await tester.tap(find.text('ПОДКЛЮЧИТЬСЯ'));
    // Перед стартом туннеля приложение готовит геофайлы — это настоящий
    // асинхронный ввод-вывод, ему нужен runAsync.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    // Даём сработать опросу статуса: натив отвечает «idle», но интерфейс
    // не должен откатываться на «VPN выключен».
    await tester.pump(const Duration(milliseconds: 1200));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Бейдж и кнопка: оба текста «ПОДКЛЮЧЕНИЕ…», кнопка некликабельна.
    expect(find.text('ПОДКЛЮЧЕНИЕ…'), findsNWidgets(2));
    final busy = find.widgetWithText(FilledButton, 'ПОДКЛЮЧЕНИЕ…');
    expect(tester.widget<FilledButton>(busy).onPressed, isNull);
    expect(
      find.descendant(
        of: busy,
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );

    nativeState = 'connected';
    connect.complete({'state': 'connected', 'serverName': 'Тест'});
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('VPN ПОДКЛЮЧЁН'), findsOneWidget);
    expect(find.text('ОТКЛЮЧИТЬСЯ'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'ОТКЛЮЧИТЬСЯ'),
          )
          .onPressed,
      isNotNull,
    );
    expect(calls.where((c) => c == 'connect'), hasLength(1));
  });

  testWidgets('после ошибки кнопка обычная и видна причина', (tester) async {
    final connect = Completer<Map<String, Object?>>();
    var nativeState = 'idle';

    tester.view.physicalSize = const Size(1000, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    messenger.setMockMethodCallHandler(vpnChannel, (call) async {
      switch (call.method) {
        case 'status':
          return {'state': nativeState};
        case 'connect':
          return connect.future;
        case 'metrics':
          return {'downloadBps': 0, 'uploadBps': 0};
        case 'coreVersion':
          return '26.11.9';
      }
      return null;
    });
    SharedPreferences.setMockInitialValues({
      'sources': [link],
    });

    await tester.pumpWidget(const JkhApp());
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    await tester.tap(find.text('ПОДКЛЮЧИТЬСЯ'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await tester.pump();
    expect(find.text('ПОДКЛЮЧЕНИЕ…'), findsNWidgets(2));

    connect.complete({'state': 'idle', 'error': 'Туннель Xray не запустился.'});
    nativeState = 'idle';
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Туннель Xray не запустился.'), findsOneWidget);
    final again = find.widgetWithText(FilledButton, 'ПОДКЛЮЧИТЬСЯ');
    expect(tester.widget<FilledButton>(again).onPressed, isNotNull);
  });
}
