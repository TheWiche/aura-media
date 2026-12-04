import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:share_plus/share_plus.dart';
import '../../../../core/services/media_opener_service.dart';
import '../../../../core/theme/vyro_colors.dart';
import '../../../../core/theme/vyro_dimensions.dart';
import '../../../../core/theme/vyro_typography.dart';
import '../../../../core/utils/formatters.dart';
import '../../../music_player/data/models/vyro_audio_track.dart';
import '../../../music_player/presentation/bloc/music_player_cubit.dart';
import '../../../music_player/presentation/bloc/music_player_state.dart';
import '../../data/models/download_task.dart';
import '../bloc/download_bloc.dart';
import '../bloc/download_event.dart';
import '../bloc/download_state.dart';

enum _LibraryFilter {
  all,
  audio,
  video,
}

class _LibraryEntry {
  final String id;
  final String title;
  final String subtitle;
  final MediaType mediaType;
  final String fileExtension;
  final String path;
  final int sizeBytes;
  final Duration? duration;
  final String? thumbnailUrl;
  final String? artworkPath;
  final int timestampMs;
  final DownloadTask? task;

  const _LibraryEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.mediaType,
    required this.fileExtension,
    required this.path,
    required this.sizeBytes,
    this.duration,
    this.thumbnailUrl,
    this.artworkPath,
    required this.timestampMs,
    this.task,
  });
}

/// VYRO Library screen — clean unified collection of downloaded Audio & Video
/// with Mint filter pills, quick internal Audio playback, and file management.
class LibraryTab extends StatefulWidget {
  final VoidCallback onPlayAudioInPlayer;

  const LibraryTab({
    super.key,
    required this.onPlayAudioInPlayer,
  });

  @override
  State<LibraryTab> createState() => _LibraryTabState();
}

class _LibraryTabState extends State<LibraryTab> {
  _LibraryFilter _filter = _LibraryFilter.all;
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<_LibraryEntry> _buildEntries(
    List<DownloadTask> completedTasks,
    List<VyroAudioTrack> scannedTracks,
  ) {
    final byPath = <String, _LibraryEntry>{};
    final seenFileSignatures = <String>{};

    for (final task in completedTasks) {
      final path = task.savedPath ?? '';
      if (path.startsWith('ytm://')) continue;
      final size = task.totalBytes > 0 ? task.totalBytes : task.downloadedBytes;
      if (size <= 0) continue;

      final key = path.isNotEmpty ? path : task.id;
      if (path.isNotEmpty) {
        final base = path.split(RegExp(r'[\\/]')).last.toLowerCase();
        seenFileSignatures.add('${base}_$size');
      }
      byPath[key] = _LibraryEntry(
        id: task.id,
        title: task.title,
        subtitle: (task.author != null && task.author!.isNotEmpty)
            ? task.author!
            : 'VYRO',
        mediaType: task.mediaType,
        fileExtension: task.fileExtension,
        path: path,
        sizeBytes: size,
        thumbnailUrl: task.thumbnailUrl,
        timestampMs: (task.completedAt ?? task.createdAt).millisecondsSinceEpoch,
        task: task,
      );
    }

    for (final track in scannedTracks) {
      if (track.isStreamTrack || track.path.startsWith('ytm://')) continue;
      if (track.sizeBytes <= 0) continue;

      final existing = byPath[track.path];
      if (existing != null) {
        byPath[track.path] = _LibraryEntry(
          id: existing.id,
          title: existing.title,
          subtitle: existing.subtitle,
          mediaType: existing.mediaType,
          fileExtension: existing.fileExtension,
          path: track.path,
          sizeBytes: existing.sizeBytes > 0 ? existing.sizeBytes : track.sizeBytes,
          duration: existing.duration ??
              (track.durationMs > 0 ? track.duration : null),
          thumbnailUrl: existing.thumbnailUrl ?? track.thumbnailUrl,
          artworkPath: track.artworkPath,
          timestampMs: existing.timestampMs,
          task: existing.task,
        );
      } else {
        final base = track.path.split(RegExp(r'[\\/]')).last.toLowerCase();
        final sig = '${base}_${track.sizeBytes}';
        if (!seenFileSignatures.add(sig)) {
          continue;
        }
        final ext = track.path.contains('.')
            ? track.path.split('.').last.toLowerCase()
            : 'm4a';
        byPath[track.path] = _LibraryEntry(
          id: track.path,
          title: track.title,
          subtitle: track.displayArtist,
          mediaType: MediaType.audio,
          fileExtension: ext,
          path: track.path,
          sizeBytes: track.sizeBytes,
          duration: track.durationMs > 0 ? track.duration : null,
          thumbnailUrl: track.thumbnailUrl,
          artworkPath: track.artworkPath,
          timestampMs: track.modifiedMs,
        );
      }
    }

    final list = byPath.values.toList()
      ..sort((a, b) => b.timestampMs.compareTo(a.timestampMs));
    return list;
  }

