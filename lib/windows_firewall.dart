/// Kill switch на Windows: блокировка интернета, когда туннель упал.
///
/// Правила брандмауэра ставим только в момент обрыва (а не «всегда»), чтобы не
/// мешать обычной работе: пока туннель жив, всё идёт через TUN, а после падения
/// Xray система вернула бы трафик на физический интерфейс — это и есть утечка.
library;

import 'dart:async';
import 'dart:io';

/// Как вызывать PowerShell (подменяется в тестах).
typedef FirewallRunner = Future<ProcessResult> Function(String script);

class WindowsFirewall {
  /// Имя правил: по нему же убираем блокировку после перезапуска.
  static const ruleName = 'Jkh Kill Switch';

  WindowsFirewall({FirewallRunner? runner}) : _run = runner ?? _powershell;

  final FirewallRunner _run;

  static Future<ProcessResult> _powershell(String script) {
    return Process.run('powershell', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      script,
    ], runInShell: false);
  }

  /// Запрещает весь исходящий трафик. Вызывается, когда туннель оборвался.
  Future<bool> block() async {
    final result = await _run('''
\$ErrorActionPreference = 'SilentlyContinue'
Get-NetFirewallRule -DisplayName '$ruleName' | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName '$ruleName' -Direction Outbound -Action Block -Profile Any -Enabled True | Out-Null
if (Get-NetFirewallRule -DisplayName '$ruleName') { 'blocked' } else { 'failed' }
''');
    return '${result.stdout}'.contains('blocked');
  }

  /// Снимает блокировку (в том числе оставшуюся от прошлого падения).
  Future<void> clear() async {
    await _run('''
\$ErrorActionPreference = 'SilentlyContinue'
Get-NetFirewallRule -DisplayName '$ruleName' | Remove-NetFirewallRule
''');
  }

  /// Стоит ли блокировка сейчас.
  Future<bool> isBlocked() async {
    final result = await _run('''
\$ErrorActionPreference = 'SilentlyContinue'
(Get-NetFirewallRule -DisplayName '$ruleName' | Measure-Object).Count
''');
    final value = int.tryParse('${result.stdout}'.trim()) ?? 0;
    return value > 0;
  }
}
