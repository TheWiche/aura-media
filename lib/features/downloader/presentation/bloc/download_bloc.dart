import 'dart:async';
import 'dart:io';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:uuid/uuid.dart';
import 'package:vyro/core/services/background_service.dart';
import 'package:vyro/core/services/permission_service.dart';
import 'package:vyro/core/services/settings_service.dart';
import 'package:vyro/core/services/task_persistence_service.dart';
import 'package:vyro/features/downloader/data/datasources/generic_extractor.dart';
import 'package:vyro/features/downloader/data/datasources/spotify_extractor.dart';
import 'package:vyro/features/downloader/data/datasources/youtube_extractor.dart';
import 'package:vyro/features/downloader/data/models/download_task.dart';
import 'package:vyro/features/downloader/data/models/media_metadata.dart';
import 'package:vyro/features/downloader/data/models/playlist_preview.dart';
import 'package:vyro/features/downloader/domain/queue/download_queue_manager.dart';
import 'download_event.dart';
import 'download_state.dart';

class DownloadBloc extends Bloc<DownloadEvent, DownloadState> {
  final DownloadQueueManager _queueManager;
  final YoutubeExtractor _youtubeExtractor;
  final SpotifyExtractor _spotifyExtractor;
  final GenericExtractor _genericExtractor;
  final PermissionService _permissionService;
  final BackgroundService _backgroundService;
  final bool _useForegroundIsolate;
  final Uuid _uuid = const Uuid();

  StreamSubscription<List<DownloadTask>>? _queueSubscription;
  bool _taskDataCallbackAttached = false;
  int _analysisGeneration = 0;

  DownloadBloc({
    DownloadQueueManager? queueManager,
    YoutubeExtractor? youtubeExtractor,
    SpotifyExtractor? spotifyExtractor,
    GenericExtractor? genericExtractor,
    PermissionService? permissionService,
    BackgroundService? backgroundService,
    bool? useForegroundIsolate,
  })  : _queueManager = queueManager ?? DownloadQueueManager.instance,
        _youtubeExtractor = youtubeExtractor ?? YoutubeExtractor(),
        _spotifyExtractor = spotifyExtractor ?? SpotifyExtractor(),
        _genericExtractor = genericExtractor ?? GenericExtractor(),
        _permissionService = permissionService ?? PermissionService.instance,
        _backgroundService = backgroundService ?? BackgroundService.instance,
        _useForegroundIsolate =
            useForegroundIsolate ?? (Platform.isAndroid && queueManager == null),
        super(DownloadState(
          tasks: (queueManager ?? DownloadQueueManager.instance).currentTasks,
          concurrencyLimit: _readInitialConcurrency(queueManager),
        )) {
    on<FetchMetadataEvent>(_onFetchMetadata);
    on<SwitchAnalysisModeEvent>(_onSwitchAnalysisMode);
    on<TogglePlaylistItemEvent>(_onTogglePlaylistItem);
    on<SetAllPlaylistItemsSelectedEvent>(_onSetAllPlaylistItemsSelected);
    on<EnqueuePlaylistDownloadsEvent>(_onEnqueuePlaylistDownloads);
    on<EnqueueSinglePlaylistItemEvent>(_onEnqueueSinglePlaylistItem);
    on<DispatchResolvedTaskEvent>(_onDispatchResolvedTask);
    on<BatchPlaylistProgressEvent>(_onBatchPlaylistProgress);
    on<ClearMetadataEvent>(_onClearMetadata);
    on<EnqueueDownloadEvent>(_onEnqueueDownload);
    on<PauseDownloadEvent>(_onPauseDownload);
    on<ResumeDownloadEvent>(_onResumeDownload);
    on<CancelDownloadEvent>(_onCancelDownload);
    on<RetryDownloadEvent>(_onRetryDownload);
    on<RemoveTaskEvent>(_onRemoveTask);
    on<ClearCompletedEvent>(_onClearCompleted);
    on<UpdateConcurrencyLimitEvent>(_onUpdateConcurrencyLimit);
    on<TasksUpdatedEvent>(_onTasksUpdated);
    on<SyncTasksEvent>(_onSyncTasks);

    if (_useForegroundIsolate) {
      _initForegroundCommunication();
      add(const SyncTasksEvent());
    } else {
      _queueSubscription = _queueManager.tasksStream.listen((tasks) {
        add(TasksUpdatedEvent(tasks));
      });
    }
  }

