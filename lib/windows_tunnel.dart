import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';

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
  [Parameter(Mandatory)][int]$Parent
)
$ErrorActionPreference = 'Stop'
$exeDir = Split-Path -Parent $Xray
$env:XRAY_LOCATION_ASSET = $exeDir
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
  Directory? _dir;
  VpnStatus _status = const VpnStatus();
  int _lastNetAt = 0;
  int _lastNetRx = 0;
  int _lastNetTx = 0;

  Future<VpnStatus> connect(String name, Map<String, dynamic> config) async {
    await disconnect();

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

    if (!await _launch(exe, configPath, logPath, stopPath, scriptPath)) {
      await _stop();
      return _status = VpnStatus(
        state: VpnState.error,
        error: 'Не удалось запустить службу туннеля.',
      );
    }

    if (await _waitStarted(logPath)) {
      return _status = VpnStatus(state: VpnState.connected, serverName: name);
    }
    await _stop();
    return _status = VpnStatus(
      state: VpnState.error,
      error: 'Туннель Xray не запустился. Проверьте Wintun и права администратора.',
    );
  }

  Future<VpnStatus> disconnect() async {
    await _stop();
    return _status = const VpnStatus();
  }

  Future<VpnStatus> status() async => _status;

  Future<VpnMetrics> metrics() async {
    int? memory;
    double? downloadBps;
    double? uploadBps;
    if (_status.state == VpnState.connected) {
      try {
        final result = await Process.run('powershell', [
          '-NoProfile',
          '-Command',
          r'''
$mem = 0
$p = Get-Process xray -ErrorAction SilentlyContinue | Select-Object -First 1
if ($p) { $mem = $p.WorkingSet64 }
$rx = -1
$tx = -1
$ad = Get-NetAdapter | Where-Object { $_.InterfaceDescription -like '*Wintun*' -or $_.Name -like '*Jkh*' } | Select-Object -First 1
if ($ad) { $s = Get-NetAdapterStatistics -Name $ad.Name; $rx = $s.ReceivedBytes; $tx = $s.SentBytes }
"$mem $rx $tx"
''',
        ]);
        final parts = '${result.stdout}'.trim().split(RegExp(r'\s+'));
        if (parts.length >= 3) {
          final mem = int.tryParse(parts[0]);
          if (mem != null && mem > 0) memory = mem;
          final rx = int.tryParse(parts[1]);
          final tx = int.tryParse(parts[2]);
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
    return VpnMetrics(
      memory: memory,
      downloadBps: downloadBps,
      uploadBps: uploadBps,
    );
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
      ], runInShell: false);
      _scriptProcess = process;
      // Если Xray/скрипт завершится во время сеанса — показать ошибку.
      process.exitCode.then((_) {
        if (_status.state == VpnState.connected) {
          _status = VpnStatus(
            state: VpnState.error,
            error: 'Туннель Xray остановился.',
          );
        }
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> _waitStarted(String logPath) async {
    final deadline = DateTime.now().add(const Duration(seconds: 25));
    while (DateTime.now().isBefore(deadline)) {
      try {
        final log = await File(logPath).readAsString();
        if (log.contains('started')) return true;
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 120));
    }
    return false;
  }

  Future<void> _stop() async {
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
