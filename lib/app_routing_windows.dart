/// Маршрутизация отдельных приложений на Windows.
///
/// Приложения выбираются как файлы `.exe` или из списка запущенных процессов.
/// Xray умеет маршрутизировать трафик по имени процесса, см. `appRoutingRules`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'store.dart';
import 'windows_apps.dart';

/// Иконка приложения из base64 PNG (или заглушка, если значка нет).
class AppIconImage extends StatelessWidget {
  final String? data;
  final double size;
  const AppIconImage({super.key, this.data, this.size = 24});

  @override
  Widget build(BuildContext context) {
    final encoded = data;
    if (encoded == null || encoded.isEmpty) {
      return Icon(Icons.apps, size: size);
    }
    return Image.memory(
      base64Decode(encoded),
      width: size,
      height: size,
      gaplessPlayback: true,
      filterQuality: FilterQuality.medium,
    );
  }
}

/// Открывает выбор приложений. Возвращает новые настройки или `null`.
Future<AppSettings?> showWindowsAppRouting(
  BuildContext context,
  AppSettings settings,
) {
  return showDialog<AppSettings>(
    context: context,
    builder: (_) => WindowsAppRoutingDialog(settings: settings),
  );
}

class WindowsAppRoutingDialog extends StatefulWidget {
  final AppSettings settings;
  const WindowsAppRoutingDialog({super.key, required this.settings});

  @override
  State<WindowsAppRoutingDialog> createState() =>
      _WindowsAppRoutingDialogState();
}

class _WindowsAppRoutingDialogState extends State<WindowsAppRoutingDialog> {
  late SplitMode _mode = widget.settings.splitMode;
  late final List<String> _apps = [...widget.settings.splitApps];
  Map<String, String> _icons = const {};

  @override
  void initState() {
    super.initState();
    _loadIcons(_apps);
  }

  Future<void> _loadIcons(List<String> paths) async {
    if (paths.isEmpty) return;
    try {
      final icons = await appIcons(paths);
      if (!mounted) return;
      setState(() => _icons = {..._icons, ...icons});
    } catch (_) {
      // Без иконок список остаётся рабочим.
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted =
        Theme.of(context).textTheme.bodySmall?.color ?? Palette.textMuted;
    // С открытой клавиатурой список приложений должен остаться видимым.
    final typing = MediaQuery.of(context).viewInsets.bottom > 0;
    return AlertDialog(
      backgroundColor: cardColor(context),
      title: const Text('Маршрутизация приложений'),
      content: SizedBox(
        width: 520,
        height: MediaQuery.of(context).size.height * 0.6,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!typing) ...[
              _modeTile(
                SplitMode.off,
                'Все приложения',
                'Весь трафик идёт через VPN',
              ),
              _modeTile(
                SplitMode.only,
                'Только выбранные',
                'Через VPN идут только отмеченные приложения',
              ),
              _modeTile(
                SplitMode.except,
                'Все, кроме выбранных',
                'Отмеченные приложения ходят мимо VPN',
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton.icon(
                  onPressed: _pickExe,
                  icon: const Icon(Icons.folder_open, size: 18),
                  label: const Text('Выбрать .exe'),
                ),
                const SizedBox(width: 8),
                TextButton.icon(
                  onPressed: _pickProcess,
                  icon: const Icon(Icons.memory, size: 18),
                  label: const Text('Из процессов'),
                ),
              ],
            ),
            const Divider(height: 12),
            Expanded(
              child: _apps.isEmpty
                  ? Center(
                      child: Text(
                        'Пока ничего не выбрано',
                        style: TextStyle(color: muted),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _apps.length,
                      itemBuilder: (_, index) {
                        final app = _apps[index];
                        final name = app.split(RegExp(r'[\\/]')).last;
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: AppIconImage(data: _icons[app], size: 26),
                          title: Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            app,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: muted),
                          ),
                          trailing: IconButton(
                            tooltip: 'Убрать',
                            icon: const Icon(Icons.close, size: 18),
                            onPressed: () => setState(() => _apps.remove(app)),
                          ),
                        );
                      },
                    ),
            ),
            Text(
              _mode == SplitMode.off
                  ? 'Выберите режим, чтобы добавить приложения.'
                  : 'Выбрано: ${_apps.length}',
              style: TextStyle(fontSize: 12, color: muted),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Отмена'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(
            widget.settings.copyWith(
              splitMode: _mode,
              splitApps: [..._apps]..sort(),
            ),
          ),
          child: const Text('Сохранить'),
        ),
      ],
    );
  }

  Widget _modeTile(SplitMode mode, String title, String subtitle) {
    return RadioListTile<SplitMode>(
      contentPadding: EdgeInsets.zero,
      dense: true,
      value: mode,
      // ignore: deprecated_member_use
      groupValue: _mode,
      // ignore: deprecated_member_use
      onChanged: (value) => setState(() => _mode = value ?? SplitMode.off),
      title: Text(title),
      subtitle: Text(subtitle, style: const TextStyle(fontSize: 11.5)),
    );
  }

  Future<void> _pickExe() async {
    const group = XTypeGroup(label: 'Программа', extensions: ['exe']);
    final file = await openFile(acceptedTypeGroups: const [group]);
    if (file == null || file.path.isEmpty) return;
    setState(() => _add(file.path));
  }

  Future<void> _pickProcess() async {
    List<WindowsApp> apps;
    Map<String, String> icons = const {};
    try {
      apps = await runningApps();
      icons = await appIcons(apps.map((app) => app.path).toList());
    } catch (_) {
      apps = const [];
    }
    if (!mounted) return;
    final picked = await showDialog<WindowsApp>(
      context: context,
      builder: (_) => ProcessPicker(apps: apps, icons: icons),
    );
    if (picked == null) return;
    setState(() => _add(picked.id));
    _loadIcons([picked.id]);
  }

  void _add(String path) {
    final exists = _apps.any(
      (item) => item.toLowerCase() == path.toLowerCase(),
    );
    if (!exists) _apps.add(path);
    // Выбрали приложение — значит режим уже осмысленный.
    if (_mode == SplitMode.off) _mode = SplitMode.only;
  }
}