  static int _readInitialConcurrency(DownloadQueueManager? injected) {
    if (injected != null) return injected.maxConcurrentDownloads;
    try {
      return SettingsService.instance.getMaxConcurrentDownloads();
    } catch (_) {
      return DownloadQueueManager.instance.maxConcurrentDownloads;
    }
  }

  void _initForegroundCommunication() {
    if (_taskDataCallbackAttached) return;
    _taskDataCallbackAttached = true;
    FlutterForegroundTask.initCommunicationPort();
    FlutterForegroundTask.addTaskDataCallback(_onReceiveForegroundData);
  }

  void _onReceiveForegroundData(Object data) {
    if (isClosed || data is! Map) return;
    final map = Map<String, dynamic>.from(data);
    if (map['type'] == 'tasks' && map['tasks'] is List) {
      final rawList = map['tasks'] as List<dynamic>;
      final parsed = rawList
          .whereType<Map>()
          .map((e) => DownloadTask.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      add(TasksUpdatedEvent(parsed));
    }
  }

  Future<void> _onSyncTasks(
    SyncTasksEvent event,
    Emitter<DownloadState> emit,
  ) async {
    if (!_useForegroundIsolate) return;
    try {
      final persisted = await TaskPersistenceService.instance.loadTasks();
      emit(state.copyWith(
        tasks: persisted,
        concurrencyLimit: SettingsService.instance.getMaxConcurrentDownloads(),
      ));
      await _backgroundService.requestSync();
    } catch (_) {}
  }

  Future<void> _onFetchMetadata(
    FetchMetadataEvent event,
    Emitter<DownloadState> emit,
  ) async {
    final url = event.url.trim();
    if (url.isEmpty) return;

    final generation = ++_analysisGeneration;
    final isMixed = YoutubeExtractor.hasBothVideoAndPlaylist(url);
    final isPurePlaylist = YoutubeExtractor.isPlaylistUrl(url) && !isMixed;
    final wantPlaylist = isPurePlaylist || (isMixed && event.preferPlaylist);

    emit(state.copyWith(
      activeUrl: url,
      hasMixedVideoAndPlaylist: isMixed,
      viewingPlaylist: wantPlaylist,
      isLoadingMetadata: true,
      clearError: true,
      clearMetadata: true,
      clearPlaylist: true,
      isBatchEnqueuing: false,
      batchResolvedCount: 0,
      batchTotalCount: 0,
    ));

    try {
      if (SpotifyExtractor.isSpotifyUrl(url)) {
        final parsed = await _spotifyExtractor.resolveLink(url);
        if (isClosed || emit.isDone || generation != _analysisGeneration) return;
        if (parsed == null) {
          throw Exception(
            'No se pudo reconocer este enlace de Spotify. Verifica que sea una canción, álbum o playlist pública.',
          );
        }

        if (parsed.kind == SpotifyEntityKind.track) {
          emit(state.copyWith(
            viewingPlaylist: false,
            hasMixedVideoAndPlaylist: false,
          ));
          await _fetchSpotifySingleTrack(
            parsed.canonicalUrl,
            generation: generation,
            emit: emit,
          );
        } else {
          emit(state.copyWith(
            viewingPlaylist: true,
            hasMixedVideoAndPlaylist: false,
          ));
          await _consumePlaylistStream(
            _spotifyExtractor.streamPlaylistOrAlbum(parsed.canonicalUrl),
            generation: generation,
            emit: emit,
          );
        }
      } else if (YoutubeExtractor.isYoutubeUrl(url)) {
        if (wantPlaylist) {
          await _consumePlaylistStream(
            _youtubeExtractor.streamPlaylist(url),
            generation: generation,
            emit: emit,
          );
        } else {
          final singleUrl = isMixed ? YoutubeExtractor.cleanUrl(url) : url;
          final meta = await _youtubeExtractor.fetchMetadataProgressive(
            singleUrl,
            onProgress: (partial) {
              if (isClosed || emit.isDone || generation != _analysisGeneration) {
                return;
              }
              emit(state.copyWith(
                isLoadingMetadata: !partial.analysisStage.hasStreams,
                previewMetadata: partial,
                clearError: true,
              ));
            },
          );
          if (isClosed || emit.isDone || generation != _analysisGeneration) {
            return;
          }
          emit(state.copyWith(
            isLoadingMetadata: false,
            previewMetadata: meta,
            clearError: true,
          ));
        }
      } else {
        final meta = await _genericExtractor.fetchMetadata(url);
        if (isClosed || emit.isDone || generation != _analysisGeneration) return;
        emit(state.copyWith(
          isLoadingMetadata: false,
          previewMetadata: meta,
        ));
      }
    } catch (e) {
      if (isClosed || emit.isDone || generation != _analysisGeneration) return;
      emit(state.copyWith(
        isLoadingMetadata: false,
        clearMetadata: true,
        clearPlaylist: true,
        metadataError: _formatErrorMessage(e),
      ));
    }
  }

  Future<void> _fetchSpotifySingleTrack(
    String spotifyUrl, {
    required int generation,
    required Emitter<DownloadState> emit,
  }) async {
    final track = await _spotifyExtractor.fetchTrackInfo(spotifyUrl);
    if (isClosed || emit.isDone || generation != _analysisGeneration) return;

    final displayTitle = track.artist.isNotEmpty
        ? '${track.artist} - ${track.title}'
        : track.title;

    emit(state.copyWith(
      isLoadingMetadata: true,
      previewMetadata: MediaMetadata(
        url: spotifyUrl,
        title: displayTitle,
        author: track.artist.isNotEmpty ? track.artist : 'Spotify',
        duration: track.duration,
        thumbnailUrl: track.thumbnailUrl,
        platform: 'Spotify → YouTube',
        analysisStage: AnalysisStage.basicInfo,
      ),
    ));

    final match = await _youtubeExtractor.searchTrackOnYoutube(
      track.artist,
      track.title,
    );
    if (isClosed || emit.isDone || generation != _analysisGeneration) return;

    if (match == null) {
      throw Exception(
        'Se encontró "$displayTitle" en Spotify, pero no hubo coincidencia reproducible en YouTube.',
      );
    }

    final ytMeta = await _youtubeExtractor.fetchMetadataProgressive(
      match.url,
      onProgress: (partial) {
        if (isClosed || emit.isDone || generation != _analysisGeneration) return;
        emit(state.copyWith(
          isLoadingMetadata: !partial.analysisStage.hasStreams,
          previewMetadata: partial.copyWith(
            title: displayTitle,
            author: track.artist.isNotEmpty ? track.artist : partial.author,
            thumbnailUrl: track.thumbnailUrl ?? partial.thumbnailUrl,
            platform: 'Spotify → YouTube',
          ),
          clearError: true,
        ));
      },
    );
    if (isClosed || emit.isDone || generation != _analysisGeneration) return;

    emit(state.copyWith(
      isLoadingMetadata: false,
      previewMetadata: ytMeta.copyWith(
        title: displayTitle,
        author: track.artist.isNotEmpty ? track.artist : ytMeta.author,
        thumbnailUrl: track.thumbnailUrl ?? ytMeta.thumbnailUrl,
        platform: 'Spotify → YouTube',
      ),
      clearError: true,
    ));
  }

  Future<void> _consumePlaylistStream(
    Stream<PlaylistPreview> stream, {
    required int generation,
    required Emitter<DownloadState> emit,
  }) async {
    await for (final snapshot in stream) {
      if (isClosed || emit.isDone || generation != _analysisGeneration) return;
      emit(state.copyWith(
        isLoadingMetadata: snapshot.isLoadingItems,
        playlistPreview: snapshot,
        clearError: true,
      ));
    }
    if (isClosed || emit.isDone || generation != _analysisGeneration) return;
    emit(state.copyWith(isLoadingMetadata: false));
  }

  void _onSwitchAnalysisMode(
    SwitchAnalysisModeEvent event,
    Emitter<DownloadState> emit,
  ) {
    final url = state.activeUrl;
    if (url == null || url.isEmpty) return;
    if (state.viewingPlaylist == event.showPlaylist && !state.isLoadingMetadata) {
      return;
    }
    add(FetchMetadataEvent(url, preferPlaylist: event.showPlaylist));
  }

  void _onTogglePlaylistItem(
    TogglePlaylistItemEvent event,
    Emitter<DownloadState> emit,
  ) {
    final preview = state.playlistPreview;
    if (preview == null) return;
    final updated = preview.items
        .map(
          (item) => item.id == event.itemId
              ? item.copyWith(selected: !item.selected)
              : item,
        )
        .toList();
    emit(state.copyWith(playlistPreview: preview.copyWith(items: updated)));
  }

  void _onSetAllPlaylistItemsSelected(
    SetAllPlaylistItemsSelectedEvent event,
    Emitter<DownloadState> emit,
  ) {
    final preview = state.playlistPreview;
    if (preview == null) return;
    final updated = preview.items
        .map((item) => item.copyWith(selected: event.selected))
        .toList();
    emit(state.copyWith(playlistPreview: preview.copyWith(items: updated)));
  }

  Future<void> _onEnqueuePlaylistDownloads(
    EnqueuePlaylistDownloadsEvent event,
    Emitter<DownloadState> emit,
  ) async {
    final preview = state.playlistPreview;
    if (preview == null) return;
    final selectedItems = preview.items.where((i) => i.selected).toList();
    if (selectedItems.isEmpty) return;

    await _permissionService.requestStoragePermission();
    await _permissionService.requestNotificationPermission();

    final directReady = <PlaylistTrackItem>[];
    final needsSearch = <PlaylistTrackItem>[];
    for (final item in selectedItems) {
      if (item.youtubeUrl != null && item.youtubeUrl!.isNotEmpty) {
        directReady.add(item);
      } else {
        needsSearch.add(item);
      }
    }

    for (final item in directReady) {
      final task = _buildTaskFromPlaylistItem(
        item,
        youtubeUrl: item.youtubeUrl!,
        mediaType: event.mediaType,
        quality: event.quality,
        audioFormat: event.audioFormat,
      );
      await _dispatchTask(task, emit);
    }

    if (needsSearch.isEmpty) {
      emit(state.copyWith(
        clearPlaylist: true,
        clearActiveUrl: true,
        hasMixedVideoAndPlaylist: false,
        viewingPlaylist: false,
      ));
      return;
    }

    // For Spotify playlists, dismiss the card immediately or show light batch badge
    // while background workers match & enqueue tracks 3-by-3 without blocking UI.
    emit(state.copyWith(
      clearPlaylist: true,
      clearActiveUrl: true,
      hasMixedVideoAndPlaylist: false,
      viewingPlaylist: false,
      isBatchEnqueuing: true,
      batchResolvedCount: 0,
      batchTotalCount: needsSearch.length,
    ));

    unawaited(
      _resolveAndEnqueueSpotifyItems(
        needsSearch,
        mediaType: event.mediaType,
        quality: event.quality,
        audioFormat: event.audioFormat,
      ),
    );
  }

  Future<void> _onEnqueueSinglePlaylistItem(
    EnqueueSinglePlaylistItemEvent event,
    Emitter<DownloadState> emit,
  ) async {
    final preview = state.playlistPreview;
    if (preview == null) return;
    final idx = preview.items.indexWhere((i) => i.id == event.itemId);
    if (idx < 0) return;

    await _permissionService.requestStoragePermission();
    await _permissionService.requestNotificationPermission();

    final item = preview.items[idx];
    String? ytUrl = item.youtubeUrl;
    if (ytUrl == null || ytUrl.isEmpty) {
      final match = await _youtubeExtractor.searchTrackOnYoutube(
        item.artist,
        item.title,
      );
      ytUrl = match?.url;
      if (ytUrl == null || ytUrl.isEmpty) return;
    }

    final task = _buildTaskFromPlaylistItem(
      item,
      youtubeUrl: ytUrl,
      mediaType: event.mediaType,
      quality: event.quality,
      audioFormat: event.audioFormat,
    );
    await _dispatchTask(task, emit);
  }

  Future<void> _resolveAndEnqueueSpotifyItems(
    List<PlaylistTrackItem> items, {
    required MediaType mediaType,
    required VideoQuality quality,
    required AudioFileFormat audioFormat,
  }) async {
    const int workerCount = 3;
    int nextIdx = 0;
    int processed = 0;

    Future<void> runWorker() async {
      while (!isClosed) {
        final i = nextIdx++;
        if (i >= items.length) break;
        final item = items[i];
        try {
          final match = await _youtubeExtractor.searchTrackOnYoutube(
            item.artist,
            item.title,
          );
          if (!isClosed && match != null && match.url.isNotEmpty) {
            final task = _buildTaskFromPlaylistItem(
              item,
              youtubeUrl: match.url,
              mediaType: mediaType,
              quality: quality,
              audioFormat: audioFormat,
            );
            add(DispatchResolvedTaskEvent(task));
          }
        } catch (_) {}
        processed++;
        if (!isClosed) {
          add(BatchPlaylistProgressEvent(
            resolvedCount: processed,
            totalCount: items.length,
            completed: false,
          ));
        }
      }
    }

    await Future.wait(
      List.generate(workerCount.clamp(1, items.length), (_) => runWorker()),
    );
    if (!isClosed) {
      add(BatchPlaylistProgressEvent(
        resolvedCount: items.length,
        totalCount: items.length,
        completed: true,
      ));
    }
  }

  DownloadTask _buildTaskFromPlaylistItem(
    PlaylistTrackItem item, {
    required String youtubeUrl,
    required MediaType mediaType,
    required VideoQuality quality,
    required AudioFileFormat audioFormat,
  }) {
    final taskId = _uuid.v4();
    final notifId = taskId.hashCode.abs() % 100000;
    final cleanArtist = item.artist.trim();
    final title = (cleanArtist.isNotEmpty &&
            !item.title.toLowerCase().contains(cleanArtist.toLowerCase()))
        ? '$cleanArtist - ${item.title}'
        : item.title;
    final isAudio = mediaType == MediaType.audio;
    final ext = isAudio ? audioFormat.extensionName : 'mp4';
    final spec = isAudio
        ? '${audioFormat.shortLabel} · Alta'
        : '${quality.shortLabel} · MP4';

    return DownloadTask(
      id: taskId,
      notificationId: notifId,
      url: youtubeUrl,
      title: title,
      author: cleanArtist.isNotEmpty ? cleanArtist : 'VYRO',
      thumbnailUrl: item.thumbnailUrl,
      mediaType: mediaType,
      quality: isAudio ? VideoQuality.best : quality,
      fileExtension: ext,
      specSummary: spec,
      totalBytes: 0,
      createdAt: DateTime.now(),
      status: DownloadStatus.queued,
    );
  }

  Future<void> _onDispatchResolvedTask(
    DispatchResolvedTaskEvent event,
    Emitter<DownloadState> emit,
  ) async {
    await _dispatchTask(event.task, emit);
  }

  void _onBatchPlaylistProgress(
    BatchPlaylistProgressEvent event,
    Emitter<DownloadState> emit,
  ) {
    emit(state.copyWith(
      isBatchEnqueuing: !event.completed,
      batchResolvedCount: event.resolvedCount,
      batchTotalCount: event.totalCount,
    ));
  }

  Future<void> _dispatchTask(
    DownloadTask task,
    Emitter<DownloadState> emit, {
    bool clearMetadata = false,
  }) async {
    if (_useForegroundIsolate) {
      await _backgroundService.enqueueTask(task);
      final updatedList = [...state.tasks, task];
      emit(state.copyWith(tasks: updatedList, clearMetadata: clearMetadata));
    } else {
      _queueManager.addTask(task);
      if (clearMetadata) {
        emit(state.copyWith(clearMetadata: true));
      }
    }
  }

  void _onClearMetadata(
    ClearMetadataEvent event,
    Emitter<DownloadState> emit,
  ) {
    _analysisGeneration++;
    emit(state.copyWith(
      clearActiveUrl: true,
      clearMetadata: true,
      clearPlaylist: true,
      hasMixedVideoAndPlaylist: false,
      viewingPlaylist: false,
      clearError: true,
      isLoadingMetadata: false,
    ));
  }

  Future<void> _onEnqueueDownload(
    EnqueueDownloadEvent event,
    Emitter<DownloadState> emit,
  ) async {
    await _permissionService.requestStoragePermission();
    await _permissionService.requestNotificationPermission();

    final taskId = _uuid.v4();
    final notifId = taskId.hashCode.abs() % 100000;

    String audioExt = 'mp3';
    try {
      audioExt = SettingsService.instance.getAudioFormat().name;
    } catch (_) {}

    final extension = event.fileExtension ??
        (event.mediaType == MediaType.audio ? audioExt : 'mp4');
    final title =
        event.metadata?.title ?? 'Descarga_${DateTime.now().millisecondsSinceEpoch}';

    final initialTotalBytes = event.estimatedTotalBytes ??
        (event.mediaType == MediaType.audio
            ? (event.metadata?.audioSizeBytes ?? 0)
            : (event.metadata?.videoSizeBytes ?? 0));

    final task = DownloadTask(
      id: taskId,
      notificationId: notifId,
      url: event.url.trim(),
      title: title,
      author: event.metadata?.author,
      thumbnailUrl: event.metadata?.thumbnailUrl,
      mediaType: event.mediaType,
      quality: event.quality,
      fileExtension: extension,
      videoItag: event.videoItag,
      audioItag: event.audioItag,
      audioLanguage: event.audioLanguage,
      specSummary: event.specSummary,
      totalBytes: initialTotalBytes,
      createdAt: DateTime.now(),
      status: DownloadStatus.queued,
    );

    await _dispatchTask(task, emit, clearMetadata: true);
    emit(state.copyWith(
      clearActiveUrl: true,
      hasMixedVideoAndPlaylist: false,
      viewingPlaylist: false,
    ));
  }

  String _formatErrorMessage(Object e) {
    final raw = e.toString().replaceFirst('Exception: ', '').trim();
    final lower = raw.toLowerCase();
    if (lower.contains('comprueba tus datos móviles') ||
        lower.contains('conexión a internet') ||
        lower.contains('failed host lookup') ||
        lower.contains('socket') ||
        lower.contains('network') ||
        lower.contains('errno = 7')) {
      return 'Error de red: Comprueba tus datos móviles o Wi-Fi';
    }
    if (lower.contains('restricciones de edad') ||
        lower.contains('bloqueado por youtube') ||
        lower.contains('unplayable') ||
        lower.contains('transientfailure')) {
      return 'El video tiene restricciones de edad o está bloqueado por YouTube';
    }
    return raw;
  }

  Future<void> _onPauseDownload(
    PauseDownloadEvent event,
    Emitter<DownloadState> emit,
  ) async {
    if (_useForegroundIsolate) {
      await _backgroundService.pauseTask(event.taskId);
      await _reloadIfIdle(emit);
    } else {
      await _queueManager.pauseTask(event.taskId);
    }
  }

  Future<void> _onResumeDownload(
    ResumeDownloadEvent event,
    Emitter<DownloadState> emit,
  ) async {
    if (_useForegroundIsolate) {
      await _backgroundService.resumeTask(event.taskId);
      await _reloadIfIdle(emit);
    } else {
      _queueManager.resumeTask(event.taskId);
    }
  }

  Future<void> _onCancelDownload(
    CancelDownloadEvent event,
    Emitter<DownloadState> emit,
  ) async {
    if (_useForegroundIsolate) {
      await _backgroundService.cancelTask(event.taskId);
      await _reloadIfIdle(emit);
    } else {
      await _queueManager.cancelTask(event.taskId);
    }
  }

  Future<void> _onRetryDownload(
    RetryDownloadEvent event,
    Emitter<DownloadState> emit,
  ) async {
    if (_useForegroundIsolate) {
      await _backgroundService.retryTask(event.taskId);
      await _reloadIfIdle(emit);
    } else {
      _queueManager.retryTask(event.taskId);
    }
  }

  Future<void> _onRemoveTask(
    RemoveTaskEvent event,
    Emitter<DownloadState> emit,
  ) async {
    if (_useForegroundIsolate) {
      await _backgroundService.removeTask(
        event.taskId,
        deletePhysicalFile: event.deletePhysicalFile,
      );
      await _reloadIfIdle(emit);
    } else {
      await _queueManager.removeTask(
        event.taskId,
        deletePhysicalFile: event.deletePhysicalFile,
      );
    }
  }

  Future<void> _onClearCompleted(
    ClearCompletedEvent event,
    Emitter<DownloadState> emit,
  ) async {
    if (_useForegroundIsolate) {
      await _backgroundService.clearCompleted();
      await _reloadIfIdle(emit);
    } else {
      _queueManager.clearCompleted();
    }
  }

  Future<void> _onUpdateConcurrencyLimit(
    UpdateConcurrencyLimitEvent event,
    Emitter<DownloadState> emit,
  ) async {
    try {
      await SettingsService.instance.setMaxConcurrentDownloads(event.limit);
    } catch (_) {}

    if (_useForegroundIsolate) {
      await _backgroundService.updateConcurrency(event.limit);
    } else {
      _queueManager.setMaxConcurrency(event.limit);
    }
    emit(state.copyWith(concurrencyLimit: event.limit));
  }

  Future<void> _reloadIfIdle(Emitter<DownloadState> emit) async {
    if (!await FlutterForegroundTask.isRunningService) {
      final tasks = await TaskPersistenceService.instance.loadTasks();
      emit(state.copyWith(tasks: tasks));
    }
  }

  void _onTasksUpdated(
    TasksUpdatedEvent event,
    Emitter<DownloadState> emit,
  ) {
    emit(state.copyWith(tasks: event.tasks));
  }

  @override
  Future<void> close() {
    _queueSubscription?.cancel();
    if (_taskDataCallbackAttached) {
      FlutterForegroundTask.removeTaskDataCallback(_onReceiveForegroundData);
    }
    return super.close();
  }
}
