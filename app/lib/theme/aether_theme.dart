import 'package:flutter/material.dart';

/// Semantic color and surface tokens for Antigravity x Apple Liquid Glass.
@immutable
class AetherPalette extends ThemeExtension<AetherPalette> {
  const AetherPalette({
    required this.brightness,
    required this.canvasBase,
    required this.atmosphericWash,
    required this.glassStart,
    required this.glassEnd,
    required this.glassRimTopLeft,
    required this.glassRimMid,
    required this.glassRimBottomRight,
    required this.primaryPillStart,
    required this.primaryPillEnd,
    required this.primaryPillText,
    required this.secondaryPillFill,
    required this.secondaryPillRimStart,
    required this.secondaryPillRimEnd,
    required this.secondaryPillText,
    required this.textPrimary,
    required this.codeText,
    required this.textMuted,
    required this.textSubtle,
    required this.userBubble,
    required this.codeContainer,
    required this.divider,
    required this.statusLive,
    required this.statusApproval,
    required this.statusApprovalRing,
    required this.statusError,
    required this.accent,
    required this.diffAddBg,
    required this.diffAddText,
    required this.diffDelBg,
    required this.diffDelText,
    required this.shadowColor,
    required this.dockScrimStart,
  });

  final Brightness brightness;
  final Color canvasBase;
  final Color atmosphericWash;
  final Color glassStart;
  final Color glassEnd;
  final Color glassRimTopLeft;
  final Color glassRimMid;
  final Color glassRimBottomRight;
  final Color primaryPillStart;
  final Color primaryPillEnd;
  final Color primaryPillText;
  final Color secondaryPillFill;
  final Color secondaryPillRimStart;
  final Color secondaryPillRimEnd;
  final Color secondaryPillText;
  final Color textPrimary;
  final Color codeText;
  final Color textMuted;
  final Color textSubtle;
  final Color userBubble;
  final Color codeContainer;
  final Color divider;
  final Color statusLive;
  final Color statusApproval;
  final Color statusApprovalRing;
  final Color statusError;
  final Color accent;
  final Color diffAddBg;
  final Color diffAddText;
  final Color diffDelBg;
  final Color diffDelText;
  final Color shadowColor;
  final Color dockScrimStart;

  bool get isDark => brightness == Brightness.dark;

  static const AetherPalette dark = AetherPalette(
    brightness: Brightness.dark,
    canvasBase: Color(0xFF0B0C10),
    atmosphericWash: Color(0x1C82A8FF),
    glassStart: Color(0xCC1C1F28),
    glassEnd: Color(0xE012141A),
    glassRimTopLeft: Color(0x38FFFFFF),
    glassRimMid: Color(0x0AFFFFFF),
    glassRimBottomRight: Color(0x1AFFFFFF),
    primaryPillStart: Color(0xFF2D3240),
    primaryPillEnd: Color(0xFF1B1F29),
    primaryPillText: Color(0xFFFFFFFF),
    secondaryPillFill: Color(0x0CFFFFFF),
    secondaryPillRimStart: Color(0x2EFFFFFF),
    secondaryPillRimEnd: Color(0x0AFFFFFF),
    secondaryPillText: Color(0xFFD2D7E2),
    textPrimary: Color(0xFFF5F7FA),
    codeText: Color(0xFFE8ECF4),
    textMuted: Color(0xFF9AA1B2),
    textSubtle: Color(0xFF828A9C),
    userBubble: Color(0x17FFFFFF),
    codeContainer: Color(0x61000000),
    divider: Color(0x13FFFFFF),
    statusLive: Color(0xFF5EE09E),
    statusApproval: Color(0xFFF5BE68),
    statusApprovalRing: Color(0x38F5BE68),
    statusError: Color(0xFFFB7185),
    accent: Color(0xFF8AB4FF),
    diffAddBg: Color(0x1C5EE09E),
    diffAddText: Color(0xFF8FF0BD),
    diffDelBg: Color(0x1CFB7185),
    diffDelText: Color(0xFFFDA4AF),
    shadowColor: Color(0x66000000),
    dockScrimStart: Color(0x000B0C10),
  );

