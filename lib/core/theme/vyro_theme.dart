import 'package:flutter/material.dart';
import 'vyro_colors.dart';
import 'vyro_dimensions.dart';
import 'vyro_typography.dart';

class VyroTheme {
  VyroTheme._();

  static ThemeData get dark => buildDark();
  static ThemeData get light => buildLight();

  static ThemeData buildDark({
    bool amoled = false,
    bool reduceAnimations = false,
  }) {
    final background =
        amoled ? VyroColors.amoledBackground : VyroColors.obsidian;
    final surface = amoled ? VyroColors.amoledSurface : VyroColors.slate;
    final elevated = amoled ? VyroColors.amoledElevated : VyroColors.graphite;
    final border = amoled ? VyroColors.amoledBorder : VyroColors.border;

    const scheme = ColorScheme.dark(
      primary: VyroColors.mintPulse,
      onPrimary: VyroColors.onMint,
      secondary: VyroColors.mintPulse,
      onSecondary: VyroColors.onMint,
      surface: VyroColors.slate,
      onSurface: VyroColors.ice,
      error: VyroColors.error,
      onError: VyroColors.white,
      outline: VyroColors.border,
    );

    final tokens = VyroThemeTokens(
      background: background,
      surface: surface,
      elevated: elevated,
      primary: VyroColors.mintPulse,
      onPrimary: VyroColors.onMint,
      success: VyroColors.success,
      error: VyroColors.error,
      warning: VyroColors.warning,
      textPrimary: VyroColors.ice,
      textSecondary: VyroColors.mist,
      border: border,
      disabled: VyroColors.darkDisabled,
      progressTrack: VyroColors.darkProgressTrack,
      isDark: true,
      isAmoled: amoled,
      reduceAnimations: reduceAnimations,
    );

    return _buildTheme(
      scheme: scheme.copyWith(surface: surface, outline: border),
      tokens: tokens,
    );
  }

  static ThemeData buildLight({
    bool reduceAnimations = false,
  }) {
    const scheme = ColorScheme.light(
      primary: VyroColors.lightMint,
      onPrimary: VyroColors.lightOnMint,
      secondary: VyroColors.lightMint,
      onSecondary: VyroColors.lightOnMint,
      surface: VyroColors.lightSurface,
      onSurface: VyroColors.lightTextPrimary,
      error: VyroColors.lightError,
      onError: VyroColors.white,
      outline: VyroColors.lightBorder,
    );

    const tokens = VyroThemeTokens.defaultLight;

    return _buildTheme(
      scheme: scheme,
      tokens: tokens.copyWith(reduceAnimations: reduceAnimations),
    );
  }

