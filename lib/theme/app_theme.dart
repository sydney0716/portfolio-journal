import 'package:flutter/material.dart';

class AppTheme {
  static const background = Color(0xFF0B0F14);
  static const surface = Color(0xFF121922);
  static const surfaceAlt = Color(0xFF182230);
  static const surfaceHover = Color(0xFF1D2938);
  static const border = Color(0xFF263241);
  static const borderStrong = Color(0xFF3A4A5F);
  static const textMuted = Color(0xFF9BA8B7);
  static const positive = Color(0xFF28C76F);
  static const negative = Color(0xFFFF5C6C);
  static const accent = Color(0xFF49A7FF);
  static const amber = Color(0xFFF4B740);

  static ThemeData dark() {
    final baseScheme = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: Brightness.dark,
      surface: surface,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: background,
      focusColor: accent.withValues(alpha: 0.26),
      hoverColor: Colors.white.withValues(alpha: 0.04),
      splashColor: accent.withValues(alpha: 0.14),
      colorScheme: baseScheme.copyWith(
        primary: accent,
        secondary: amber,
        surface: surface,
        surfaceContainerHighest: surfaceAlt,
        outline: borderStrong,
        error: negative,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: background,
        foregroundColor: Colors.white,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      ),
      cardTheme: const CardThemeData(
        color: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
      ),
      dividerTheme: const DividerThemeData(color: border, thickness: 1),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceAlt,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: border),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 12,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: accent, width: 1.4),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 42),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 40),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(40, 40),
          foregroundColor: textMuted,
          hoverColor: surfaceHover,
          focusColor: accent.withValues(alpha: 0.24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        ),
      ),
      navigationRailTheme: const NavigationRailThemeData(
        backgroundColor: Color(0xFF0F151D),
        selectedIconTheme: IconThemeData(color: accent),
        unselectedIconTheme: IconThemeData(color: textMuted),
        selectedLabelTextStyle: TextStyle(color: Colors.white),
        unselectedLabelTextStyle: TextStyle(color: textMuted),
        indicatorColor: Color(0xFF1E3347),
        minWidth: 78,
        minExtendedWidth: 220,
      ),
      navigationDrawerTheme: const NavigationDrawerThemeData(
        backgroundColor: Color(0xFF0F151D),
        indicatorColor: Color(0xFF1E3347),
      ),
      navigationBarTheme: const NavigationBarThemeData(
        backgroundColor: Color(0xFF0F151D),
        indicatorColor: Color(0xFF1E3347),
      ),
      listTileTheme: const ListTileThemeData(
        dense: true,
        minLeadingWidth: 24,
        iconColor: textMuted,
        contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: surfaceAlt,
        selectedColor: const Color(0xFF1E3347),
        disabledColor: surface,
        side: const BorderSide(color: border),
        labelStyle: const TextStyle(fontSize: 12),
        secondaryLabelStyle: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: accent,
        inactiveTrackColor: surfaceAlt,
        thumbColor: accent,
        overlayColor: accent.withValues(alpha: 0.18),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 450),
        showDuration: const Duration(seconds: 4),
        preferBelow: false,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: const Color(0xFF202B39),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: borderStrong),
        ),
        textStyle: const TextStyle(color: Colors.white, fontSize: 12),
      ),
      textTheme: const TextTheme(
        headlineMedium: TextStyle(fontSize: 28, fontWeight: FontWeight.w700),
        titleLarge: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
        titleMedium: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        bodyMedium: TextStyle(fontSize: 14),
        bodySmall: TextStyle(fontSize: 12, color: textMuted),
        labelMedium: TextStyle(fontSize: 12, color: textMuted),
      ),
      dataTableTheme: const DataTableThemeData(
        headingTextStyle: TextStyle(
          color: textMuted,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
        dataTextStyle: TextStyle(fontSize: 13),
        dividerThickness: 0.7,
        horizontalMargin: 14,
        columnSpacing: 22,
        headingRowHeight: 42,
        dataRowMinHeight: 42,
        dataRowMaxHeight: 50,
      ),
    );
  }
}
