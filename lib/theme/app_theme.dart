import 'package:flutter/material.dart';

/// Design tokens and the app theme. See DESIGN.md for usage rules.
class AppTheme {
  // Neutrals.
  static const background = Color(0xFF111113);
  static const surface = Color(0xFF18181B);
  static const surfaceAlt = Color(0xFF202024);
  static const surfaceHover = Color(0xFF27272C);
  static const border = Color(0xFF2A2A30);
  static const borderStrong = Color(0xFF3C3C44);

  // Text.
  static const text = Color(0xFFECECEF);
  static const textMuted = Color(0xFF9D9DA6);
  static const textSubtle = Color(0xFF6C6C75);

  // Meaning.
  static const accent = Color(0xFF8DA9F4);
  static const positive = Color(0xFF4CB782);
  static const negative = Color(0xFFE5625C);
  static const amber = Color(0xFFD9A441);

  static Color changeColor(double value) {
    if (value > 0) return positive;
    if (value < 0) return negative;
    return textMuted;
  }

  /// Category colors for charts. Never gain/loss colors.
  static const chartPalette = [
    Color(0xFF8DA9F4),
    Color(0xFFC9A27A),
    Color(0xFF7FC4B8),
    Color(0xFFB79AE0),
    Color(0xFFD98F8F),
    Color(0xFFA7B37A),
    Color(0xFF8E8E98),
  ];

  // Spacing scale.
  static const space4 = 4.0;
  static const space8 = 8.0;
  static const space12 = 12.0;
  static const space16 = 16.0;
  static const space24 = 24.0;
  static const space32 = 32.0;

  // Shape.
  static const radiusSmall = 6.0;
  static const radius = 10.0;

  static const _tabular = [FontFeature.tabularFigures()];

