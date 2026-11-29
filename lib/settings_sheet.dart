import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'app_routing.dart';
import 'app_routing_windows.dart';
import 'app_theme.dart';
import 'geo_settings.dart';
import 'geo_store.dart';
import 'config.dart';
import 'store.dart';
import 'update_service.dart';

/// Лист настроек. Изменения применяются сразу через [onChanged].
class SettingsSheet extends StatefulWidget {
  final AppSettings settings;
  final ValueChanged<AppSettings> onChanged;
  final Future<bool> Function(String) onRemoveSource;
  final String coreVersion;

  /// Геофайлы провайдеров: хранилище и заголовок подписки для списка.
  final Future<GeoStore?> Function()? geo;
  final String Function(String source)? sourceTitle;

  const SettingsSheet({
    super.key,
    required this.settings,
    required this.onChanged,
    required this.onRemoveSource,
    required this.coreVersion,
    this.geo,
    this.sourceTitle,
  });

  @override
  State<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends State<SettingsSheet> {
  late AppSettings _s = widget.settings;
  final _update = UpdateService();
  String? _updateText;
  UpdateResult? _updateResult;
  bool _updating = false;

  void _apply(AppSettings next) {
    setState(() => _s = next);
    widget.onChanged(next);
  }

  String _splitSummary() {
    final count = _s.splitApps.length;
    return switch (_s.splitMode) {
      SplitMode.off => 'Все приложения через VPN',
      SplitMode.only => 'Через VPN только выбранные · $count',
      SplitMode.except => 'Мимо VPN выбранные · $count',
    };
  }

  Future<void> _openAppRouting() async {
    final next = await showAppRouting(context, _s);
    if (next == null) return;
    _apply(next);
  }

  Future<void> _openWindowsAppRouting() async {
    final next = await showWindowsAppRouting(context, _s);
    if (next == null) return;
    _apply(next);
  }

  Future<void> _openGeoProfiles() async {
    final store = await widget.geo?.call();
    if (store == null || !mounted) return;
    await showGeoProfiles(
      context,
      geo: store,
      sources: _s.sources,
      titleFor: widget.sourceTitle ?? (source) => source,
    );
  }

  Future<void> _checkUpdate() async {
    setState(() => _updateText = 'Проверяем…');
    final result = await _update.check();
    setState(() {
      _updateResult = result;
      _updateText = switch (result.state) {
        UpdateState.available => 'Доступна версия ${result.version}',
        UpdateState.current => 'Установлена актуальная версия',
        _ => result.error ?? 'Не удалось проверить обновления.',
      };
    });
  }

  Future<void> _installUpdate() async {
    final result = _updateResult;
    if (result == null || _updating) return;
    final artifact = Platform.isAndroid
        ? result.android
        : (Platform.isWindows ? result.windows : null);
    if (artifact == null) {
      setState(() => _updateText = 'Нет установщика для этой платформы.');
      return;
    }
    setState(() {
      _updating = true;
      _updateText = 'Скачиваем обновление…';
    });
    try {
      final file = await _update.download(artifact);
      await _update.install(file);
      setState(() => _updateText = 'Установка начата.');
    } catch (e) {
      setState(
        () => _updateText = e.toString().replaceFirst('Exception: ', ''),
      );
    } finally {
      setState(() => _updating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final card = cardColor(context);
    final muted =
        Theme.of(context).textTheme.bodySmall?.color ?? Palette.textMuted;

    return AlertDialog(
      backgroundColor: card,
      title: const Text('Настройки'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Группировать по странам'),
                value: _s.grouped,
                onChanged: (v) => _apply(_s.copyWith(grouped: v)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Автообновление приложения'),
                value: _s.automatic,
                onChanged: (v) => _apply(_s.copyWith(automatic: v)),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Kill switch'),
                subtitle: const Text('Блокировать интернет при обрыве VPN'),
                value: _s.killSwitch,
                onChanged: (v) => _apply(_s.copyWith(killSwitch: v)),
              ),
              if (widget.geo != null)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Геофайлы провайдеров'),
                  subtitle: const Text(
                    'Профили маршрутизации Happ/Incy: geosite.dat и geoip.dat '
                    'провайдера',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openGeoProfiles,
                ),
              if (Platform.isAndroid || Platform.isWindows)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Маршрутизация приложений'),
                  subtitle: Text(_splitSummary()),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: Platform.isWindows
                      ? _openWindowsAppRouting
                      : _openAppRouting,
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Тема'),
                trailing: DropdownButton<String>(
                  value: _s.darkTheme ? 'dark' : 'light',
                  onChanged: (v) => _apply(_s.copyWith(darkTheme: v == 'dark')),
                  items: const [
                    DropdownMenuItem(value: 'light', child: Text('Светлая')),
                    DropdownMenuItem(value: 'dark', child: Text('Тёмная')),
                  ],
                ),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Обновление подписок'),
                trailing: DropdownButton<int>(
                  value: _s.subscriptionRefreshMinutes,
                  onChanged: (v) =>
                      _apply(_s.copyWith(subscriptionRefreshMinutes: v ?? 60)),
                  items: const [
                    DropdownMenuItem(value: 15, child: Text('15 минут')),
                    DropdownMenuItem(value: 30, child: Text('30 минут')),
                    DropdownMenuItem(value: 60, child: Text('1 час')),
                    DropdownMenuItem(value: 120, child: Text('2 часа')),
                    DropdownMenuItem(value: 360, child: Text('6 часов')),
                    DropdownMenuItem(value: 720, child: Text('12 часов')),
                    DropdownMenuItem(value: 1440, child: Text('24 часа')),
                    DropdownMenuItem(value: 0, child: Text('Вручную')),
                  ],
                ),
              ),
              const Divider(),
              const Text(
                'Провайдеры',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              if (_s.sources.isEmpty)
                Text(
                  'Пока нет сохранённых ссылок',
                  style: TextStyle(color: muted),
                )
              else
                ..._s.sources.map((source) {
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      source,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: muted, fontSize: 12),
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        final removed = await widget.onRemoveSource(source);
                        if (removed && mounted) {
                          setState(() {
                            _s = _s.copyWith(
                              sources: _s.sources
                                  .where((s) => s != source)
                                  .toList(),
                            );
                          });
                        }
                      },
                    ),
                  );
                }),
              const Divider(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(kBrandName, style: TextStyle(color: muted)),
                  Text(kAppVersion, style: TextStyle(color: muted)),
                ],
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text('Xray-core', style: TextStyle(color: muted)),
                  Text(widget.coreVersion, style: TextStyle(color: muted)),
                ],
              ),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: _checkUpdate,
                icon: const Icon(Icons.system_update_alt),
                label: const Text('Проверить обновления'),
              ),
              if (_updateResult?.state == UpdateState.available) ...[
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: _updating ? null : _installUpdate,
                  child: Text(_updating ? 'Загрузка…' : 'Скачать обновление'),
                ),
              ],
              if (_updateText != null) ...[
                const SizedBox(height: 8),
                Text(
                  _updateText!,
                  style: TextStyle(color: muted, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Готово'),
        ),
      ],
    );
  }
}