/// Список запущенных приложений с поиском.
class ProcessPicker extends StatefulWidget {
  final List<WindowsApp> apps;
  final Map<String, String> icons;
  const ProcessPicker({super.key, required this.apps, this.icons = const {}});

  @override
  State<ProcessPicker> createState() => _ProcessPickerState();
}

class _ProcessPickerState extends State<ProcessPicker> {
  String _search = '';

  @override
  Widget build(BuildContext context) {
    final query = _search.trim().toLowerCase();
    final muted =
        Theme.of(context).textTheme.bodySmall?.color ?? Palette.textMuted;
    final visible = widget.apps.where((app) {
      if (query.isEmpty) return true;
      return app.name.toLowerCase().contains(query) ||
          app.path.toLowerCase().contains(query);
    }).toList();
    return AlertDialog(
      backgroundColor: cardColor(context),
      title: const Text('Запущенные приложения'),
      content: SizedBox(
        width: 520,
        height: MediaQuery.of(context).size.height * 0.55,
        child: Column(
          children: [
            TextField(
              onChanged: (value) => setState(() => _search = value),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Поиск приложения',
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: visible.isEmpty
                  ? Center(
                      child: Text(
                        'Ничего не найдено',
                        style: TextStyle(color: muted),
                      ),
                    )
                  : ListView.builder(
                      itemCount: visible.length,
                      itemBuilder: (_, index) {
                        final app = visible[index];
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: AppIconImage(
                            data: widget.icons[app.path],
                            size: 26,
                          ),
                          title: Text(app.name),
                          subtitle: Text(
                            app.path,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, color: muted),
                          ),
                          onTap: () => Navigator.of(context).pop(app),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Закрыть'),
        ),
      ],
    );
  }
}

/// Имя процесса без каталога — пригодится для подписи.
String processName(String path) => path.split(RegExp(r'[\\/]')).last;

/// Открыть диалог выбора только на Windows.
Future<AppSettings?> showAppRoutingForPlatform(
  BuildContext context,
  AppSettings settings,
) {
  if (Platform.isWindows) return showWindowsAppRouting(context, settings);
  return Future<AppSettings?>.value();
}
