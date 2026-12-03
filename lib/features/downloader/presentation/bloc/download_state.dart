import 'package:equatable/equatable.dart';
import '../../data/models/download_task.dart';
import '../../data/models/media_metadata.dart';
import '../../data/models/playlist_preview.dart';

class DownloadState extends Equatable {
  final List<DownloadTask> tasks;
  final String? activeUrl;
  final MediaMetadata? previewMetadata;
  final PlaylistPreview? playlistPreview;
  final bool hasMixedVideoAndPlaylist;
  final bool viewingPlaylist;
  final bool isLoadingMetadata;
  final String? metadataError;
  final int concurrencyLimit;
  final bool isBatchEnqueuing;
  final int batchResolvedCount;
  final int batchTotalCount;

  const DownloadState({
    this.tasks = const [],
    this.activeUrl,
    this.previewMetadata,
    this.playlistPreview,
    this.hasMixedVideoAndPlaylist = false,
    this.viewingPlaylist = false,
    this.isLoadingMetadata = false,
    this.metadataError,
    this.concurrencyLimit = 2,
    this.isBatchEnqueuing = false,
    this.batchResolvedCount = 0,
    this.batchTotalCount = 0,
  });

  bool get hasActivePreview =>
      previewMetadata != null || playlistPreview != null;

  List<DownloadTask> get activeTasks =>
      tasks.where((t) => !t.isTerminal).toList();

  List<DownloadTask> get completedTasks =>
      tasks.where((t) => t.status == DownloadStatus.completed).toList();

  int get queuedCount =>
      tasks.where((t) => t.status == DownloadStatus.queued).length;

  int get downloadingCount =>
      tasks.where((t) => t.status == DownloadStatus.downloading).length;

  DownloadState copyWith({
    List<DownloadTask>? tasks,
    String? activeUrl,
    bool clearActiveUrl = false,
    MediaMetadata? previewMetadata,
    bool clearMetadata = false,
    PlaylistPreview? playlistPreview,
    bool clearPlaylist = false,
    bool? hasMixedVideoAndPlaylist,
    bool? viewingPlaylist,
    bool? isLoadingMetadata,
    String? metadataError,
    bool clearError = false,
    int? concurrencyLimit,
    bool? isBatchEnqueuing,
    int? batchResolvedCount,
    int? batchTotalCount,
  }) {
    return DownloadState(
      tasks: tasks ?? this.tasks,
      activeUrl: clearActiveUrl ? null : (activeUrl ?? this.activeUrl),
      previewMetadata:
          clearMetadata ? null : (previewMetadata ?? this.previewMetadata),
      playlistPreview:
          clearPlaylist ? null : (playlistPreview ?? this.playlistPreview),
      hasMixedVideoAndPlaylist:
          hasMixedVideoAndPlaylist ?? this.hasMixedVideoAndPlaylist,
      viewingPlaylist: viewingPlaylist ?? this.viewingPlaylist,
      isLoadingMetadata: isLoadingMetadata ?? this.isLoadingMetadata,
      metadataError: clearError ? null : (metadataError ?? this.metadataError),
      concurrencyLimit: concurrencyLimit ?? this.concurrencyLimit,
      isBatchEnqueuing: isBatchEnqueuing ?? this.isBatchEnqueuing,
      batchResolvedCount: batchResolvedCount ?? this.batchResolvedCount,
      batchTotalCount: batchTotalCount ?? this.batchTotalCount,
    );
  }

  @override
  List<Object?> get props => [
        tasks,
        activeUrl,
        previewMetadata,
        playlistPreview,
        hasMixedVideoAndPlaylist,
        viewingPlaylist,
        isLoadingMetadata,
        metadataError,
        concurrencyLimit,
        isBatchEnqueuing,
        batchResolvedCount,
        batchTotalCount,
      ];
}
