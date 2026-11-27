import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';

/// Иконка флага страны из `assets/flags/<code>.webp` (lowercase ISO).
///
/// Используются изображения флагов, а не эмодзи, потому что Windows не
/// отрисовывает флаги-эмодзи (показывает только буквы кода).
class FlagIcon extends StatelessWidget {
  final String country;
  final double size;

  const FlagIcon({super.key, required this.country, this.size = 20});

  @override
  Widget build(BuildContext context) {
    final code = country.toLowerCase();
    if (code.isEmpty) return SizedBox(width: size, height: size * 0.75);
    return Container(
      decoration: BoxDecoration(
        border: Border.all(color: Palette.borderGold, width: 0.8),
        borderRadius: BorderRadius.circular(2),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(1.4),
        child: Image.asset(
          'assets/flags/$code.webp',
          width: size,
          height: size * 0.75,
          fit: BoxFit.cover,
          errorBuilder: (context, error, stackTrace) => SizedBox(
            width: size,
            height: size * 0.75,
            child: Center(
              child: Text(
                country,
                style: TextStyle(
                  fontSize: size * 0.42,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
