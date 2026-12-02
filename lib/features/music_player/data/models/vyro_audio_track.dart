import 'package:equatable/equatable.dart';

enum VyroRepeatMode {
  off,
  all,
  one,
}

class VyroAudioTrack extends Equatable {
  final String path;
  final String title;
  final String? artist;
  final String? album;
  final int durationMs;
  final int sizeBytes;
  final int modifiedMs;
  final String? artworkPath;
  final String? thumbnailUrl;

  const VyroAudioTrack({
    required this.path,
    required this.title,
    this.artist,
    this.album,
    this.durationMs = 0,
    this.sizeBytes = 0,
    this.modifiedMs = 0,
    this.artworkPath,
    this.thumbnailUrl,
  });

  String get displayArtist =>
      (artist != null && artist!.trim().isNotEmpty)
          ? artist!.trim()
          : 'Artista desconocido';

  Duration get duration => Duration(milliseconds: durationMs < 0 ? 0 : durationMs);

  VyroAudioTrack copyWith({
    String? title,
    String? artist,
    String? album,
    int? durationMs,
    int? sizeBytes,
    int? modifiedMs,
    String? artworkPath,
    String? thumbnailUrl,
  }) {
    return VyroAudioTrack(
      path: path,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      album: album ?? this.album,
      durationMs: durationMs ?? this.durationMs,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      modifiedMs: modifiedMs ?? this.modifiedMs,
      artworkPath: artworkPath ?? this.artworkPath,
      thumbnailUrl: thumbnailUrl ?? this.thumbnailUrl,
    );
  }

  factory VyroAudioTrack.fromNativeMap(Map<dynamic, dynamic> map) {
    final rawPath = (map['path'] as String? ?? '').trim();
    final rawTitle = (map['title'] as String? ?? '').trim();
    final fileName = (map['fileName'] as String? ?? '').trim();
    final fallbackTitle = fileName.contains('.')
        ? fileName.substring(0, fileName.lastIndexOf('.'))
        : (rawPath.split(RegExp(r'[\\/]')).last);

    return VyroAudioTrack(
      path: rawPath,
      title: rawTitle.isNotEmpty ? rawTitle : fallbackTitle,
      artist: (map['artist'] as String?)?.trim(),
      album: (map['album'] as String?)?.trim(),
      durationMs: (map['durationMs'] as num?)?.toInt() ?? 0,
      sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
      modifiedMs: (map['modifiedMs'] as num?)?.toInt() ?? 0,
      artworkPath: (map['artworkPath'] as String?)?.trim(),
    );
  }

  @override
  List<Object?> get props => [
        path,
        title,
        artist,
        album,
        durationMs,
        sizeBytes,
        modifiedMs,
        artworkPath,
        thumbnailUrl,
      ];
}