  Future<void> _openEntry(
    BuildContext context,
    _LibraryEntry entry,
    List<VyroAudioTrack> allAudioTracks,
  ) async {
    if (entry.path.isEmpty) return;

    if (entry.mediaType == MediaType.audio) {
      final track = VyroAudioTrack(
        path: entry.path,
        title: entry.title,
        artist: entry.subtitle,
        durationMs: entry.duration?.inMilliseconds ?? 0,
        sizeBytes: entry.sizeBytes,
        modifiedMs: entry.timestampMs,
        artworkPath: entry.artworkPath,
        thumbnailUrl: entry.thumbnailUrl,
      );
      await context.read<MusicPlayerCubit>().playTrack(
            track,
            queue: allAudioTracks.isNotEmpty ? allAudioTracks : [track],
          );
      widget.onPlayAudioInPlayer();
    } else {
      await MediaOpenerService.openFile(
        entry.path,
        mediaType: MediaType.video,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = VyroThemeTokens.of(context);

    return BlocBuilder<DownloadBloc, DownloadState>(
      builder: (context, downloadState) {
        return BlocBuilder<MusicPlayerCubit, MusicPlayerState>(
          buildWhen: (prev, curr) => prev.libraryTracks != curr.libraryTracks,
          builder: (context, playerState) {
            final allEntries = _buildEntries(
              downloadState.completedTasks,
              playerState.localSavedTracks,
            );

            final filtered = allEntries.where((entry) {
              if (_filter == _LibraryFilter.audio &&
                  entry.mediaType != MediaType.audio) {
                return false;
              }
              if (_filter == _LibraryFilter.video &&
                  entry.mediaType != MediaType.video) {
                return false;
              }
              if (_query.trim().isNotEmpty) {
                final q = _query.toLowerCase();
                return entry.title.toLowerCase().contains(q) ||
                    entry.subtitle.toLowerCase().contains(q);
              }
              return true;
            }).toList();

            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Biblioteca',
                          style: VyroTypography.headingLarge.copyWith(
                            color: tokens.textPrimary,
                          ),
                        ),
                      ),
                      Text(
                        '${allEntries.length} elementos',
                        style: VyroTypography.metricSmall.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),

                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                  child: TextField(
                    controller: _searchController,
                    onChanged: (v) => setState(() => _query = v),
                    style: VyroTypography.bodyMedium.copyWith(
                      color: tokens.textPrimary,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Buscar en tu biblioteca...',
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

                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                  child: Row(
                    children: [
                      _LibraryPill(
                        label: 'Todo',
                        active: _filter == _LibraryFilter.all,
                        tokens: tokens,
                        onTap: () =>
                            setState(() => _filter = _LibraryFilter.all),
                      ),
                      const SizedBox(width: 8),
                      _LibraryPill(
                        label: 'Audio',
                        active: _filter == _LibraryFilter.audio,
                        tokens: tokens,
                        onTap: () =>
                            setState(() => _filter = _LibraryFilter.audio),
                      ),
                      const SizedBox(width: 8),
                      _LibraryPill(
                        label: 'Video',
                        active: _filter == _LibraryFilter.video,
                        tokens: tokens,
                        onTap: () =>
                            setState(() => _filter = _LibraryFilter.video),
                      ),
                    ],
                  ),
                ),

                Expanded(
                  child: filtered.isEmpty
                      ? Center(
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
                                  child: Icon(
                                    Icons.library_music_outlined,
                                    color: tokens.textSecondary,
                                    size: 30,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  'Tu biblioteca está vacía',
                                  style: VyroTypography.headingSmall.copyWith(
                                    color: tokens.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  'Los audios y videos que descargues se organizarán automáticamente aquí.',
                                  textAlign: TextAlign.center,
                                  style: VyroTypography.bodyMedium.copyWith(
                                    color: tokens.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                          itemExtent: 82,
                          itemCount: filtered.length,
                          itemBuilder: (context, index) {
                            final entry = filtered[index];
                            return RepaintBoundary(
                              child: Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: _LibraryTile(
                                  entry: entry,
                                  tokens: tokens,
                                  onTap: () => _openEntry(
                                    context,
                                    entry,
                                    playerState.libraryTracks,
                                  ),
                                  onShare: () async {
                                    if (entry.path.isEmpty) return;
                                    await SharePlus.instance.share(
                                      ShareParams(
                                        files: [XFile(entry.path)],
                                        title: entry.title,
                                      ),
                                    );
                                  },
                                  onDelete: entry.task != null
                                      ? () {
                                          context.read<DownloadBloc>().add(
                                                RemoveTaskEvent(
                                                  entry.task!.id,
                                                  deletePhysicalFile: true,
                                                ),
                                              );
                                        }
                                      : null,
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _LibraryPill extends StatelessWidget {
  final String label;
  final bool active;
  final VyroThemeTokens tokens;
  final VoidCallback onTap;

  const _LibraryPill({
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
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: active ? tokens.primary : tokens.surface,
            borderRadius: VyroDimensions.radiusFull,
            border: Border.all(
              color: active ? tokens.primary : tokens.border,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: VyroTypography.label.copyWith(
              fontSize: 12,
              color: active ? tokens.onPrimary : tokens.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

class _LibraryTile extends StatelessWidget {
  final _LibraryEntry entry;
  final VyroThemeTokens tokens;
  final VoidCallback onTap;
  final VoidCallback onShare;
  final VoidCallback? onDelete;

  const _LibraryTile({
    required this.entry,
    required this.tokens,
    required this.onTap,
    required this.onShare,
    this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final isAudio = entry.mediaType == MediaType.audio;
    Widget? thumb;
    if (entry.artworkPath != null && entry.artworkPath!.isNotEmpty) {
      thumb = Image.file(
        File(entry.artworkPath!),
        fit: BoxFit.cover,
        cacheWidth: 96,
        cacheHeight: 96,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => Icon(
          isAudio ? Icons.music_note_rounded : Icons.videocam_outlined,
          color: tokens.primary,
          size: 22,
        ),
      );
    } else if (entry.thumbnailUrl != null && entry.thumbnailUrl!.isNotEmpty) {
      thumb = Image.network(
        entry.thumbnailUrl!,
        fit: BoxFit.cover,
        cacheWidth: 96,
        cacheHeight: 96,
        errorBuilder: (_, _, _) => Icon(
          isAudio ? Icons.music_note_rounded : Icons.videocam_outlined,
          color: tokens.primary,
          size: 22,
        ),
      );
    }

    return InkWell(
      onTap: onTap,
      borderRadius: VyroDimensions.radiusMedium,
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: tokens.surface,
          borderRadius: VyroDimensions.radiusMedium,
          border: Border.all(color: tokens.border),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: VyroDimensions.radiusSmall,
              child: Container(
                width: 48,
                height: 48,
                color: tokens.elevated,
                child: thumb ??
                    Icon(
                      isAudio
                          ? Icons.music_note_rounded
                          : Icons.videocam_outlined,
                      color: tokens.primary,
                      size: 22,
                    ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: VyroTypography.label.copyWith(
                      color: tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${entry.fileExtension.toUpperCase()} · ${Formatters.formatBytes(entry.sizeBytes)} · ${entry.subtitle}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: VyroTypography.bodySmall.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: onShare,
              tooltip: 'Compartir',
              visualDensity: VisualDensity.compact,
              icon: Icon(
                Icons.share_outlined,
                color: tokens.textSecondary,
                size: 18,
              ),
            ),
            if (onDelete != null)
              IconButton(
                onPressed: onDelete,
                tooltip: 'Eliminar',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.delete_outline_rounded,
                  color: tokens.error,
                  size: 18,
                ),
              ),
          ],
        ),
      ),
    );
  }
}
