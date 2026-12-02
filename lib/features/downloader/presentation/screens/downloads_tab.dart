import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/services/media_opener_service.dart';
import '../../../../core/theme/vyro_colors.dart';
import '../../../../core/theme/vyro_dimensions.dart';
import '../../../../core/theme/vyro_typography.dart';
import '../../../../shared/widgets/vyro_download_card.dart';
import '../../../music_player/data/models/vyro_audio_track.dart';
import '../../../music_player/presentation/bloc/music_player_cubit.dart';
import '../../data/models/download_task.dart';
import '../bloc/download_bloc.dart';
import '../bloc/download_event.dart';
import '../bloc/download_state.dart';
import '../widgets/completed_task_card.dart';

enum DownloadsFilter {
  inProgress,
  completed,
  failed,
}

/// VYRO Downloads screen — unified queue & history following the 4th mockup:
/// "Descargas" header with search + menu, 3 filter pills (En proceso, Completadas, Fallidas),
/// concurrency selector when needed, and clean download cards.
class DownloadsTab extends StatefulWidget {
  final VoidCallback onPlayAudioInPlayer;

  const DownloadsTab({
    super.key,
    required this.onPlayAudioInPlayer,
  });

  @override
  State<DownloadsTab> createState() => _DownloadsTabState();
}

class _DownloadsTabState extends State<DownloadsTab> {
  DownloadsFilter _filter = DownloadsFilter.inProgress;
  bool _showSearch = false;
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tokens = VyroThemeTokens.of(context);

