import 'package:material_ui/material_ui.dart';

/// «Пергамент»: тёплая бумага на старом дереве.
///
/// Палитра выведена из страницы подписки ([subscription/index.html]) и
/// подкручена под бумажный лист: чернила вместо чистого чёрного, сургуч
/// вместо алого, золото вместо жёлтого.
abstract final class Palette {
  /// Фон — старое дерево.
  static const wood = Color(0xFF43331F);
  static const woodDark = Color(0xFF1F1810);

  /// Бумага листа и карточек.
  static const parchment = Color(0xFFF2E5C9);
  static const parchmentHover = Color(0xFFF8EEDB);
  static const sheetLight = Color(0xFFF1E2C3);
  static const sheetDark = Color(0xFFE0CBA2);
  static const paperLight = Color(0xFFF8EDD8);
  static const paperDark = Color(0xFFEBD7B0);

  /// Полупрозрачный тон поверх листа — карточки-«наклейки».
  static const cardLight = Color(0x6BFFF6E0);
  static const cardDark = Color(0x55F6E6C4);

  /// Чернила.
  static const ink = Color(0xFF33291B);
  static const inkSoft = Color(0xFF5D4C35);
  static const textMain = ink;
  static const textMuted = Color(0xFF6A5539);
  static const textMutedOnDark = Color(0xFFC2A67E);
  static const textOnDark = Color(0xFFF3E7CE);

  /// Золото/сепия и сургуч.
  static const gold = Color(0xFF9A7040);
  static const goldDark = Color(0xFF6B4E2B);
  static const rust = Color(0xFF8B3A2A);
  static const rustDark = Color(0xFF5E251A);
  static const rustLight = Color(0xFFB2553D);
  static const cream = Color(0xFFF2E5C9);

  /// Статусы — как чернила разных цветов.
  static const active = Color(0xFF4F6B3A);
  static const warning = Color(0xFFA3712F);
  static const danger = Color(0xFF8B3A2A);
  static const disabled = Color(0xFF9A8B71);

  static const borderCard = Color(0x2E5B4528); // rgba(91,69,40,.18)
  static const borderGold = Color(0x669A7040); // rgba(154,112,64,.4)
  static const goldGlow = Color(0x339A7040);
  static const goldDim = Color(0x1F9A7040);

  /// Триколор-закладка сверху.
  static const tricolor = LinearGradient(
    colors: [cream, gold, rust],
    stops: [0.0, 0.55, 1.0],
  );
}

const String kSerif = 'PTSerif';
const String kScript = 'MarckScript';
const String kMono = 'JetBrainsMono';

/// Палитра бумаги внутри темы. Отдельное расширение нужно потому, что при
/// смене темы [ThemeData.lerp] размывает цвета, и сравнение
/// `scaffoldBackgroundColor` с константой в этот момент врёт — интерфейс
/// успевал мигнуть светлым.
class PaperTheme extends ThemeExtension<PaperTheme> {
  final bool dark;
  final Color sheet;
  final Color card;
  final Color wash;

  const PaperTheme({
    required this.dark,
    required this.sheet,
    required this.card,
    required this.wash,
  });

  static const light = PaperTheme(
    dark: false,
    sheet: Palette.sheetLight,
    card: Palette.paperLight,
    wash: Palette.cardLight,
  );

  static const night = PaperTheme(
    dark: true,
    sheet: Palette.sheetDark,
    card: Palette.paperDark,
    wash: Palette.cardDark,
  );

  @override
  PaperTheme copyWith({bool? dark, Color? sheet, Color? card, Color? wash}) =>
      PaperTheme(
        dark: dark ?? this.dark,
        sheet: sheet ?? this.sheet,
        card: card ?? this.card,
        wash: wash ?? this.wash,
      );

  @override
  PaperTheme lerp(ThemeExtension<PaperTheme>? other, double t) {
    if (other is! PaperTheme) return this;
    return PaperTheme(
      dark: t < 0.5 ? dark : other.dark,
      sheet: Color.lerp(sheet, other.sheet, t)!,
      card: Color.lerp(card, other.card, t)!,
      wash: Color.lerp(wash, other.wash, t)!,
    );
  }
}

PaperTheme _paper(BuildContext context) =>
    Theme.of(context).extension<PaperTheme>() ?? PaperTheme.light;

/// Тёмная тема — та же бумага, но при свече: дерево почти чёрное.
bool paperIsDark(BuildContext context) => _paper(context).dark;

Color paperColor(BuildContext context) => _paper(context).sheet;

Color paperWash(BuildContext context) => _paper(context).wash;

/// Опаковая бумага — для диалогов и поверхностей.
Color cardColor(BuildContext context) => _paper(context).card;

