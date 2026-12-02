import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vyro/core/services/settings_service.dart';
import 'package:vyro/core/theme/vyro_theme.dart';
import 'package:vyro/features/downloader/data/models/download_task.dart';
import 'package:vyro/features/downloader/domain/queue/download_queue_manager.dart';
import 'package:vyro/features/downloader/presentation/bloc/download_bloc.dart';
import 'package:vyro/features/downloader/presentation/screens/downloads_tab.dart';
import 'package:vyro/features/downloader/presentation/screens/library_tab.dart';
import 'package:vyro/features/music_player/data/datasources/vyro_audio_player_service.dart';
import 'package:vyro/features/music_player/data/models/vyro_audio_track.dart';
import 'package:vyro/features/music_player/presentation/bloc/music_player_cubit.dart';
import 'package:vyro/features/music_player/presentation/screens/music_tab.dart';

class _FakeAudioPlayerService implements VyroAudioPlayerService {
  final StreamController<NativePlayerStateEvent> _ctrl =
      StreamController<NativePlayerStateEvent>.broadcast();

  String? lastPlayedPath;
  bool paused = false;
  bool resumed = false;
  Duration? lastSeek;
  List<VyroAudioTrack> scannedTracks = const [];

  @override
  Stream<NativePlayerStateEvent> get stateStream => _ctrl.stream;

  @override
  Future<NativePlayerStateEvent> playFile(String path) async {
    lastPlayedPath = path;
    final ev = NativePlayerStateEvent(
      path: path,
      isPlaying: true,
      position: Duration.zero,
      duration: const Duration(minutes: 3, seconds: 40),
    );
    _ctrl.add(ev);
    return ev;
  }

  @override
  Future<NativePlayerStateEvent> pause() async {
    paused = true;
    final ev = NativePlayerStateEvent(
      path: lastPlayedPath,
      isPlaying: false,
      position: const Duration(seconds: 12),
      duration: const Duration(minutes: 3, seconds: 40),
    );
    _ctrl.add(ev);
    return ev;
  }

  @override
  Future<NativePlayerStateEvent> resume() async {
    resumed = true;
    final ev = NativePlayerStateEvent(
      path: lastPlayedPath,
      isPlaying: true,
      position: const Duration(seconds: 12),
      duration: const Duration(minutes: 3, seconds: 40),
    );
    _ctrl.add(ev);
    return ev;
  }

  @override
  Future<NativePlayerStateEvent> seekTo(Duration position) async {
    lastSeek = position;
    return NativePlayerStateEvent(
      path: lastPlayedPath,
      isPlaying: true,
      position: position,
      duration: const Duration(minutes: 3, seconds: 40),
    );
  }

  @override
  Future<NativePlayerStateEvent> stop() async => const NativePlayerStateEvent();

  @override
  Future<List<VyroAudioTrack>> scanDirectories(List<String> directories) async =>
      scannedTracks;

  @override
  Future<VyroAudioTrack?> readMetadata(String path) async => null;

