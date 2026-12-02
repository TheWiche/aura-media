import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/theme/vyro_colors.dart';
import '../../../../core/theme/vyro_dimensions.dart';
import '../../../../core/theme/vyro_typography.dart';
import '../../../../shared/widgets/vyro_card.dart';
import '../bloc/music_player_cubit.dart';
import '../bloc/music_player_state.dart';

class VyroEqualizerSheet extends StatelessWidget {
  const VyroEqualizerSheet({super.key});

  String _formatHz(int hz) {
    if (hz >= 1000) {
      final khz = hz / 1000;
      return khz == khz.roundToDouble()
          ? '${khz.toInt()}k'
          : '${khz.toStringAsFixed(1)}k';
    }
    return '$hz';
  }

  String _formatDb(int millibels) {
    final db = millibels / 100.0;
    final prefix = db > 0 ? '+' : '';
    return '$prefix${db.toStringAsFixed(1)}';
  }

  @override
  Widget build(BuildContext context) {
    final tokens = VyroThemeTokens.of(context);
    final bottomPadding = MediaQuery.of(context).padding.bottom;

    return Container(
      decoration: BoxDecoration(
        color: tokens.background,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: tokens.border)),
      ),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.84,
        minChildSize: 0.55,
        maxChildSize: 0.94,
        builder: (ctx, scrollController) {
          return BlocBuilder<MusicPlayerCubit, MusicPlayerState>(
            builder: (context, state) {
              final cubit = context.read<MusicPlayerCubit>();
              final minMb = state.eqMinLevelMb.toDouble();
              final maxMb = math.max(minMb + 100, state.eqMaxLevelMb.toDouble());
              final bands = state.eqBandLevelsMb;
              final freqs = state.eqCenterFreqsHz;

              return ListView(
                controller: scrollController,
                padding: EdgeInsets.fromLTRB(20, 12, 20, 24 + bottomPadding),
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: tokens.border,
                        borderRadius: VyroDimensions.radiusFull,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Header + Master Toggle + Reset
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: tokens.surface,
                          borderRadius: VyroDimensions.radiusMedium,
                          border: Border.all(color: tokens.border),
                        ),
                        child: Icon(
                          Icons.equalizer_rounded,
                          color: state.equalizerEnabled
                              ? tokens.primary
                              : tokens.textSecondary,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Ecualizador DSP',
                              style: VyroTypography.headingSmall.copyWith(
                                color: tokens.textPrimary,
                              ),
                            ),
                            Text(
                              state.equalizerEnabled
                                  ? 'Perfil: ${state.equalizerPresetName}'
                                  : 'Desactivado',
                              style: VyroTypography.bodySmall.copyWith(
                                color: state.equalizerEnabled
                                    ? tokens.primary
                                    : tokens.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () => cubit.resetEqualizer(),
                        tooltip: 'Restablecer plano',
                        icon: Icon(
                          Icons.restart_alt_rounded,
                          color: tokens.textSecondary,
                          size: 20,
                        ),
                      ),
                      Switch.adaptive(
                        value: state.equalizerEnabled,
                        activeTrackColor: tokens.primary,
                        onChanged: (v) => cubit.setEqualizerEnabled(v),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Presets Strip
                  SizedBox(
                    height: 36,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: kVyroEqualizerPresets.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (context, index) {
                        final preset = kVyroEqualizerPresets[index];
                        final active = state.equalizerEnabled &&
                            state.equalizerPresetName == preset.name;
                        return InkWell(
                          onTap: () => cubit.applyEqualizerPreset(preset),
                          borderRadius: VyroDimensions.radiusFull,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: active ? tokens.primary : tokens.surface,
                              borderRadius: VyroDimensions.radiusFull,
                              border: Border.all(
                                color: active ? tokens.primary : tokens.border,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              preset.name,
                              style: VyroTypography.label.copyWith(
                                fontSize: 12,
                                color: active
                                    ? tokens.onPrimary
                                    : tokens.textSecondary,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Vertical Band Equalizer
                  VyroCard(
                    padding: const EdgeInsets.fromLTRB(12, 16, 12, 14),
                    borderRadius: VyroDimensions.radiusLarge,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'BANDAS DE FRECUENCIA',
                                style: VyroTypography.bodySmall.copyWith(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.0,
                                  color: tokens.textSecondary,
                                ),
                              ),
                              Text(
                                'dB',
                                style: VyroTypography.metricSmall.copyWith(
                                  fontSize: 11,
                                  color: tokens.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 210,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: List.generate(freqs.length, (i) {
                              final levelMb = i < bands.length ? bands[i] : 0;
                              final freqHz = freqs[i];

                              return Expanded(
                                child: Column(
                                  children: [
                                    Text(
                                      _formatDb(levelMb),
                                      style: VyroTypography.metricSmall.copyWith(
                                        fontSize: 10,
                                        color: state.equalizerEnabled && levelMb != 0
                                            ? tokens.primary
                                            : tokens.textSecondary,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Expanded(
                                      child: RotatedBox(
                                        quarterTurns: 3,
                                        child: SliderTheme(
                                          data: SliderTheme.of(context).copyWith(
                                            trackHeight: 4,
                                            thumbShape:
                                                const RoundSliderThumbShape(
                                              enabledThumbRadius: 7,
                                            ),
                                            overlayShape:
                                                const RoundSliderOverlayShape(
                                              overlayRadius: 14,
                                            ),
                                            activeTrackColor:
                                                state.equalizerEnabled
                                                    ? tokens.primary
                                                    : tokens.disabled,
                                            inactiveTrackColor:
                                                tokens.progressTrack,
                                            thumbColor: state.equalizerEnabled
                                                ? tokens.primary
                                                : tokens.textSecondary,
                                          ),
                                          child: Slider(
                                            value: levelMb
                                                .toDouble()
                                                .clamp(minMb, maxMb),
                                            min: minMb,
                                            max: maxMb,
                                            onChanged: (v) =>
                                                cubit.setEqualizerBand(
                                              i,
                                              v.round(),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      _formatHz(freqHz),
                                      style: VyroTypography.metricSmall.copyWith(
                                        fontSize: 11,
                                        color: tokens.textPrimary,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Hardware DSP Effects (Bass Boost, Virtualizer, Loudness)
                  VyroCard(
                    padding: const EdgeInsets.all(16),
                    borderRadius: VyroDimensions.radiusLarge,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'EFECTOS DE AUDIO DSP',
                          style: VyroTypography.bodySmall.copyWith(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.0,
                            color: tokens.textSecondary,
                          ),
                        ),
                        const SizedBox(height: 14),
                        _EffectSliderRow(
                          icon: Icons.speaker_outlined,
                          label: 'Refuerzo de graves (Bass Boost)',
                          valueLabel:
                              '${(state.bassBoostStrength / 10).round()}%',
                          value: state.bassBoostStrength.toDouble(),
                          max: 1000,
                          enabled: state.equalizerEnabled,
                          tokens: tokens,
                          onChanged: (v) => cubit.setBassBoost(v.round()),
                        ),
                        const SizedBox(height: 10),
                        _EffectSliderRow(
                          icon: Icons.surround_sound_outlined,
                          label: 'Audio espacial 3D (Virtualizer)',
                          valueLabel:
                              '${(state.virtualizerStrength / 10).round()}%',
                          value: state.virtualizerStrength.toDouble(),
                          max: 1000,
                          enabled: state.equalizerEnabled,
                          tokens: tokens,
                          onChanged: (v) => cubit.setVirtualizer(v.round()),
                        ),
                        const SizedBox(height: 10),
                        _EffectSliderRow(
                          icon: Icons.volume_up_outlined,
                          label: 'Ganancia / Preamp (Loudness)',
                          valueLabel:
                              '+${(state.loudnessGainMb / 100).toStringAsFixed(1)} dB',
                          value: state.loudnessGainMb.toDouble(),
                          max: 1500,
                          enabled: state.equalizerEnabled,
                          tokens: tokens,
                          onChanged: (v) => cubit.setLoudnessGain(v.round()),
                        ),
                      ],
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

class _EffectSliderRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String valueLabel;
  final double value;
  final double max;
  final bool enabled;
  final VyroThemeTokens tokens;
  final ValueChanged<double> onChanged;

  const _EffectSliderRow({
    required this.icon,
    required this.label,
    required this.valueLabel,
    required this.value,
    required this.max,
    required this.enabled,
    required this.tokens,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            Icon(
              icon,
              size: 18,
              color: enabled && value > 0 ? tokens.primary : tokens.textSecondary,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                style: VyroTypography.label.copyWith(
                  fontSize: 13,
                  color: tokens.textPrimary,
                ),
              ),
            ),
            Text(
              valueLabel,
              style: VyroTypography.metricSmall.copyWith(
                fontSize: 12,
                color:
                    enabled && value > 0 ? tokens.primary : tokens.textSecondary,
              ),
            ),
          ],
        ),
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 3.5,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
            activeTrackColor: enabled ? tokens.primary : tokens.disabled,
            inactiveTrackColor: tokens.progressTrack,
            thumbColor: enabled ? tokens.primary : tokens.textSecondary,
          ),
          child: Slider(
            value: value.clamp(0.0, max),
            min: 0,
            max: max,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}
