/// Список запущенных приложений Windows для сплит-туннеля.
library;

import 'dart:convert';
import 'dart:io';

/// Приложение, которое можно пустить (или не пустить) через VPN.
class WindowsApp {
  /// Имя файла, например `Telegram.exe`.
  final String name;

  /// Полный путь, например `C:\Program Files\Telegram\Telegram.exe`.
  final String path;
  const WindowsApp(this.name, this.path);

  /// Что хранить в настройках — путь, по нему потом берётся имя для Xray.
  String get id => path.isEmpty ? name : path;
}

/// Иконки приложений в base64 PNG. Один вызов PowerShell на пачку —
/// `ExtractAssociatedIcon` берёт значок прямо из exe.
final Map<String, String> _iconCache = {};

Future<Map<String, String>> appIcons(List<String> paths) async {
  final needed = paths
      .where((path) => path.isNotEmpty && !_iconCache.containsKey(path))
      .toSet()
      .toList();
  if (needed.isNotEmpty) {
    // Пути передаём файлом: в командной строке их пришлось бы экранировать.
    final listFile = File('${Directory.systemTemp.path}/jkh-icons.txt')
      ..writeAsStringSync(needed.join('\n'));
    final quoted = listFile.path.replaceAll("'", "''");
    final process = await Process.start('powershell', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      "[Console]::OutputEncoding=[Text.Encoding]::UTF8;"
          "Add-Type -AssemblyName System.Drawing;"
          "foreach (\$p in (Get-Content -LiteralPath '$quoted' -Encoding UTF8)) {"
          r" $p = $p.Trim(); if (-not $p) { continue };"
          r" try { $icon = [System.Drawing.Icon]::ExtractAssociatedIcon($p);"
          r" if ($icon) { $bmp = $icon.ToBitmap();"
          r" $ms = New-Object System.IO.MemoryStream;"
          r" $bmp.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png);"
          r" [Console]::Out.WriteLine($p + '|' + [Convert]::ToBase64String($ms.ToArray()));"
          r" $ms.Dispose(); $bmp.Dispose(); $icon.Dispose() } } catch { } }",
    ]);
    process.stdin.close();
    final output = await process.stdout.transform(utf8.decoder).join();
    await process.stderr.drain<void>();
    await process.exitCode;
    for (final line in const LineSplitter().convert(output)) {
      final text = line.trim();
      final separator = text.indexOf('|');
      if (separator <= 0) continue;
      _iconCache[text.substring(0, separator)] = text.substring(separator + 1);
    }
    // Что не досталось — запомним как «нет иконки», чтобы не дёргать снова.
    for (final path in needed) {
      _iconCache.putIfAbsent(path, () => '');
    }
  }
  return {
    for (final path in paths)
      if ((_iconCache[path] ?? '').isNotEmpty) path: _iconCache[path]!,
  };
}

/// Запущенные сейчас приложения (без системных процессов без пути).
Future<List<WindowsApp>> runningApps() async {
  final process = await Process.start(
    'powershell',
    [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      // UTF-8 в пайп: в путях бывают кириллица и пробелы, поэтому формат
      // «имя|путь» без JSON-экранирования.
      "[Console]::OutputEncoding=[Text.Encoding]::UTF8;"
          r"Get-Process | Where-Object { $_.Path } | ForEach-Object { "
          r"($_.ProcessName + '.exe') + '|' + $_.Path }",
    ],
    runInShell: false,
  );
  final output = await process.stdout.transform(utf8.decoder).join();
  await process.stderr.drain<void>();
  await process.exitCode;

  final apps = <String, WindowsApp>{};
  for (final line in const LineSplitter().convert(output)) {
    final text = line.trim();
    final separator = text.indexOf('|');
    if (separator <= 0) continue;
    final name = text.substring(0, separator).trim();
    final path = text.substring(separator + 1).trim();
    if (name.isEmpty || path.isEmpty) continue;
    apps.putIfAbsent(path.toLowerCase(), () => WindowsApp(name, path));
  }
  final list = apps.values.toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return list;
}
