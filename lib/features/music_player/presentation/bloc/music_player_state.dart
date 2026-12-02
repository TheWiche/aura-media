import 'package:equatable/equatable.dart';
import '../../data/models/vyro_audio_track.dart';

class MusicPlayerState extends Equatable {
  final List<VyroAudioTrack> libraryTracks;
  final List<VyroAudioTrack> queue;
  final int currentIndex;
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final bool shuffleEnabled;
  final VyroRepeatMode repeatMode;
  final Set<String> favoritePaths;
  final List<String> recentPaths;
  final bool isScanning;
  final String? errorMessage;

  // Player options & hardware Equalizer DSP
  final double playbackSpeed;
  final int? sleepTimerRemainingSeconds;
  final bool sleepAfterCurrentTrack;
  final bool equalizerEnabled;
  final String equalizerPresetName;
  final int eqMinLevelMb;
  final int eqMaxLevelMb;
  final List<int> eqCenterFreqsHz;
  final List<int> eqBandLevelsMb;
  final int bassBoostStrength;
  final int virtualizerStrength;
  final int loudnessGainMb;

  const MusicPlayerState({
    this.libraryTracks = const [],
    this.queue = const [],
    this.currentIndex = -1,
    this.isPlaying = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.shuffleEnabled = false,
    this.repeatMode = VyroRepeatMode.off,
    this.favoritePaths = const {},
    this.recentPaths = const [],
    this.isScanning = false,
    this.errorMessage,
    this.playbackSpeed = 1.0,
    this.sleepTimerRemainingSeconds,
    this.sleepAfterCurrentTrack = false,
    this.equalizerEnabled = false,
    this.equalizerPresetName = 'Plano',
    this.eqMinLevelMb = -1500,
    this.eqMaxLevelMb = 1500,
    this.eqCenterFreqsHz = const [60, 230, 910, 3600, 14000],
    this.eqBandLevelsMb = const [0, 0, 0, 0, 0],
    this.bassBoostStrength = 0,
    this.virtualizerStrength = 0,
    this.loudnessGainMb = 0,
  });

  VyroAudioTrack? get currentTrack {
    if (currentIndex >= 0 && currentIndex < queue.length) {
      return queue[currentIndex];
    }
    return null;
  }

  double get progress {
    final totalMs = duration.inMilliseconds;
    if (totalMs <= 0) return 0.0;
    return (position.inMilliseconds / totalMs).clamp(0.0, 1.0);
  }

  bool get hasSleepTimerActive =>
      sleepAfterCurrentTrack || (sleepTimerRemainingSeconds ?? 0) > 0;

  List<VyroAudioTrack> get favoriteTracks =>
      libraryTracks.where((t) => favoritePaths.contains(t.path)).toList();

  List<VyroAudioTrack> get recentTracks {
    final byPath = {for (final t in libraryTracks) t.path: t};
    return recentPaths
        .map((p) => byPath[p])
        .whereType<VyroAudioTrack>()
        .toList();
  }

  MusicPlayerState copyWith({
    List<VyroAudioTrack>? libraryTracks,
    List<VyroAudioTrack>? queue,
    int? currentIndex,
    bool? isPlaying,
    Duration? position,
    Duration? duration,
    bool? shuffleEnabled,
    VyroRepeatMode? repeatMode,
    Set<String>? favoritePaths,
    List<String>? recentPaths,
    bool? isScanning,
    String? errorMessage,
    bool clearError = false,
    double? playbackSpeed,
    int? sleepTimerRemainingSeconds,
    bool clearSleepTimer = false,
    bool? sleepAfterCurrentTrack,
    bool? equalizerEnabled,
    String? equalizerPresetName,
    int? eqMinLevelMb,
    int? eqMaxLevelMb,
    List<int>? eqCenterFreqsHz,
    List<int>? eqBandLevelsMb,
    int? bassBoostStrength,
    int? virtualizerStrength,
    int? loudnessGainMb,
  }) {
    return MusicPlayerState(
      libraryTracks: libraryTracks ?? this.libraryTracks,
      queue: queue ?? this.queue,
      currentIndex: currentIndex ?? this.currentIndex,
      isPlaying: isPlaying ?? this.isPlaying,
      position: position ?? this.position,
      duration: duration ?? this.duration,
      shuffleEnabled: shuffleEnabled ?? this.shuffleEnabled,
      repeatMode: repeatMode ?? this.repeatMode,
      favoritePaths: favoritePaths ?? this.favoritePaths,
      recentPaths: recentPaths ?? this.recentPaths,
      isScanning: isScanning ?? this.isScanning,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      playbackSpeed: playbackSpeed ?? this.playbackSpeed,
      sleepTimerRemainingSeconds: clearSleepTimer
          ? null
          : (sleepTimerRemainingSeconds ?? this.sleepTimerRemainingSeconds),
      sleepAfterCurrentTrack:
          sleepAfterCurrentTrack ?? this.sleepAfterCurrentTrack,
      equalizerEnabled: equalizerEnabled ?? this.equalizerEnabled,
      equalizerPresetName: equalizerPresetName ?? this.equalizerPresetName,
      eqMinLevelMb: eqMinLevelMb ?? this.eqMinLevelMb,
      eqMaxLevelMb: eqMaxLevelMb ?? this.eqMaxLevelMb,
      eqCenterFreqsHz: eqCenterFreqsHz ?? this.eqCenterFreqsHz,
      eqBandLevelsMb: eqBandLevelsMb ?? this.eqBandLevelsMb,
      bassBoostStrength: bassBoostStrength ?? this.bassBoostStrength,
      virtualizerStrength: virtualizerStrength ?? this.virtualizerStrength,
      loudnessGainMb: loudnessGainMb ?? this.loudnessGainMb,
    );
  }

  @override
  List<Object?> get props => [
        libraryTracks,
        queue,
        currentIndex,
        isPlaying,
        position,
        duration,
        shuffleEnabled,
        repeatMode,
        favoritePaths,
        recentPaths,
        isScanning,
        errorMessage,
        playbackSpeed,
        sleepTimerRemainingSeconds,
        sleepAfterCurrentTrack,
        equalizerEnabled,
        equalizerPresetName,
        eqMinLevelMb,
        eqMaxLevelMb,
        eqCenterFreqsHz,
        eqBandLevelsMb,
        bassBoostStrength,
        virtualizerStrength,
        loudnessGainMb,
      ];
}
