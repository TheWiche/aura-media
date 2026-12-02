import 'package:flutter/material.dart';
import '../../core/theme/vyro_colors.dart';
import '../../core/theme/vyro_dimensions.dart';
import '../../core/theme/vyro_typography.dart';
import '../../core/utils/formatters.dart';
import '../../features/downloader/data/models/download_task.dart';
import 'vyro_card.dart';
import 'vyro_progress.dart';

class VyroDownloadCard extends StatelessWidget {
  final DownloadTask task;
  final VoidCallback? onPause;
  final VoidCallback? onResume;
  final VoidCallback? onCancel;
  final VoidCallback? onRetry;
  final VoidCallback? onRemove;

  const VyroDownloadCard({
    super.key,
    required this.task,
    this.onPause,
    this.onResume,
    this.onCancel,
    this.onRetry,
    this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = VyroThemeTokens.of(context);
    final isAudio = task.mediaType == MediaType.audio;

    final progressColor = switch (task.status) {
      DownloadStatus.paused => tokens.warning,
      DownloadStatus.failed => tokens.error,
      _ => tokens.primary,
    };

    final extUpper = task.fileExtension.toUpperCase();
    final formatSubtitle = task.specSummary ??
        (isAudio ? '$extUpper · Audio' : '$extUpper · ${task.quality.shortLabel}');

    final speedText = Formatters.formatSpeed(task.speedBytesPerSec);
    final remainingBytes =
        (task.totalBytes - task.downloadedBytes).clamp(0, task.totalBytes);
    final etaText = Formatters.formatETA(remainingBytes, task.speedBytesPerSec);

    return VyroCard(
      padding: const EdgeInsets.all(VyroDimensions.space4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: VyroDimensions.radiusSmall,
                child: Container(
                  width: 52,
                  height: 52,
                  color: tokens.elevated,
                  child: task.thumbnailUrl != null
                      ? Image.network(
                          task.thumbnailUrl!,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => Icon(
                            isAudio
                                ? Icons.music_note_outlined
                                : Icons.videocam_outlined,
                            color: tokens.primary,
                            size: 22,
                          ),
                        )
                      : Icon(
                          isAudio
                              ? Icons.music_note_outlined
                              : Icons.videocam_outlined,
                          color: tokens.primary,
                          size: 22,
                        ),
                ),
              ),
              const SizedBox(width: VyroDimensions.space3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      task.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: VyroTypography.label.copyWith(
                        fontSize: 15,
                        color: tokens.textPrimary,
                      ),
                    ),
                    const SizedBox(height: VyroDimensions.space1),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.elevated,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: tokens.border),
                          ),
                          child: Text(
                            formatSubtitle,
                            style: VyroTypography.metricSmall.copyWith(
                              fontSize: 11,
                              color: tokens.textSecondary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: VyroDimensions.space2),
                        _StatusLabel(task: task, tokens: tokens),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),

          const SizedBox(height: VyroDimensions.space3),

          Row(
            children: [
              Expanded(
                child: VyroProgress(
                  value: task.status == DownloadStatus.queued
                      ? null
                      : task.progress,
                  color: progressColor,
                  height: 5,
                ),
              ),
              const SizedBox(width: VyroDimensions.space3),
              Text(
                task.status == DownloadStatus.queued
                    ? '...'
                    : '${task.progressPercent}%',
                style: VyroTypography.metricMedium.copyWith(
                  color: tokens.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),

          const SizedBox(height: VyroDimensions.space3),

          Row(
            children: [
              Expanded(
                child: _buildMetricsRow(
                  tokens: tokens,
                  speedText: speedText,
                  etaText: etaText,
                ),
              ),
              _buildActionButtons(tokens),
            ],
          ),

          if (task.errorMessage != null &&
              (task.status == DownloadStatus.failed ||
                  task.status == DownloadStatus.paused)) ...[
            const SizedBox(height: VyroDimensions.space3),
            Container(
              padding: const EdgeInsets.symmetric(
                horizontal: VyroDimensions.space3,
                vertical: VyroDimensions.space2,
              ),
              decoration: BoxDecoration(
                color: (task.status == DownloadStatus.paused
                        ? tokens.warning
                        : tokens.error)
                    .withValues(alpha: 0.1),
                borderRadius: VyroDimensions.radiusSmall,
              ),
              child: Row(
                children: [
                  Icon(
                    task.status == DownloadStatus.paused
                        ? Icons.wifi_tethering_error_rounded
                        : Icons.error_outline_rounded,
                    size: 16,
                    color: task.status == DownloadStatus.paused
                        ? tokens.warning
                        : tokens.error,
                  ),
                  const SizedBox(width: VyroDimensions.space2),
                  Expanded(
                    child: Text(
                      task.errorMessage!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: VyroTypography.bodySmall.copyWith(
                        color: task.status == DownloadStatus.paused
                            ? tokens.warning
                            : tokens.error,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMetricsRow({
    required VyroThemeTokens tokens,
    required String speedText,
    required String etaText,
  }) {
    if (task.status == DownloadStatus.queued) {
      return Text(
        'En espera de turno...',
        style: VyroTypography.bodySmall.copyWith(color: tokens.textSecondary),
      );
    }
    if (task.status == DownloadStatus.paused) {
      return Text(
        '${Formatters.formatBytes(task.downloadedBytes)} · Pausado',
        style: VyroTypography.metricSmall.copyWith(color: tokens.textSecondary),
      );
    }
    if (task.status == DownloadStatus.failed) {
      return Text(
        'Descarga interrumpida',
        style: VyroTypography.bodySmall.copyWith(color: tokens.error),
      );
    }

    return Wrap(
      spacing: VyroDimensions.space3,
      runSpacing: VyroDimensions.space1,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.bolt_rounded, size: 14, color: tokens.primary),
            const SizedBox(width: 3),
            Text(
              speedText,
              style:
                  VyroTypography.metricSmall.copyWith(color: tokens.textSecondary),
            ),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.schedule_outlined, size: 13, color: tokens.textSecondary),
            const SizedBox(width: 4),
            Text(
              etaText,
              style:
                  VyroTypography.metricSmall.copyWith(color: tokens.textSecondary),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildActionButtons(VyroThemeTokens tokens) {
    if (task.status == DownloadStatus.downloading) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _CircleIconButton(
            icon: Icons.pause_rounded,
            tooltip: 'Pausar',
            color: tokens.warning,
            tokens: tokens,
            onPressed: onPause,
          ),
          const SizedBox(width: VyroDimensions.space2),
          _CircleIconButton(
            icon: Icons.close_rounded,
            tooltip: 'Cancelar',
            color: tokens.error,
            tokens: tokens,
            onPressed: onCancel,
          ),
        ],
      );
    }

    if (task.status == DownloadStatus.paused) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _CircleIconButton(
            icon: Icons.play_arrow_rounded,
            tooltip: 'Reanudar',
            color: tokens.primary,
            tokens: tokens,
            onPressed: onResume,
          ),
          const SizedBox(width: VyroDimensions.space2),
          _CircleIconButton(
            icon: Icons.delete_outline_rounded,
            tooltip: 'Eliminar',
            color: tokens.textSecondary,
            tokens: tokens,
            onPressed: onRemove,
          ),
        ],
      );
    }

    if (task.status == DownloadStatus.queued) {
      return _CircleIconButton(
        icon: Icons.close_rounded,
        tooltip: 'Quitar de la cola',
        color: tokens.textSecondary,
        tokens: tokens,
        onPressed: onCancel,
      );
    }

    if (task.status == DownloadStatus.failed) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _CircleIconButton(
            icon: Icons.refresh_rounded,
            tooltip: 'Reintentar',
            color: tokens.primary,
            tokens: tokens,
            onPressed: onRetry,
          ),
          const SizedBox(width: VyroDimensions.space2),
          _CircleIconButton(
            icon: Icons.delete_outline_rounded,
            tooltip: 'Eliminar',
            color: tokens.textSecondary,
            tokens: tokens,
            onPressed: onRemove,
          ),
        ],
      );
    }

    return const SizedBox.shrink();
  }
}

class _StatusLabel extends StatelessWidget {
  final DownloadTask task;
  final VyroThemeTokens tokens;
  const _StatusLabel({required this.task, required this.tokens});

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (task.status) {
      DownloadStatus.queued => ('En cola', tokens.textSecondary),
      DownloadStatus.downloading => ('Descargando', tokens.primary),
      DownloadStatus.paused => ('Pausado', tokens.warning),
      DownloadStatus.completed => ('Completada', tokens.success),
      DownloadStatus.failed => ('Fallida', tokens.error),
      DownloadStatus.canceled => ('Cancelada', tokens.textSecondary),
    };

    return Text(
      '· $label',
      style: VyroTypography.bodySmall.copyWith(
        color: color,
        fontWeight: FontWeight.w600,
      ),
    );
  }
}

class _CircleIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final VyroThemeTokens tokens;
  final VoidCallback? onPressed;

  const _CircleIconButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.tokens,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: tokens.elevated,
        shape: CircleBorder(
          side: BorderSide(color: tokens.border, width: 1),
        ),
        child: InkWell(
          onTap: onPressed,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 34,
            height: 34,
            child: Center(child: Icon(icon, size: 18, color: color)),
          ),
        ),
      ),
    );
  }
}
