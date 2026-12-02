import 'dart:async';
import 'dart:math';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/services/settings_service.dart';
import '../../../downloader/data/models/download_task.dart';
import '../../data/datasources/vyro_audio_player_service.dart';
import '../../data/models/vyro_audio_track.dart';
import 'music_player_state.dart';

/// Curated audiophile Equalizer presets normalized in decibels [-6 dB .. +6 dB]
/// and scaled proportionally onto the Android device's actual Equalizer band count & range.
class VyroEqPreset {
  final String name;
  final List<double> gainsDb; // 5 anchor bands: Sub/Bass, LowMid, Mid, UpperMid, Treble
  final int recommendedBass;
  final int recommendedVirtualizer;

  const VyroEqPreset({
    required this.name,
    required this.gainsDb,
    this.recommendedBass = 0,
    this.recommendedVirtualizer = 0,
  });
}

const List<VyroEqPreset> kVyroEqualizerPresets = [
  VyroEqPreset(name: 'Plano', gainsDb: [0, 0, 0, 0, 0]),
  VyroEqPreset(
    name: 'Bass Boost',
    gainsDb: [6.5, 4.0, 0.5, 0.0, 1.0],
    recommendedBass: 550,
  ),
  VyroEqPreset(
    name: 'Pop',
    gainsDb: [-1.0, 2.5, 4.5, 3.0, -1.0],
    recommendedVirtualizer: 200,
  ),
  VyroEqPreset(
    name: 'Rock',
    gainsDb: [4.5, 2.0, -1.5, 3.0, 5.0],
    recommendedBass: 300,
    recommendedVirtualizer: 250,
  ),
  VyroEqPreset(
    name: 'Electrónica',
    gainsDb: [5.5, 3.0, 0.0, 2.5, 5.0],
    recommendedBass: 450,
    recommendedVirtualizer: 400,
  ),
  VyroEqPreset(
    name: 'Hip Hop',
    gainsDb: [6.0, 4.5, 0.0, 1.5, 3.0],
    recommendedBass: 600,
  ),
  VyroEqPreset(
    name: 'Vocal',
    gainsDb: [-2.0, 1.0, 5.0, 4.0, 1.5],
  ),
  VyroEqPreset(
    name: 'Clásica',
    gainsDb: [3.5, 1.5, 0.0, 2.5, 4.0],
    recommendedVirtualizer: 350,
  ),
  VyroEqPreset(
    name: 'Acústica',
    gainsDb: [2.5, 2.0, 1.5, 3.0, 3.5],
    recommendedVirtualizer: 180,
  ),
];

class MusicPlayerCubit extends Cubit<MusicPlayerState> {
  final VyroAudioPlayerService _playerService;
  final Random _random = Random();
  StreamSubscription<NativePlayerStateEvent>? _stateSub;
  StreamSubscription<String>? _remoteSub;
  Timer? _sleepTimer;
  Timer? _eqPersistTimer;
  bool _isSeeking = false;

  MusicPlayerCubit({
    VyroAudioPlayerService? playerService,
  })  : _playerService = playerService ?? NativeAndroidAudioPlayerService(),
        super(
          MusicPlayerState(
            favoritePaths: SettingsService.instance.getFavoriteTrackPaths().toSet(),
            recentPaths: SettingsService.instance.getRecentTrackPaths(),
            playbackSpeed: SettingsService.instance.getPlaybackSpeed(),
            equalizerEnabled: SettingsService.instance.getEqualizerEnabled(),
            equalizerPresetName: SettingsService.instance.getEqualizerPreset(),
            eqBandLevelsMb: SettingsService.instance.getEqualizerBandsMb(),
            bassBoostStrength: SettingsService.instance.getBassBoostStrength(),
            virtualizerStrength:
                SettingsService.instance.getVirtualizerStrength(),
            loudnessGainMb: SettingsService.instance.getLoudnessGainMb(),
          ),
        ) {
    _stateSub = _playerService.stateStream.listen(_onNativeStateChanged);
    _remoteSub = _playerService.remoteCommandStream.listen(_onRemoteCommand);
    unawaited(_syncPersistedAudioEffectsToEngine());
  }

  void _onRemoteCommand(String cmd) {
    if (isClosed) return;
    switch (cmd) {
      case 'next':
        unawaited(nextTrack());
      case 'previous':
        unawaited(previousTrack());
      case 'stop':
        unawaited(stop());
    }
  }

