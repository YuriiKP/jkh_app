/// Статистика трафика провайдера из заголовка подписки
/// `Subscription-Userinfo` (так его отдают Happ-совместимые панели:
/// Pasarguard, Marzban, Remnawave и т. п.).
///
/// Формат: `upload=0; download=2086688291593; total=0; expire=0`, где `total=0`
/// значит «без лимита», а `expire` — unix-время конца подписки (0 — бессрочно).
library;

import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';

class TrafficInfo {
  /// Отдано клиентом (байт).
  final int upload;

  /// Принято клиентом (байт).
  final int download;

  /// Лимит провайдера (байт); 0 — без лимита.
  final int total;

  /// Unix-время окончания подписки; 0 — без срока.
  final int expire;

  const TrafficInfo({
    this.upload = 0,
    this.download = 0,
    this.total = 0,
    this.expire = 0,
  });

  int get used => upload + download;

  bool get unlimited => total <= 0;

  /// Доля израсходованного лимита; `null` — лимита нет.
  double? get fraction {
    if (unlimited) return null;
    return (used / total).clamp(0.0, 1.0);
  }

  bool get expired =>
      expire > 0 && DateTime.now().millisecondsSinceEpoch ~/ 1000 > expire;

  /// Есть что показать: трафик или дата окончания.
  bool get hasData => used > 0 || total > 0 || expire > 0;

  /// Разбирает заголовок `Subscription-Userinfo`. Ключи неизвестных пар
  /// игнорируются, регистр и лишние пробелы не важны.
  static TrafficInfo? parse(String? value) {
    final text = (value ?? '').trim();
    if (text.isEmpty) return null;
    final fields = <String, int>{};
    for (final part in text.split(RegExp(r'[;,]'))) {
      final separator = part.indexOf('=');
      if (separator <= 0) continue;
      final key = part.substring(0, separator).trim().toLowerCase();
      final raw = part.substring(separator + 1).trim();
      // Панели иногда отдают дробные значения — округляем до байта.
      final number =
          int.tryParse(raw) ?? double.tryParse(raw)?.round();
      if (number == null || number < 0) continue;
      fields[key] = number;
    }
    final download = fields['download'];
    final upload = fields['upload'];
    final total = fields['total'];
    final expire = fields['expire'];
    if (download == null && upload == null && total == null && expire == null) {
      return null;
    }
    return TrafficInfo(
      upload: upload ?? 0,
      download: download ?? 0,
      total: total ?? 0,
      expire: expire ?? 0,
    );
  }
}

/// Байты в человекочитаемый вид: `1943 ГБ`, `136 ГБ`, `3 ГБ`, `512 МБ`.
String formatTrafficBytes(int bytes) {
  const units = ['Б', 'КБ', 'МБ', 'ГБ', 'ТБ'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  final digits = value >= 100 ? 0 : 1;
  final text = value
      .toStringAsFixed(digits)
      .replaceFirst(RegExp(r'\.0$'), '')
      .replaceAll('.', ',');
  return '$text ${units[unit]}';
}

/// `30.11.2026` — дата окончания подписки.
String formatTrafficExpire(int unixSeconds) {
  if (unixSeconds <= 0) return '';
  final date = DateTime.fromMillisecondsSinceEpoch(unixSeconds * 1000);
  String two(int value) => value.toString().padLeft(2, '0');
  return '${two(date.day)}.${two(date.month)}.${date.year}';
}

/// Полоска использования трафика в шапке блока провайдера.
///
/// Как в Happ: слева «сколько израсходовано / лимит», справа срок подписки,
/// под ними индикатор. Без лимита (`total=0`) полоска полная — тратить можно
/// сколько угодно.
class ProviderTrafficBar extends StatelessWidget {
  final TrafficInfo traffic;
  const ProviderTrafficBar({super.key, required this.traffic});

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).textTheme.bodySmall?.color ??
        Palette.textMuted;
    final fraction = traffic.fraction;
    final limit = traffic.unlimited ? '∞' : formatTrafficBytes(traffic.total);
    final usage = '${formatTrafficBytes(traffic.used)} / $limit';
    final expire = formatTrafficExpire(traffic.expire);
    // Закончившаяся подписка и остаток меньше 10% — красным, как ошибка.
    final alarm = traffic.expired || (fraction != null && fraction >= 0.9);
    final color = alarm ? Palette.danger : Palette.rust;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.data_usage, size: 13, color: muted),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  usage,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: monoStyle(
                    context,
                    size: 11.5,
                    weight: FontWeight.w700,
                  ).copyWith(color: alarm ? Palette.danger : Palette.inkSoft),
                ),
              ),
              if (expire.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  traffic.expired ? 'истекла $expire' : 'до $expire',
                  style: TextStyle(fontSize: 11, color: muted),
                ),
              ],
            ],
          ),
          const SizedBox(height: 5),
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: LinearProgressIndicator(
              // Без лимита показываем заполненную полоску: ограничения нет.
              value: fraction ?? 1,
              minHeight: 5,
              backgroundColor: Palette.borderCard,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}
