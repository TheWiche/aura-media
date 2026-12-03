import 'package:equatable/equatable.dart';
import '../../../../core/services/settings_service.dart';
import '../../data/models/download_task.dart';
import '../../data/models/media_metadata.dart';

abstract class DownloadEvent extends Equatable {
  const DownloadEvent();

  @override
  List<Object?> get props => [];
}

class FetchMetadataEvent extends DownloadEvent {
  final String url;
  final bool preferPlaylist;

  const FetchMetadataEvent(this.url, {this.preferPlaylist = false});

  @override
  List<Object?> get props => [url, preferPlaylist];
}

class SwitchAnalysisModeEvent extends DownloadEvent {
  final bool showPlaylist;

  const SwitchAnalysisModeEvent({required this.showPlaylist});

  @override
  List<Object?> get props => [showPlaylist];
}

class TogglePlaylistItemEvent extends DownloadEvent {
  final String itemId;

  const TogglePlaylistItemEvent(this.itemId);

  @override
  List<Object?> get props => [itemId];
}

class SetAllPlaylistItemsSelectedEvent extends DownloadEvent {
  final bool selected;

  const SetAllPlaylistItemsSelectedEvent(this.selected);

  @override
  List<Object?> get props => [selected];
}

class EnqueuePlaylistDownloadsEvent extends DownloadEvent {
  final MediaType mediaType;
  final VideoQuality quality;
  final AudioFileFormat audioFormat;

  const EnqueuePlaylistDownloadsEvent({
    required this.mediaType,
    this.quality = VideoQuality.p1080,
    this.audioFormat = AudioFileFormat.mp3,
  });

  @override
  List<Object?> get props => [mediaType, quality, audioFormat];
}

class EnqueueSinglePlaylistItemEvent extends DownloadEvent {
  final String itemId;
  final MediaType mediaType;
  final VideoQuality quality;
  final AudioFileFormat audioFormat;

  const EnqueueSinglePlaylistItemEvent({
    required this.itemId,
    required this.mediaType,
    this.quality = VideoQuality.p1080,
    this.audioFormat = AudioFileFormat.mp3,
  });

  @override
  List<Object?> get props => [itemId, mediaType, quality, audioFormat];
}

class DispatchResolvedTaskEvent extends DownloadEvent {
  final DownloadTask task;

  const DispatchResolvedTaskEvent(this.task);

  @override
  List<Object?> get props => [task];
}

class BatchPlaylistProgressEvent extends DownloadEvent {
  final int resolvedCount;
  final int totalCount;
  final bool completed;

  const BatchPlaylistProgressEvent({
    required this.resolvedCount,
    required this.totalCount,
    required this.completed,
  });

  @override
  List<Object?> get props => [resolvedCount, totalCount, completed];
}

class ClearMetadataEvent extends DownloadEvent {
  const ClearMetadataEvent();
}

class EnqueueDownloadEvent extends DownloadEvent {
  final String url;
  final MediaType mediaType;
  final VideoQuality quality;
  final MediaMetadata? metadata;
  final String? fileExtension;
  final int? videoItag;
  final int? audioItag;
  final String? audioLanguage;
  final String? specSummary;
  final int? estimatedTotalBytes;

  const EnqueueDownloadEvent({
    required this.url,
    required this.mediaType,
    this.quality = VideoQuality.best,
    this.metadata,
    this.fileExtension,
    this.videoItag,
    this.audioItag,
    this.audioLanguage,
    this.specSummary,
    this.estimatedTotalBytes,
  });

  @override
  List<Object?> get props => [
        url,
        mediaType,
        quality,
        metadata,
        fileExtension,
        videoItag,
        audioItag,
        audioLanguage,
        specSummary,
        estimatedTotalBytes,
      ];
}

class PauseDownloadEvent extends DownloadEvent {
  final String taskId;
  const PauseDownloadEvent(this.taskId);

  @override
  List<Object?> get props => [taskId];
}

class ResumeDownloadEvent extends DownloadEvent {
  final String taskId;
  const ResumeDownloadEvent(this.taskId);

  @override
  List<Object?> get props => [taskId];
}

class CancelDownloadEvent extends DownloadEvent {
  final String taskId;
  const CancelDownloadEvent(this.taskId);

  @override
  List<Object?> get props => [taskId];
}

class RetryDownloadEvent extends DownloadEvent {
  final String taskId;
  const RetryDownloadEvent(this.taskId);

  @override
  List<Object?> get props => [taskId];
}

class RemoveTaskEvent extends DownloadEvent {
  final String taskId;
  final bool deletePhysicalFile;

  const RemoveTaskEvent(this.taskId, {this.deletePhysicalFile = false});

  @override
  List<Object?> get props => [taskId, deletePhysicalFile];
}

class ClearCompletedEvent extends DownloadEvent {
  const ClearCompletedEvent();
}

class UpdateConcurrencyLimitEvent extends DownloadEvent {
  final int limit;
  const UpdateConcurrencyLimitEvent(this.limit);

  @override
  List<Object?> get props => [limit];
}

class TasksUpdatedEvent extends DownloadEvent {
  final List<DownloadTask> tasks;
  const TasksUpdatedEvent(this.tasks);

  @override
  List<Object?> get props => [tasks];
}

class SyncTasksEvent extends DownloadEvent {
  const SyncTasksEvent();
}