  static const AetherPalette light = AetherPalette(
    brightness: Brightness.light,
    canvasBase: Color(0xFFF3F5F8),
    atmosphericWash: Color(0x248AAEFF),
    glassStart: Color(0xDBFFFFFF),
    glassEnd: Color(0xD4FFFFFF),
    glassRimTopLeft: Color(0xFFFFFFFF),
    glassRimMid: Color(0x130F172A),
    glassRimBottomRight: Color(0x180F172A),
    primaryPillStart: Color(0xFF252933),
    primaryPillEnd: Color(0xFF111318),
    primaryPillText: Color(0xFFFFFFFF),
    secondaryPillFill: Color(0xC7FFFFFF),
    secondaryPillRimStart: Color(0x140F172A),
    secondaryPillRimEnd: Color(0x140F172A),
    secondaryPillText: Color(0xFF1F2430),
    textPrimary: Color(0xFF111318),
    codeText: Color(0xFF181C24),
    textMuted: Color(0xFF585F6E),
    textSubtle: Color(0xFF6A7180),
    userBubble: Color(0x0E0F172A),
    codeContainer: Color(0x0B0F172A),
    divider: Color(0x130F172A),
    statusLive: Color(0xFF15803D),
    statusApproval: Color(0xFFB45309),
    statusApprovalRing: Color(0x2EB45309),
    statusError: Color(0xFFBE123C),
    accent: Color(0xFF1D4ED8),
    diffAddBg: Color(0x1A15803D),
    diffAddText: Color(0xFF166534),
    diffDelBg: Color(0x1AE11D48),
    diffDelText: Color(0xFFBE123C),
    shadowColor: Color(0x1C0F172A),
    dockScrimStart: Color(0x00F3F5F8),
  );

  @override
  AetherPalette copyWith({
    Brightness? brightness,
    Color? canvasBase,
    Color? atmosphericWash,
    Color? glassStart,
    Color? glassEnd,
    Color? glassRimTopLeft,
    Color? glassRimMid,
    Color? glassRimBottomRight,
    Color? primaryPillStart,
    Color? primaryPillEnd,
    Color? primaryPillText,
    Color? secondaryPillFill,
    Color? secondaryPillRimStart,
    Color? secondaryPillRimEnd,
    Color? secondaryPillText,
    Color? textPrimary,
    Color? codeText,
    Color? textMuted,
    Color? textSubtle,
    Color? userBubble,
    Color? codeContainer,
    Color? divider,
    Color? statusLive,
    Color? statusApproval,
    Color? statusApprovalRing,
    Color? statusError,
    Color? accent,
    Color? diffAddBg,
    Color? diffAddText,
    Color? diffDelBg,
    Color? diffDelText,
    Color? shadowColor,
    Color? dockScrimStart,
  }) {
    return AetherPalette(
      brightness: brightness ?? this.brightness,
      canvasBase: canvasBase ?? this.canvasBase,
      atmosphericWash: atmosphericWash ?? this.atmosphericWash,
      glassStart: glassStart ?? this.glassStart,
      glassEnd: glassEnd ?? this.glassEnd,
      glassRimTopLeft: glassRimTopLeft ?? this.glassRimTopLeft,
      glassRimMid: glassRimMid ?? this.glassRimMid,
      glassRimBottomRight: glassRimBottomRight ?? this.glassRimBottomRight,
      primaryPillStart: primaryPillStart ?? this.primaryPillStart,
      primaryPillEnd: primaryPillEnd ?? this.primaryPillEnd,
      primaryPillText: primaryPillText ?? this.primaryPillText,
      secondaryPillFill: secondaryPillFill ?? this.secondaryPillFill,
      secondaryPillRimStart:
          secondaryPillRimStart ?? this.secondaryPillRimStart,
      secondaryPillRimEnd: secondaryPillRimEnd ?? this.secondaryPillRimEnd,
      secondaryPillText: secondaryPillText ?? this.secondaryPillText,
      textPrimary: textPrimary ?? this.textPrimary,
      codeText: codeText ?? this.codeText,
      textMuted: textMuted ?? this.textMuted,
      textSubtle: textSubtle ?? this.textSubtle,
      userBubble: userBubble ?? this.userBubble,
      codeContainer: codeContainer ?? this.codeContainer,
      divider: divider ?? this.divider,
      statusLive: statusLive ?? this.statusLive,
      statusApproval: statusApproval ?? this.statusApproval,
      statusApprovalRing: statusApprovalRing ?? this.statusApprovalRing,
      statusError: statusError ?? this.statusError,
      accent: accent ?? this.accent,
      diffAddBg: diffAddBg ?? this.diffAddBg,
      diffAddText: diffAddText ?? this.diffAddText,
      diffDelBg: diffDelBg ?? this.diffDelBg,
      diffDelText: diffDelText ?? this.diffDelText,
      shadowColor: shadowColor ?? this.shadowColor,
      dockScrimStart: dockScrimStart ?? this.dockScrimStart,
    );
  }

