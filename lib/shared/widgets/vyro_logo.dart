import 'package:flutter/material.dart';
import '../../core/theme/vyro_colors.dart';
import '../../core/theme/vyro_typography.dart';

enum VyroLogoVariant {
  mint,
  white,
  dark,
}

/// Official VYRO V symbol extracted from the VYRO Brand Presentation guidelines.
class VyroLogo extends StatelessWidget {
  final double size;
  final VyroLogoVariant variant;
  final bool showWordmark;

  const VyroLogo({
    super.key,
    this.size = 28,
    this.variant = VyroLogoVariant.mint,
    this.showWordmark = false,
  });

  String get _assetPath => switch (variant) {
        VyroLogoVariant.mint => 'assets/icon/vyro_logo.png',
        VyroLogoVariant.white => 'assets/icon/vyro_logo_white.png',
        VyroLogoVariant.dark => 'assets/icon/vyro_logo_dark.png',
      };

  @override
  Widget build(BuildContext context) {
    final tokens = VyroThemeTokens.of(context);
    final symbol = SizedBox(
      width: size,
      height: size,
      child: Image.asset(
        _assetPath,
        fit: BoxFit.contain,
        gaplessPlayback: true,
      ),
    );

    if (!showWordmark) return symbol;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        symbol,
        SizedBox(width: size * 0.28),
        Text(
          'VYRO',
          style: VyroTypography.headingMedium.copyWith(
            fontSize: size * 0.72,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.4,
            color: tokens.textPrimary,
          ),
        ),
      ],
    );
  }
}
