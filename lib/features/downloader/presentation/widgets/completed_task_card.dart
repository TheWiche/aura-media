import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:open_filex/open_filex.dart';
import 'package:share_plus/share_plus.dart';
import '../../../../core/services/media_opener_service.dart';
import '../../../../core/theme/vyro_colors.dart';
import '../../../../core/theme/vyro_dimensions.dart';
import '../../../../core/theme/vyro_typography.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../shared/widgets/vyro_card.dart';
import '../../data/models/download_task.dart';

class CompletedTaskCard extends StatelessWidget {
  final DownloadTask task;
  final void Function(bool deletePhysicalFile) onRemove;
  final VoidCallback? onPlay;

  const CompletedTaskCard({
    super.key,
    required this.task,
    required this.onRemove,
    this.onPlay,
  });

  Future<void> _openFile(BuildContext context) async {
    if (onPlay != null) {
      onPlay!();
      return;
    }
    if (task.savedPath == null) return;
    try {
      final result = await MediaOpenerService.openFile(
        task.savedPath!,
        mediaType: task.mediaType,
      );
      if (result.type != ResultType.done && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo abrir el archivo: ${result.message}')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error al abrir: $e')),
        );
      }
    }
  }

  Future<void> _shareFile() async {
    if (task.savedPath == null) return;
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(task.savedPath!)],
        title: task.title,
      ),
    );
  }

  void _showDeleteDialog(BuildContext context) {
    bool deleteFromDisk = true;
    final tokens = VyroThemeTokens.of(context);

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: Text(
                'Eliminar elemento',
                style: VyroTypography.headingSmall
                    .copyWith(color: tokens.textPrimary),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '¿Deseas eliminar "${task.title}" del historial?',
                    style: VyroTypography.bodyMedium.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                  const SizedBox(height: VyroDimensions.space4),
                  InkWell(
                    onTap: () =>
                        setState(() => deleteFromDisk = !deleteFromDisk),
                    borderRadius: VyroDimensions.radiusSmall,
                    child: Row(
                      children: [
                        Checkbox(
                          value: deleteFromDisk,
                          activeColor: tokens.error,
                          onChanged: (val) =>
                              setState(() => deleteFromDisk = val ?? true),
                        ),
                        Expanded(
                          child: Text(
                            'Borrar archivo físico del disco',
                            style: VyroTypography.bodyMedium
                                .copyWith(color: tokens.textPrimary),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text(
                    'Cancelar',
                    style: VyroTypography.label
                        .copyWith(color: tokens.textSecondary),
                  ),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: tokens.error,
                    foregroundColor: VyroColors.white,
                    minimumSize: const Size(110, 42),
                    shape: const RoundedRectangleBorder(
                      borderRadius: VyroDimensions.radiusSmall,
                    ),
                  ),
                  onPressed: () {
                    Navigator.pop(ctx);
                    onRemove(deleteFromDisk);
                  },
                  child: Text(
                    'Eliminar',
                    style:
                        VyroTypography.label.copyWith(color: VyroColors.white),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = VyroThemeTokens.of(context);
    final isAudio = task.mediaType == MediaType.audio;

    final dateFormat = DateFormat('dd/MM/yyyy HH:mm');
    final formattedDate = task.completedAt != null
        ? dateFormat.format(task.completedAt!)
        : 'Reciente';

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
                                ? Icons.music_note_rounded
                                : Icons.videocam_outlined,
                            color: tokens.primary,
                            size: 22,
                          ),
                        )
                      : Icon(
                          isAudio
                              ? Icons.music_note_rounded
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
                    Wrap(
                      spacing: VyroDimensions.space2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.primary.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            task.fileExtension.toUpperCase(),
                            style: VyroTypography.metricSmall.copyWith(
                              fontSize: 11,
                              color: tokens.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Text(
                          '${Formatters.formatBytes(task.downloadedBytes)} · $formattedDate',
                          style: VyroTypography.metricSmall.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    if (task.specSummary != null &&
                        task.specSummary!.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        task.specSummary!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: VyroTypography.bodySmall.copyWith(
                          color: tokens.textSecondary,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: VyroDimensions.space3),
          Divider(height: 1, color: tokens.border),
          const SizedBox(height: VyroDimensions.space3),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 42),
                    side: BorderSide(color: tokens.border),
                    shape: const RoundedRectangleBorder(
                      borderRadius: VyroDimensions.radiusMedium,
                    ),
                  ),
                  onPressed: () => _openFile(context),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.play_arrow_rounded,
                        size: 18,
                        color: tokens.primary,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Reproducir',
                        style: VyroTypography.label
                            .copyWith(color: tokens.textPrimary),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: VyroDimensions.space2),
              IconButton(
                icon: Icon(Icons.share_outlined, color: tokens.textPrimary, size: 20),
                onPressed: _shareFile,
                tooltip: 'Compartir',
                style: IconButton.styleFrom(
                  minimumSize: const Size(42, 42),
                  backgroundColor: tokens.elevated,
                  shape: const RoundedRectangleBorder(
                    borderRadius: VyroDimensions.radiusMedium,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                icon: Icon(
                  Icons.delete_outline_rounded,
                  color: tokens.error,
                  size: 20,
                ),
                onPressed: () => _showDeleteDialog(context),
                tooltip: 'Eliminar',
                style: IconButton.styleFrom(
                  minimumSize: const Size(42, 42),
                  backgroundColor: tokens.error.withValues(alpha: 0.12),
                  shape: const RoundedRectangleBorder(
                    borderRadius: VyroDimensions.radiusMedium,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
