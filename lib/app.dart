import 'package:flutter/material.dart';

import 'ui/shell.dart';

/// Dark by default, with a small accent set borrowed from the catalogue icons:
/// violet for actions, teal for "downloaded and local".
///
/// Kept deliberately plain. `CardTheme`/`CardThemeData` and `Color.withValues`
/// have both changed shape across recent Flutter releases, and this source has
/// never been analyzed on a real SDK; stable APIs only.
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
      dividerTheme: const DividerThemeData(
        color: Color(0x14FFFFFF),
        thickness: 1,
      ),
      snackBarTheme: const SnackBarThemeData(behavior: SnackBarBehavior.floating),
      listTileTheme: const ListTileThemeData(iconColor: Colors.white70),
    );
  }
}