  static const textTheme = TextTheme(
    headlineMedium: TextStyle(
      fontSize: 28,
      height: 1.15,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.4,
      color: text,
      fontFeatures: _tabular,
    ),
    titleLarge: TextStyle(
      fontSize: 20,
      height: 1.25,
      fontWeight: FontWeight.w600,
      letterSpacing: -0.2,
      color: text,
      fontFeatures: _tabular,
    ),
    titleMedium: TextStyle(
      fontSize: 15,
      height: 1.3,
      fontWeight: FontWeight.w600,
      color: text,
      fontFeatures: _tabular,
    ),
    titleSmall: TextStyle(
      fontSize: 13,
      height: 1.3,
      fontWeight: FontWeight.w600,
      color: text,
      fontFeatures: _tabular,
    ),
    bodyLarge: TextStyle(
      fontSize: 15,
      height: 1.4,
      color: text,
      fontFeatures: _tabular,
    ),
    bodyMedium: TextStyle(
      fontSize: 14,
      height: 1.4,
      color: text,
      fontFeatures: _tabular,
    ),
    bodySmall: TextStyle(
      fontSize: 12,
      height: 1.35,
      color: textMuted,
      fontFeatures: _tabular,
    ),
    labelLarge: TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w500,
      color: text,
    ),
    labelMedium: TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: textMuted,
    ),
    labelSmall: TextStyle(
      fontSize: 11,
      fontWeight: FontWeight.w500,
      color: textSubtle,
      fontFeatures: _tabular,
    ),
  );

  static ThemeData dark() {
    final smallShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radiusSmall),
    );
    OutlineInputBorder inputBorder(Color color, [double width = 1]) {
      return OutlineInputBorder(
        borderRadius: BorderRadius.circular(radiusSmall),
        borderSide: BorderSide(color: color, width: width),
      );
    }

    const colorScheme = ColorScheme.dark(
      primary: accent,
      onPrimary: background,
      secondary: textMuted,
      onSecondary: background,
      tertiary: amber,
      surface: surface,
      onSurface: text,
      onSurfaceVariant: textMuted,
      surfaceContainerLowest: background,
      surfaceContainerLow: surface,
      surfaceContainer: surface,
      surfaceContainerHigh: surfaceAlt,
      surfaceContainerHighest: surfaceAlt,
      outline: borderStrong,
      outlineVariant: border,
      error: negative,
      onError: background,
      secondaryContainer: surfaceAlt,
      onSecondaryContainer: text,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: background,
      canvasColor: background,
      textTheme: textTheme,
      focusColor: accent.withValues(alpha: 0.18),
      hoverColor: Colors.white.withValues(alpha: 0.035),
      splashFactory: NoSplash.splashFactory,
      highlightColor: Colors.white.withValues(alpha: 0.04),
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge,
      ),
      cardTheme: const CardThemeData(
        color: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: const BorderSide(color: border),
        ),
        titleTextStyle: textTheme.titleLarge,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radiusSmall),
          side: const BorderSide(color: border),
        ),
        textStyle: textTheme.bodyMedium,
      ),
      dividerTheme: const DividerThemeData(
        color: border,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceAlt,
        labelStyle: textTheme.labelMedium,
        hintStyle: textTheme.bodyMedium?.copyWith(color: textSubtle),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: space12,
          vertical: space12,
        ),
        border: inputBorder(Colors.transparent),
        enabledBorder: inputBorder(Colors.transparent),
        focusedBorder: inputBorder(borderStrong),
        errorBorder: inputBorder(negative),
        focusedErrorBorder: inputBorder(negative),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: text,
          foregroundColor: background,
          disabledBackgroundColor: surfaceAlt,
          disabledForegroundColor: textSubtle,
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: space16),
          shape: smallShape,
          textStyle: textTheme.labelLarge,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: text,
          side: const BorderSide(color: borderStrong),
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: space16),
          shape: smallShape,
          textStyle: textTheme.labelLarge,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: text,
          minimumSize: const Size(0, 36),
          padding: const EdgeInsets.symmetric(horizontal: space12),
          shape: smallShape,
          textStyle: textTheme.labelLarge,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(36, 36),
          foregroundColor: textMuted,
          hoverColor: surfaceHover,
          focusColor: accent.withValues(alpha: 0.18),
          shape: smallShape,
        ),
      ),
      iconTheme: const IconThemeData(color: textMuted, size: 20),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: background,
        selectedIconTheme: const IconThemeData(color: text, size: 20),
        unselectedIconTheme: const IconThemeData(color: textMuted, size: 20),
        selectedLabelTextStyle: textTheme.labelLarge,
        unselectedLabelTextStyle: textTheme.labelLarge?.copyWith(
          color: textMuted,
        ),
        indicatorColor: surfaceAlt,
        indicatorShape: smallShape,
        minWidth: 72,
        minExtendedWidth: 208,
      ),
      navigationDrawerTheme: NavigationDrawerThemeData(
        backgroundColor: background,
        surfaceTintColor: Colors.transparent,
        indicatorColor: surfaceAlt,
        indicatorShape: smallShape,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: background,
        surfaceTintColor: Colors.transparent,
        indicatorColor: surfaceAlt,
        elevation: 0,
        labelTextStyle: WidgetStatePropertyAll(textTheme.labelMedium),
      ),
      listTileTheme: ListTileThemeData(
        dense: true,
        minLeadingWidth: 24,
        iconColor: textMuted,
        textColor: text,
        shape: smallShape,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: space12,
          vertical: 2,
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: Colors.transparent,
        selectedColor: surfaceAlt,
        disabledColor: Colors.transparent,
        side: const BorderSide(color: border),
        labelStyle: textTheme.labelMedium,
        secondaryLabelStyle: textTheme.labelMedium?.copyWith(color: text),
        checkmarkColor: text,
        shape: smallShape,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          visualDensity: VisualDensity.compact,
          textStyle: WidgetStatePropertyAll(textTheme.labelMedium),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.selected) ? text : textMuted,
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? surfaceAlt
                : Colors.transparent,
          ),
          side: const WidgetStatePropertyAll(BorderSide(color: border)),
          shape: WidgetStatePropertyAll(smallShape),
        ),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: textMuted,
        linearTrackColor: surfaceAlt,
      ),
      scrollbarTheme: ScrollbarThemeData(
        thumbColor: WidgetStatePropertyAll(
          Colors.white.withValues(alpha: 0.14),
        ),
        radius: const Radius.circular(4),
        thickness: const WidgetStatePropertyAll(6),
      ),
      tooltipTheme: TooltipThemeData(
        waitDuration: const Duration(milliseconds: 450),
        showDuration: const Duration(seconds: 4),
        preferBelow: false,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: surfaceAlt,
          borderRadius: BorderRadius.circular(radiusSmall),
          border: Border.all(color: border),
        ),
        textStyle: textTheme.bodySmall?.copyWith(color: text),
      ),
      dataTableTheme: DataTableThemeData(
        headingTextStyle: textTheme.labelMedium,
        dataTextStyle: textTheme.bodyMedium,
        dividerThickness: 1,
        horizontalMargin: space12,
        columnSpacing: space24,
        headingRowHeight: 36,
        dataRowMinHeight: 44,
        dataRowMaxHeight: 52,
      ),
    );
  }
}
