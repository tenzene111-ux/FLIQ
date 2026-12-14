import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

/// FLIQ's colours, the same as the website's (src/app/globals.css).
abstract final class FliqColors {
  static const purple = Color(0xFF8B5CF6);
  static const magenta = Color(0xFFD946EF);
  static const pink = Color(0xFFEC4899);
  static const blue = Color(0xFF3B82F6);
  static const cyan = Color(0xFF22D3EE);

  static const background = Color(0xFF000000);
  static const surface = Color(0xFF0B0B12);
  static const surface2 = Color(0xFF121218);
  static const surface3 = Color(0xFF191922);
  static const border = Color(0xFF26262F);
  static const muted = Color(0xFF9A9AA8);
  static const like = Color(0xFFFF2D55);
  static const success = Color(0xFF34D399);
  static const warning = Color(0xFFFBBF24);
  static const danger = Color(0xFFF43F5E);

  /// The brand gradient used on the logo, main buttons and highlights.
  static const brandGradient = LinearGradient(
    colors: [purple, magenta, pink],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
}

/// Spacing and corner sizes, so screens line up.
abstract final class FliqSizes {
  static const radiusSm = 10.0;
  static const radius = 14.0;
  static const radiusLg = 20.0;
  static const pad = 16.0;
}

abstract final class FliqTheme {
  static const fontFamily = 'Outfit';

  static ThemeData dark() {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: FliqColors.magenta,
          brightness: Brightness.dark,
        ).copyWith(
          primary: FliqColors.magenta,
          onPrimary: Colors.white,
          secondary: FliqColors.purple,
          tertiary: FliqColors.cyan,
          surface: FliqColors.surface,
          onSurface: Colors.white,
          surfaceContainerLowest: FliqColors.background,
          surfaceContainerLow: FliqColors.surface,
          surfaceContainer: FliqColors.surface2,
          surfaceContainerHigh: FliqColors.surface3,
          surfaceContainerHighest: FliqColors.surface3,
          outline: FliqColors.border,
          outlineVariant: FliqColors.border,
          error: FliqColors.danger,
        );
    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      fontFamily: fontFamily,
      scaffoldBackgroundColor: FliqColors.background,
      splashFactory: InkSparkle.splashFactory,
    );
    final rounded = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(FliqSizes.radius),
    );
    return base.copyWith(
      textTheme: base.textTheme.apply(
        bodyColor: Colors.white,
        displayColor: Colors.white,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: FliqColors.background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        titleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 17,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: FliqColors.magenta,
          foregroundColor: Colors.white,
          minimumSize: const Size(64, 48),
          shape: rounded,
          textStyle: const TextStyle(
            fontFamily: fontFamily,
            fontWeight: FontWeight.w700,
            fontSize: 15,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          minimumSize: const Size(64, 44),
          side: const BorderSide(color: FliqColors.border),
          shape: rounded,
          textStyle: const TextStyle(
            fontFamily: fontFamily,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: FliqColors.magenta,
          textStyle: const TextStyle(
            fontFamily: fontFamily,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: FliqColors.surface2,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        hintStyle: const TextStyle(color: FliqColors.muted),
        labelStyle: const TextStyle(color: FliqColors.muted),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(FliqSizes.radius),
          borderSide: const BorderSide(color: FliqColors.border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(FliqSizes.radius),
          borderSide: const BorderSide(color: FliqColors.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(FliqSizes.radius),
          borderSide: const BorderSide(color: FliqColors.magenta, width: 1.5),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: FliqColors.surface2,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: FliqColors.border,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(FliqSizes.radiusLg),
          ),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: FliqColors.surface2,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FliqSizes.radiusLg),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: FliqColors.surface3,
        contentTextStyle: const TextStyle(
          fontFamily: fontFamily,
          color: Colors.white,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FliqSizes.radius),
        ),
      ),
      tabBarTheme: const TabBarThemeData(
        labelColor: Colors.white,
        unselectedLabelColor: FliqColors.muted,
        indicatorColor: Colors.white,
        dividerColor: FliqColors.border,
        labelStyle: TextStyle(
          fontFamily: fontFamily,
          fontWeight: FontWeight.w700,
        ),
      ),
      dividerTheme: const DividerThemeData(color: FliqColors.border, space: 1),
      listTileTheme: const ListTileThemeData(iconColor: Colors.white),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: FliqColors.surface2,
        side: const BorderSide(color: FliqColors.border),
        shape: const StadiumBorder(),
      ),
      progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: FliqColors.magenta,
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeForwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
        },
      ),
    );
  }
}
