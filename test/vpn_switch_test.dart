import 'package:flutter_test/flutter_test.dart';

import 'package:jkh_app/models.dart';
import 'package:jkh_app/store.dart';
import 'package:jkh_app/vpn_service.dart';

Server _server(String name) =>
    Server(name: name, country: 'DE', outbound: const {}, key: name);

/// Заменяет нативный туннель: записывает порядок вызовов.
class _FakeVpnController extends VpnController {
  final List<String> calls = [];
  bool connectedValue = false;
  bool busyValue = false;
  bool? lastKillSwitch;
  SplitMode? lastSplitMode;
  List<String>? lastSplitApps;

  @override
  bool get connected => connectedValue;

  @override
  bool get busy => busyValue;

  @override
  Future<void> connect(
    Server server, {
    bool killSwitch = false,
    SplitMode splitMode = SplitMode.off,
    List<String> splitApps = const [],
    String? assetDir,
  }) async {
    calls.add('connect:${server.name}');
    lastKillSwitch = killSwitch;
    lastSplitMode = splitMode;
    lastSplitApps = splitApps;
    connectedValue = true;
    selected = server;
  }

  @override
  Future<void> disconnect() async {
    calls.add('disconnect');
    connectedValue = false;
  }
}

void main() {
  test('переключение с сервера A на B: сначала отключение, затем подключение', () async {
    final vpn = _FakeVpnController();
    final a = _server('A');
    final b = _server('B');
    vpn.selected = a;
    vpn.connectedValue = true;

    await vpn.switchTo(b, killSwitch: true);

    expect(vpn.calls, ['disconnect', 'connect:B']);
    expect(vpn.lastKillSwitch, isTrue);
  });

  test('когда VPN выключен, switchTo просто подключается', () async {
    final vpn = _FakeVpnController();

    await vpn.switchTo(_server('B'));

    expect(vpn.calls, ['connect:B']);
  });

  test('повторный выбор текущего сервера туннель не перезапускает', () async {
    final vpn = _FakeVpnController();
    final a = _server('A');
    vpn.selected = a;
    vpn.connectedValue = true;

    await vpn.switchTo(a);

    expect(vpn.calls, isEmpty);
  });

  test('во время подключения/отключения переключение игнорируется', () async {
    final vpn = _FakeVpnController()..busyValue = true;
    vpn.selected = _server('A');
    vpn.connectedValue = true;

    await vpn.switchTo(_server('B'));

    expect(vpn.calls, isEmpty);
  });
}
