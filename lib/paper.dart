import 'dart:math';

import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';

/// Фон приложения: старое дерево, виньетка и тёплый свет сверху.
class PaperBackdrop extends StatelessWidget {
  final Widget child;

  const PaperBackdrop({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    final dark = paperIsDark(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(
          'assets/textures/wood.webp',
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(0, -0.35),
              radius: 1.05,
              colors: [
                Colors.transparent,
                Colors.black.withValues(alpha: dark ? 0.62 : 0.3),
              ],
              stops: const [0.3, 1.0],
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                dark ? const Color(0x4DFFC98A) : const Color(0x26FFD7A0),
                Colors.transparent,
                Colors.black.withValues(alpha: dark ? 0.42 : 0.26),
              ],
              stops: const [0.0, 0.35, 1.0],
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// Лист пергамента с рваными краями и тенью.
class PaperSheet extends StatelessWidget {
  final Widget child;
  final int seed;
  final double elevation;

  const PaperSheet({
    super.key,
    required this.child,
    this.seed = 11,
    this.elevation = 16,
  });

  @override
  Widget build(BuildContext context) {
    return PhysicalShape(
      clipper: TornEdgeClipper(seed: seed),
      color: paperColor(context),
      elevation: elevation,
      shadowColor: Colors.black.withValues(alpha: 0.72),
      child: DecoratedBox(
        decoration: BoxDecoration(
          image: DecorationImage(
            image: const AssetImage('assets/textures/parchment.webp'),
            repeat: ImageRepeat.repeat,
            fit: BoxFit.none,
            opacity: paperIsDark(context) ? 0.9 : 0.96,
            filterQuality: FilterQuality.medium,
          ),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: const [
                Color(0x1FFFFFFF),
                Colors.transparent,
                Color(0x1A6B4E2B),
                Color(0x3D6B4E2B),
              ],
              stops: const [0.0, 0.3, 0.75, 1.0],
            ),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0, -0.15),
                radius: 0.85,
                colors: [
                  Colors.transparent,
                  const Color(0x1F6B4E2B),
                  const Color(0x366B4E2B),
                ],
                stops: const [0.55, 0.85, 1.0],
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Рваный край бумаги: мелкие зазубрины и редкие глубокие надрывы.
class TornEdgeClipper extends CustomClipper<Path> {
  final int seed;

  const TornEdgeClipper({this.seed = 1});

  @override
  Path getClip(Size size) {
    final random = Random(seed);
    final w = size.width;
    final h = size.height;
    final points = <Offset>[];

    void edge(Offset a, Offset b, double amplitude) {
      final distance = (b - a).distance;
      if (distance <= 0) return;
      final steps = max(4, (distance / 9).round());
      final direction = (b - a) / distance;
      final normal = Offset(-direction.dy, direction.dx);
      for (var i = 0; i < steps; i++) {
        final base = a + (b - a) * (i / steps);
        var offset = (random.nextDouble() * 2 - 1) * amplitude;
        if (random.nextDouble() < 0.06) offset *= 2.1; // глубокий надрыв
        points.add(base + normal * offset);
      }
    }

    const inset = 1.0;
    edge(const Offset(inset, inset), Offset(w - inset, inset), 4.2);
    edge(Offset(w - inset, inset), Offset(w - inset, h - inset), 5.2);
    edge(Offset(w - inset, h - inset), Offset(inset, h - inset), 4.2);
    edge(Offset(inset, h - inset), const Offset(inset, inset), 5.2);

    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    return path..close();
  }

  @override
  bool shouldReclip(TornEdgeClipper oldClipper) => oldClipper.seed != seed;
}

/// Тонкий орнамент-разделитель с ромбом посередине.
class PaperDivider extends StatelessWidget {
  final double height;
  final Color color;

  const PaperDivider({
    super.key,
    this.height = 14,
    this.color = Palette.borderGold,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(painter: _OrnamentPainter(color)),
    );
  }
}

class _OrnamentPainter extends CustomPainter {
  final Color color;

  const _OrnamentPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height / 2;
    final center = Offset(size.width / 2, y);
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;

    const diamondRadius = 4.0;
    final gap = 10.0;
    final leftEnd = center.dx - gap;
    final rightStart = center.dx + gap;

    canvas.drawLine(Offset(8, y), Offset(leftEnd, y), paint);
    canvas.drawLine(Offset(rightStart, y), Offset(size.width - 8, y), paint);

    final diamond = Path()
      ..moveTo(center.dx, y - diamondRadius)
      ..lineTo(center.dx + diamondRadius, y)
      ..lineTo(center.dx, y + diamondRadius)
      ..lineTo(center.dx - diamondRadius, y)
      ..close();
    canvas.drawPath(diamond, paint);
    canvas.drawCircle(center, 1.4, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_OrnamentPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Сургучная печать с буквой — логотип и «подпись» бумаг.
class WaxSeal extends StatelessWidget {
  final double size;
  final String letter;

  const WaxSeal({super.key, this.size = 40, this.letter = 'J'});

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: const _SealPainter(),
        child: Center(
          child: Text(
            letter,
            style: TextStyle(
              fontFamily: kSerif,
              fontWeight: FontWeight.w700,
              fontSize: size * 0.5,
              height: 1,
              color: Palette.cream,
            ),
          ),
        ),
      ),
    );
  }
}

class _SealPainter extends CustomPainter {
  const _SealPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 1;
    final random = Random(4);
    final path = Path();
    const steps = 27;
    for (var i = 0; i <= steps; i++) {
      final angle = i / steps * 2 * pi;
      final wobble =
          1 + (random.nextDouble() - 0.5) * 0.15 + sin(angle * 5) * 0.03;
      final point = center + Offset(cos(angle), sin(angle)) * (radius * wobble);
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    path.close();

    canvas.drawPath(
      path.shift(const Offset(0, 1.6)),
      Paint()
        ..color = const Color(0x66000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );
    canvas.drawPath(
      path,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-0.35, -0.4),
          colors: [Palette.rustLight, Palette.rust, Palette.rustDark],
          stops: [0.0, 0.6, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: radius * 1.1)),
    );
    canvas.drawCircle(
      center,
      radius * 0.76,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = const Color(0x66FFD9B0),
    );
    canvas.drawCircle(
      center,
      radius * 0.76,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7
        ..color = const Color(0x55602010),
    );
  }

  @override
  bool shouldRepaint(_SealPainter oldDelegate) => false;
}

/// Маленькая чернильная отметка «подключено».
class InkCheck extends StatelessWidget {
  final double size;

  const InkCheck({super.key, this.size = 16});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Palette.rust, width: 1.3),
      ),
      child: Icon(Icons.check, size: size * 0.66, color: Palette.rust),
    );
  }
}
