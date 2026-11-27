// ignore_for_file: invalid_use_of_visible_for_testing_member
// Визуальный предпросмотр главного экрана без запуска Windows-приложения.
//
// Запуск: flutter test tool/preview/design_preview_test.dart
// Результат: build/previews/home-light.png и home-dark.png
//
// Тест завершает процесс через exit(0): в flutter_test на Windows остаются
// незавершённые IO-задачи (запуск xray.exe), и обычный teardown висит.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:jkh_app/main.dart';

const _links = '''
vless://11111111-1111-1111-1111-111111111111@de1.example.com:443?security=tls&type=tcp&sni=de1.example.com#🇩🇪 Франкфурт · I
vless://22222222-2222-2222-2222-222222222222@nl1.example.com:443?security=tls&type=tcp&sni=nl1.example.com#🇳🇱 Амстердам · II
vless://33333333-3333-3333-3333-333333333333@fi1.example.com:443?security=tls&type=tcp&sni=fi1.example.com#🇫🇮 Хельсинки · III
vless://44444444-4444-4444-4444-444444444444@tr1.example.com:443?security=tls&type=tcp&sni=tr1.example.com#🇹🇷 Стамбул · IV
vless://55555555-5555-5555-5555-555555555555@us1.example.com:443?security=tls&type=tcp&sni=us1.example.com#🇺🇸 Нью-Йорк · V
vless://66666666-6666-6666-6666-666666666666@sg1.example.com:443?security=tls&type=tcp&sni=sg1.example.com#🇸🇬 Сингапур · VI
''';

const _messages = '''
[
  {
    "remarks": "❗️ У вас закончилась подписка ❗️",
    "routing": {"rules": []},
    "outbounds": [
      {"protocol": "vless", "tag": "proxy", "settings": {"vnext": [
        {"address": "0.0.0.0", "port": 62862, "users": [{"id": "11111111-1111-1111-1111-111111111111"}]}
      ]}},
      {"protocol": "freedom", "tag": "direct"},
      {"protocol": "blackhole", "tag": "block"}
    ]
  },
  {
    "remarks": "❗️ @jkh_VPN_bot ❗️",
    "routing": {"rules": []},
    "outbounds": [
      {"protocol": "vless", "tag": "proxy", "settings": {"vnext": [
        {"address": "0.0.0.0", "port": 62862, "users": [{"id": "11111111-1111-1111-1111-111111111111"}]}
      ]}},
      {"protocol": "freedom", "tag": "direct"},
      {"protocol": "blackhole", "tag": "block"}
    ]
  }
]
''';

Future<void> _loadFonts() async {
  final families = <String, List<String>>{
    'PTSerif': [
      'assets/fonts/PT_Serif-Web-Regular.ttf',
      'assets/fonts/PT_Serif-Web-Bold.ttf',
      'assets/fonts/PT_Serif-Web-Italic.ttf',
      'assets/fonts/PT_Serif-Web-BoldItalic.ttf',
    ],
    'MarckScript': ['assets/fonts/MarckScript-Regular.ttf'],
    'JetBrainsMono': ['assets/fonts/JetBrainsMono.ttf'],
  };
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  final icons = flutterRoot == null
      ? null
      : File(
          '$flutterRoot/bin/cache/artifacts/material_fonts/materialicons-regular.otf',
        );
  if (icons != null && icons.existsSync()) {
    families['MaterialIcons'] = [icons.path];
  }
  for (final entry in families.entries) {
    final loader = FontLoader(entry.key);
    for (final path in entry.value) {
      final bytes = File(path).readAsBytesSync();
      loader.addFont(
        Future.value(ByteData.view(Uint8List.fromList(bytes).buffer)),
      );
    }
    await loader.load();
  }
}

Future<void> _capture(WidgetTester tester, String name) async {
  final key = GlobalKey();
  File('build/previews/progress.txt').writeAsStringSync('$name: pump\n');
  await tester.pumpWidget(RepaintBoundary(key: key, child: const JkhApp()));
  await tester.pump();
  await tester.pump();

  // Дать реальному IO (шрифты, картинки) завершиться.
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 700)),
  );
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }

  final boundary =
      key.currentContext!.findRenderObject() as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1);
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  final file = File('build/previews/$name.png');
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(data!.buffer.asUint8List());
  final debug = StringBuffer('$name saved\n');
  for (final button in tester.widgetList<FilledButton>(
    find.byType(FilledButton),
  )) {
    debug.writeln('button enabled=${button.onPressed != null}');
  }
  for (final icon in tester.widgetList<Icon>(find.byIcon(Icons.power))) {
    debug.writeln('power icon color=${icon.color}');
  }
  for (final element in find.text('ПОДКЛЮЧИТЬСЯ').evaluate()) {
    final paragraph = element.renderObject! as RenderParagraph;
    debug.writeln('label style=${paragraph.text.style}');
  }
  File('build/previews/progress.txt').writeAsStringSync(debug.toString());
}

Future<void> _preview(
  WidgetTester tester,
  String name, {
  required bool dark,
}) async {
  SharedPreferences.setMockInitialValues({
    'sources': [_messages, _links],
    'darkTheme': dark,
    'grouped': false,
  });
  await _capture(tester, name);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  testWidgets('light', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    await _preview(tester, 'home-light', dark: false);
    exit(0);
  });

  testWidgets('dark', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    await _preview(tester, 'home-dark', dark: true);
    exit(0);
  });

  testWidgets('mobile', (tester) async {
    await _loadFonts();
    tester.view.physicalSize = const Size(420, 880);
    tester.view.devicePixelRatio = 1;
    await _preview(tester, 'home-mobile', dark: false);
    exit(0);
  });
}
