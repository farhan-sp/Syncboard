import 'package:flutter/material.dart';

/// Semantic color palette aligned 1:1 with SyncBoard Desktop design tokens
/// (Windows 11 neutral grey + single blue accent, Light & Dark).
class SyncBoardPalette {
  final Brightness brightness;
  final Color bgApp;
  final Color chatBg;
  final Color surface;
  final Color surfaceInset;
  final Color border;
  final Color divider;
  final Color control;
  final Color controlBorder;
  final Color controlHover;
  final Color controlTrack;
  final Color controlSelected;
  final Color controlSelectedText;
  final Color chipBorder;
  final Color tile;
  final Color navActive;
  final Color text;
  final Color textSecondary;
  final Color textMuted;
  final Color iconMuted;
  final Color accent;
  final Color accentHover;
  final Color onAccent;
  final Color accentTintBg;
  final Color accentTintText;
  final Color accentSelectedBg;
  final Color neutralFillBg;
  final Color neutralFillText;
  final Color badgeBg;
  final Color badgeBorder;
  final Color dateChipBg;
  final Color dateChipText;
  final Color dangerBg;
  final Color dangerBorder;
  final Color dangerText;
  final Color progressTrack;
  final Color toggleOnKnob;
  final Color toggleOffBorder;
  final Color toggleOffKnob;

  const SyncBoardPalette({
    required this.brightness,
    required this.bgApp,
    required this.chatBg,
    required this.surface,
    required this.surfaceInset,
    required this.border,
    required this.divider,
    required this.control,
    required this.controlBorder,
    required this.controlHover,
    required this.controlTrack,
    required this.controlSelected,
    required this.controlSelectedText,
    required this.chipBorder,
    required this.tile,
    required this.navActive,
    required this.text,
    required this.textSecondary,
    required this.textMuted,
    required this.iconMuted,
    required this.accent,
    required this.accentHover,
    required this.onAccent,
    required this.accentTintBg,
    required this.accentTintText,
    required this.accentSelectedBg,
    required this.neutralFillBg,
    required this.neutralFillText,
    required this.badgeBg,
    required this.badgeBorder,
    required this.dateChipBg,
    required this.dateChipText,
    required this.dangerBg,
    required this.dangerBorder,
    required this.dangerText,
    required this.progressTrack,
    required this.toggleOnKnob,
    required this.toggleOffBorder,
    required this.toggleOffKnob,
  });

  static const SyncBoardPalette light = SyncBoardPalette(
    brightness: Brightness.light,
    bgApp: Color(0xFFF3F3F3),
    chatBg: Color(0xFFFFFFFF),
    surface: Color(0xFFFBFBFB),
    surfaceInset: Color(0xFFF6F6F6),
    border: Color(0xFFE5E5E5),
    divider: Color(0xFFEDEDED),
    control: Color(0xFFFFFFFF),
    controlBorder: Color(0xFFD1D1D1),
    controlHover: Color(0xFFF0F0F0),
    controlTrack: Color(0xFFE9E9E9),
    controlSelected: Color(0xFFDCDCDC),
    controlSelectedText: Color(0xFF1A1A1A),
    chipBorder: Color(0xFFD9D9D9),
    tile: Color(0xFFEAEAEA),
    navActive: Color(0xFFE6E6E6),
    text: Color(0xFF1A1A1A),
    textSecondary: Color(0xFF3B3B3B),
    textMuted: Color(0xFF5F5F5F),
    iconMuted: Color(0xFF8A8A8A),
    accent: Color(0xFF2F6FB5),
    accentHover: Color(0xFF2A63A0),
    onAccent: Color(0xFFFFFFFF),
    accentTintBg: Color(0xFFE1ECF8),
    accentTintText: Color(0xFF1F4F8A),
    accentSelectedBg: Color(0xFFE8F0F9),
    neutralFillBg: Color(0xFFDCDCDC),
    neutralFillText: Color(0xFF1A1A1A),
    badgeBg: Color(0xFFDCDCDC),
    badgeBorder: Color(0xFFD1D1D1),
    dateChipBg: Color(0xFFDCDCDC),
    dateChipText: Color(0xFF1A1A1A),
    dangerBg: Color(0xFFFDF1F1),
    dangerBorder: Color(0xFFF5CFCF),
    dangerText: Color(0xFFA32424),
    progressTrack: Color(0xFFE5E5E5),
    toggleOnKnob: Color(0xFFFFFFFF),
    toggleOffBorder: Color(0xFF8A8A8A),
    toggleOffKnob: Color(0xFF5F5F5F),
  );

  static const SyncBoardPalette dark = SyncBoardPalette(
    brightness: Brightness.dark,
    bgApp: Color(0xFF202020),
    chatBg: Color(0xFF303030),
    surface: Color(0xFF2B2B2B),
    surfaceInset: Color(0xFF232323),
    border: Color(0xFF343434),
    divider: Color(0xFF363636),
    control: Color(0xFF373737),
    controlBorder: Color(0xFF3F3F3F),
    controlHover: Color(0xFF3D3D3D),
    controlTrack: Color(0xFF1F1F1F),
    controlSelected: Color(0xFF4A4A4A),
    controlSelectedText: Color(0xFFFFFFFF),
    chipBorder: Color(0xFF3A3A3A),
    tile: Color(0xFF383838),
    navActive: Color(0xFF333333),
    text: Color(0xFFFFFFFF),
    textSecondary: Color(0xFFE6E6E6),
    textMuted: Color(0xFFB3B3B3),
    iconMuted: Color(0xFF8A8A8A),
    accent: Color(0xFF4F9DF0),
    accentHover: Color(0xFF67AEF7),
    onAccent: Color(0xFF000000),
    accentTintBg: Color(0xFF283F59),
    accentTintText: Color(0xFF9AC9FA),
    accentSelectedBg: Color(0xFF27394D),
    neutralFillBg: Color(0xFFB3B3B3),
    neutralFillText: Color(0xFF000000),
    badgeBg: Color(0xFF383838),
    badgeBorder: Color(0xFF4A4A4A),
    dateChipBg: Color(0xFF2B2B2B),
    dateChipText: Color(0xFFB3B3B3),
    dangerBg: Color(0xFF3B2527),
    dangerBorder: Color(0xFF5C3336),
    dangerText: Color(0xFFFF99A4),
    progressTrack: Color(0xFF3A3A3A),
    toggleOnKnob: Color(0xFF0A0A0A),
    toggleOffBorder: Color(0xFF9E9E9E),
    toggleOffKnob: Color(0xFFCFCFCF),
  );

