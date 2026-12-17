// material.dart is deprecated from Flutter 3.48 in favour of material_ui,
// which needs 3.47+. The demo keeps the workspace floor of 3.27.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:google_fonts/google_fonts.dart';
import 'package:material_ui/material_ui.dart' as mui;

/// Design tokens the Material theme has no slot for: the 4-pt spacing scale,
/// radii, and a few semantic colours.
@immutable
class Ds extends ThemeExtension<Ds> {
  const Ds({
    required this.canvas,
    required this.accentText,
    required this.success,
    required this.successSubtle,
    required this.warning,
    required this.errorSubtle,
  });

  /// Recessed canvas: the editor and the area around the phone.
  final Color canvas;

  /// Links and accent-coloured text on bg / surface.
  final Color accentText;

  /// Success text and icons, and its banner background.
  final Color success, successSubtle;

  /// Warning text and icons.
  final Color warning;

  /// Error banner background.
  final Color errorSubtle;

  static const s1 = 4.0, s2 = 8.0, s3 = 12.0, s4 = 16.0, s6 = 24.0, s8 = 32.0;
  static const radiusSm = 8.0, radiusMd = 12.0, radiusXl = 24.0;

  /// Smallest touch target.
  static const hitMin = 44.0;

  static Ds of(BuildContext context) => Theme.of(context).extension<Ds>()!;

  @override
  Ds copyWith() => this;

  @override
  Ds lerp(Ds? other, double t) => t < 0.5 || other == null ? this : other;
}

ThemeData buildTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  Color c(int light, int darkValue) => Color(dark ? darkValue : light);

  const accent = Color(0xFF0071E3);
  final scheme = ColorScheme.fromSeed(seedColor: accent, brightness: brightness)
      .copyWith(
        primary: accent,
        onPrimary: const Color(0xFFFFFFFF),
        surface: c(0xFFFFFFFF, 0xFF000000),
        onSurface: c(0xFF1D1D1F, 0xFFF5F5F7),
        onSurfaceVariant: c(0xFF6E6E73, 0xFFA1A1A6),
        outline: c(0xFF86868B, 0xFF7C7C80),
        outlineVariant: c(0xFFD2D2D7, 0xFF38383A),
        error: c(0xFFD70015, 0xFFFF6961),
        surfaceContainerLowest: c(0xFFFFFFFF, 0xFF000000),
        surfaceContainerLow: c(0xFFF5F5F7, 0xFF161617),
        surfaceContainer: c(0xFFFFFFFF, 0xFF1C1C1E),
        surfaceContainerHigh: c(0xFFFFFFFF, 0xFF2C2C2E),
        surfaceContainerHighest: c(0xFFF5F5F7, 0xFF2C2C2E),
      );
  final ds = Ds(
    canvas: c(0xFFF5F5F7, 0xFF161617),
    accentText: c(0xFF0066CC, 0xFF2997FF),
    success: c(0xFF1A7F37, 0xFF30D158),
    successSubtle: dark ? const Color(0x2930D158) : const Color(0x1A1A7F37),
    warning: c(0xFFA35200, 0xFFFFB340),
    errorSubtle: dark ? const Color(0x29FF6961) : const Color(0x14D70015),
  );
  const minSize = Size(Ds.hitMin, Ds.hitMin);
  final control = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(Ds.radiusMd),
  );

  return ThemeData(
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    extensions: [ds],
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(minSize),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? (dark ? const Color(0x2E2997FF) : const Color(0x1F0071E3))
              : null,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? ds.accentText
              : scheme.onSurface,
        ),
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: minSize, shape: control),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: minSize, shape: control),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: minSize,
        shape: control,
        foregroundColor: ds.accentText,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Ds.radiusMd),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(Ds.radiusMd),
        borderSide: BorderSide(color: scheme.outline),
      ),
    ),
  );
}

/// The playground's look for A2UI screens. The basic catalog draws with
/// material_ui, whose theme classes differ from flutter/material.dart's, so
/// [base]'s colours, controls and type are carried over.
mui.ThemeData buildA2uiTheme(ThemeData base) {
  final s = base.colorScheme;
  final text = base.textTheme;
  final control = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(Ds.radiusMd),
  );
  const minSize = Size(Ds.hitMin, Ds.hitMin);
  final scheme =
      mui.ColorScheme.fromSeed(
        seedColor: s.primary,
        brightness: s.brightness,
      ).copyWith(
        primary: s.primary,
        onPrimary: s.onPrimary,
        surface: s.surface,
        onSurface: s.onSurface,
        onSurfaceVariant: s.onSurfaceVariant,
        outline: s.outline,
        outlineVariant: s.outlineVariant,
        error: s.error,
      );
  return mui.ThemeData(
    colorScheme: scheme,
    textTheme: mui.TextTheme(
      headlineMedium: text.headlineMedium!.copyWith(
        fontWeight: FontWeight.w700,
      ),
      headlineSmall: text.headlineSmall!.copyWith(fontWeight: FontWeight.w700),
      bodyMedium: text.bodyLarge,
      bodySmall: text.bodyMedium,
    ),
    filledButtonTheme: mui.FilledButtonThemeData(
      style: mui.FilledButton.styleFrom(minimumSize: minSize, shape: control),
    ),
    textButtonTheme: mui.TextButtonThemeData(
      style: mui.TextButton.styleFrom(
        minimumSize: minSize,
        shape: control,
        foregroundColor: base.extension<Ds>()!.accentText,
      ),
    ),
    inputDecorationTheme: mui.InputDecorationTheme(
      border: mui.OutlineInputBorder(
        borderRadius: BorderRadius.circular(Ds.radiusMd),
      ),
      enabledBorder: mui.OutlineInputBorder(
        borderRadius: BorderRadius.circular(Ds.radiusMd),
        borderSide: BorderSide(color: s.outline),
      ),
    ),
  );
}

/// Monospace text for JSON. Flutter web cannot use system fonts, so on the
/// web this loads JetBrains Mono; tests run on the VM and skip the download.
TextStyle mono(BuildContext context, {Color? color}) {
  final style = Theme.of(context).textTheme.bodySmall!.copyWith(
    fontSize: 13,
    height: 18 / 13,
    color: color ?? Theme.of(context).colorScheme.onSurface,
  );
  return kIsWeb
      ? GoogleFonts.jetBrainsMono(textStyle: style)
      : style.copyWith(fontFamily: 'monospace');
}
