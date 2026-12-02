import 'package:flutter/material.dart';
import '../../core/theme/vyro_colors.dart';
import '../../core/theme/vyro_dimensions.dart';
import '../../core/theme/vyro_typography.dart';

enum VyroButtonVariant {
  primary,
  secondary,
  danger,
}

class VyroButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool isLoading;
  final VyroButtonVariant variant;
  final double? height;

  const VyroButton({
    super.key,
    required this.label,
    this.icon,
    this.onPressed,
    this.isLoading = false,
    this.variant = VyroButtonVariant.primary,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = VyroThemeTokens.of(context);
    final enabled = onPressed != null && !isLoading;
    final btnHeight = height ?? VyroDimensions.buttonHeight;

    final (Color bg, Color fg, Color? border) = switch (variant) {
      VyroButtonVariant.primary => (
          enabled ? tokens.primary : tokens.disabled.withValues(alpha: 0.35),
          enabled ? tokens.onPrimary : tokens.textSecondary,
          null,
        ),
      VyroButtonVariant.secondary => (
          tokens.elevated,
          enabled ? tokens.textPrimary : tokens.disabled,
          tokens.border,
        ),
      VyroButtonVariant.danger => (
          tokens.error.withValues(alpha: enabled ? 0.14 : 0.06),
          tokens.error,
          tokens.error.withValues(alpha: 0.35),
        ),
    };

    return SizedBox(
      height: btnHeight,
      width: double.infinity,
      child: Material(
        color: bg,
        shape: RoundedRectangleBorder(
          borderRadius: VyroDimensions.radiusMedium,
          side: border != null
              ? BorderSide(color: border, width: 1)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onPressed : null,
          borderRadius: VyroDimensions.radiusMedium,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: VyroDimensions.space4,
            ),
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (isLoading) ...[
                    SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: fg,
                      ),
                    ),
                    const SizedBox(width: VyroDimensions.space3),
                  ] else if (icon != null) ...[
                    Icon(icon, size: 19, color: fg),
                    const SizedBox(width: VyroDimensions.space2),
                  ],
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: VyroTypography.button.copyWith(color: fg),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
