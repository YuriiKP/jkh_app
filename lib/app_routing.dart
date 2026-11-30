/// Маршрутизация отдельных приложений (только Android).
///
/// Три режима: все приложения через VPN, только выбранные, все кроме выбранных.
/// Список приложений и иконки приходят из нативного канала.
library;

import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'store.dart';

const _channel = MethodChannel('ru.jkh.vpn/native');

/// Приложение на устройстве.
class AndroidApp {
  final String package;
  final String label;
  final bool system;
  const AndroidApp(this.package, this.label, this.system);
}

final Map<String, Future<Uint8List?>> _iconFutures = {};

/// Иконка приложения; запрос уходит один раз, дальше отдаётся тот же Future,
/// иначе список мигал бы заглушками при каждой перерисовке.
Future<Uint8List?> loadAppIcon(String package) {
  return _iconFutures.putIfAbsent(package, () => _requestIcon(package));
}

Future<Uint8List?> _requestIcon(String package) async {
  try {
    final encoded = await _channel.invokeMethod<String>('packageIcon', {
      'package': package,
    });
    return encoded == null ? null : base64Decode(encoded);
  } catch (_) {
    return null;
  }
}
Future<List<AndroidApp>> loadInstalledApps() async {
  final raw = await _channel.invokeMethod<List<dynamic>>('packages') ?? const [];
  return [
    for (final item in raw)
      if (item is Map)
        AndroidApp(
          '${item['package']}',
          '${item['label']}',
          item['system'] == true,
        ),
  ];
}

/// Открывает выбор приложений. Возвращает новые настройки или `null`.
Future<AppSettings?> showAppRouting(
  BuildContext context,
  AppSettings settings,
) {
  return showDialog<AppSettings>(
    context: context,
    builder: (_) => AppRoutingDialog(settings: settings),
  );
}

class AppRoutingDialog extends StatefulWidget {
  final AppSettings settings;
  const AppRoutingDialog({super.key, required this.settings});

  @override
  State<AppRoutingDialog> createState() => _AppRoutingDialogState();
}

class _AppRoutingDialogState extends State<AppRoutingDialog> {
  late SplitMode _mode = widget.settings.splitMode;
  late final Set<String> _selected = {...widget.settings.splitApps};
  List<AndroidApp> _apps = const [];
  bool _loading = true;
  bool _showSystem = false;
  String _search = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final apps = await loadInstalledApps();
      if (!mounted) return;
      setState(() {
        _apps = apps;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  void _toggle(String package) {
    setState(() {
      if (!_selected.remove(package)) _selected.add(package);
    });
  }

  List<AndroidApp> get _visible {
    final query = _search.trim().toLowerCase();
    return _apps.where((app) {
      if (!_showSystem && app.system) return false;
      if (query.isEmpty) return true;
      return app.label.toLowerCase().contains(query) ||
          app.package.toLowerCase().contains(query);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).textTheme.bodySmall?.color ??
        Palette.textMuted;
    // С открытой клавиатурой выбор режима уже сделан — прячем его, иначе
    // список приложений не помещается в диалог.
    final typing = MediaQuery.of(context).viewInsets.bottom > 0;
    return AlertDialog(
      backgroundColor: cardColor(context),
      title: const Text('Маршрутизация приложений'),
      content: SizedBox(
        width: 460,
        height: MediaQuery.of(context).size.height * 0.62,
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
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Показывать системные'),
                value: _showSystem,
                onChanged: (v) => setState(() => _showSystem = v),
              ),
            ],
            TextField(
              onChanged: (v) => setState(() => _search = v),
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Поиск приложения',
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _visible.isEmpty
                      ? Center(
                          child: Text(
                            'Ничего не найдено',
                            style: TextStyle(color: muted),
                          ),
                        )
                      : ListView.builder(
                          itemCount: _visible.length,
                          itemBuilder: (_, index) {
                            final app = _visible[index];
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: AppIconTile(package: app.package),
                              title: Text(
                                app.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                app.package,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 11, color: muted),
                              ),
                              trailing: Checkbox(
                                value: _selected.contains(app.package),
                                onChanged: _mode == SplitMode.off
                                    ? null
                                    : (_) => _toggle(app.package),
                              ),
                              onTap: _mode == SplitMode.off
                                  ? null
                                  : () => _toggle(app.package),
                            );
                          },
                        ),
            ),
            const SizedBox(height: 6),
            Text(
              _mode == SplitMode.off
                  ? 'Выберите режим, чтобы отметить приложения.'
                  : 'Выбрано: ${_selected.length}',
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
              splitApps: _selected.toList()..sort(),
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
}

/// Иконка приложения из нативного канала.
class AppIconTile extends StatelessWidget {
  final String package;
  const AppIconTile({super.key, required this.package});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 32,
      height: 32,
      child: FutureBuilder<Uint8List?>(
        future: loadAppIcon(package),
        builder: (context, snapshot) {
          final bytes = snapshot.data;
          if (bytes == null) {
            return const Icon(Icons.android, size: 22);
          }
          return Image.memory(bytes, width: 32, height: 32);
        },
      ),
    );
  }
}