  Future<void> _syncPersistedAudioEffectsToEngine() async {
    try {
      final info = await _playerService.getEqualizerInfo();
      await _playerService.setEqualizerEnabled(state.equalizerEnabled);
      if (state.eqBandLevelsMb.isNotEmpty) {
        await _playerService.setAllEqualizerBands(state.eqBandLevelsMb);
      }
      await _playerService.setBassBoost(state.bassBoostStrength);
      await _playerService.setVirtualizer(state.virtualizerStrength);
      await _playerService.setLoudnessGain(state.loudnessGainMb);
      await _playerService.setPlaybackSpeed(state.playbackSpeed);

      if (isClosed) return;
      emit(
        state.copyWith(
          eqMinLevelMb: info.minLevelMb,
          eqMaxLevelMb: info.maxLevelMb,
          eqCenterFreqsHz: info.centerFreqsHz,
          eqBandLevelsMb: state.eqBandLevelsMb.length == info.centerFreqsHz.length
              ? state.eqBandLevelsMb
              : List<int>.filled(info.centerFreqsHz.length, 0),
        ),
      );
    } catch (_) {}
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

    if (_isSeeking) return;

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
    if (state.sleepAfterCurrentTrack) {
      emit(
        state.copyWith(
          isPlaying: false,
          position: Duration.zero,
          sleepAfterCurrentTrack: false,
        ),
      );
      return;
    }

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
    final workingQueue = targetQueue.any((t) => t.path == track.path)
        ? targetQueue
        : [track, ...targetQueue];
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
      final nativeState = await _playerService.playFile(
        track.path,
        title: track.title,
        artist: track.displayArtist,
        album: track.album,
        artworkPath: track.artworkPath,
        durationMs: track.durationMs,
      );
      final eqInfo = await _playerService.getEqualizerInfo();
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
          eqMinLevelMb: eqInfo.minLevelMb,
          eqMaxLevelMb: eqInfo.maxLevelMb,
          eqCenterFreqsHz: eqInfo.centerFreqsHz,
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
    final maxDurMs = max(
      state.duration.inMilliseconds,
      state.currentTrack?.durationMs ?? 0,
    );
    final safePos = Duration(
      milliseconds: maxDurMs > 0
          ? position.inMilliseconds.clamp(0, maxDurMs)
          : max(0, position.inMilliseconds),
    );
    _isSeeking = true;
    emit(state.copyWith(position: safePos));
    try {
      await _playerService.seekTo(safePos);
    } finally {
      _isSeeking = false;
    }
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

  // ── Playback Speed & Sleep Timer ────────────────────────────────────────────

  Future<void> setPlaybackSpeed(double speed) async {
    final clamped = speed.clamp(0.5, 2.0);
    await _playerService.setPlaybackSpeed(clamped);
    await SettingsService.instance.setPlaybackSpeed(clamped);
    if (!isClosed) {
      emit(state.copyWith(playbackSpeed: clamped));
    }
  }

  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    _sleepTimer = null;

    if (duration == null || duration.inSeconds <= 0) {
      emit(
        state.copyWith(
          clearSleepTimer: true,
          sleepAfterCurrentTrack: false,
        ),
      );
      return;
    }

    emit(
      state.copyWith(
        sleepTimerRemainingSeconds: duration.inSeconds,
        sleepAfterCurrentTrack: false,
      ),
    );

    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (isClosed) {
        timer.cancel();
        return;
      }
      final current = state.sleepTimerRemainingSeconds ?? 0;
      if (current <= 1) {
        timer.cancel();
        _sleepTimer = null;
        if (state.isPlaying) {
          unawaited(togglePlayPause());
        }
        emit(state.copyWith(clearSleepTimer: true));
      } else {
        emit(state.copyWith(sleepTimerRemainingSeconds: current - 1));
      }
    });
  }

  void setSleepAfterCurrentTrack(bool enabled) {
    if (enabled) {
      _sleepTimer?.cancel();
      _sleepTimer = null;
    }
    emit(
      state.copyWith(
        clearSleepTimer: enabled,
        sleepAfterCurrentTrack: enabled,
      ),
    );
  }

  // ── Equalizer & Hardware AudioFX ────────────────────────────────────────────

  Future<void> setEqualizerEnabled(bool enabled) async {
    await _playerService.setEqualizerEnabled(enabled);
    await SettingsService.instance.setEqualizerEnabled(enabled);
    if (!isClosed) {
      emit(state.copyWith(equalizerEnabled: enabled));
    }
  }

  Future<void> applyEqualizerPreset(VyroEqPreset preset) async {
    final bandsCount = state.eqCenterFreqsHz.length;
    final mapped = List<int>.generate(bandsCount, (i) {
      final srcIdx = bandsCount <= 1
          ? 0
          : ((i / (bandsCount - 1)) * (preset.gainsDb.length - 1)).round();
      final db = preset.gainsDb[srcIdx];
      return (db * 100).round().clamp(state.eqMinLevelMb, state.eqMaxLevelMb);
    });

    await _playerService.setEqualizerEnabled(true);
    await _playerService.setAllEqualizerBands(mapped);
    await _playerService.setBassBoost(preset.recommendedBass);
    await _playerService.setVirtualizer(preset.recommendedVirtualizer);

    await SettingsService.instance.setEqualizerEnabled(true);
    await SettingsService.instance.setEqualizerPreset(preset.name);
    await SettingsService.instance.setEqualizerBandsMb(mapped);
    await SettingsService.instance.setBassBoostStrength(preset.recommendedBass);
    await SettingsService.instance
        .setVirtualizerStrength(preset.recommendedVirtualizer);

    if (!isClosed) {
      emit(
        state.copyWith(
          equalizerEnabled: true,
          equalizerPresetName: preset.name,
          eqBandLevelsMb: mapped,
          bassBoostStrength: preset.recommendedBass,
          virtualizerStrength: preset.recommendedVirtualizer,
        ),
      );
    }
  }

  Future<void> setEqualizerBand(int index, int levelMb) async {
    final clamped = levelMb.clamp(state.eqMinLevelMb, state.eqMaxLevelMb);
    final updated = List<int>.from(state.eqBandLevelsMb);
    if (index < 0 || index >= updated.length) return;
    updated[index] = clamped;

    emit(
      state.copyWith(
        equalizerEnabled: true,
        equalizerPresetName: 'Personalizado',
        eqBandLevelsMb: updated,
      ),
    );

    unawaited(_playerService.setEqualizerEnabled(true));
    unawaited(_playerService.setEqualizerBand(index, clamped));
    _scheduleEqPersist();
  }

  Future<void> setBassBoost(int strength) async {
    final clamped = strength.clamp(0, 1000);
    emit(
      state.copyWith(
        equalizerEnabled: true,
        bassBoostStrength: clamped,
      ),
    );
    unawaited(_playerService.setEqualizerEnabled(true));
    unawaited(_playerService.setBassBoost(clamped));
    _scheduleEqPersist();
  }

  Future<void> setVirtualizer(int strength) async {
    final clamped = strength.clamp(0, 1000);
    emit(
      state.copyWith(
        equalizerEnabled: true,
        virtualizerStrength: clamped,
      ),
    );
    unawaited(_playerService.setEqualizerEnabled(true));
    unawaited(_playerService.setVirtualizer(clamped));
    _scheduleEqPersist();
  }

  Future<void> setLoudnessGain(int gainMb) async {
    final clamped = gainMb.clamp(0, 1500);
    emit(
      state.copyWith(
        equalizerEnabled: true,
        loudnessGainMb: clamped,
      ),
    );
    unawaited(_playerService.setEqualizerEnabled(true));
    unawaited(_playerService.setLoudnessGain(clamped));
    _scheduleEqPersist();
  }

  void _scheduleEqPersist() {
    _eqPersistTimer?.cancel();
    _eqPersistTimer = Timer(const Duration(milliseconds: 160), () {
      if (isClosed) return;
      unawaited(SettingsService.instance.setEqualizerEnabled(state.equalizerEnabled));
      unawaited(SettingsService.instance.setEqualizerPreset(state.equalizerPresetName));
      unawaited(SettingsService.instance.setEqualizerBandsMb(state.eqBandLevelsMb));
      unawaited(SettingsService.instance.setBassBoostStrength(state.bassBoostStrength));
      unawaited(
        SettingsService.instance.setVirtualizerStrength(state.virtualizerStrength),
      );
      unawaited(SettingsService.instance.setLoudnessGainMb(state.loudnessGainMb));
    });
  }

  Future<void> resetEqualizer() async {
    final flat = List<int>.filled(state.eqCenterFreqsHz.length, 0);
    await _playerService.setAllEqualizerBands(flat);
    await _playerService.setBassBoost(0);
    await _playerService.setVirtualizer(0);
    await _playerService.setLoudnessGain(0);

    await SettingsService.instance.setEqualizerPreset('Plano');
    await SettingsService.instance.setEqualizerBandsMb(flat);
    await SettingsService.instance.setBassBoostStrength(0);
    await SettingsService.instance.setVirtualizerStrength(0);
    await SettingsService.instance.setLoudnessGainMb(0);

    if (!isClosed) {
      emit(
        state.copyWith(
          equalizerPresetName: 'Plano',
          eqBandLevelsMb: flat,
          bassBoostStrength: 0,
          virtualizerStrength: 0,
          loudnessGainMb: 0,
        ),
      );
    }
  }

  Future<void> stop() async {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    await _playerService.stop();
    if (!isClosed) {
      emit(
        state.copyWith(
          isPlaying: false,
          position: Duration.zero,
          currentIndex: -1,
          clearSleepTimer: true,
          sleepAfterCurrentTrack: false,
        ),
      );
    }
  }

  @override
  Future<void> close() {
    _sleepTimer?.cancel();
    _eqPersistTimer?.cancel();
    _stateSub?.cancel();
    _remoteSub?.cancel();
    _playerService.dispose();
    return super.close();
  }
}