  @override
  void dispose() {
    _ctrl.close();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('VYRO Internal Music Player & Library', () {
    late _FakeAudioPlayerService fakePlayer;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await SettingsService.instance.initialize();
      await SettingsService.instance.reload();
      fakePlayer = _FakeAudioPlayerService();
    });

    test('MusicPlayerCubit plays track, toggles play/pause, shuffle, repeat, favorites',
        () async {
      const t1 = VyroAudioTrack(
        path: '/storage/Download/VYRO/Audio/song1.mp3',
        title: 'Lost in Dreams',
        artist: 'The Mindight',
        durationMs: 220000,
      );
      const t2 = VyroAudioTrack(
        path: '/storage/Download/VYRO/Audio/song2.mp3',
        title: 'Night Drive',
        artist: 'VYRO Synth',
        durationMs: 185000,
      );
      fakePlayer.scannedTracks = [t1, t2];

      final cubit = MusicPlayerCubit(playerService: fakePlayer);
      await cubit.refreshLibrary();
      expect(cubit.state.libraryTracks.length, 2);

      await cubit.playTrack(t1, queue: [t1, t2]);
      expect(fakePlayer.lastPlayedPath, t1.path);
      expect(cubit.state.currentTrack?.title, 'Lost in Dreams');
      expect(cubit.state.isPlaying, isTrue);

      await cubit.togglePlayPause();
      expect(fakePlayer.paused, isTrue);
      expect(cubit.state.isPlaying, isFalse);

      await cubit.nextTrack();
      expect(fakePlayer.lastPlayedPath, t2.path);
      expect(cubit.state.currentTrack?.title, 'Night Drive');

      await cubit.toggleFavorite(t2.path);
      expect(cubit.state.favoritePaths, contains(t2.path));

      cubit.toggleShuffle();
      expect(cubit.state.shuffleEnabled, isTrue);

      cubit.cycleRepeatMode();
      expect(cubit.state.repeatMode, VyroRepeatMode.all);

      await cubit.close();
    });

    testWidgets('MusicTab renders Now Playing artwork, metadata & controls',
        (tester) async {
      const track = VyroAudioTrack(
        path: '/storage/Download/VYRO/Audio/song1.mp3',
        title: 'Lost in Dreams',
        artist: 'The Mindight',
        durationMs: 232000,
      );
      fakePlayer.scannedTracks = [track];

      final queueManager = DownloadQueueManager.isolated(
        manageForegroundService: false,
      );
      final downloadBloc = DownloadBloc(
        queueManager: queueManager,
        useForegroundIsolate: false,
      );
      final playerCubit = MusicPlayerCubit(playerService: fakePlayer);
      await playerCubit.refreshLibrary();
      await playerCubit.playTrack(track, queue: [track]);

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<DownloadBloc>(create: (_) => downloadBloc),
            BlocProvider<MusicPlayerCubit>(create: (_) => playerCubit),
          ],
          child: MaterialApp(
            theme: VyroTheme.buildDark(),
            home: Scaffold(
              body: MusicTab(
                onGoToDownloads: () {},
                onListenMusic: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Lost in Dreams'), findsOneWidget);
      expect(find.text('The Mindight'), findsOneWidget);
      expect(find.byIcon(Icons.shuffle_rounded), findsOneWidget);
      expect(find.byIcon(Icons.skip_next_rounded), findsOneWidget);
    });

    testWidgets('DownloadsTab & LibraryTab filter cleanly', (tester) async {
      final queueManager = DownloadQueueManager.isolated(
        manageForegroundService: false,
      );
      queueManager.seedTasks([
        DownloadTask(
          id: 'c1',
          notificationId: 1,
          url: 'https://youtube.com/watch?v=1',
          title: 'Cancion Favorita',
          author: 'Artist A',
          mediaType: MediaType.audio,
          fileExtension: 'mp3',
          savedPath: '/tmp/cancion.mp3',
          totalBytes: 5300000,
          downloadedBytes: 5300000,
          status: DownloadStatus.completed,
          createdAt: DateTime(2026, 12, 1),
          completedAt: DateTime(2026, 12, 1),
        ),
      ]);

      final downloadBloc = DownloadBloc(
        queueManager: queueManager,
        useForegroundIsolate: false,
      );
      final playerCubit = MusicPlayerCubit(playerService: fakePlayer);

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<DownloadBloc>(create: (_) => downloadBloc),
            BlocProvider<MusicPlayerCubit>(create: (_) => playerCubit),
          ],
          child: MaterialApp(
            theme: VyroTheme.buildDark(),
            home: Scaffold(
              body: DownloadsTab(onPlayAudioInPlayer: () {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Descargas'), findsOneWidget);
      await tester.tap(find.text('Completadas (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Cancion Favorita'), findsOneWidget);

      await tester.pumpWidget(
        MultiBlocProvider(
          providers: [
            BlocProvider<DownloadBloc>(create: (_) => downloadBloc),
            BlocProvider<MusicPlayerCubit>(create: (_) => playerCubit),
          ],
          child: MaterialApp(
            theme: VyroTheme.buildDark(),
            home: Scaffold(
              body: LibraryTab(onPlayAudioInPlayer: () {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Biblioteca'), findsOneWidget);
      expect(find.text('Cancion Favorita'), findsOneWidget);
    });
  });
}