  static SyncBoardPalette of(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }
}

extension SyncBoardThemeContext on BuildContext {
  SyncBoardPalette get palette => SyncBoardPalette.of(this);
}

class AppColors {
  // Desktop-aligned blue accent & neutral tokens (kept compatible for non-theme refs)
  static const Color accentLight = Color(0xFF2F6FB5);
  static const Color accentDark = Color(0xFF4F9DF0);

  static const Color statusDone = Color(0xFF2F6FB5);
  static const Color statusSending = Color(0xFF4F9DF0);
  static const Color statusWaiting = Color(0xFF8A8A8A);
  static const Color statusFailed = Color(0xFFA32424);
  static const Color statusFailedDark = Color(0xFFFF99A4);
  static const Color statusCancelled = Color(0xFF5F5F5F);
}

class AppTheme {
  static ThemeData get lightTheme => _buildTheme(SyncBoardPalette.light);
  static ThemeData get darkTheme => _buildTheme(SyncBoardPalette.dark);

  static ThemeData _buildTheme(SyncBoardPalette p) {
    final isDark = p.brightness == Brightness.dark;

    final colorScheme = isDark
        ? ColorScheme.dark(
            primary: p.accent,
            onPrimary: p.onAccent,
            primaryContainer: p.accentTintBg,
            onPrimaryContainer: p.accentTintText,
            secondary: p.accent,
            onSecondary: p.onAccent,
            secondaryContainer: p.accentSelectedBg,
            onSecondaryContainer: p.text,
            surface: p.surface,
            onSurface: p.text,
            onSurfaceVariant: p.textMuted,
            surfaceContainerLowest: p.bgApp,
            surfaceContainerLow: p.surfaceInset,
            surfaceContainer: p.surface,
            surfaceContainerHigh: p.tile,
            surfaceContainerHighest: p.control,
            outline: p.border,
            outlineVariant: p.divider,
            error: p.dangerText,
            onError: p.dangerBg,
          )
        : ColorScheme.light(
            primary: p.accent,
            onPrimary: p.onAccent,
            primaryContainer: p.accentTintBg,
            onPrimaryContainer: p.accentTintText,
            secondary: p.accent,
            onSecondary: p.onAccent,
            secondaryContainer: p.accentSelectedBg,
            onSecondaryContainer: p.text,
            surface: p.surface,
            onSurface: p.text,
            onSurfaceVariant: p.textMuted,
            surfaceContainerLowest: p.chatBg,
            surfaceContainerLow: p.surfaceInset,
            surfaceContainer: p.surface,
            surfaceContainerHigh: p.tile,
            surfaceContainerHighest: p.controlSelected,
            outline: p.border,
            outlineVariant: p.divider,
            error: p.dangerText,
            onError: Colors.white,
          );

    return ThemeData(
      useMaterial3: true,
      brightness: p.brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: p.chatBg,
      dividerColor: p.divider,
      dividerTheme: DividerThemeData(
        color: p.divider,
        thickness: 1,
        space: 1,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: p.bgApp,
        foregroundColor: p.text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        shape: Border(
          bottom: BorderSide(color: p.divider, width: 1),
        ),
        titleTextStyle: TextStyle(
          color: p.text,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
        ),
        iconTheme: IconThemeData(color: p.textSecondary),
      ),
      cardTheme: CardThemeData(
        color: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: p.border, width: 1),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: BorderSide(color: p.border, width: 1),
        ),
        titleTextStyle: TextStyle(
          color: p.text,
          fontSize: 18,
          fontWeight: FontWeight.w700,
        ),
        contentTextStyle: TextStyle(
          color: p.textSecondary,
          fontSize: 13,
          height: 1.45,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          side: BorderSide(color: p.border, width: 1),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.accent,
          foregroundColor: p.onAccent,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: p.control,
          foregroundColor: p.textSecondary,
          side: BorderSide(color: p.controlBorder),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.accent,
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return p.toggleOnKnob;
          return p.toggleOffKnob;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return p.accent;
          return Colors.transparent;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return p.accent;
          return p.toggleOffBorder;
        }),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return p.accent;
          return p.textMuted;
        }),
      ),
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return p.accent;
          return Colors.transparent;
        }),
        checkColor: WidgetStateProperty.all(p.onAccent),
        side: BorderSide(color: p.controlBorder, width: 1.5),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: p.surface,
        contentTextStyle: TextStyle(color: p.text, fontSize: 13),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: p.border, width: 1),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: p.bgApp,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 68,
        indicatorColor: p.navActive,
        indicatorShape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: p.text,
            );
          }
          return TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: p.textMuted,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return IconThemeData(color: p.accent, size: 22);
          }
          return IconThemeData(color: p.textSecondary, size: 22);
        }),
      ),
    );
  }
}
