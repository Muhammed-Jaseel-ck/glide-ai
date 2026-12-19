import 'package:material_ui/material_ui.dart';

/// Semantic high-contrast dark palette and spacing tokens for Glide AI.
class GlideColors {
  GlideColors._();

  // Layered obsidian surfaces
  static const Color bg = Color(0xFF070A11);
  static const Color bgGlowCyan = Color(0x1C38BDF8);
  static const Color bgGlowIndigo = Color(0x166366F1);
  static const Color dockBg = Color(0xEB0B0F19);
  static const Color surface = Color(0xFF0F1420);
  static const Color surfaceRaised = Color(0xFF161C2C);
  static const Color surfaceHover = Color(0xFF1D2538);
  static const Color codeBg = Color(0xFF090D16);

  // Crisp hairline borders
  static const Color border = Color(0xFF232C42);
  static const Color borderStrong = Color(0xFF33415C);
  static const Color borderSubtle = Color(0xFF192032);

  // High-contrast accessible foregrounds (WCAG AAA on surface)
  static const Color textPrimary = Color(0xFFF8FAFC);
  static const Color textSecondary = Color(0xFFA8B3C7);
  static const Color textMuted = Color(0xFF7D8AA3);

  // Brand & semantic accents
  static const Color accent = Color(0xFF38BDF8);
  static const Color accentIndigo = Color(0xFF6366F1);
  static const Color accentDarkText = Color(0xFF03131E);
  static const Color success = Color(0xFF34D399);
  static const Color successDarkText = Color(0xFF031A11);
  static const Color warning = Color(0xFFFBBF24);
  static const Color warningBg = Color(0xFF1F170A);
  static const Color warningText = Color(0xFFFEF3C7);
  static const Color danger = Color(0xFFEF4444);
  static const Color dangerSoft = Color(0xFFF87171);
  static const Color violet = Color(0xFFA78BFA);

  static const LinearGradient brandGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[Color(0xFF38BDF8), Color(0xFF6366F1)],
  );

  static const LinearGradient listeningGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[Color(0xFFFBBF24), Color(0xFFF59E0B)],
  );

  static const LinearGradient talkButtonGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[Color(0xFF38BDF8), Color(0xFF22D3EE)],
  );

  static const LinearGradient stopButtonGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[Color(0xFFEF4444), Color(0xFFDC2626)],
  );
}

class GlideTypography {
  GlideTypography._();

  static const List<String> monoFallback = <String>[
    'JetBrains Mono',
    'Cascadia Code',
    'SFMono-Regular',
    'Consolas',
    'Liberation Mono',
    'monospace',
  ];

  static const TextStyle codeStyle = TextStyle(
    fontFamily: 'monospace',
    fontFamilyFallback: monoFallback,
    fontSize: 13,
    height: 1.5,
    color: Color(0xFF99F6E4),
  );
}

ThemeData buildGlideTheme() {
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: GlideColors.bg,
    splashFactory: InkSparkle.splashFactory,
    colorScheme: const ColorScheme.dark(
      primary: GlideColors.accent,
      onPrimary: GlideColors.accentDarkText,
      secondary: GlideColors.success,
      onSecondary: GlideColors.successDarkText,
      tertiary: GlideColors.violet,
      surface: GlideColors.surface,
      onSurface: GlideColors.textPrimary,
      onSurfaceVariant: GlideColors.textSecondary,
      outline: GlideColors.border,
      outlineVariant: GlideColors.borderSubtle,
      error: GlideColors.danger,
      onError: Colors.white,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: GlideColors.textPrimary,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    dividerTheme: const DividerThemeData(
      color: GlideColors.borderSubtle,
      thickness: 1,
      space: 1,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: GlideColors.surfaceRaised,
      contentTextStyle: const TextStyle(
        color: GlideColors.textPrimary,
        fontSize: 14,
        fontWeight: FontWeight.w500,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: GlideColors.borderStrong),
      ),
      behavior: SnackBarBehavior.floating,
      elevation: 6,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: GlideColors.surfaceRaised,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: GlideColors.borderStrong),
      ),
      textStyle: const TextStyle(
        color: GlideColors.textPrimary,
        fontSize: 12,
        fontWeight: FontWeight.w500,
      ),
    ),
  );
}
