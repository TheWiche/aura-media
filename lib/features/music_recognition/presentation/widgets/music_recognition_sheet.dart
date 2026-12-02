import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/services/permission_service.dart';
import '../../../../core/services/settings_service.dart';
import '../../../../core/theme/aura_colors.dart';
import '../../../../core/theme/aura_dimensions.dart';
import '../../../../core/theme/aura_typography.dart';
import '../../../../shared/widgets/aura_button.dart';
import '../../../../shared/widgets/aura_card.dart';
import '../../data/models/recognized_track.dart';
import '../bloc/music_recognition_cubit.dart';
import '../bloc/music_recognition_state.dart';

class MusicRecognitionSheet extends StatefulWidget {
  final ValueChanged<RecognizedTrack> onUseTrackUrl;
  final VoidCallback? onOpenSettings;

  const MusicRecognitionSheet({
    super.key,
    required this.onUseTrackUrl,
    this.onOpenSettings,
  });

  @override
  State<MusicRecognitionSheet> createState() => _MusicRecognitionSheetState();
}

class _MusicRecognitionSheetState extends State<MusicRecognitionSheet>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;
  final TextEditingController _quickKeyController = TextEditingController();
  bool _obscureQuickKey = true;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
  }

  void _syncPulseAnimation(RecognitionStatus status, bool reduceAnimations) {
    if (status == RecognitionStatus.recording && !reduceAnimations) {
      if (!_pulseController.isAnimating) {
        _pulseController.repeat(reverse: true);
      }
    } else if (_pulseController.isAnimating) {
      _pulseController.stop();
    }
  }

  @override
  void dispose() {
    _pulseController.dispose();
    _quickKeyController.dispose();
    super.dispose();
  }

  Future<void> _saveQuickApiKey() async {
    final key = _quickKeyController.text.trim();
    if (key.isEmpty) return;
    await SettingsService.instance.setShazamApiKey(key);
    _quickKeyController.clear();
    if (!mounted) return;
    await context.read<MusicRecognitionCubit>().startListening();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = AuraThemeTokens.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          AuraDimensions.space5,
          AuraDimensions.space3,
          AuraDimensions.space5,
          AuraDimensions.space5 + bottomInset,
        ),
        child: BlocBuilder<MusicRecognitionCubit, MusicRecognitionState>(
          builder: (context, state) {
            _syncPulseAnimation(state.status, tokens.reduceAnimations);
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: tokens.divider,
                        borderRadius: AuraDimensions.radiusFull,
                      ),
                    ),
                  ),
                  const SizedBox(height: AuraDimensions.space4),
                  _buildHeader(context, tokens, state),
                  const SizedBox(height: AuraDimensions.space5),
                  switch (state.status) {
                    RecognitionStatus.idle =>
                      _buildIdleView(context, tokens, state),
                    RecognitionStatus.recording =>
                      _buildRecordingView(context, tokens, state),
                    RecognitionStatus.analyzing =>
                      _buildAnalyzingView(context, tokens, state),
                    RecognitionStatus.success =>
                      _buildSuccessView(context, tokens, state),
                    RecognitionStatus.error =>
                      _buildErrorView(context, tokens, state),
                  },
                  if (state.history.isNotEmpty &&
                      (state.status == RecognitionStatus.idle ||
                          state.status == RecognitionStatus.error)) ...[
                    const SizedBox(height: AuraDimensions.space5),
                    _buildRecentHistory(context, tokens, state),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    AuraThemeTokens tokens,
    MusicRecognitionState state,
  ) {
    return Row(
      children: [
        Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: tokens.primary.withValues(alpha: 0.14),
            borderRadius: AuraDimensions.radiusMedium,
          ),
          child: Icon(
            Icons.graphic_eq_rounded,
            color: tokens.primary,
            size: 22,
          ),
        ),
        const SizedBox(width: AuraDimensions.space3),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Identificar canción',
                style: AuraTypography.headingSmall.copyWith(
                  color: tokens.textPrimary,
                ),
              ),
              Text(
                'ShazamAPI · ${state.monthlyUsageCount} consultas este mes',
                style: AuraTypography.bodySmall.copyWith(
                  color: tokens.textSecondary,
                  fontSize: 12,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: 'Cerrar',
          onPressed: () {
            if (state.status == RecognitionStatus.recording) {
              context.read<MusicRecognitionCubit>().cancelListening();
            }
            Navigator.of(context).pop();
          },
          icon: Icon(Icons.close_rounded, color: tokens.textSecondary),
        ),
      ],
    );
  }

  Widget _buildIdleView(
    BuildContext context,
    AuraThemeTokens tokens,
    MusicRecognitionState state,
  ) {
    return Column(
      children: [
        GestureDetector(
          onTap: () => context.read<MusicRecognitionCubit>().startListening(),
          child: Container(
            width: 112,
            height: 112,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: tokens.primary.withValues(alpha: 0.14),
              border: Border.all(
                color: tokens.primary.withValues(alpha: 0.45),
                width: 2,
              ),
            ),
            child: Icon(
              Icons.mic_rounded,
              color: tokens.primary,
              size: 46,
            ),
          ),
        ),
        const SizedBox(height: AuraDimensions.space4),
        Text(
          'Toca para escuchar la música cercana',
          textAlign: TextAlign.center,
          style: AuraTypography.label.copyWith(
            fontSize: 16,
            color: tokens.textPrimary,
          ),
        ),
        const SizedBox(height: AuraDimensions.space1),
        Text(
          'Grabaremos un fragmento de 6 segundos para encontrar la canción y enviarla directo al descargador.',
          textAlign: TextAlign.center,
          style: AuraTypography.bodySmall.copyWith(
            color: tokens.textSecondary,
            height: 1.4,
          ),
        ),
        const SizedBox(height: AuraDimensions.space5),
        AuraButton(
          label: 'Escuchar ahora',
          icon: Icons.mic_rounded,
          onPressed: () =>
              context.read<MusicRecognitionCubit>().startListening(),
        ),
      ],
    );
  }

  Widget _buildRecordingView(
    BuildContext context,
    AuraThemeTokens tokens,
    MusicRecognitionState state,
  ) {
    final bars = state.waveformSamples.isEmpty
        ? List<double>.filled(24, 0.12)
        : state.waveformSamples;

    return Column(
      children: [
        AnimatedBuilder(
          animation: _pulseController,
          builder: (context, child) {
            final pulseScale = tokens.reduceAnimations
                ? 1.0
                : 1.0 + (_pulseController.value * 0.12) + (state.currentAmplitude * 0.16);
            return Stack(
              alignment: Alignment.center,
              children: [
                Transform.scale(
                  scale: pulseScale,
                  child: Container(
                    width: 116,
                    height: 116,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: tokens.primary.withValues(alpha: 0.12),
                      border: Border.all(
                        color: tokens.primary.withValues(alpha: 0.35),
                        width: 2,
                      ),
                    ),
                  ),
                ),
                Container(
                  width: 86,
                  height: 86,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: tokens.primary,
                  ),
                  child: Icon(
                    Icons.mic_rounded,
                    color: tokens.onPrimary,
                    size: 40,
                  ),
                ),
              ],
            );
          },
        ),
        const SizedBox(height: AuraDimensions.space4),
        Text(
          'Escuchando... ${state.remainingSeconds}s',
          style: AuraTypography.headingMedium.copyWith(
            color: tokens.primary,
          ),
        ),
        const SizedBox(height: AuraDimensions.space1),
        Text(
          'Acerca el micrófono a la canción o altavoz',
          style: AuraTypography.bodySmall.copyWith(
            color: tokens.textSecondary,
          ),
        ),
        const SizedBox(height: AuraDimensions.space4),
        SizedBox(
          height: 44,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              for (final amp in bars)
                AnimatedContainer(
                  duration: Duration(
                    milliseconds: tokens.reduceAnimations ? 0 : 80,
                  ),
                  width: 5,
                  height: (8 + (amp * 34)).clamp(8.0, 42.0),
                  margin: const EdgeInsets.symmetric(horizontal: 2.5),
                  decoration: BoxDecoration(
                    color: tokens.primary.withValues(
                      alpha: (0.4 + amp * 0.6).clamp(0.4, 1.0),
                    ),
                    borderRadius: AuraDimensions.radiusFull,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: AuraDimensions.space5),
        Row(
          children: [
            Expanded(
              child: AuraButton(
                label: 'Cancelar',
                icon: Icons.close_rounded,
                variant: AuraButtonVariant.danger,
                onPressed: () =>
                    context.read<MusicRecognitionCubit>().cancelListening(),
              ),
            ),
            const SizedBox(width: AuraDimensions.space3),
            Expanded(
              child: AuraButton(
                label: 'Analizar ya',
                icon: Icons.check_rounded,
                variant: AuraButtonVariant.primary,
                onPressed: state.canStopEarly
                    ? () =>
                        context.read<MusicRecognitionCubit>().stopAndAnalyze()
                    : null,
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildAnalyzingView(
    BuildContext context,
    AuraThemeTokens tokens,
    MusicRecognitionState state,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AuraDimensions.space6),
      child: Column(
        children: [
          SizedBox(
            width: 64,
            height: 64,
            child: CircularProgressIndicator(
              strokeWidth: 4,
              color: tokens.primary,
              backgroundColor: tokens.progressTrack,
            ),
          ),
          const SizedBox(height: AuraDimensions.space5),
          Text(
            state.analyzingLabel,
            textAlign: TextAlign.center,
            style: AuraTypography.headingSmall.copyWith(
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: AuraDimensions.space1),
          Text(
            'Buscando huella acústica y enlace oficial en YouTube...',
            textAlign: TextAlign.center,
            style: AuraTypography.bodySmall.copyWith(
              color: tokens.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSuccessView(
    BuildContext context,
    AuraThemeTokens tokens,
    MusicRecognitionState state,
  ) {
    final track = state.recognizedTrack!;
    final hasLink = track.hasYoutubeUrl;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AuraCard(
          borderColor: tokens.primary.withValues(alpha: 0.4),
          padding: const EdgeInsets.all(AuraDimensions.space4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: AuraDimensions.radiusMedium,
                child: Container(
                  width: 82,
                  height: 82,
                  color: tokens.primary.withValues(alpha: 0.14),
                  child: track.coverArtUrl != null
                      ? Image.network(
                          track.coverArtUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Icon(
                            Icons.music_note_rounded,
                            color: tokens.primary,
                            size: 34,
                          ),
                        )
                      : Icon(
                          Icons.music_note_rounded,
                          color: tokens.primary,
                          size: 34,
                        ),
                ),
              ),
              const SizedBox(width: AuraDimensions.space4),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AuraTypography.headingSmall.copyWith(
                        fontSize: 16,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      track.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AuraTypography.bodyMedium.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                    const SizedBox(height: AuraDimensions.space2),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (track.genre != null && track.genre!.isNotEmpty)
                          _TagChip(
                            label: track.genre!,
                            color: tokens.primary,
                          ),
                        _TagChip(
                          label: hasLink ? 'YouTube listo' : 'Sin link YouTube',
                          color: hasLink ? tokens.audio : tokens.warning,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (hasLink) ...[
          const SizedBox(height: AuraDimensions.space3),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AuraDimensions.space3,
              vertical: AuraDimensions.space2,
            ),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: AuraDimensions.radiusSmall,
              border: Border.all(color: tokens.divider),
            ),
            child: Row(
              children: [
                Icon(Icons.link_rounded, size: 16, color: tokens.audio),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    track.youtubeUrl!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AuraTypography.metricSmall.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: AuraDimensions.space5),
        if (hasLink)
          AuraButton(
            label: 'Usar en descargador',
            icon: Icons.download_rounded,
            onPressed: () {
              widget.onUseTrackUrl(track);
              Navigator.of(context).pop();
            },
          ),
        const SizedBox(height: AuraDimensions.space3),
        AuraButton(
          label: 'Escuchar otra canción',
          icon: Icons.mic_rounded,
          variant: AuraButtonVariant.secondary,
          onPressed: () =>
              context.read<MusicRecognitionCubit>().startListening(),
        ),
      ],
    );
  }

  Widget _buildErrorView(
    BuildContext context,
    AuraThemeTokens tokens,
    MusicRecognitionState state,
  ) {
    final errType = state.errorType ?? RecognitionErrorType.unknown;
    final isMissingKey = errType == RecognitionErrorType.missingApiKey ||
        errType == RecognitionErrorType.invalidApiKey;
    final isPermanentPerm =
        errType == RecognitionErrorType.permissionPermanentlyDenied;

    final IconData icon = switch (errType) {
      RecognitionErrorType.permissionDenied ||
      RecognitionErrorType.permissionPermanentlyDenied =>
        Icons.mic_off_rounded,
      RecognitionErrorType.networkError => Icons.wifi_off_rounded,
      RecognitionErrorType.missingApiKey ||
      RecognitionErrorType.invalidApiKey =>
        Icons.vpn_key_off_rounded,
      RecognitionErrorType.quotaExceeded => Icons.hourglass_disabled_rounded,
      RecognitionErrorType.silentAudio ||
      RecognitionErrorType.tooShort =>
        Icons.volume_off_rounded,
      _ => Icons.music_off_rounded,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AuraCard(
          borderColor: tokens.error.withValues(alpha: 0.35),
          backgroundColor: tokens.error.withValues(alpha: 0.08),
          padding: const EdgeInsets.all(AuraDimensions.space4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: tokens.error, size: 28),
              const SizedBox(width: AuraDimensions.space3),
              Expanded(
                child: Text(
                  state.errorMessage ?? 'No se pudo identificar la canción.',
                  style: AuraTypography.bodyMedium.copyWith(
                    color: tokens.textPrimary,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (isMissingKey &&
            SettingsService.instance.getShazamProvider() !=
                ShazamApiProvider.customProxy) ...[
          const SizedBox(height: AuraDimensions.space4),
          Text(
            'Pega tu X-RapidAPI-Key de ShazamAPI (RapidAPI):',
            style: AuraTypography.label.copyWith(
              color: tokens.textPrimary,
              fontSize: 13,
            ),
          ),
          const SizedBox(height: AuraDimensions.space2),
          Container(
            height: AuraDimensions.inputHeight,
            decoration: BoxDecoration(
              color: tokens.card,
              borderRadius: AuraDimensions.radiusMedium,
              border: Border.all(color: tokens.divider),
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: AuraDimensions.space3,
            ),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _quickKeyController,
                    obscureText: _obscureQuickKey,
                    style: AuraTypography.bodyMedium.copyWith(
                      color: tokens.textPrimary,
                    ),
                    decoration: InputDecoration(
                      hintText: 'rapidapi_key_...',
                      hintStyle: AuraTypography.bodyMedium.copyWith(
                        color: tokens.textSecondary,
                      ),
                      border: InputBorder.none,
                      filled: false,
                      isDense: true,
                    ),
                  ),
                ),
                IconButton(
                  icon: Icon(
                    _obscureQuickKey
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                    size: 18,
                    color: tokens.textSecondary,
                  ),
                  onPressed: () =>
                      setState(() => _obscureQuickKey = !_obscureQuickKey),
                ),
              ],
            ),
          ),
          const SizedBox(height: AuraDimensions.space3),
          AuraButton(
            label: 'Guardar y escuchar',
            icon: Icons.vpn_key_rounded,
            onPressed: _saveQuickApiKey,
          ),
        ],
        const SizedBox(height: AuraDimensions.space4),
        if (isPermanentPerm)
          AuraButton(
            label: 'Abrir Ajustes del sistema',
            icon: Icons.settings_rounded,
            onPressed: () => PermissionService.instance.openSystemAppSettings(),
          )
        else ...[
          AuraButton(
            label: 'Reintentar',
            icon: Icons.refresh_rounded,
            variant: isMissingKey
                ? AuraButtonVariant.secondary
                : AuraButtonVariant.primary,
            onPressed: () =>
                context.read<MusicRecognitionCubit>().startListening(),
          ),
          if (widget.onOpenSettings != null &&
              (isMissingKey || errType == RecognitionErrorType.quotaExceeded)) ...[
            const SizedBox(height: AuraDimensions.space2),
            AuraButton(
              label: 'Configurar en Ajustes',
              icon: Icons.tune_rounded,
              variant: AuraButtonVariant.secondary,
              onPressed: () {
                Navigator.of(context).pop();
                widget.onOpenSettings!();
              },
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildRecentHistory(
    BuildContext context,
    AuraThemeTokens tokens,
    MusicRecognitionState state,
  ) {
    final items = state.history.take(4).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              'RECIENTES',
              style: AuraTypography.bodySmall.copyWith(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.0,
                color: tokens.textSecondary,
              ),
            ),
            const Spacer(),
            GestureDetector(
              onTap: () =>
                  context.read<MusicRecognitionCubit>().clearHistory(),
              child: Text(
                'Limpiar',
                style: AuraTypography.bodySmall.copyWith(
                  color: tokens.primary,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: AuraDimensions.space2),
        for (final track in items)
          Padding(
            padding: const EdgeInsets.only(bottom: AuraDimensions.space2),
            child: AuraCard(
              borderRadius: AuraDimensions.radiusMedium,
              padding: const EdgeInsets.symmetric(
                horizontal: AuraDimensions.space3,
                vertical: AuraDimensions.space2,
              ),
              onTap: track.hasYoutubeUrl
                  ? () {
                      widget.onUseTrackUrl(track);
                      Navigator.of(context).pop();
                    }
                  : null,
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: AuraDimensions.radiusSmall,
                    child: Container(
                      width: 40,
                      height: 40,
                      color: tokens.primary.withValues(alpha: 0.12),
                      child: track.coverArtUrl != null
                          ? Image.network(
                              track.coverArtUrl!,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => Icon(
                                Icons.music_note_rounded,
                                size: 18,
                                color: tokens.primary,
                              ),
                            )
                          : Icon(
                              Icons.music_note_rounded,
                              size: 18,
                              color: tokens.primary,
                            ),
                    ),
                  ),
                  const SizedBox(width: AuraDimensions.space3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AuraTypography.label.copyWith(
                            fontSize: 13,
                            color: tokens.textPrimary,
                          ),
                        ),
                        Text(
                          track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AuraTypography.bodySmall.copyWith(
                            fontSize: 11,
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (track.hasYoutubeUrl)
                    Icon(
                      Icons.download_for_offline_outlined,
                      size: 20,
                      color: tokens.primary,
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _TagChip extends StatelessWidget {
  final String label;
  final Color color;

  const _TagChip({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: AuraTypography.bodySmall.copyWith(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