ThemeData buildTheme({required bool dark}) {
  final sheet = dark ? Palette.sheetDark : Palette.sheetLight;
  final paper = dark ? Palette.paperDark : Palette.paperLight;
  final wash = dark ? Palette.cardDark : Palette.cardLight;
  final muted = dark ? Palette.textMuted : Palette.textMuted;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: Palette.rust,
        brightness: Brightness.light,
      ).copyWith(
        primary: Palette.rust,
        onPrimary: Palette.textOnDark,
        primaryContainer: Palette.rustDark,
        onPrimaryContainer: Palette.textOnDark,
        secondary: Palette.gold,
        onSecondary: Palette.textOnDark,
        secondaryContainer: Palette.goldDim,
        onSecondaryContainer: Palette.ink,
        error: Palette.danger,
        onError: Palette.textOnDark,
        surface: sheet,
        onSurface: Palette.ink,
        surfaceContainerHighest: paper,
        onSurfaceVariant: muted,
        outline: Palette.borderGold,
        outlineVariant: Palette.borderCard,
        shadow: Colors.black,
        inverseSurface: Palette.woodDark,
        onInverseSurface: Palette.textOnDark,
        inversePrimary: Palette.gold,
      );

  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamily: kSerif,
  );
  final ink = Palette.ink;
  final text = base.textTheme.apply(
    fontFamily: kSerif,
    bodyColor: ink,
    displayColor: ink,
  );
  final buttonText = const TextStyle(
    fontFamily: kSerif,
    fontWeight: FontWeight.w700,
    letterSpacing: 1.1,
    fontSize: 14,
  );

  return base.copyWith(
    extensions: [dark ? PaperTheme.night : PaperTheme.light],
    scaffoldBackgroundColor: dark ? Palette.woodDark : Palette.wood,
    canvasColor: sheet,
    splashColor: Palette.goldGlow,
    highlightColor: Palette.goldDim,
    hoverColor: Palette.goldDim,
    textTheme: text.copyWith(
      displaySmall: text.displaySmall?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
      ),
      headlineMedium: text.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
      ),
      titleLarge: text.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
      titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w700),
      bodyMedium: text.bodyMedium?.copyWith(fontSize: 15, height: 1.4),
      bodySmall: text.bodySmall?.copyWith(
        fontSize: 12.5,
        color: Palette.textMuted,
      ),
      labelLarge: text.labelLarge?.copyWith(
        fontSize: 14.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.0,
      ),
      labelSmall: text.labelSmall?.copyWith(
        fontSize: 11.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.3,
      ),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: Palette.ink,
      elevation: 0,
    ),
    iconTheme: const IconThemeData(color: Palette.inkSoft, size: 22),
    cardTheme: CardThemeData(
      color: wash,
      elevation: 0,
      margin: EdgeInsets.zero,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.black54,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(3),
        side: const BorderSide(color: Palette.borderCard),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: Palette.borderCard,
      thickness: 1,
      space: 24,
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: Palette.inkSoft,
      textColor: Palette.ink,
      subtitleTextStyle: TextStyle(
        fontFamily: kSerif,
        color: Palette.textMuted,
        fontSize: 13.5,
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: wash,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      hintStyle: const TextStyle(
        fontFamily: kSerif,
        fontStyle: FontStyle.italic,
        color: Palette.textMuted,
      ),
      labelStyle: const TextStyle(
        fontFamily: kSerif,
        fontStyle: FontStyle.italic,
        color: Palette.textMuted,
      ),
      border: _inputBorder(Palette.borderGold),
      enabledBorder: _inputBorder(Palette.borderGold),
      focusedBorder: _inputBorder(Palette.gold, width: 1.4),
      errorBorder: _inputBorder(Palette.danger),
      focusedErrorBorder: _inputBorder(Palette.danger, width: 1.4),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: Palette.rust,
        foregroundColor: Palette.textOnDark,
        disabledBackgroundColor: Palette.disabled.withValues(alpha: 0.35),
        disabledForegroundColor: Palette.inkSoft.withValues(alpha: 0.6),
        elevation: 2,
        shadowColor: Colors.black.withValues(alpha: 0.5),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        textStyle: buttonText,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(3),
          side: const BorderSide(color: Palette.rustDark),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: Palette.ink,
        side: const BorderSide(color: Palette.borderGold),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        textStyle: buttonText,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: Palette.goldDark,
        textStyle: buttonText,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: Palette.inkSoft),
    ),
    floatingActionButtonTheme: const FloatingActionButtonThemeData(
      backgroundColor: Palette.rust,
      foregroundColor: Palette.textOnDark,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: paper,
      surfaceTintColor: Colors.transparent,
      elevation: 10,
      shadowColor: Colors.black.withValues(alpha: 0.6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
        side: const BorderSide(color: Palette.borderGold),
      ),
      titleTextStyle: const TextStyle(
        fontFamily: kSerif,
        fontWeight: FontWeight.w700,
        fontSize: 22,
        color: Palette.ink,
      ),
      contentTextStyle: const TextStyle(
        fontFamily: kSerif,
        fontSize: 15,
        height: 1.4,
        color: Palette.ink,
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Palette.rust
            : Palette.paperDark,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Palette.rust.withValues(alpha: 0.35)
            : Palette.borderCard,
      ),
      trackOutlineColor: const WidgetStatePropertyAll(Palette.borderGold),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: Palette.woodDark,
      contentTextStyle: const TextStyle(
        fontFamily: kSerif,
        color: Palette.textOnDark,
      ),
      actionTextColor: Palette.cream,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(3),
        side: const BorderSide(color: Palette.borderGold),
      ),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: Palette.rust,
      linearTrackColor: Palette.borderCard,
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: Palette.rust,
      selectionColor: Palette.goldGlow,
      selectionHandleColor: Palette.rust,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: Palette.woodDark,
        borderRadius: BorderRadius.circular(2),
        border: Border.all(color: Palette.borderGold),
      ),
      textStyle: const TextStyle(
        fontFamily: kSerif,
        fontSize: 12,
        color: Palette.textOnDark,
      ),
    ),
  );
}

OutlineInputBorder _inputBorder(Color color, {double width = 1}) {
  return OutlineInputBorder(
    borderRadius: BorderRadius.circular(3),
    borderSide: BorderSide(color: color, width: width),
  );
}

/// Стиль «моно» для чисел/меток — цифры на бумаге.
TextStyle monoStyle(BuildContext context, {double? size, FontWeight? weight}) {
  return TextStyle(
    fontFamily: kMono,
    fontSize: size,
    fontWeight: weight,
    color: Theme.of(context).textTheme.bodyMedium?.color,
  );
}
