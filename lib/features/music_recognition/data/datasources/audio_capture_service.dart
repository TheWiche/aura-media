import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import '../../../../core/services/native_platform_service.dart';
import '../models/recognized_track.dart';

enum AudioCaptureSource {
  microphone,
  internalAudio,
}

abstract class AudioCaptureService {
  Stream<double> get amplitudeStream;
  Future<bool> isInternalCaptureSupported();
  Future<void> startCapture({
    int sampleRate = 44100,
    AudioCaptureSource source = AudioCaptureSource.microphone,
  });
  Future<CapturedAudioClip> stopCapture();
  Future<void> cancelCapture();
  Future<void> dispose();
}

/// Captures 44.1 kHz mono 16-bit PCM via Android's native `AudioRecord`
/// (from either Microphone or internal device AudioPlaybackCapture on Android 10+),
/// computes energy metrics to reject silent recordings, and always deletes
/// the temporary cache file right after reading it.
class NativeAndroidAudioCaptureService implements AudioCaptureService {
  final NativePlatformService _native;
  final StreamController<double> _amplitudeController =
      StreamController<double>.broadcast();

  NativeAndroidAudioCaptureService({NativePlatformService? native})
      : _native = native ?? NativePlatformService.instance;

  @override
  Stream<double> get amplitudeStream => _amplitudeController.stream;

  @override
  Future<bool> isInternalCaptureSupported() {
    return _native.isInternalAudioCaptureSupported();
  }

  @override
  Future<void> startCapture({
    int sampleRate = 44100,
    AudioCaptureSource source = AudioCaptureSource.microphone,
  }) async {
    if (!Platform.isAndroid) {
      throw const RecognitionException(
        RecognitionErrorType.unsupportedPlatform,
        'El reconocimiento de audio requiere un dispositivo Android.',
      );
    }

    _native.setAudioAmplitudeHandler((level) {
      if (!_amplitudeController.isClosed) {
        _amplitudeController.add(level);
      }
    });

    try {
      final started = source == AudioCaptureSource.internalAudio
          ? await _native.startInternalAudioCapture(sampleRate: sampleRate)
          : await _native.startAudioCapture(sampleRate: sampleRate);

      if (!started) {
        throw const RecognitionException(
          RecognitionErrorType.unknown,
          'No se pudo iniciar la captura de audio.',
        );
      }
    } on PlatformException catch (e) {
      if (e.code == 'PERMISSION_DENIED') {
        throw const RecognitionException(
          RecognitionErrorType.permissionDenied,
          'No se concedió permiso para capturar el audio del teléfono.',
        );
      }
      if (e.code == 'UNSUPPORTED_ANDROID') {
        throw const RecognitionException(
          RecognitionErrorType.unsupportedPlatform,
          'La captura de audio interno requiere Android 10 o superior.',
        );
      }
      throw RecognitionException(
        RecognitionErrorType.unknown,
        e.message ?? 'No se pudo iniciar la captura de audio.',
      );
    }
  }

  @override
  Future<CapturedAudioClip> stopCapture() async {
    _native.setAudioAmplitudeHandler(null);
    final info = await _native.stopAudioCapture();
    if (info == null) {
      throw const RecognitionException(
        RecognitionErrorType.tooShort,
        'No se pudo obtener el audio grabado.',
      );
    }

    final path = info['path'] as String?;
    final sampleRate = (info['sampleRate'] as num?)?.toInt() ?? 44100;
    final channels = (info['channels'] as num?)?.toInt() ?? 1;
    final durationMs = (info['durationMs'] as num?)?.toInt() ?? 0;

    if (path == null || path.isEmpty) {
      throw const RecognitionException(
        RecognitionErrorType.tooShort,
        'El archivo temporal de audio no existe.',
      );
    }

    final tempFile = File(path);
    try {
      if (!await tempFile.exists()) {
        throw const RecognitionException(
          RecognitionErrorType.tooShort,
          'No se encontró el clip grabado.',
        );
      }

      final bytes = await tempFile.readAsBytes();
      final computedDurationMs = durationMs > 0
          ? durationMs
          : ((bytes.length / (sampleRate * channels * 2)) * 1000).round();

      final energy = CapturedAudioClip.analyzePcmEnergy(
        Uint8List.fromList(bytes),
      );

      return CapturedAudioClip(
        pcmBytes: Uint8List.fromList(bytes),
        sampleRate: sampleRate,
        channels: channels,
        duration: Duration(milliseconds: computedDurationMs),
        rmsLevel: energy.rms,
        peakLevel: energy.peak,
      );
    } finally {
      try {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
      } catch (_) {}
    }
  }

  @override
  Future<void> cancelCapture() async {
    _native.setAudioAmplitudeHandler(null);
    await _native.cancelAudioCapture();
  }

  @override
  Future<void> dispose() async {
    _native.setAudioAmplitudeHandler(null);
    await _native.cancelAudioCapture();
    await _amplitudeController.close();
  }
}
