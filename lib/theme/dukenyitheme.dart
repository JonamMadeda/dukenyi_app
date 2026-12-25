import 'package:material_ui/material_ui.dart';

import 'dukenyicolors.dart';
import 'dukenyisizes.dart';

class DukenyiTheme {
  static ThemeData? _light;

  // Built once: constructing ThemeData (incl. ColorScheme.fromSeed) on
  // every access re-ran on each MaterialApp build.
  static ThemeData get light => _light ??= ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: DukenyiColors.primary,
          primary: DukenyiColors.primary,
          // Pin the paired "on" colours instead of inheriting whatever
          // the seed palette derives: text/icons sitting on primary
          // brown, error red or the accent must always be white.
          onPrimary: Colors.white,
          onError: Colors.white,
          surface: DukenyiColors.background,
          error: DukenyiColors.error,
        ),
        scaffoldBackgroundColor: DukenyiColors.background,
        appBarTheme: const AppBarTheme(
          backgroundColor: DukenyiColors.primary,
          foregroundColor: Colors.white,
          titleTextStyle: TextStyle(
            fontFamily: 'Inter',
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
          ),
          toolbarTextStyle: TextStyle(
            fontFamily: 'Inter',
            color: Colors.white,
            fontSize: 14,
            height: 1.4,
          ),
        ),
        // All button types share one global height (DukenyiSizes) so
        // filled, outlined and text buttons line up visually; light
        // buttons carry the brown as their foreground.
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: DukenyiColors.primary,
            // White on brown, explicitly: never rely on the scheme's
            // derived onPrimary for the label/icon colour here.
            foregroundColor: Colors.white,
            minimumSize: const Size(48, DukenyiSizes.buttonHeight),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            foregroundColor: DukenyiColors.primary,
            minimumSize: const Size(48, DukenyiSizes.buttonHeight),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: DukenyiColors.primary,
            minimumSize: const Size(48, DukenyiSizes.buttonHeight),
          ),
        ),
        segmentedButtonTheme: SegmentedButtonThemeData(
          style: SegmentedButton.styleFrom(
            minimumSize: const Size(48, DukenyiSizes.buttonHeight),
          ),
        ),
        iconButtonTheme: IconButtonThemeData(
          style: IconButton.styleFrom(
            minimumSize: const Size(
                DukenyiSizes.iconButtonSize, DukenyiSizes.iconButtonSize),
          ),
        ),
        chipTheme: const ChipThemeData(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        ),
        floatingActionButtonTheme: const FloatingActionButtonThemeData(
          backgroundColor: DukenyiColors.accent,
          foregroundColor: Colors.white,
        ),
        // Every loading spinner (circular, linear and the
        // pull-to-refresh indicator) is theme brown, explicitly.
        // Left unset these fall back to colorScheme.primary, which
        // is purple (#6750A4) under the default unthemed MaterialApp
        // theme -- the purple spinner seen on the loading screens.
        progressIndicatorTheme: const ProgressIndicatorThemeData(
          color: DukenyiColors.primary,
        ),
        // One field look everywhere: same radius and border colours
        // for every text field, dropdown and search field. Dense
        // search fields opt in with DukenyiSizes.searchFieldPadding.
        inputDecorationTheme: const InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius:
                BorderRadius.all(Radius.circular(DukenyiSizes.fieldRadius)),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius:
                BorderRadius.all(Radius.circular(DukenyiSizes.fieldRadius)),
            borderSide: BorderSide(color: DukenyiColors.border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius:
                BorderRadius.all(Radius.circular(DukenyiSizes.fieldRadius)),
            borderSide: BorderSide(color: DukenyiColors.primary, width: 2),
          ),
        ),
        textTheme: const TextTheme(
          headlineSmall: TextStyle(
            fontFamily: 'Inter',
            color: DukenyiColors.textPrimary,
            fontSize: 24,
            height: 1.25,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.4,
          ),
          titleLarge: TextStyle(
            fontFamily: 'Inter',
            color: DukenyiColors.textPrimary,
            fontSize: 20,
            height: 1.3,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.2,
          ),
          titleMedium: TextStyle(
            fontFamily: 'Inter',
            color: DukenyiColors.textPrimary,
            fontSize: 17,
            height: 1.35,
            fontWeight: FontWeight.w600,
            letterSpacing: -0.1,
          ),
          titleSmall: TextStyle(
            fontFamily: 'Inter',
            color: DukenyiColors.textPrimary,
            fontSize: 15,
            height: 1.4,
            fontWeight: FontWeight.w600,
          ),
          bodyLarge: TextStyle(
            fontFamily: 'Inter',
            color: DukenyiColors.textPrimary,
            fontSize: 16,
            height: 1.45,
          ),
          bodyMedium: TextStyle(
            fontFamily: 'Inter',
            color: DukenyiColors.textPrimary,
            fontSize: 14,
            height: 1.45,
          ),
          bodySmall: TextStyle(
            fontFamily: 'Inter',
            color: DukenyiColors.textSecondary,
            fontSize: 13,
            height: 1.4,
          ),
          labelLarge: TextStyle(
            fontFamily: 'Inter',
            color: DukenyiColors.textPrimary,
            fontSize: 14,
            height: 1.3,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.1,
          ),
          labelMedium: TextStyle(
            fontFamily: 'Inter',
            color: DukenyiColors.textSecondary,
            fontSize: 12,
            height: 1.35,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.5,
          ),
          labelSmall: TextStyle(
            fontFamily: 'Inter',
            color: DukenyiColors.textSecondary,
            fontSize: 11,
            height: 1.35,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.8,
          ),
        ),
      );
}
