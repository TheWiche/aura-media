import 'dart:math' as math;
import 'dart:typed_data';
import 'package:equatable/equatable.dart';

enum RecognitionStatus {
  idle,
  recording,
  analyzing,
  success,
  error,
}

enum RecognitionErrorType {
  permissionDenied,
  permissionPermanentlyDenied,
  silentAudio,
  tooShort,
  noMatch,
  networkError,
  missingApiKey,
  invalidApiKey,
  quotaExceeded,
  unsupportedPlatform,
  unknown,
}

class RecognitionException implements Exception {
  final RecognitionErrorType type;
  final String message;

  const RecognitionException(this.type, this.message);

  @override
  String toString() => message;
}

class RecognizedTrack extends Equatable {
  final String title;
  final String artist;
  final String? album;
  final String? coverArtUrl;
  final String? youtubeUrl;
  final String? youtubeVideoTitle;
  final String? shazamUrl;
  final String? genre;
  final DateTime recognizedAt;
  final String source;

  const RecognizedTrack({
    required this.title,
    required this.artist,
    this.album,
    this.coverArtUrl,
    this.youtubeUrl,
    this.youtubeVideoTitle,
    this.shazamUrl,
    this.genre,
    required this.recognizedAt,
    this.source = 'shazam',
  });

  bool get hasYoutubeUrl => youtubeUrl != null && youtubeUrl!.isNotEmpty;

  RecognizedTrack copyWith({
    String? title,
    String? artist,
    String? album,
    String? coverArtUrl,
    String? youtubeUrl,
    String? youtubeVideoTitle,
    String? shazamUrl,
    String? genre,
    DateTime? recognizedAt,
    String? source,
  }) {
    return RecognizedTrack(
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      coverArtUrl: coverArtUrl ?? this.coverArtUrl,
      youtubeUrl: youtubeUrl ?? this.youtubeUrl,
      youtubeVideoTitle: youtubeVideoTitle ?? this.youtubeVideoTitle,
      shazamUrl: shazamUrl ?? this.shazamUrl,
      genre: genre ?? this.genre,
      recognizedAt: recognizedAt ?? this.recognizedAt,
      source: source ?? this.source,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'title': title,
      'artist': artist,
      'album': album,
      'coverArtUrl': coverArtUrl,
      'youtubeUrl': youtubeUrl,
      'youtubeVideoTitle': youtubeVideoTitle,
      'shazamUrl': shazamUrl,
      'genre': genre,
      'recognizedAt': recognizedAt.toIso8601String(),
      'source': source,
    };
  }

  factory RecognizedTrack.fromJson(Map<String, dynamic> json) {
    return RecognizedTrack(
      title: (json['title'] as String?) ?? 'Canción desconocida',
      artist: (json['artist'] as String?) ?? 'Artista desconocido',
      album: json['album'] as String?,
      coverArtUrl: json['coverArtUrl'] as String?,
      youtubeUrl: json['youtubeUrl'] as String?,
      youtubeVideoTitle: json['youtubeVideoTitle'] as String?,
      shazamUrl: json['shazamUrl'] as String?,
      genre: json['genre'] as String?,
      recognizedAt: DateTime.tryParse(json['recognizedAt'] as String? ?? '') ??
          DateTime.now(),
      source: (json['source'] as String?) ?? 'shazam',
    );
  }

  @override
  List<Object?> get props => [
        title,
        artist,
        album,
        coverArtUrl,
        youtubeUrl,
        youtubeVideoTitle,
        shazamUrl,
        genre,
        recognizedAt,
        source,
      ];
}

class CapturedAudioClip {
  final Uint8List pcmBytes;
  final int sampleRate;
  final int channels;
  final Duration duration;
  final double rmsLevel;
  final double peakLevel;

  const CapturedAudioClip({
    required this.pcmBytes,
    this.sampleRate = 44100,
    this.channels = 1,
    required this.duration,
    required this.rmsLevel,
    required this.peakLevel,
  });

  bool get isEmpty => pcmBytes.length < 2;

  bool get isTooShort => duration.inMilliseconds < 1500;

  /// Detects silence / muted mic before consuming API quota.
  bool get isSilent => rmsLevel < 0.0035 && peakLevel < 0.018;

  /// Returns raw 16-bit mono PCM trimmed cleanly under Shazam's 500 KB ceiling.
  Uint8List trimmedPcmForShazam({int maxBytes = 480000}) {
    final alignedMax = maxBytes.isEven ? maxBytes : maxBytes - 1;
    if (pcmBytes.length <= alignedMax) {
      return pcmBytes;
    }
    // Skip first ~250ms click/ambient stabilization if plenty of audio exists.
    final startOffsetRaw = pcmBytes.length - alignedMax;
    final startOffset = startOffsetRaw.isEven ? startOffsetRaw : startOffsetRaw - 1;
    return Uint8List.sublistView(pcmBytes, startOffset, startOffset + alignedMax);
  }

  /// Wraps raw 16-bit PCM bytes in a standard 44-byte RIFF/WAVE header.
  Uint8List toWavBytes({int? maxPcmBytes}) {
    final payload = maxPcmBytes != null
        ? trimmedPcmForShazam(maxBytes: maxPcmBytes)
        : pcmBytes;
    final dataLength = payload.length;
    final byteRate = sampleRate * channels * 2;
    final blockAlign = channels * 2;
    final header = ByteData(44);

    // "RIFF"
    header.setUint8(0, 0x52);
    header.setUint8(1, 0x49);
    header.setUint8(2, 0x46);
    header.setUint8(3, 0x46);
    header.setUint32(4, 36 + dataLength, Endian.little);
    // "WAVE"
    header.setUint8(8, 0x57);
    header.setUint8(9, 0x41);
    header.setUint8(10, 0x56);
    header.setUint8(11, 0x45);
    // "fmt "
    header.setUint8(12, 0x66);
    header.setUint8(13, 0x6D);
    header.setUint8(14, 0x74);
    header.setUint8(15, 0x20);
    header.setUint32(16, 16, Endian.little); // PCM chunk size
    header.setUint16(20, 1, Endian.little); // AudioFormat = 1 (PCM)
    header.setUint16(22, channels, Endian.little);
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, byteRate, Endian.little);
    header.setUint16(32, blockAlign, Endian.little);
    header.setUint16(34, 16, Endian.little); // BitsPerSample
    // "data"
    header.setUint8(36, 0x64);
    header.setUint8(37, 0x61);
    header.setUint8(38, 0x74);
    header.setUint8(39, 0x61);
    header.setUint32(40, dataLength, Endian.little);

    final wav = Uint8List(44 + dataLength);
    wav.setRange(0, 44, header.buffer.asUint8List());
    wav.setRange(44, 44 + dataLength, payload);
    return wav;
  }

  /// Computes normalized RMS and peak amplitude from signed 16-bit LE PCM bytes.
  static ({double rms, double peak}) analyzePcmEnergy(Uint8List pcmBytes) {
    if (pcmBytes.length < 2) return (rms: 0.0, peak: 0.0);
    double sumSquares = 0.0;
    double peak = 0.0;
    int count = 0;

    final byteData = ByteData.sublistView(pcmBytes);
    for (int i = 0; i + 1 < pcmBytes.length; i += 2) {
      final sample = byteData.getInt16(i, Endian.little);
      final normalized = sample.abs() / 32768.0;
      if (normalized > peak) peak = normalized;
      sumSquares += normalized * normalized;
      count++;
    }

    if (count == 0) return (rms: 0.0, peak: 0.0);
    return (rms: math.sqrt(sumSquares / count), peak: peak);
  }
}
