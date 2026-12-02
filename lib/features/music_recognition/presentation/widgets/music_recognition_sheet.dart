import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/services/permission_service.dart';
import '../../../../core/services/settings_service.dart';
import '../../../../core/theme/vyro_colors.dart';
import '../../../../core/theme/vyro_dimensions.dart';
import '../../../../core/theme/vyro_typography.dart';
import '../../../../shared/widgets/vyro_button.dart';
import '../../../../shared/widgets/vyro_card.dart';
import '../../data/datasources/audio_capture_service.dart';
import '../../data/models/recognized_track.dart';
import '../bloc/music_recognition_cubit.dart';
import '../bloc/music_recognition_state.dart';

/// VYRO Music Recognition Sheet — obsidian surface, focused Mint Pulse ring
/// during listening, clean song match actions ("Descargar · [fmt]" + "Ver formatos").
class MusicRecognitionSheet extends StatefulWidget {
  final ValueChanged<RecognizedTrack> onUseTrackUrl;
  final Future<void> Function(RecognizedTrack track)? onQuickDownloadTrack;
  final VoidCallback? onOpenSettings;
  final bool autoStart;

  const MusicRecognitionSheet({
    super.key,
    required this.onUseTrackUrl,
    this.onQuickDownloadTrack,
    this.onOpenSettings,
    this.autoStart = true,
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
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final cubit = context.read<MusicRecognitionCubit>();
      final st = cubit.state.status;
      if (widget.autoStart &&
          st != RecognitionStatus.recording &&
          st != RecognitionStatus.analyzing) {
        cubit.startListening();
      }
    });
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
    await SettingsService.instance.setShazamProvider(
      ShazamApiProvider.rapidApiShazam,
    );
    await SettingsService.instance.setShazamApiKey(key);
    if (!mounted) return;
    context.read<MusicRecognitionCubit>().startListening();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = VyroThemeTokens.of(context);
    final bottomPadding = MediaQuery.of(context).viewInsets.bottom +
        MediaQuery.of(context).padding.bottom;