    return BlocBuilder<DownloadBloc, DownloadState>(
      builder: (context, state) {
        final inProgress = state.activeTasks;
        final completed = state.completedTasks;
        final failed = state.tasks
            .where((t) =>
                t.status == DownloadStatus.failed ||
                t.status == DownloadStatus.canceled)
            .toList();

        // Auto-select completed if inProgress is empty and completed is non-empty on first look?
        // Keep manual filter deterministic, just filter list below.
        final List<DownloadTask> rawItems = switch (_filter) {
          DownloadsFilter.inProgress => inProgress,
          DownloadsFilter.completed => completed,
          DownloadsFilter.failed => failed,
        };

        final filteredItems = _query.trim().isEmpty
            ? rawItems
            : rawItems.where((t) {
                final q = _query.toLowerCase();
                return t.title.toLowerCase().contains(q) ||
                    (t.author?.toLowerCase().contains(q) ?? false);
              }).toList();

        return Column(
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 16, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Descargas',
                      style: VyroTypography.headingLarge.copyWith(
                        color: tokens.textPrimary,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      setState(() {
                        _showSearch = !_showSearch;
                        if (!_showSearch) {
                          _searchController.clear();
                          _query = '';
                        }
                      });
                    },
                    tooltip: 'Buscar',
                    icon: Icon(
                      _showSearch ? Icons.search_off_rounded : Icons.search_rounded,
                      color: _showSearch ? tokens.primary : tokens.textSecondary,
                      size: 22,
                    ),
                  ),
                  PopupMenuButton<String>(
                    icon: Icon(
                      Icons.more_vert_rounded,
                      color: tokens.textSecondary,
                      size: 22,
                    ),
                    color: tokens.surface,
                    onSelected: (value) {
                      if (value == 'clear_completed') {
                        context
                            .read<DownloadBloc>()
                            .add(const ClearCompletedEvent());
                      } else if (value.startsWith('concurrency_')) {
                        final count = int.tryParse(value.split('_').last);
                        if (count != null) {
                          context
                              .read<DownloadBloc>()
                              .add(UpdateConcurrencyLimitEvent(count));
                        }
                      }
                    },
                    itemBuilder: (_) => [
                      for (final count in [1, 2, 3, 4])
                        PopupMenuItem<String>(
                          value: 'concurrency_$count',
                          child: Row(
                            children: [
                              Icon(
                                state.concurrencyLimit == count
                                    ? Icons.check_rounded
                                    : Icons.speed_rounded,
                                size: 18,
                                color: state.concurrencyLimit == count
                                    ? tokens.primary
                                    : tokens.textSecondary,
                              ),
                              const SizedBox(width: 10),
                              Text(
                                'Simultáneas: $count',
                                style: VyroTypography.bodyMedium.copyWith(
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (completed.isNotEmpty) const PopupMenuDivider(),
                      if (completed.isNotEmpty)
                        PopupMenuItem<String>(
                          value: 'clear_completed',
                          child: Row(
                            children: [
                              Icon(
                                Icons.delete_sweep_outlined,
                                size: 18,
                                color: tokens.error,
                              ),
                              const SizedBox(width: 10),
                              Text(
                                'Limpiar completadas',
                                style: VyroTypography.bodyMedium.copyWith(
                                  color: tokens.error,
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),

            if (_showSearch)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: TextField(
                  controller: _searchController,
                  autofocus: true,
                  onChanged: (v) => setState(() => _query = v),
                  style: VyroTypography.bodyMedium.copyWith(
                    color: tokens.textPrimary,
                  ),
                  decoration: InputDecoration(
                    hintText: 'Filtrar descargas...',
                    prefixIcon: Icon(
                      Icons.search_rounded,
                      color: tokens.textSecondary,
                      size: 20,
                    ),
                    suffixIcon: _query.isNotEmpty
                        ? IconButton(
                            onPressed: () {
                              _searchController.clear();
                              setState(() => _query = '');
                            },
                            icon: Icon(
                              Icons.close_rounded,
                              color: tokens.textSecondary,
                              size: 18,
                            ),
                          )
                        : null,
                  ),
                ),
              ),

            // Filter Pills matching VYRO mockup
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
              child: Row(
                children: [
                  _FilterPill(
                    label: inProgress.isEmpty
                        ? 'En proceso'
                        : 'En proceso (${inProgress.length})',
                    active: _filter == DownloadsFilter.inProgress,
                    tokens: tokens,
                    onTap: () =>
                        setState(() => _filter = DownloadsFilter.inProgress),
                  ),
                  const SizedBox(width: 8),
                  _FilterPill(
                    label: completed.isEmpty
                        ? 'Completadas'
                        : 'Completadas (${completed.length})',
                    active: _filter == DownloadsFilter.completed,
                    tokens: tokens,
                    onTap: () =>
                        setState(() => _filter = DownloadsFilter.completed),
                  ),
                  const SizedBox(width: 8),
                  _FilterPill(
                    label: failed.isEmpty ? 'Fallidas' : 'Fallidas (${failed.length})',
                    active: _filter == DownloadsFilter.failed,
                    tokens: tokens,
                    onTap: () =>
                        setState(() => _filter = DownloadsFilter.failed),
                  ),
                ],
              ),
            ),

            // List or Empty State
            Expanded(
              child: filteredItems.isEmpty
                  ? _buildEmptyState(tokens)
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                      itemCount: filteredItems.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, index) {
                        final task = filteredItems[index];
                        if (task.status == DownloadStatus.completed) {
                          return CompletedTaskCard(
                            key: ValueKey('completed_${task.id}'),
                            task: task,
                            onPlay: () => _handlePlayTask(context, task),
                            onRemove: (deletePhysical) {
                              context.read<DownloadBloc>().add(
                                    RemoveTaskEvent(
                                      task.id,
                                      deletePhysicalFile: deletePhysical,
                                    ),
                                  );
                            },
                          );
                        }

                        return VyroDownloadCard(
                          key: ValueKey(task.id),
                          task: task,
                          onPause: () => context
                              .read<DownloadBloc>()
                              .add(PauseDownloadEvent(task.id)),
                          onResume: () => context
                              .read<DownloadBloc>()
                              .add(ResumeDownloadEvent(task.id)),
                          onCancel: () => context
                              .read<DownloadBloc>()
                              .add(CancelDownloadEvent(task.id)),
                          onRetry: () => context
                              .read<DownloadBloc>()
                              .add(RetryDownloadEvent(task.id)),
                          onRemove: () => context
                              .read<DownloadBloc>()
                              .add(RemoveTaskEvent(task.id)),
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _handlePlayTask(BuildContext context, DownloadTask task) async {
    final path = task.savedPath;
    if (path == null || path.isEmpty) return;

    if (task.mediaType == MediaType.audio) {
      final track = VyroAudioTrack(
        path: path,
        title: task.title,
        artist: task.author,
        sizeBytes: task.totalBytes > 0 ? task.totalBytes : task.downloadedBytes,
        modifiedMs: (task.completedAt ?? task.createdAt).millisecondsSinceEpoch,
        thumbnailUrl: task.thumbnailUrl,
      );
      await context.read<MusicPlayerCubit>().playTrack(track);
      widget.onPlayAudioInPlayer();
    } else {
      await MediaOpenerService.openFile(path, mediaType: MediaType.video);
    }
  }

  Widget _buildEmptyState(VyroThemeTokens tokens) {
    final (IconData icon, String title, String subtitle) = switch (_filter) {
      DownloadsFilter.inProgress => (
          Icons.download_done_rounded,
          'Sin descargas en proceso',
          'Las descargas activas o en cola aparecerán aquí.',
        ),
      DownloadsFilter.completed => (
          Icons.folder_open_rounded,
          'Sin descargas completadas',
          'Tus archivos descargados estarán listos para reproducir o compartir.',
        ),
      DownloadsFilter.failed => (
          Icons.check_circle_outline_rounded,
          'Todo en orden',
          'No tienes descargas fallidas ni canceladas.',
        ),
    };

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: tokens.surface,
                shape: BoxShape.circle,
                border: Border.all(color: tokens.border),
              ),
              child: Icon(icon, color: tokens.textSecondary, size: 30),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              style: VyroTypography.headingSmall.copyWith(
                color: tokens.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: VyroTypography.bodyMedium.copyWith(
                color: tokens.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  final String label;
  final bool active;
  final VyroThemeTokens tokens;
  final VoidCallback onTap;

  const _FilterPill({
    required this.label,
    required this.active,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: VyroDimensions.radiusFull,
        child: AnimatedContainer(
          duration: Duration(milliseconds: tokens.reduceAnimations ? 0 : 180),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 9),
          decoration: BoxDecoration(
            color: active ? tokens.primary : tokens.surface,
            borderRadius: VyroDimensions.radiusFull,
            border: Border.all(
              color: active ? tokens.primary : tokens.border,
            ),
          ),
          alignment: Alignment.center,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              maxLines: 1,
              style: VyroTypography.label.copyWith(
                fontSize: 12,
                color: active ? tokens.onPrimary : tokens.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
