import 'dart:async';
import 'dart:math';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/services/settings_service.dart';
import '../../../downloader/data/models/download_task.dart';
import '../../data/datasources/vyro_audio_player_service.dart';
import '../../data/models/vyro_audio_track.dart';
import 'music_player_state.dart';

class MusicPlayerCubit extends Cubit<MusicPlayerState> {
  final VyroAudioPlayerService _playerService;
  final Random _random = Random();
  StreamSubscription<NativePlayerStateEvent>? _stateSub;

  MusicPlayerCubit({
    VyroAudioPlayerService? playerService,
  })  : _playerService = playerService ?? NativeAndroidAudioPlayerService(),
        super(
          MusicPlayerState(
            favoritePaths: SettingsService.instance.getFavoriteTrackPaths().toSet(),
            recentPaths: SettingsService.instance.getRecentTrackPaths(),
          ),
        ) {
    _stateSub = _playerService.stateStream.listen(_onNativeStateChanged);
  }

  void _onNativeStateChanged(NativePlayerStateEvent event) {
    if (isClosed) return;
    final activeTrack = state.currentTrack;
    if (activeTrack == null) return;
    if (event.path != null && event.path != activeTrack.path) return;

    if (event.completed) {
      unawaited(_handleTrackCompleted());
      return;
    }

    emit(
      state.copyWith(
        isPlaying: event.isPlaying,
        position: event.position,
        duration: event.duration > Duration.zero
            ? event.duration
            : activeTrack.duration,
      ),
    );
  }

  Future<void> _handleTrackCompleted() async {
    if (isClosed) return;
    if (state.repeatMode == VyroRepeatMode.one && state.currentTrack != null) {
      await _startTrackAt(state.currentIndex);
      return;
    }

    final hasNext = state.currentIndex + 1 < state.queue.length;
    if (hasNext ||
        state.shuffleEnabled ||
        state.repeatMode == VyroRepeatMode.all) {
      await nextTrack(fromAutoComplete: true);
      return;
    }

    emit(
      state.copyWith(
        isPlaying: false,
        position: Duration.zero,
      ),
    );
  }

  Future<void> refreshLibrary({
    List<DownloadTask> completedAudioTasks = const [],
  }) async {
    emit(state.copyWith(isScanning: true, clearError: true));
    try {
      final tracks = await LocalAudioLibraryScanner.loadLibrary(
        playerService: _playerService,
        completedAudioTasks: completedAudioTasks,
      );
      if (isClosed) return;

      final favs = SettingsService.instance.getFavoriteTrackPaths().toSet();
      final recents = SettingsService.instance.getRecentTrackPaths();
      final updatedQueue = state.queue.isEmpty ? tracks : state.queue;
      emit(
        state.copyWith(
          libraryTracks: tracks,
          queue: updatedQueue,
          favoritePaths: favs,
          recentPaths: recents,
          isScanning: false,
        ),
      );
    } catch (e) {
      if (isClosed) return;
      emit(
        state.copyWith(
          isScanning: false,
          errorMessage: 'No se pudo cargar la biblioteca: $e',
        ),
      );
    }
  }

  Future<void> playTrack(
    VyroAudioTrack track, {
    List<VyroAudioTrack>? queue,
  }) async {
    final targetQueue =
        (queue != null && queue.isNotEmpty) ? queue : state.libraryTracks;
    final workingQueue =
        targetQueue.any((t) => t.path == track.path) ? targetQueue : [track, ...targetQueue];
    final idx = workingQueue.indexWhere((t) => t.path == track.path);
    if (idx < 0) return;

    emit(
      state.copyWith(
        queue: workingQueue,
        currentIndex: idx,
        clearError: true,
      ),
    );
    await _startTrackAt(idx);
  }

  Future<void> _startTrackAt(int index) async {
    if (index < 0 || index >= state.queue.length) return;
    final track = state.queue[index];

    try {
      emit(
        state.copyWith(
          currentIndex: index,
          position: Duration.zero,
          duration: track.duration,
          isPlaying: true,
          clearError: true,
        ),
      );
      final nativeState = await _playerService.playFile(track.path);
      await SettingsService.instance.recordRecentTrackPath(track.path);
      if (isClosed) return;

      emit(
        state.copyWith(
          currentIndex: index,
          isPlaying: nativeState.isPlaying,
          position: nativeState.position,
          duration: nativeState.duration > Duration.zero
              ? nativeState.duration
              : track.duration,
          recentPaths: SettingsService.instance.getRecentTrackPaths(),
        ),
      );
    } catch (e) {
      if (isClosed) return;
      emit(
        state.copyWith(
          isPlaying: false,
          errorMessage: 'Error al reproducir "${track.title}": $e',
        ),
      );
    }
  }

  Future<void> togglePlayPause() async {
    if (state.currentTrack == null) {
      if (state.libraryTracks.isNotEmpty) {
        await playTrack(state.libraryTracks.first, queue: state.libraryTracks);
      }
      return;
    }

    if (state.isPlaying) {
      await _playerService.pause();
      if (!isClosed) emit(state.copyWith(isPlaying: false));
    } else {
      await _playerService.resume();
      if (!isClosed) emit(state.copyWith(isPlaying: true));
    }
  }

  Future<void> seekTo(Duration position) async {
    final safePos = Duration(
      milliseconds: position.inMilliseconds.clamp(
        0,
        max(0, state.duration.inMilliseconds),
      ),
    );
    emit(state.copyWith(position: safePos));
    await _playerService.seekTo(safePos);
  }

  Future<void> nextTrack({bool fromAutoComplete = false}) async {
    if (state.queue.isEmpty) return;
    int nextIndex;
    if (state.shuffleEnabled && state.queue.length > 1) {
      do {
        nextIndex = _random.nextInt(state.queue.length);
      } while (nextIndex == state.currentIndex);
    } else if (state.currentIndex + 1 < state.queue.length) {
      nextIndex = state.currentIndex + 1;
    } else if (state.repeatMode == VyroRepeatMode.all || !fromAutoComplete) {
      nextIndex = 0;
    } else {
      return;
    }
    await _startTrackAt(nextIndex);
  }

  Future<void> previousTrack() async {
    if (state.queue.isEmpty) return;
    if (state.position.inSeconds > 3) {
      await seekTo(Duration.zero);
      return;
    }
    final prevIndex = state.currentIndex > 0
        ? state.currentIndex - 1
        : state.queue.length - 1;
    await _startTrackAt(prevIndex);
  }

  void toggleShuffle() {
    emit(state.copyWith(shuffleEnabled: !state.shuffleEnabled));
  }

  void cycleRepeatMode() {
    final nextMode = switch (state.repeatMode) {
      VyroRepeatMode.off => VyroRepeatMode.all,
      VyroRepeatMode.all => VyroRepeatMode.one,
      VyroRepeatMode.one => VyroRepeatMode.off,
    };
    emit(state.copyWith(repeatMode: nextMode));
  }

  Future<void> toggleFavorite(String path) async {
    await SettingsService.instance.toggleFavoriteTrackPath(path);
    if (isClosed) return;
    emit(
      state.copyWith(
        favoritePaths: SettingsService.instance.getFavoriteTrackPaths().toSet(),
      ),
    );
  }

  Future<void> stop() async {
    await _playerService.stop();
    if (!isClosed) {
      emit(
        state.copyWith(
          isPlaying: false,
          position: Duration.zero,
          currentIndex: -1,
        ),
      );
    }
  }

  @override
  Future<void> close() {
    _stateSub?.cancel();
    _playerService.dispose();
    return super.close();
  }
}
