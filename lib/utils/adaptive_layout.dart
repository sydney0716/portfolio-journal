import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

enum AppSizeClass { compact, wide, desktop }

class AdaptiveLayout {
  const AdaptiveLayout._({
    required this.width,
    required this.platform,
    required this.sizeClass,
  });

  static const wideMinWidth = 700.0;
  static const desktopMinWidth = 1100.0;
  static const extendedRailMinWidth = 1180.0;

  final double width;
  final TargetPlatform platform;
  final AppSizeClass sizeClass;

  static AdaptiveLayout of(BuildContext context, {double? width}) {
    final effectiveWidth = width ?? MediaQuery.sizeOf(context).width;
    final platform = Theme.of(context).platform;
    final desktopPlatform = _isDesktopPlatform(platform);
    final sizeClass = desktopPlatform && effectiveWidth >= desktopMinWidth
        ? AppSizeClass.desktop
        : effectiveWidth >= wideMinWidth
        ? AppSizeClass.wide
        : AppSizeClass.compact;

    return AdaptiveLayout._(
      width: effectiveWidth,
      platform: platform,
      sizeClass: sizeClass,
    );
  }

  bool get isCompact => sizeClass == AppSizeClass.compact;
  bool get isWide => sizeClass == AppSizeClass.wide;
  bool get isDesktop => sizeClass == AppSizeClass.desktop;
  bool get isDesktopPlatform => _isDesktopPlatform(platform);
  bool get useNavigationRail => !isCompact;
  bool get useExtendedRail => isDesktop && width >= extendedRailMinWidth;
  bool get useTwoColumnPanels => isDesktop || width >= 900;

  EdgeInsets get screenPadding {
    return switch (sizeClass) {
      AppSizeClass.compact => const EdgeInsets.all(10),
      AppSizeClass.wide => const EdgeInsets.all(16),
      AppSizeClass.desktop => const EdgeInsets.all(24),
    };
  }

  double get sectionGap {
    return switch (sizeClass) {
      AppSizeClass.compact => 12,
      AppSizeClass.wide => 16,
      AppSizeClass.desktop => 20,
    };
  }

  double get appBarHeight {
    return switch (sizeClass) {
      AppSizeClass.compact => 56,
      AppSizeClass.wide => 58,
      AppSizeClass.desktop => 64,
    };
  }

  AdaptiveTableMetrics get tableMetrics {
    return switch (sizeClass) {
      AppSizeClass.compact => const AdaptiveTableMetrics._(
        sizeClass: AppSizeClass.compact,
        columnSpacing: 10,
        horizontalMargin: 6,
        headingRowHeight: 34,
        dataRowMinHeight: 36,
        dataRowMaxHeight: 44,
        assetColumnWidth: 132,
        memoColumnWidth: 150,
        headingFontSize: 11,
        dataFontSize: 12,
      ),
      AppSizeClass.wide => const AdaptiveTableMetrics._(
        sizeClass: AppSizeClass.wide,
        columnSpacing: 18,
        horizontalMargin: 10,
        headingRowHeight: 38,
        dataRowMinHeight: 44,
        dataRowMaxHeight: 54,
        assetColumnWidth: 170,
        memoColumnWidth: 220,
        headingFontSize: 12,
        dataFontSize: 13,
      ),
      AppSizeClass.desktop => const AdaptiveTableMetrics._(
        sizeClass: AppSizeClass.desktop,
        columnSpacing: 28,
        horizontalMargin: 12,
        headingRowHeight: 42,
        dataRowMinHeight: 58,
        dataRowMaxHeight: 66,
        assetColumnWidth: 210,
        memoColumnWidth: 280,
        headingFontSize: 12,
        dataFontSize: 13,
      ),
    };
  }

  static bool _isDesktopPlatform(TargetPlatform platform) {
    return switch (platform) {
      TargetPlatform.macOS ||
      TargetPlatform.windows ||
      TargetPlatform.linux => true,
      TargetPlatform.android ||
      TargetPlatform.iOS ||
      TargetPlatform.fuchsia => false,
    };
  }
}

class AdaptiveTableMetrics {
  const AdaptiveTableMetrics._({
    required this.sizeClass,
    required this.columnSpacing,
    required this.horizontalMargin,
    required this.headingRowHeight,
    required this.dataRowMinHeight,
    required this.dataRowMaxHeight,
    required this.assetColumnWidth,
    required this.memoColumnWidth,
    required this.headingFontSize,
    required this.dataFontSize,
  });

  final AppSizeClass sizeClass;
  final double columnSpacing;
  final double horizontalMargin;
  final double headingRowHeight;
  final double dataRowMinHeight;
  final double dataRowMaxHeight;
  final double assetColumnWidth;
  final double memoColumnWidth;
  final double headingFontSize;
  final double dataFontSize;

  double minWidth({
    required double compact,
    required double wide,
    required double desktop,
  }) {
    return switch (sizeClass) {
      AppSizeClass.compact => compact,
      AppSizeClass.wide => wide,
      AppSizeClass.desktop => desktop,
    };
  }

  TextStyle get headingTextStyle => TextStyle(
    color: AppTheme.textMuted,
    fontSize: headingFontSize,
    fontWeight: FontWeight.w700,
  );

  TextStyle get dataTextStyle => TextStyle(fontSize: dataFontSize);
}