  @override
  AetherPalette lerp(ThemeExtension<AetherPalette>? other, double t) {
    if (other is! AetherPalette) return this;
    return AetherPalette(
      brightness: t < 0.5 ? brightness : other.brightness,
      canvasBase: Color.lerp(canvasBase, other.canvasBase, t)!,
      atmosphericWash: Color.lerp(atmosphericWash, other.atmosphericWash, t)!,
      glassStart: Color.lerp(glassStart, other.glassStart, t)!,
      glassEnd: Color.lerp(glassEnd, other.glassEnd, t)!,
      glassRimTopLeft: Color.lerp(glassRimTopLeft, other.glassRimTopLeft, t)!,
      glassRimMid: Color.lerp(glassRimMid, other.glassRimMid, t)!,
      glassRimBottomRight: Color.lerp(
        glassRimBottomRight,
        other.glassRimBottomRight,
        t,
      )!,
      primaryPillStart: Color.lerp(
        primaryPillStart,
        other.primaryPillStart,
        t,
      )!,
      primaryPillEnd: Color.lerp(primaryPillEnd, other.primaryPillEnd, t)!,
      primaryPillText: Color.lerp(primaryPillText, other.primaryPillText, t)!,
      secondaryPillFill: Color.lerp(
        secondaryPillFill,
        other.secondaryPillFill,
        t,
      )!,
      secondaryPillRimStart: Color.lerp(
        secondaryPillRimStart,
        other.secondaryPillRimStart,
        t,
      )!,
      secondaryPillRimEnd: Color.lerp(
        secondaryPillRimEnd,
        other.secondaryPillRimEnd,
        t,
      )!,
      secondaryPillText: Color.lerp(
        secondaryPillText,
        other.secondaryPillText,
        t,
      )!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      codeText: Color.lerp(codeText, other.codeText, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      textSubtle: Color.lerp(textSubtle, other.textSubtle, t)!,
      userBubble: Color.lerp(userBubble, other.userBubble, t)!,
      codeContainer: Color.lerp(codeContainer, other.codeContainer, t)!,
      divider: Color.lerp(divider, other.divider, t)!,
      statusLive: Color.lerp(statusLive, other.statusLive, t)!,
      statusApproval: Color.lerp(statusApproval, other.statusApproval, t)!,
      statusApprovalRing: Color.lerp(
        statusApprovalRing,
        other.statusApprovalRing,
        t,
      )!,
      statusError: Color.lerp(statusError, other.statusError, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      diffAddBg: Color.lerp(diffAddBg, other.diffAddBg, t)!,
      diffAddText: Color.lerp(diffAddText, other.diffAddText, t)!,
      diffDelBg: Color.lerp(diffDelBg, other.diffDelBg, t)!,
      diffDelText: Color.lerp(diffDelText, other.diffDelText, t)!,
      shadowColor: Color.lerp(shadowColor, other.shadowColor, t)!,
      dockScrimStart: Color.lerp(dockScrimStart, other.dockScrimStart, t)!,
    );
  }
}

/// Exact typography roles defined in DESIGN.md.
abstract final class AetherTypography {
  static const String sansFamily = 'GoogleSans';
  static const String codeFamily = 'GoogleSansCode';

  static TextStyle screenTitle(
    AetherPalette p, {
    double size = 28,
  }) => TextStyle(
    fontFamily: sansFamily,
    fontSize: size,
    fontWeight: FontWeight.w500,
    letterSpacing: size * -0.03,
    height: 1.15,
    color: p.textPrimary,
  );

  static TextStyle cardHeading(AetherPalette p) => TextStyle(
    fontFamily: sansFamily,
    fontSize: 15.5,
    fontWeight: FontWeight.w500,
    letterSpacing: 15.5 * -0.015,
    height: 1.30,
    color: p.textPrimary,
  );

  static TextStyle bodyProse(AetherPalette p) => TextStyle(
    fontFamily: sansFamily,
    fontSize: 15,
    fontWeight: FontWeight.w400,
    letterSpacing: 15 * -0.005,
    height: 1.58,
    color: p.textPrimary,
  );

  static TextStyle buttonLabel(
    AetherPalette p, {
    Color? color,
    double size = 14,
  }) => TextStyle(
    fontFamily: sansFamily,
    fontSize: size,
    fontWeight: FontWeight.w500,
    letterSpacing: size * -0.01,
    height: 1.20,
    color: color ?? p.textPrimary,
  );

  static TextStyle metadata(
    AetherPalette p, {
    Color? color,
    FontWeight weight = FontWeight.w400,
    double size = 12.5,
  }) => TextStyle(
    fontFamily: sansFamily,
    fontSize: size,
    fontWeight: weight,
    letterSpacing: 0,
    height: 1.35,
    color: color ?? p.textMuted,
  );

  static TextStyle code(
    AetherPalette p, {
    Color? color,
    double size = 12.5,
  }) => TextStyle(
    fontFamily: codeFamily,
    fontSize: size,
    fontWeight: FontWeight.w400,
    letterSpacing: 0,
    height: 1.60,
    color: color ?? p.codeText,
  );
}

/// Builds dark and light [ThemeData] backed by [AetherPalette] and GoogleSans.
abstract final class AetherTheme {
  static ThemeData dark() => _build(AetherPalette.dark);

  static ThemeData light() => _build(AetherPalette.light);

  static ThemeData _build(AetherPalette palette) {
    final isDark = palette.isDark;
    final colorScheme = ColorScheme(
      brightness: palette.brightness,
      primary: palette.accent,
      onPrimary: isDark ? const Color(0xFF0B0C10) : Colors.white,
      secondary: palette.statusLive,
      onSecondary: isDark ? const Color(0xFF0B0C10) : Colors.white,
      error: palette.statusError,
      onError: Colors.white,
      surface: palette.canvasBase,
      onSurface: palette.textPrimary,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: palette.brightness,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: palette.canvasBase,
      fontFamily: AetherTypography.sansFamily,
      splashFactory: InkSparkle.splashFactory,
      dividerColor: palette.divider,
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: palette.accent,
        selectionColor: palette.accent.withValues(alpha: 0.28),
        selectionHandleColor: palette.accent,
      ),
      extensions: [palette],
    );
  }
}

extension AetherPaletteContext on BuildContext {
  AetherPalette get aether =>
      Theme.of(this).extension<AetherPalette>() ?? AetherPalette.dark;
}
