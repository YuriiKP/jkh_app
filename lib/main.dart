import 'package:material_ui/material_ui.dart';

import 'app_theme.dart';
import 'config.dart';
import 'home_screen.dart';

void main() {
  runApp(const JkhApp());
}

class JkhApp extends StatefulWidget {
  const JkhApp({super.key});

  @override
  State<JkhApp> createState() => _JkhAppState();
}

class _JkhAppState extends State<JkhApp> {
  ThemeMode _themeMode = ThemeMode.dark;

  // Темы собираются один раз: новый ThemeData на каждый rebuild заставляет
  // MaterialApp анимировать смену темы и мигать.
  static final _light = buildTheme(dark: false);
  static final _dark = buildTheme(dark: true);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: kBrandName,
      debugShowCheckedModeBanner: false,
      theme: _light,
      darkTheme: _dark,
      themeMode: _themeMode,
      home: HomeScreen(
        onThemeChanged: (dark) {
          setState(() => _themeMode = dark ? ThemeMode.dark : ThemeMode.light);
        },
      ),
    );
  }
}
