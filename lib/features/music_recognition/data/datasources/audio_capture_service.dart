import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import '../../../../core/services/native_platform_service.dart';
import '../models/recognized_track.dart';

abstract class AudioCaptureService {
  Stream<double> get amplitudeStream;
  Future<void> startCapture({int sampleRate = 44100});
  Future<CapturedAudioClip> stopCapture();
  Future<void> cancelCapture();
  Future<void> dispose();
}

/// Captures 44.1 kHz mono 16-bit PCM via Android's native `AudioRecord`,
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
  Future<void> startCapture({int sampleRate = 44100}) async {
    if (!Platform.isAndroid) {
      throw const RecognitionException(
        RecognitionErrorType.unsupportedPlatform,
        'El reconocimiento por micrófono requiere un dispositivo Android.',
      );
    }

    _native.setAudioAmplitudeHandler((level) {
      if (!_amplitudeController.isClosed) {
        _amplitudeController.add(level);
      }
    });

    final started = await _native.startAudioCapture(sampleRate: sampleRate);
    if (!started) {
      throw const RecognitionException(
        RecognitionErrorType.unknown,
        'No se pudo iniciar la grabación de audio.',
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
      // Business rule: remove temporary audio immediately after reading.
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