    return Container(
      decoration: BoxDecoration(
        color: tokens.background,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: tokens.border)),
      ),
      padding: EdgeInsets.fromLTRB(24, 14, 24, 24 + bottomPadding),
      child: BlocBuilder<MusicRecognitionCubit, MusicRecognitionState>(
        builder: (context, state) {
          final isListeningView = state.status == RecognitionStatus.recording ||
              state.status == RecognitionStatus.analyzing ||
              state.status == RecognitionStatus.idle;

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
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
              if (!isListeningView) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Reconocimiento musical',
                        style: VyroTypography.headingSmall.copyWith(
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      visualDensity: VisualDensity.compact,
                      icon: Icon(
                        Icons.close_rounded,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 16),

              if (state.status == RecognitionStatus.idle ||
                  state.status == RecognitionStatus.recording ||
                  state.status == RecognitionStatus.analyzing)
                _buildListeningView(context, tokens, state)
              else if (state.status == RecognitionStatus.success &&
                  state.recognizedTrack != null)
                _buildSuccessView(
                  context,
                  tokens,
                  state.recognizedTrack!,
                  state,
                )
              else
                _buildErrorView(context, tokens, state),

              if (state.history.isNotEmpty &&
                  state.status != RecognitionStatus.recording &&
                  state.status != RecognitionStatus.analyzing) ...[
                const SizedBox(height: 20),
                _buildRecentHistory(context, tokens, state),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _buildListeningView(
    BuildContext context,
    VyroThemeTokens tokens,
    MusicRecognitionState state,
  ) {
    final isAnalyzing = state.status == RecognitionStatus.analyzing;
    final isInternal = state.captureSource == AudioCaptureSource.internalAudio;
    final amp = state.currentAmplitude;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        children: [
          if (state.internalCaptureSupported && !isAnalyzing) ...[
            _SourceSelectorRow(
              selectedSource: state.captureSource,
              tokens: tokens,
              onSelect: (source) => context
                  .read<MusicRecognitionCubit>()
                  .switchCaptureSource(source),
            ),
            if (isInternal) ...[
              const SizedBox(height: 8),
              Text(
                'Android usa su diálogo estándar para acceder al audio interno · VYRO no graba tu pantalla',
                textAlign: TextAlign.center,
                style: VyroTypography.bodySmall.copyWith(
                  fontSize: 11,
                  color: tokens.textSecondary,
                ),
              ),
            ],
            const SizedBox(height: 16),
          ],
          AnimatedBuilder(
            animation: _pulseController,
            builder: (context, _) {
              final pulse = tokens.reduceAnimations
                  ? 0.0
                  : _pulseController.value * 0.10 + (amp * 0.14);
              return Transform.scale(
                scale: 1.0 + pulse,
                child: Container(
                  width: 142,
                  height: 142,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: tokens.primary,
                      width: 3,
                    ),
                    color: tokens.surface,
                  ),
                  child: Center(
                    child: Container(
                      width: 104,
                      height: 104,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: tokens.elevated,
                      ),
                      child: Center(
                        child: isAnalyzing
                            ? SizedBox(
                                width: 32,
                                height: 32,
                                child: CircularProgressIndicator(
                                  strokeWidth: 3,
                                  color: tokens.primary,
                                ),
                              )
                            : _MinimalBars(
                                amplitude: amp,
                                color: tokens.primary,
                              ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 22),
          Text(
            isAnalyzing
                ? 'Identificando canción...'
                : (isInternal ? 'Escuchando audio interno...' : 'Escuchando...'),
            textAlign: TextAlign.center,
            style: VyroTypography.headingMedium.copyWith(
              color: tokens.textPrimary,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            isAnalyzing
                ? 'Buscando coincidencia musical'
                : (isInternal
                    ? 'Reproduce el video o canción en tu celular (puedes cambiar de app mientras escucho)'
                    : 'Acerca tu teléfono a la fuente de sonido'),
            textAlign: TextAlign.center,
            style: VyroTypography.bodyMedium.copyWith(
              color: tokens.textSecondary,
            ),
          ),
          const SizedBox(height: 24),
          if (!isAnalyzing)
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (state.canStopEarly) ...[
                  SizedBox(
                    width: 140,
                    child: VyroButton(
                      label: 'Analizar ya',
                      onPressed: () => context
                          .read<MusicRecognitionCubit>()
                          .stopAndAnalyze(),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                SizedBox(
                  width: 140,
                  child: VyroButton(
                    label: 'Cancelar',
                    variant: VyroButtonVariant.secondary,
                    onPressed: () {
                      context.read<MusicRecognitionCubit>().cancelListening();
                      Navigator.of(context).pop();
                    },
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildSuccessView(
    BuildContext context,
    VyroThemeTokens tokens,
    RecognizedTrack track,
    MusicRecognitionState state,
  ) {
    final quickFormat = SettingsService.instance.getAudioFormat().shortLabel;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        VyroCard(
          padding: const EdgeInsets.all(14),
          borderRadius: VyroDimensions.radiusLarge,
          child: Row(
            children: [
              ClipRRect(
                borderRadius: VyroDimensions.radiusMedium,
                child: Container(
                  width: 72,
                  height: 72,
                  color: tokens.elevated,
                  child: track.coverArtUrl != null
                      ? Image.network(
                          track.coverArtUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Icon(
                            Icons.music_note_rounded,
                            color: tokens.primary,
                            size: 30,
                          ),
                        )
                      : Icon(
                          Icons.music_note_rounded,
                          color: tokens.primary,
                          size: 30,
                        ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      track.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: VyroTypography.headingSmall.copyWith(
                        fontSize: 16,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      track.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: VyroTypography.bodyMedium.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        if (track.genre != null && track.genre!.isNotEmpty)
                          _Badge(
                            label: track.genre!,
                            color: tokens.textSecondary,
                            tokens: tokens,
                          ),
                        _Badge(
                          label: track.hasYoutubeUrl
                              ? 'YouTube listo'
                              : 'Sin enlace YouTube',
                          color: track.hasYoutubeUrl
                              ? tokens.primary
                              : tokens.warning,
                          tokens: tokens,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (track.hasYoutubeUrl) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: VyroDimensions.radiusMedium,
              border: Border.all(color: tokens.border),
            ),
            child: Row(
              children: [
                Icon(Icons.link_rounded, size: 16, color: tokens.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    track.youtubeUrl!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: VyroTypography.metricSmall.copyWith(
                      fontSize: 11,
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
                IconButton(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: track.youtubeUrl!));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Enlace copiado')),
                    );
                  },
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Copiar enlace',
                  icon: Icon(
                    Icons.copy_rounded,
                    size: 16,
                    color: tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          VyroButton(
            label: widget.onQuickDownloadTrack != null
                ? 'Descargar · $quickFormat'
                : 'Ver formatos',
            icon: Icons.download_rounded,
            onPressed: () async {
              if (widget.onQuickDownloadTrack != null) {
                Navigator.of(context).pop();
                await widget.onQuickDownloadTrack!(track);
              } else {
                widget.onUseTrackUrl(track);
                Navigator.of(context).pop();
              }
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              if (widget.onQuickDownloadTrack != null) ...[
                Expanded(
                  child: VyroButton(
                    label: 'Ver formatos',
                    icon: Icons.tune_rounded,
                    variant: VyroButtonVariant.secondary,
                    onPressed: () {
                      widget.onUseTrackUrl(track);
                      Navigator.of(context).pop();
                    },
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: VyroButton(
                  label: 'Escuchar otra',
                  icon: Icons.mic_none_rounded,
                  variant: VyroButtonVariant.secondary,
                  onPressed: () =>
                      context.read<MusicRecognitionCubit>().startListening(),
                ),
              ),
            ],
          ),
        ] else ...[
          const SizedBox(height: 14),
          VyroButton(
            label: 'Escuchar otra canción',
            icon: Icons.mic_none_rounded,
            variant: VyroButtonVariant.secondary,
            onPressed: () =>
                context.read<MusicRecognitionCubit>().startListening(),
          ),
        ],
      ],
    );
  }

  Widget _buildErrorView(
    BuildContext context,
    VyroThemeTokens tokens,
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
        VyroCard(
          borderColor: tokens.error.withValues(alpha: 0.35),
          backgroundColor: tokens.error.withValues(alpha: 0.08),
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: tokens.error, size: 24),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  state.errorMessage ?? 'No se pudo identificar la canción.',
                  style: VyroTypography.bodyMedium.copyWith(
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
          const SizedBox(height: 14),
          TextField(
            controller: _quickKeyController,
            obscureText: _obscureQuickKey,
            style: VyroTypography.bodyMedium.copyWith(color: tokens.textPrimary),
            decoration: InputDecoration(
              hintText: 'X-RapidAPI-Key...',
              suffixIcon: IconButton(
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
            ),
          ),
          const SizedBox(height: 10),
          VyroButton(
            label: 'Guardar y escuchar',
            icon: Icons.vpn_key_rounded,
            onPressed: _saveQuickApiKey,
          ),
        ],
        const SizedBox(height: 16),
        if (isPermanentPerm)
          VyroButton(
            label: 'Abrir Ajustes del sistema',
            icon: Icons.settings_outlined,
            onPressed: () => PermissionService.instance.openSystemAppSettings(),
          )
        else ...[
          VyroButton(
            label: 'Reintentar',
            icon: Icons.refresh_rounded,
            variant: isMissingKey
                ? VyroButtonVariant.secondary
                : VyroButtonVariant.primary,
            onPressed: () =>
                context.read<MusicRecognitionCubit>().startListening(),
          ),
          if (widget.onOpenSettings != null &&
              (isMissingKey || errType == RecognitionErrorType.quotaExceeded)) ...[
            const SizedBox(height: 10),
            VyroButton(
              label: 'Configurar en Ajustes',
              icon: Icons.tune_rounded,
              variant: VyroButtonVariant.secondary,
              onPressed: () {
                Navigator.of(context).pop();
                widget.onOpenSettings!();
              },
            ),
          ],
          if (state.internalCaptureSupported) ...[
            const SizedBox(height: 12),
            _SourceSelectorRow(
              selectedSource: state.captureSource,
              tokens: tokens,
              onSelect: (source) => context
                  .read<MusicRecognitionCubit>()
                  .switchCaptureSource(source),
            ),
          ],
        ],
      ],
    );
  }

  Widget _buildRecentHistory(
    BuildContext context,
    VyroThemeTokens tokens,
    MusicRecognitionState state,
  ) {
    final items = state.history.take(3).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              'RECIENTES',
              style: VyroTypography.bodySmall.copyWith(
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
                style: VyroTypography.bodySmall.copyWith(
                  color: tokens.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        for (final track in items)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: VyroCard(
              borderRadius: VyroDimensions.radiusMedium,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              onTap: track.hasYoutubeUrl
                  ? () {
                      widget.onUseTrackUrl(track);
                      Navigator.of(context).pop();
                    }
                  : null,
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: VyroDimensions.radiusSmall,
                    child: Container(
                      width: 38,
                      height: 38,
                      color: tokens.elevated,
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
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: VyroTypography.label.copyWith(
                            fontSize: 13,
                            color: tokens.textPrimary,
                          ),
                        ),
                        Text(
                          track.artist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: VyroTypography.bodySmall.copyWith(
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
                      size: 18,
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

class _Badge extends StatelessWidget {
  final String label;
  final Color color;
  final VyroThemeTokens tokens;

  const _Badge({
    required this.label,
    required this.color,
    required this.tokens,
  });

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
        style: VyroTypography.bodySmall.copyWith(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _MinimalBars extends StatelessWidget {
  final double amplitude;
  final Color color;

  const _MinimalBars({
    required this.amplitude,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final factors = [0.42, 0.72, 1.0, 0.72, 0.42];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (int i = 0; i < factors.length; i++) ...[
          Container(
            width: 4.5,
            height: 14 + (factors[i] * (12 + amplitude * 24)),
            decoration: BoxDecoration(
              color: color,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
          if (i < factors.length - 1) const SizedBox(width: 5),
        ],
      ],
    );
  }
}

class _SourceSelectorRow extends StatelessWidget {
  final AudioCaptureSource selectedSource;
  final VyroThemeTokens tokens;
  final ValueChanged<AudioCaptureSource> onSelect;

  const _SourceSelectorRow({
    required this.selectedSource,
    required this.tokens,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: VyroDimensions.radiusFull,
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        children: [
          _buildOption(
            source: AudioCaptureSource.microphone,
            icon: Icons.mic_none_rounded,
            label: 'Micrófono',
          ),
          const SizedBox(width: 4),
          _buildOption(
            source: AudioCaptureSource.internalAudio,
            icon: Icons.phone_android_rounded,
            label: 'Audio del celular',
          ),
        ],
      ),
    );
  }

  Widget _buildOption({
    required AudioCaptureSource source,
    required IconData icon,
    required String label,
  }) {
    final active = selectedSource == source;
    return Expanded(
      child: InkWell(
        onTap: () => onSelect(source),
        borderRadius: VyroDimensions.radiusFull,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: active ? tokens.primary : Colors.transparent,
            borderRadius: VyroDimensions.radiusFull,
          ),
          alignment: Alignment.center,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 16,
                  color: active ? tokens.onPrimary : tokens.textSecondary,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: VyroTypography.label.copyWith(
                    fontSize: 12,
                    color: active ? tokens.onPrimary : tokens.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
