import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import '../../../../core/constants/app_constants.dart';
import '../../../../core/services/settings_service.dart';
import '../../../downloader/data/models/download_task.dart';
import '../models/vyro_audio_track.dart';

class NativePlayerStateEvent {
  final String? path;
  final bool isPlaying;
  final Duration position;
  final Duration duration;
  final bool completed;

  const NativePlayerStateEvent({
    this.path,
    this.isPlaying = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.completed = false,
  });

  factory NativePlayerStateEvent.fromMap(Map<dynamic, dynamic> map) {
    final posMs = (map['positionMs'] as num?)?.toInt() ?? 0;
    final durMs = (map['durationMs'] as num?)?.toInt() ?? 0;
    return NativePlayerStateEvent(
      path: map['path'] as String?,
      isPlaying: map['isPlaying'] as bool? ?? false,
      position: Duration(milliseconds: posMs < 0 ? 0 : posMs),
      duration: Duration(milliseconds: durMs < 0 ? 0 : durMs),
      completed: map['completed'] as bool? ?? false,
    );
  }
}

abstract class VyroAudioPlayerService {
  Stream<NativePlayerStateEvent> get stateStream;

  Future<NativePlayerStateEvent> playFile(String path);
  Future<NativePlayerStateEvent> pause();
  Future<NativePlayerStateEvent> resume();
  Future<NativePlayerStateEvent> seekTo(Duration position);
  Future<NativePlayerStateEvent> stop();
  Future<List<VyroAudioTrack>> scanDirectories(List<String> directories);
  Future<VyroAudioTrack?> readMetadata(String path);
  void dispose();
}

class NativeAndroidAudioPlayerService implements VyroAudioPlayerService {
  NativeAndroidAudioPlayerService() {
    _channel.setMethodCallHandler(_handleCallback);
  }

  static const MethodChannel _channel =
      MethodChannel('com.vyro.app/audio_player');

  final StreamController<NativePlayerStateEvent> _stateController =
      StreamController<NativePlayerStateEvent>.broadcast();

  @override
  Stream<NativePlayerStateEvent> get stateStream => _stateController.stream;

  Future<dynamic> _handleCallback(MethodCall call) async {
    if (call.method == 'onPlayerStateChanged' && call.arguments is Map) {
      final event = NativePlayerStateEvent.fromMap(call.arguments as Map);
      if (!_stateController.isClosed) {
        _stateController.add(event);
      }
    }
    return null;
  }

  @override
  Future<NativePlayerStateEvent> playFile(String path) async {
    if (!Platform.isAndroid) {
      return NativePlayerStateEvent(path: path, isPlaying: true);
    }
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'playFile',
      {'path': path},
    );
    return res != null
        ? NativePlayerStateEvent.fromMap(res)
        : NativePlayerStateEvent(path: path);
  }

  @override
  Future<NativePlayerStateEvent> pause() async {
    if (!Platform.isAndroid) {
      return const NativePlayerStateEvent(isPlaying: false);
    }
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>('pause');
    return res != null
        ? NativePlayerStateEvent.fromMap(res)
        : const NativePlayerStateEvent();
  }

  @override
  Future<NativePlayerStateEvent> resume() async {
    if (!Platform.isAndroid) {
      return const NativePlayerStateEvent(isPlaying: true);
    }
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>('resume');
    return res != null
        ? NativePlayerStateEvent.fromMap(res)
        : const NativePlayerStateEvent();
  }

  @override
  Future<NativePlayerStateEvent> seekTo(Duration position) async {
    if (!Platform.isAndroid) {
      return NativePlayerStateEvent(position: position);
    }
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'seekTo',
      {'positionMs': position.inMilliseconds},
    );
    return res != null
        ? NativePlayerStateEvent.fromMap(res)
        : NativePlayerStateEvent(position: position);
  }

  @override
  Future<NativePlayerStateEvent> stop() async {
    if (!Platform.isAndroid) {
      return const NativePlayerStateEvent();
    }
    final res = await _channel.invokeMethod<Map<dynamic, dynamic>>('stop');
    return res != null
        ? NativePlayerStateEvent.fromMap(res)
        : const NativePlayerStateEvent();
  }

  @override
  Future<List<VyroAudioTrack>> scanDirectories(List<String> directories) async {
    if (!Platform.isAndroid) {
      return const [];
    }
    try {
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'scanAudioFiles',
        {'directories': directories},
      );
      if (raw == null) return const [];
      return raw
          .whereType<Map<dynamic, dynamic>>()
          .map(VyroAudioTrack.fromNativeMap)
          .where((t) => t.path.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<VyroAudioTrack?> readMetadata(String path) async {
    if (!Platform.isAndroid) return null;
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'readAudioMetadata',
        {'path': path},
      );
      if (raw == null) return null;
      return VyroAudioTrack.fromNativeMap(raw);
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _channel.setMethodCallHandler(null);
    if (!_stateController.isClosed) {
      _stateController.close();
    }
  }
}

