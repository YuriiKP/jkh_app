import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';
import 'vpn_errors.dart';
import 'windows_firewall.dart';

/// Запуск Xray-core на Windows через `xray.exe` (TUN + Wintun).
///
/// Приложение собрано с `requireAdministrator`, поэтому `tunnel.ps1`
/// запускается напрямую и наследует права администратора — без повторных
/// запросов UAC. Скрипт пишет лог и завершает Xray по стоп-файлу.
class WindowsTunnel {
  WindowsTunnel._();
  static final WindowsTunnel instance = WindowsTunnel._();

  static const String _script = r'''
param(
  [Parameter(Mandatory)][string]$Xray,
  [Parameter(Mandatory)][string]$Config,
  [Parameter(Mandatory)][string]$Log,
  [Parameter(Mandatory)][string]$Stop,
  [Parameter(Mandatory)][int]$Parent,
  [string]$Asset = ''
)
$ErrorActionPreference = 'Stop'
$exeDir = Split-Path -Parent $Xray
$env:XRAY_LOCATION_ASSET = if ($Asset) { $Asset } else { $exeDir }
$process = $null
try {
  $process = Start-Process -FilePath $Xray -ArgumentList @('run','-config', ('"{0}"' -f $Config)) -WorkingDirectory $exeDir -RedirectStandardOutput $Log -RedirectStandardError ($Log + '.err') -PassThru -WindowStyle Hidden
  while (!$process.HasExited) {
    if ([IO.File]::Exists($Stop)) { break }
    if (!(Get-Process -Id $Parent -ErrorAction SilentlyContinue)) { break }
    Start-Sleep -Milliseconds 200
    $process.Refresh()
  }
} catch {
} finally {
  if ($null -ne $process -and !$process.HasExited) { try { $process.Kill() } catch {} }
  Remove-Item -LiteralPath $Stop -Force -ErrorAction SilentlyContinue
}
''';

  Process? _scriptProcess;
  bool _scriptExited = false;
  Directory? _dir;
  VpnStatus _status = const VpnStatus();
  int _lastNetAt = 0;
  int _lastNetRx = 0;
  int _lastNetTx = 0;

  final WindowsFirewall firewall = WindowsFirewall();
  bool _killSwitch = false;

  Future<VpnStatus> connect(
    String name,
    Map<String, dynamic> config, {
    String? assetDir,
    bool killSwitch = false,
  }) async {
    _killSwitch = killSwitch;
    await disconnect();
    // Блокировку от прошлого падения снимаем: сейчас начинаем заново.
    await firewall.clear();

    final exe = _xrayPath();
    if (exe == null) {
      return _status = VpnStatus(
        state: VpnState.error,
        error: 'В сборке отсутствует Xray (xray.exe).',
      );
    }

    final dir = await Directory.systemTemp.createTemp('jkh-tunnel-');
    _dir = dir;
    final configPath = '${dir.path}\\config.json';
    final logPath = '${dir.path}\\xray.log';
    final stopPath = '${dir.path}\\stop';
    final scriptPath = '${dir.path}\\tunnel.ps1';
    await File(configPath).writeAsString(jsonEncode(config));
    await File(scriptPath).writeAsString(_script);

    _status = VpnStatus(state: VpnState.connecting, serverName: name);

    if (!await _launch(
      exe,
      configPath,
      logPath,
      stopPath,
      scriptPath,
      assetDir ?? await _assetDir(exe),
    )) {
      await _stop();
      return _status = VpnStatus(
        state: VpnState.error,
        error: 'Не удалось запустить службу туннеля.',
      );
    }

    if (await _waitStarted(logPath)) {
      return _status = VpnStatus(state: VpnState.connected, serverName: name);
    }
    final reason = await _failureDetails(logPath);
    await _stop();
    return _status = VpnStatus(
      state: VpnState.error,
      error: reason == null
          ? 'Туннель Xray не запустился. Проверьте Wintun и права администратора.'
          : 'Xray не запустился: $reason',
    );
  }

  Future<VpnStatus> disconnect() async {
    await _stop();
    return _status = const VpnStatus();
  }

  /// Снимает блокировку, оставшуюся от прошлого падения приложения.
  Future<void> clearLeakBlock() => firewall.clear();

  Future<VpnStatus> status() async => _status;

  Future<VpnMetrics> metrics() async {
    double? downloadBps;
    double? uploadBps;
    if (_status.state == VpnState.connected) {
      try {
        final result = await Process.run('powershell', [
          '-NoProfile',
          '-Command',
          r'''
$rx = -1
$tx = -1
$ad = Get-NetAdapter | Where-Object { $_.InterfaceDescription -like '*Wintun*' -or $_.Name -like '*Jkh*' } | Select-Object -First 1
if ($ad) { $s = Get-NetAdapterStatistics -Name $ad.Name; $rx = $s.ReceivedBytes; $tx = $s.SentBytes }
"$rx $tx"
''',
        ]);
        final parts = '${result.stdout}'.trim().split(RegExp(r'\s+'));
        if (parts.length >= 2) {
          final rx = int.tryParse(parts[0]);
          final tx = int.tryParse(parts[1]);
          if (rx != null && tx != null && rx >= 0 && tx >= 0) {
            final now = DateTime.now().millisecondsSinceEpoch;
            if (_lastNetAt > 0 &&
                now > _lastNetAt &&
                rx >= _lastNetRx &&
                tx >= _lastNetTx) {
              final dt = (now - _lastNetAt) / 1000.0;
              downloadBps = (rx - _lastNetRx) / dt;
              uploadBps = (tx - _lastNetTx) / dt;
            }
            _lastNetRx = rx;
            _lastNetTx = tx;
            _lastNetAt = now;
          }
        }
      } catch (_) {}
    } else {
      _lastNetAt = 0;
    }
    return VpnMetrics(downloadBps: downloadBps, uploadBps: uploadBps);
  }

