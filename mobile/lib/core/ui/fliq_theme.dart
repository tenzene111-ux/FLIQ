import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';

/// FLIQ's colours in the Liquid Glass look: black, white and silver, so the only
/// colour on screen comes from people's videos.
abstract final class FliqColors {
  /// Silvers for icons, lines and text. The names are from the older look.
  static const purple = Color(0xFFA9B2BB);
  static const magenta = Color(0xFFF4F6F8);
  static const pink = Color(0xFFE6E9EC);
  static const blue = Color(0xFF8E98A3);
  static const cyan = Color(0xFFCBD2D9);

  /// Graphite, for shapes that hold white text or icons.
  static const fill = Color(0xFF4F575F);

  /// The ticks of a message that was read.
  static const seen = Color(0xFF7CC4FF);

  static const background = Color(0xFF07080A);
  static const surface = Color(0xFF0E1012);
  static const surface2 = Color(0xFF15181B);
  static const surface3 = Color(0xFF1E2226);
  static const border = Color(0x14FFFFFF);
  static const borderStrong = Color(0x24FFFFFF);
  static const muted = Color(0xFFA6ACB2);
  static const muted2 = Color(0xFF727A82);
  static const like = Color(0xFFFF2D55);
  static const success = Color(0xFF34D399);
  static const warning = Color(0xFFFBBF24);
  static const danger = Color(0xFFF43F5E);

  /// Graphite fades for covers and round marks with white on them.
  static const brandGradient = LinearGradient(
    colors: [Color(0xFF5A636C), Color(0xFF2B3036)],
  );
  static const brandDiagonal = LinearGradient(
    colors: [Color(0xFF636C75), Color(0xFF23282D)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// A new story's ring.
  static const ring = LinearGradient(
    colors: [Colors.white, Color(0xFFB9C1C9)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  /// A faint version for tiles (the "#" boxes on Discover).
  static const brandSoft = LinearGradient(
    colors: [Color(0x33FFFFFF), Color(0x14FFFFFF)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
}

/// Spacing and corner sizes, so screens line up.
abstract final class FliqSizes {
  static const radiusSm = 10.0;
  static const radius = 14.0;
  static const radiusLg = 16.0;
  static const pad = 16.0;
  static const pill = 999.0;
}

abstract final class FliqTheme {
  static const fontFamily = 'Outfit';

  static ThemeData dark() {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: FliqColors.fill,
          brightness: Brightness.dark,
          dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
        ).copyWith(
          primary: FliqColors.magenta,
          onPrimary: Colors.black,
          primaryContainer: Colors.white,
          onPrimaryContainer: Colors.black,
          secondary: FliqColors.purple,
          secondaryContainer: FliqColors.fill,
          onSecondaryContainer: Colors.white,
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
    // Buttons are pills, like the website's.
    const rounded = StadiumBorder();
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
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: Colors.black,
          minimumSize: const Size(64, 48),
          shape: rounded,
          textStyle: const TextStyle(
            fontFamily: fontFamily,
            fontWeight: FontWeight.w600,
            fontSize: 16,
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
            fontSize: 15,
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
          horizontal: 20,
          vertical: 16,
        ),
        hintStyle: const TextStyle(color: FliqColors.muted2),
        labelStyle: const TextStyle(color: FliqColors.muted),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(FliqSizes.pill),
          borderSide: const BorderSide(color: FliqColors.borderStrong),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(FliqSizes.pill),
          borderSide: const BorderSide(color: FliqColors.borderStrong),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(FliqSizes.pill),
          borderSide: const BorderSide(color: FliqColors.purple, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(FliqSizes.pill),
          borderSide: const BorderSide(color: FliqColors.danger),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(FliqSizes.pill),
          borderSide: const BorderSide(color: FliqColors.danger, width: 1.5),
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
        actionTextColor: Colors.white,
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
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? Colors.black
              : FliqColors.muted,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? Colors.white
              : FliqColors.surface3,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected)
              ? Colors.white
              : FliqColors.muted2,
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