class LocalAudioLibraryScanner {
  LocalAudioLibraryScanner._();

  static const Set<String> _audioExtensions = {
    'mp3',
    'm4a',
    'aac',
    'opus',
    'webm',
    'ogg',
    'wav',
    'flac',
  };

  /// Resolves all candidate local directories containing downloaded VYRO / Aura audio.
  static Future<List<String>> collectAudioDirectories({
    List<DownloadTask> completedAudioTasks = const [],
  }) async {
    final dirs = <String>{};

    final customAudio = SettingsService.instance.getAudioDownloadPath();
    if (customAudio != null && customAudio.isNotEmpty) {
      dirs.add(customAudio);
    }

    if (Platform.isAndroid) {
      dirs.add(
        '/storage/emulated/0/Download/${AppConstants.appDownloadFolderName}/${AppConstants.defaultAudioSubfolder}',
      );
      dirs.add(
        '/storage/emulated/0/Download/${AppConstants.legacyDownloadFolderName}/${AppConstants.defaultAudioSubfolder}',
      );
    }

    for (final task in completedAudioTasks) {
      final saved = task.savedPath;
      if (saved != null && saved.isNotEmpty) {
        final parent = File(saved).parent.path;
        if (parent.isNotEmpty) dirs.add(parent);
      }
    }

    return dirs.toList();
  }

  /// Merges native scanned files with completed download task records so tracks retain
  /// YouTube author names and remote thumbnails even if an audio container has no ID3 cover.
  static Future<List<VyroAudioTrack>> loadLibrary({
    required VyroAudioPlayerService playerService,
    List<DownloadTask> completedAudioTasks = const [],
  }) async {
    final dirs = await collectAudioDirectories(
      completedAudioTasks: completedAudioTasks,
    );
    final scanned = await playerService.scanDirectories(dirs);

    final byPath = <String, VyroAudioTrack>{
      for (final t in scanned) t.path: t,
    };

    for (final task in completedAudioTasks) {
      if (task.mediaType != MediaType.audio) continue;
      final saved = task.savedPath;
      if (saved == null || saved.isEmpty) continue;

      final existing = byPath[saved];
      if (existing != null) {
        byPath[saved] = existing.copyWith(
          title: existing.title.isNotEmpty ? existing.title : task.title,
          artist: (existing.artist != null && existing.artist!.isNotEmpty)
              ? existing.artist
              : task.author,
          thumbnailUrl: task.thumbnailUrl,
        );
      } else {
        final file = File(saved);
        if (await file.exists()) {
          final ext = saved.split('.').last.toLowerCase();
          if (_audioExtensions.contains(ext)) {
            byPath[saved] = VyroAudioTrack(
              path: saved,
              title: task.title,
              artist: task.author,
              sizeBytes: task.totalBytes > 0 ? task.totalBytes : await file.length(),
              modifiedMs: (await file.lastModified()).millisecondsSinceEpoch,
              thumbnailUrl: task.thumbnailUrl,
            );
          }
        }
      }
    }

    final merged = byPath.values.toList()
      ..sort((a, b) => b.modifiedMs.compareTo(a.modifiedMs));
    return merged;
  }
}
