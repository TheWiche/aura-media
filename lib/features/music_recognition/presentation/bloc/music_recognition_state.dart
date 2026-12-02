import 'package:equatable/equatable.dart';
import '../../data/models/recognized_track.dart';

class MusicRecognitionState extends Equatable {
  final RecognitionStatus status;
  final bool floatingBubbleActive;
  final bool awaitingOverlayPermission;
  final double elapsedSeconds;
  final double maxSeconds;
  final double currentAmplitude;
  final List<double> waveformSamples;
  final String analyzingLabel;
  final RecognizedTrack? recognizedTrack;
  final RecognitionErrorType? errorType;
  final String? errorMessage;
  final List<RecognizedTrack> history;
  final int monthlyUsageCount;

  const MusicRecognitionState({
    this.status = RecognitionStatus.idle,
    this.floatingBubbleActive = false,
    this.awaitingOverlayPermission = false,
    this.elapsedSeconds = 0.0,
    this.maxSeconds = 4.5,
    this.currentAmplitude = 0.0,
    this.waveformSamples = const [],
    this.analyzingLabel = 'Identificando canción...',
    this.recognizedTrack,
    this.errorType,
    this.errorMessage,
    this.history = const [],
    this.monthlyUsageCount = 0,
  });

  bool get isBusy =>
      status == RecognitionStatus.recording ||
      status == RecognitionStatus.analyzing;

  bool get canStopEarly =>
      status == RecognitionStatus.recording && elapsedSeconds >= 2.0;

  int get remainingSeconds =>
      (maxSeconds - elapsedSeconds).ceil().clamp(0, maxSeconds.ceil());

  MusicRecognitionState copyWith({
    RecognitionStatus? status,
    bool? floatingBubbleActive,
    bool? awaitingOverlayPermission,
    double? elapsedSeconds,
    double? maxSeconds,
    double? currentAmplitude,
    List<double>? waveformSamples,
    String? analyzingLabel,
    RecognizedTrack? recognizedTrack,
    bool clearTrack = false,
    RecognitionErrorType? errorType,
    String? errorMessage,
    bool clearError = false,
    List<RecognizedTrack>? history,
    int? monthlyUsageCount,
  }) {
    return MusicRecognitionState(
      status: status ?? this.status,
      floatingBubbleActive:
          floatingBubbleActive ?? this.floatingBubbleActive,
      awaitingOverlayPermission:
          awaitingOverlayPermission ?? this.awaitingOverlayPermission,
      elapsedSeconds: elapsedSeconds ?? this.elapsedSeconds,
      maxSeconds: maxSeconds ?? this.maxSeconds,
      currentAmplitude: currentAmplitude ?? this.currentAmplitude,
      waveformSamples: waveformSamples ?? this.waveformSamples,
      analyzingLabel: analyzingLabel ?? this.analyzingLabel,
      recognizedTrack:
          clearTrack ? null : (recognizedTrack ?? this.recognizedTrack),
      errorType: clearError ? null : (errorType ?? this.errorType),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      history: history ?? this.history,
      monthlyUsageCount: monthlyUsageCount ?? this.monthlyUsageCount,
    );
  }

  @override
  List<Object?> get props => [
        status,
        floatingBubbleActive,
        awaitingOverlayPermission,
        elapsedSeconds,
        maxSeconds,
        currentAmplitude,
        waveformSamples,
        analyzingLabel,
        recognizedTrack,
        errorType,
        errorMessage,
        history,
        monthlyUsageCount,
      ];
}
