import 'package:flutter/material.dart';
import '../../core/theme/vyro_colors.dart';
import '../../core/theme/vyro_dimensions.dart';

class VyroProgress extends StatelessWidget {
  final double? value;
  final Color? color;
  final double height;

  const VyroProgress({
    super.key,
    this.value,
    this.color,
    this.height = 5,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = VyroThemeTokens.of(context);

    return ClipRRect(
      borderRadius: VyroDimensions.radiusFull,
      child: LinearProgressIndicator(
        value: value,
        minHeight: height,
        backgroundColor: tokens.progressTrack,
        valueColor: AlwaysStoppedAnimation<Color>(color ?? tokens.primary),
      ),
    );
  }
}
