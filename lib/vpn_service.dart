import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'models.dart';
import 'store.dart';
import 'vpn_errors.dart';
import 'vpn_config.dart';
import 'windows_tunnel.dart';

/// Управление VPN-туннелем.
///
/// На Android управляет [MethodChannel] `ru.jkh.vpn/native` (JkhVpnService +
/// libXray), на Windows — [WindowsTunnel] (xray.exe). На остальных платформах
/// возвращает `unsupported`.
///
/// [debugWindowsVpn] подменяется в тестах: на хосте Windows иначе всегда
/// выбирался бы [WindowsTunnel] и Android-ветку канала нельзя было проверить.
@visibleForTesting
bool? debugWindowsVpn;

class VpnController extends ChangeNotifier {
  static const _channel = MethodChannel('ru.jkh.vpn/native');

  VpnStatus _status = const VpnStatus();
  VpnStatus get status => _status;

  Server? selected;

  bool get connected => _status.state == VpnState.connected;

  bool get busy =>
      _status.state == VpnState.connecting ||
      _status.state == VpnState.disconnecting;

  bool get _isWindows => debugWindowsVpn ?? (!kIsWeb && Platform.isWindows);

  Future<void> connect(
    Server server, {
    SplitMode splitMode = SplitMode.off,
    List<String> splitApps = const [],
    String? assetDir,
  }) async {
    selected = server;
    _status = VpnStatus(
      state: VpnState.connecting,
      serverName: server.name,
      country: server.country,
    );
    notifyListeners();
    try {
      final config = tunnelConfig(
        server,
        windows: _isWindows,
        splitMode: splitMode,
        splitApps: splitApps,
      );
      _status = _isWindows
          ? await WindowsTunnel.instance.connect(
              server.name,
              config,
              assetDir: assetDir,
            )
          : await _invoke('connect', {
              'name': server.name,
              'config': jsonEncode(config),
              'splitMode': splitMode.name,
              'splitApps': splitApps,
              'assetDir': ?assetDir,
            });
    } catch (e) {
      _status = VpnStatus(state: VpnState.error, error: _message(e));
    }
    notifyListeners();
  }

  /// Подключается к [server]; если туннель уже поднят на другом сервере,
  /// сначала отключает его (нативный `connect` не умеет менять сервер на ходу).
  Future<void> switchTo(
    Server server, {
    SplitMode splitMode = SplitMode.off,
    List<String> splitApps = const [],
    String? assetDir,
  }) async {
    if (busy) return;
    if (connected && selected?.key == server.key) return;
    if (connected) await disconnect();
    await connect(
      server,
      splitMode: splitMode,
      splitApps: splitApps,
      assetDir: assetDir,
    );
  }

  Future<void> disconnect() async {
    _status = VpnStatus(
      state: VpnState.disconnecting,
      serverName: _status.serverName,
      country: _status.country,
    );
    notifyListeners();
    try {
      _status = _isWindows
          ? await WindowsTunnel.instance.disconnect()
          : await _invoke('disconnect');
    } catch (e) {
      _status = VpnStatus(state: VpnState.error, error: _message(e));
    }
    notifyListeners();
  }

  Future<void> refreshStatus() async {
    final next = _isWindows
        ? await WindowsTunnel.instance.status()
        : await _invoke('status');
    // Пока идёт переход, нативная часть ещё отдаёт прошлое состояние: при
    // подключении — «idle» (Windows запускает ядро, Android ждёт разрешения),
    // при отключении — «connected». Такие ответы не принимаем: иначе интерфейс
    // мигает «VPN выключен»/«VPN подключён» посреди перехода. Ошибку от
    // нативной части принимаем всегда.
    final stale =
        (_status.state == VpnState.connecting &&
            next.state == VpnState.idle &&
            next.error == null) ||
        (_status.state == VpnState.disconnecting &&
            next.state == VpnState.connected);
    if (stale) return;
    if (next.state != _status.state || next.serverName != _status.serverName) {
      _status = next;
      notifyListeners();
    }
  }

  Future<VpnMetrics> metrics() async {
    if (_isWindows) return WindowsTunnel.instance.metrics();
    try {
      final result = await _channel.invokeMethod<dynamic>('metrics');
      if (result is Map) {
        return VpnMetrics.fromMap(result.cast<Object?, Object?>());
      }
    } catch (_) {}
    return const VpnMetrics();
  }

  Future<String?> coreVersion() async {
    if (_isWindows) return WindowsTunnel.instance.coreVersion();
    try {
      return await _channel.invokeMethod<String>('coreVersion');
    } catch (_) {
      return null;
    }
  }

  Future<VpnStatus> _invoke(String method, [Map<String, dynamic>? args]) async {
    try {
      final result = await _channel.invokeMethod<dynamic>(
        method,
        args ?? const {},
      );
      if (result is Map) {
        return VpnStatus.fromMap(result.cast<Object?, Object?>());
      }
      return const VpnStatus();
    } on MissingPluginException {
      return const VpnStatus(
        state: VpnState.unsupported,
        error: 'VPN не поддерживается на этой платформе.',
      );
    } on PlatformException catch (e) {
      return VpnStatus(
        state: VpnState.error,
        error: e.message ?? 'Ошибка VPN.',
      );
    }
  }

  static String _message(Object e) {
    if (e is PlatformException) {
      return explainCoreError(e.message ?? 'Ошибка VPN.');
    }
    return explainCoreError(e.toString().replaceFirst('Exception: ', ''));
  }
}
