import 'package:flutter/material.dart';

import 'ui/shell.dart';

/// Dark by default, with a small accent set borrowed from the catalogue icons:
/// violet for actions, teal for "downloaded and local".
class SynthetiqApp extends StatelessWidget {
  const SynthetiqApp({super.key});

  static const Color _violet = Color(0xFF7C6CF0);
  static const Color _teal = Color(0xFF39D2A4);
  static const Color _surface = Color(0xFF12131A);

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Synthetiq',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      theme: _theme(),
      darkTheme: _theme(),
      home: const Shell(),
    );
  }

  ThemeData _theme() {
    final scheme = ColorScheme.fromSeed(
      seedColor: _violet,
      brightness: Brightness.dark,
    ).copyWith(primary: _violet, secondary: _teal, surface: _surface);

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: const Color(0xFF0B0C10),
      appBarTheme: const AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
      ),
      cardTheme: CardTheme(
        color: _surface,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        clipBehavior: Clip.antiAlias,
      ),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
      listTileTheme: const ListTileThemeData(iconColor: Colors.white70),
      dividerTheme: DividerThemeData(
        color: Colors.white.withValues(alpha: 0.06),
        thickness: 1,
      ),
    );
  }
}
