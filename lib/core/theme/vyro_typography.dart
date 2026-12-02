import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

class VyroTypography {
  VyroTypography._();

  static TextStyle? _headingLarge;
  static TextStyle? _headingMedium;
  static TextStyle? _headingSmall;
  static TextStyle? _bodyLarge;
  static TextStyle? _bodyMedium;
  static TextStyle? _bodySmall;
  static TextStyle? _label;
  static TextStyle? _button;
  static TextStyle? _metricLarge;
  static TextStyle? _metricMedium;
  static TextStyle? _metricSmall;

  // Headings — Manrope (Bold / SemiBold)
  static TextStyle get headingLarge =>
      _headingLarge ??= GoogleFonts.manrope(
        fontSize: 26,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.6,
      );

  static TextStyle get headingMedium =>
      _headingMedium ??= GoogleFonts.manrope(
        fontSize: 21,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.4,
      );

  static TextStyle get headingSmall =>
      _headingSmall ??= GoogleFonts.manrope(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
      );

  // Body — Inter
  static TextStyle get bodyLarge => _bodyLarge ??= GoogleFonts.inter(
        fontSize: 15,
        fontWeight: FontWeight.w400,
      );

  static TextStyle get bodyMedium => _bodyMedium ??= GoogleFonts.inter(
        fontSize: 14,
        fontWeight: FontWeight.w400,
      );

  static TextStyle get bodySmall => _bodySmall ??= GoogleFonts.inter(
        fontSize: 12,
        fontWeight: FontWeight.w400,
      );

  // Labels & Buttons — Inter
  static TextStyle get label => _label ??= GoogleFonts.inter(
        fontSize: 13,
        fontWeight: FontWeight.w600,
      );

  static TextStyle get button => _button ??= GoogleFonts.inter(
        fontSize: 15,
        fontWeight: FontWeight.w600,
      );

  // Technical Metrics (speeds, sizes, durations) — JetBrains Mono
  static TextStyle get metricLarge =>
      _metricLarge ??= GoogleFonts.jetBrainsMono(
        fontSize: 22,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.4,
      );

  static TextStyle get metricMedium =>
      _metricMedium ??= GoogleFonts.jetBrainsMono(
        fontSize: 14,
        fontWeight: FontWeight.w500,
      );

  static TextStyle get metricSmall =>
      _metricSmall ??= GoogleFonts.jetBrainsMono(
        fontSize: 12,
        fontWeight: FontWeight.w500,
      );
}
