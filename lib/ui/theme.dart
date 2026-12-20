import 'package:material_ui/material_ui.dart';

import '../tv/tv.dart';

/// Farben wie in Denn's IPTV.
abstract final class AppColors {
  static const background = Color(0xFF05060D);
  static const surface = Color(0xFF131523);
  static const surfaceHigh = Color(0xFF20233A);
  static const outline = Color(0xFF34385A);
  static const cyan = Color(0xFF22D3EE);
  static const violet = Color(0xFF8B5CF6);
  static const accent = Color(0xFF6D5AE6);
  static const text = Color(0xFFF5F6FD);
  static const textMuted = Color(0xFFA3A7CB);
  static const success = Color(0xFF45D08A);
  static const error = Color(0xFFFF6B70);
}

ThemeData get appTheme {
  final base = ThemeData(
    colorScheme:
        ColorScheme.fromSeed(
          seedColor: AppColors.accent,
          brightness: Brightness.dark,
        ).copyWith(
          primary: AppColors.accent,
          onPrimary: Colors.white,
          secondary: AppColors.cyan,
          surface: AppColors.surface,
          onSurface: AppColors.text,
          onSurfaceVariant: AppColors.textMuted,
          outline: AppColors.outline,
          error: AppColors.error,
        ),
    scaffoldBackgroundColor: AppColors.background,
  );
  OutlineInputBorder border(Color color) => OutlineInputBorder(
    borderRadius: const BorderRadius.all(Radius.circular(12)),
    borderSide: BorderSide(color: color),
  );
  // Am Fernseher muss man aus Sofa-Entfernung sehen, wo man steht.
  final focusRing = ButtonStyle(
    side: WidgetStateProperty.resolveWith(
      (states) => states.contains(WidgetState.focused)
          ? const BorderSide(color: AppColors.cyan, width: 3)
          : null,
    ),
  );
  return base.copyWith(
    focusColor: isTv ? AppColors.accent.withValues(alpha: 0.45) : null,
    filledButtonTheme: isTv ? FilledButtonThemeData(style: focusRing) : null,
    outlinedButtonTheme: isTv
        ? OutlinedButtonThemeData(style: focusRing)
        : null,
    textButtonTheme: isTv ? TextButtonThemeData(style: focusRing) : null,
    iconButtonTheme: isTv ? IconButtonThemeData(style: focusRing) : null,
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: AppColors.cyan,
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: const Color(0x99101220),
      enabledBorder: border(AppColors.outline),
      focusedBorder: border(AppColors.cyan),
    ),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: AppColors.surfaceHigh,
      contentTextStyle: TextStyle(color: AppColors.text),
    ),
    dialogTheme: const DialogThemeData(backgroundColor: AppColors.surface),
  );
}