  static ThemeData _buildTheme({
    required ColorScheme scheme,
    required VyroThemeTokens tokens,
  }) {
    final typography = ThemeData(useMaterial3: true).textTheme;

    return ThemeData(
      useMaterial3: true,
      brightness: tokens.isDark ? Brightness.dark : Brightness.light,
      colorScheme: scheme,
      scaffoldBackgroundColor: tokens.background,
      dividerColor: tokens.border,
      disabledColor: tokens.disabled,
      extensions: [tokens],
      pageTransitionsTheme: tokens.reduceAnimations
          ? const PageTransitionsTheme(
              builders: {
                TargetPlatform.android: _NoAnimationPageTransitionsBuilder(),
                TargetPlatform.iOS: _NoAnimationPageTransitionsBuilder(),
              },
            )
          : const PageTransitionsTheme(
              builders: {
                TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
                TargetPlatform.iOS: FadeUpwardsPageTransitionsBuilder(),
              },
            ),
      textTheme: typography.copyWith(
        headlineLarge:
            VyroTypography.headingLarge.copyWith(color: tokens.textPrimary),
        headlineMedium:
            VyroTypography.headingMedium.copyWith(color: tokens.textPrimary),
        titleLarge:
            VyroTypography.headingMedium.copyWith(color: tokens.textPrimary),
        titleMedium:
            VyroTypography.headingSmall.copyWith(color: tokens.textPrimary),
        bodyLarge: VyroTypography.bodyLarge.copyWith(color: tokens.textPrimary),
        bodyMedium:
            VyroTypography.bodyMedium.copyWith(color: tokens.textPrimary),
        bodySmall:
            VyroTypography.bodySmall.copyWith(color: tokens.textSecondary),
        labelLarge: VyroTypography.label.copyWith(color: tokens.textPrimary),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: tokens.background,
        foregroundColor: tokens.textPrimary,
        elevation: 0,
        centerTitle: false,
        surfaceTintColor: Colors.transparent,
        titleTextStyle:
            VyroTypography.headingMedium.copyWith(color: tokens.textPrimary),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: tokens.elevated,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: VyroDimensions.space4,
          vertical: VyroDimensions.space3,
        ),
        hintStyle:
            VyroTypography.bodyMedium.copyWith(color: tokens.textSecondary),
        border: const OutlineInputBorder(
          borderRadius: VyroDimensions.radiusMedium,
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: VyroDimensions.radiusMedium,
          borderSide: BorderSide(color: tokens.border, width: 1),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: VyroDimensions.radiusMedium,
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: VyroDimensions.radiusMedium,
          borderSide: BorderSide(color: scheme.error),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: VyroDimensions.radiusMedium,
          borderSide: BorderSide(color: scheme.error, width: 1.5),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          minimumSize: const Size(double.infinity, VyroDimensions.buttonHeight),
          elevation: 0,
          shape: const RoundedRectangleBorder(
            borderRadius: VyroDimensions.radiusMedium,
          ),
          textStyle: VyroTypography.button,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: tokens.textPrimary,
          side: BorderSide(color: tokens.border),
          minimumSize: const Size(0, VyroDimensions.buttonHeight),
          padding: const EdgeInsets.symmetric(horizontal: VyroDimensions.space4),
          shape: const RoundedRectangleBorder(
            borderRadius: VyroDimensions.radiusMedium,
          ),
          textStyle: VyroTypography.label,
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: scheme.primary,
          textStyle: VyroTypography.label,
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: tokens.progressTrack,
        circularTrackColor: tokens.progressTrack,
        linearMinHeight: 5,
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: tokens.surface,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.primary.withValues(alpha: 0.14),
        elevation: 0,
        height: VyroDimensions.navigationHeight,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final isSelected = states.contains(WidgetState.selected);
          return VyroTypography.bodySmall.copyWith(
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
            color: isSelected ? scheme.primary : tokens.textSecondary,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final isSelected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: isSelected ? scheme.primary : tokens.textSecondary,
            size: VyroDimensions.iconSize,
          );
        }),
      ),
      cardTheme: CardThemeData(
        color: tokens.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: VyroDimensions.radiusLarge,
          side: BorderSide(color: tokens.border, width: 1),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: tokens.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: VyroDimensions.radiusExtraLarge,
        ),
        elevation: tokens.isDark ? 0 : VyroDimensions.modalElevation,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: tokens.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: tokens.surface,
        actionTextColor: scheme.primary,
        contentTextStyle:
            VyroTypography.bodyMedium.copyWith(color: tokens.textPrimary),
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: VyroDimensions.radiusMedium,
          side: BorderSide(color: tokens.border),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: tokens.border,
        thickness: 1,
        space: 1,
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return scheme.primary;
          return Colors.transparent;
        }),
        checkColor: WidgetStatePropertyAll(scheme.onPrimary),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return scheme.onPrimary;
          return tokens.textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return scheme.primary;
          return tokens.border;
        }),
      ),
      iconTheme: IconThemeData(
        color: tokens.textSecondary,
        size: VyroDimensions.iconSize,
      ),
      splashFactory: InkRipple.splashFactory,
    );
  }
}

class _NoAnimationPageTransitionsBuilder extends PageTransitionsBuilder {
  const _NoAnimationPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return child;
  }
}