  Future<String?> coreVersion() async {
    final exe = _xrayPath();
    if (exe == null) return null;
    try {
      final result = await Process.run(exe, ['version'], runInShell: false);
      final match = RegExp(r'Xray\s+([\d.]+)').firstMatch('${result.stdout}');
      return match?.group(1);
    } catch (_) {
      return null;
    }
  }

  Future<bool> _launch(
    String exe,
    String configPath,
    String logPath,
    String stopPath,
    String scriptPath,
    String assetDir,
  ) async {
    try {
      final process = await Process.start('powershell', [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        scriptPath,
        '-Xray',
        exe,
        '-Config',
        configPath,
        '-Log',
        logPath,
        '-Stop',
        stopPath,
        '-Parent',
        '$pid',
        if (assetDir.isNotEmpty) ...['-Asset', assetDir],
      ], runInShell: false);
      _scriptProcess = process;
      _scriptExited = false;
      // Если Xray/скрипт завершится во время сеанса — показать ошибку.
      process.exitCode.then((_) async {
        _scriptExited = true;
        if (_status.state != VpnState.connected) return;
        _status = VpnStatus(
          state: VpnState.error,
          error: 'Туннель Xray остановился.',
        );
        // Kill switch: без туннеля трафик пошёл бы мимо VPN, блокируем его.
        if (_killSwitch) {
          final blocked = await firewall.block();
          if (blocked) {
            _status = VpnStatus(
              state: VpnState.error,
              error: 'Туннель Xray остановился. '
                  'Интернет заблокирован (kill switch) — отключите VPN, '
                  'чтобы снять блокировку.',
            );
          }
        }
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _waitStarted(String logPath) async {
    // Ядро поднимает TUN за секунды; если не успело — ждать дольше незачем.
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (DateTime.now().isBefore(deadline)) {
      try {
        final log = await File(logPath).readAsString();
        if (log.contains('started')) return true;
      } catch (_) {}
      // Xray упал при старте (например, битый конфиг подписки) — не ждём таймаут.
      if (_scriptExited) return false;
      await Future.delayed(const Duration(milliseconds: 120));
    }
    return false;
  }

  /// Причина падения Xray из логов — показываем её как есть, без замалчивания.
  Future<String?> _failureDetails(String logPath) async {
    for (final path in [logPath, '$logPath.err']) {
      try {
        final text = await File(path).readAsString();
        for (final line in text.split('\n')) {
          final index = line.indexOf('Failed to start');
          if (index < 0) continue;
          return explainCoreError(line.substring(index + 'Failed to start:'.length).trim());
        }
      } catch (_) {}
    }
    return null;
  }

  Future<void> _stop() async {
    await firewall.clear();
    final dir = _dir;
    final process = _scriptProcess;
    if (dir != null) {
      try {
        await File('${dir.path}\\stop').writeAsString('');
      } catch (_) {}
    }
    if (process != null) {
      try {
        await process.exitCode.timeout(const Duration(seconds: 4));
      } catch (_) {
        try {
          process.kill();
        } catch (_) {}
      }
    }
    try {
      await dir?.delete(recursive: true);
    } catch (_) {}
    _scriptProcess = null;
    _dir = null;
  }

  /// Каталог геофайлов для Xray: копия рядом с exe может быть доступна только
  /// на чтение, а при `geodata` в подписке ядро их ещё и перезаписывает.
  /// Кладу рабочие копии в профиль пользователя.
  Future<String> _assetDir(String exe) async {
    try {
      final base = Platform.environment['LOCALAPPDATA'];
      if (base == null || base.isEmpty) return '';
      final dir = Directory('$base\\Jkh\\geo');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final source = Directory('${File(exe).parent.path}\\xray');
      if (!source.existsSync()) return '';
      for (final name in ['geosite.dat', 'geoip.dat']) {
        final target = File('${dir.path}\\$name');
        final origin = File('${source.path}\\$name');
        if (!origin.existsSync()) continue;
        if (!target.existsSync() ||
            target.lengthSync() != origin.lengthSync()) {
          origin.copySync(target.path);
        }
      }
      return dir.path;
    } catch (_) {
      return '';
    }
  }

  String? _xrayPath() {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    final candidates = [
      '$exeDir\\xray\\xray.exe',
      '${Directory.current.path}\\vendor\\windows\\xray.exe',
    ];
    for (final path in candidates) {
      if (File(path).existsSync()) return path;
    }
    return null;
  }
}
