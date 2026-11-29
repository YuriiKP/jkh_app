/// Настройки геофайлов провайдеров (профили маршрутизации Happ/Incy).
library;

import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'geo_store.dart';
import 'routing_profile.dart';

/// Показывает список подписок с их профилями маршрутизации и геофайлами.
Future<void> showGeoProfiles(
  BuildContext context, {
  required GeoStore geo,
  required List<String> sources,
  required String Function(String source) titleFor,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => GeoProfilesDialog(
      geo: geo,
      sources: sources,
      titleFor: titleFor,
    ),
  );
}

class GeoProfilesDialog extends StatefulWidget {
  final GeoStore geo;
  final List<String> sources;
  final String Function(String source) titleFor;

  const GeoProfilesDialog({
    super.key,
    required this.geo,
    required this.sources,
    required this.titleFor,
  });

  @override
  State<GeoProfilesDialog> createState() => _GeoProfilesDialogState();
}

class _GeoProfilesDialogState extends State<GeoProfilesDialog> {
  final Set<String> _busy = {};

  Future<void> _refresh(String source) async {
    setState(() => _busy.add(source));
    await widget.geo.refresh(source);
    if (!mounted) return;
    setState(() => _busy.remove(source));
  }

  @override
  Widget build(BuildContext context) {
    final muted =
        Theme.of(context).textTheme.bodySmall?.color ?? Palette.textMuted;
    final sources = [
      if (widget.geo.profileFor(GeoStore.globalKey) != null) GeoStore.globalKey,
      ...widget.sources,
    ];
    final withProfile = widget.sources
        .where((source) => widget.geo.profileFor(source) != null)
        .toList();
    final without = widget.sources.length - withProfile.length;

    return AlertDialog(
      backgroundColor: cardColor(context),
      title: const Text('Геофайлы провайдеров'),
      content: SizedBox(
        width: 560,
        height: MediaQuery.of(context).size.height * 0.6,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Провайдер может прислать вместе с подпиской свой профиль '
              'маршрутизации со ссылками на geosite.dat и geoip.dat. Файлы '
              'скачиваются в приложение и используются вместо общих баз.',
              style: TextStyle(fontSize: 12, color: muted),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Использовать маршрутизацию провайдеров'),
              subtitle: const Text(
                'Если выключить, останутся только встроенные геобазы',
              ),
              value: widget.geo.routingEnabled,
              onChanged: (value) async {
                await widget.geo.setRoutingEnabled(value);
                if (mounted) setState(() {});
              },
            ),
            const SizedBox(height: 6),
            Expanded(
              child: ListView(
                children: [
                  for (final source in sources) _provider(source, muted),
                  if (withProfile.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        without > 0
                            ? 'Ни один провайдер пока не присылает профиль '
                                  'маршрутизации.'
                            : 'Подписок нет.',
                        style: TextStyle(fontSize: 12, color: muted),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Категории вроде geosite:torrent или geosite:win-spy есть только '
              'в геофайлах провайдера; без них ядро Xray откажется запускать '
              'такой сервер.',
              style: TextStyle(fontSize: 11.5, color: muted),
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

  Widget _provider(String source, Color muted) {
    final state = widget.geo.stateFor(source);
    final profile = state.profile;
    final busy = _busy.contains(source);
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: cardColor(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(3),
        side: const BorderSide(color: Palette.borderCard),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.titleFor(source),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (profile != null && profile.hasBothGeos)
                  Switch(
                    value: state.enabled,
                    onChanged: (value) async {
                      await widget.geo.setEnabled(source, value);
                      if (mounted) setState(() {});
                    },
                  ),
                if (profile != null && profile.hasBothGeos)
                  IconButton(
                    tooltip: 'Обновить геофайлы',
                    icon: busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh, size: 20),
                    onPressed: busy ? null : () => _refresh(source),
                  ),
              ],
            ),
            if (profile == null)
              Text(
                'Профиль маршрутизации не приходит',
                style: TextStyle(fontSize: 12, color: muted),
              )
            else ...[
              Text(
                profile.name.isEmpty ? 'Профиль без названия' : profile.name,
                style: const TextStyle(fontSize: 13),
              ),
              const SizedBox(height: 2),
              Text(
                state.status,
                style: TextStyle(
                  fontSize: 12,
                  color: state.error != null ? Palette.rust : muted,
                ),
              ),
              if (profile.hasBothGeos) ...[
                const SizedBox(height: 4),
                Text(
                  profile.geositeUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: muted),
                ),
                Text(
                  profile.geoipUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: muted),
                ),
              ],
              if (profile.enabled &&
                  profile.lastUpdated != null &&
                  profile.geoUpdateHours == 0)
                Text(
                  'Проверка обновлений: при обновлении подписки',
                  style: TextStyle(fontSize: 11, color: muted),
                ),
              if (profile.geoUpdateHours > 0)
                Text(
                  'Проверка обновлений: каждые ${profile.geoUpdateHours} ч',
                  style: TextStyle(fontSize: 11, color: muted),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Короткое название профиля для списка.
String profileLabel(RoutingProfile? profile) {
  if (profile == null) return '—';
  if (!profile.enabled) return 'отключено провайдером';
  return profile.name.isEmpty ? 'без названия' : profile.name;
}
