import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:share_plus/share_plus.dart';
import '../../../../core/services/settings_service.dart';
import '../../../../core/theme/vyro_colors.dart';
import '../../../../core/theme/vyro_dimensions.dart';
import '../../../../core/theme/vyro_typography.dart';
import '../../../../core/utils/formatters.dart';
import '../../../downloader/data/models/download_task.dart';
import '../../../downloader/data/models/media_metadata.dart';
import '../../../downloader/presentation/bloc/download_bloc.dart';
import '../../../downloader/presentation/bloc/download_event.dart';
import '../../data/models/vyro_audio_track.dart';
import '../bloc/music_player_cubit.dart';
import '../bloc/music_player_state.dart';
import '../widgets/vyro_equalizer_sheet.dart';
import '../widgets/vyro_timeline_bar.dart';

/// Standalone full-screen VYRO music player detached from navigation tabs.
/// Supports local saved files, YouTube Music streaming, automatic offline cache
/// indicators, 1-tap permanent downloading, DSP Equalizer, Sleep Timer, Speed & Queue.
class VyroNowPlayingScreen extends StatelessWidget {
  const VyroNowPlayingScreen({super.key});

  static Future<void> open(BuildContext context) {
    final playerCubit = context.read<MusicPlayerCubit>();
    DownloadBloc? downloadBloc;
    try {
      downloadBloc = context.read<DownloadBloc>();
    } catch (_) {
      downloadBloc = null;
    }

    return Navigator.of(context, rootNavigator: true).push<void>(
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 260),
        reverseTransitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (_, _, _) {
          Widget child = const VyroNowPlayingScreen();
          if (downloadBloc != null) {
            child = MultiBlocProvider(
              providers: [
                BlocProvider<MusicPlayerCubit>.value(value: playerCubit),
                BlocProvider<DownloadBloc>.value(value: downloadBloc),
              ],
              child: child,
            );
          } else {
            child = BlocProvider<MusicPlayerCubit>.value(
              value: playerCubit,
              child: child,
            );
          }
          return child;
        },
        transitionsBuilder: (_, animation, _, child) {
          final slide = Tween<Offset>(
            begin: const Offset(0, 0.14),
            end: Offset.zero,
          ).animate(
            CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
          );
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(position: slide, child: child),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = VyroThemeTokens.of(context);

    return Scaffold(
      backgroundColor: tokens.background,
      body: SafeArea(
        child: BlocConsumer<MusicPlayerCubit, MusicPlayerState>(
          listenWhen: (prev, curr) =>
              prev.errorMessage != curr.errorMessage && curr.errorMessage != null,
          listener: (context, state) {
            final msg = state.errorMessage;
            if (msg != null && msg.isNotEmpty) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(msg),
                  behavior: SnackBarBehavior.floating,
                ),
              );
            }
          },
          buildWhen: (prev, curr) =>
              prev.currentIndex != curr.currentIndex ||
              prev.queue != curr.queue ||
              prev.isPlaying != curr.isPlaying ||
              prev.isBuffering != curr.isBuffering ||
              prev.shuffleEnabled != curr.shuffleEnabled ||
              prev.repeatMode != curr.repeatMode ||
              prev.favoritePaths != curr.favoritePaths ||
              prev.playbackSpeed != curr.playbackSpeed ||
              prev.sleepTimerRemainingSeconds !=
                  curr.sleepTimerRemainingSeconds ||
              prev.sleepAfterCurrentTrack != curr.sleepAfterCurrentTrack ||
              prev.equalizerEnabled != curr.equalizerEnabled,
          builder: (context, state) {
            final track = state.currentTrack;
            if (track == null) {
              return _EmptyNowPlaying(tokens: tokens);
            }

            final isFav = state.favoritePaths.contains(track.path);
            final speedLabel =
                state.playbackSpeed == state.playbackSpeed.roundToDouble()
                    ? '${state.playbackSpeed.toStringAsFixed(0)}.0x'
                    : '${state.playbackSpeed}x';

            final sleepLabel = state.sleepAfterCurrentTrack
                ? 'Fin pista'
                : (state.sleepTimerRemainingSeconds != null
                    ? Formatters.formatDuration(
                        Duration(seconds: state.sleepTimerRemainingSeconds!),
                      )
                    : 'Timer');

            return Column(
              children: [
                // Top Bar
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 4),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        tooltip: 'Cerrar',
                        icon: Icon(
                          Icons.keyboard_arrow_down_rounded,
                          color: tokens.textPrimary,
                          size: 30,
                        ),
                      ),
                      Expanded(
                        child: Center(
                          child: _OriginStatusPill(
                            track: track,
                            isBuffering: state.isBuffering,
                            tokens: tokens,
                          ),
                        ),
                      ),
                      if (track.isStreamTrack && track.shareableUrl != null)
                        IconButton(
                          onPressed: () => _downloadTrackPermanently(
                            context,
                            track,
                            tokens,
                          ),
                          tooltip: 'Descargar permanente',
                          icon: Icon(
                            Icons.download_rounded,
                            color: tokens.primary,
                            size: 24,
                          ),
                        )
                      else
                        IconButton(
                          onPressed: () => _shareTrack(track),
                          tooltip: 'Compartir',
                          icon: Icon(
                            Icons.share_outlined,
                            color: tokens.textSecondary,
                            size: 22,
                          ),
                        ),
                    ],
                  ),
                ),

                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final artworkSize = math
                          .min(
                            constraints.maxWidth - 72,
                            constraints.maxHeight * 0.42,
                          )
                          .clamp(150.0, 290.0);

                      return SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
                        child: Column(
                          children: [
                            // Cover Artwork
                            Container(
                              width: artworkSize,
                              height: artworkSize,
                              decoration: BoxDecoration(
                                color: tokens.surface,
                                borderRadius: VyroDimensions.radiusExtraLarge,
                                border: Border.all(
                                  color: state.isPlaying
                                      ? tokens.primary.withValues(alpha: 0.45)
                                      : tokens.border,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: tokens.primary.withValues(
                                      alpha: state.isPlaying ? 0.14 : 0.04,
                                    ),
                                    blurRadius: 30,
                                    offset: const Offset(0, 12),
                                  ),
                                ],
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: _buildArtwork(track, tokens),
                            ),
                            const SizedBox(height: 24),

                            // Title + Artist + Favorite Heart
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        track.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: VyroTypography.headingMedium
                                            .copyWith(
                                          color: tokens.textPrimary,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        track.displayArtist,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: VyroTypography.bodyMedium
                                            .copyWith(
                                          color: tokens.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  onPressed: () => context
                                      .read<MusicPlayerCubit>()
                                      .toggleFavorite(track.path),
                                  tooltip: isFav
                                      ? 'Quitar de favoritos'
                                      : 'Añadir a favoritos',
                                  icon: Icon(
                                    isFav
                                        ? Icons.favorite_rounded
                                        : Icons.favorite_border_rounded,
                                    color: isFav
                                        ? tokens.primary
                                        : tokens.textSecondary,
                                    size: 26,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),

                            // Isolated Scrubber Bar
                            VyroTimelineBar(tokens: tokens),
                            const SizedBox(height: 16),

                            // Primary Transport Controls
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                IconButton(
                                  onPressed: () => context
                                      .read<MusicPlayerCubit>()
                                      .toggleShuffle(),
                                  tooltip: 'Aleatorio',
                                  icon: Icon(
                                    Icons.shuffle_rounded,
                                    color: state.shuffleEnabled
                                        ? tokens.primary
                                        : tokens.textSecondary,
                                    size: 23,
                                  ),
                                ),
                                IconButton(
                                  onPressed: () => context
                                      .read<MusicPlayerCubit>()
                                      .previousTrack(),
                                  tooltip: 'Anterior',
                                  icon: Icon(
                                    Icons.skip_previous_rounded,
                                    color: tokens.textPrimary,
                                    size: 36,
                                  ),
                                ),
                                GestureDetector(
                                  onTap: () => context
                                      .read<MusicPlayerCubit>()
                                      .togglePlayPause(),
                                  child: Container(
                                    width: 68,
                                    height: 68,
                                    decoration: BoxDecoration(
                                      color: tokens.primary,
                                      shape: BoxShape.circle,
                                    ),
                                    child: Center(
                                      child: Icon(
                                        state.isPlaying
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                        color: tokens.onPrimary,
                                        size: 36,
                                      ),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  onPressed: () => context
                                      .read<MusicPlayerCubit>()
                                      .nextTrack(),
                                  tooltip: 'Siguiente',
                                  icon: Icon(
                                    Icons.skip_next_rounded,
                                    color: tokens.textPrimary,
                                    size: 36,
                                  ),
                                ),
                                IconButton(
                                  onPressed: () => context
                                      .read<MusicPlayerCubit>()
                                      .cycleRepeatMode(),
                                  tooltip: 'Repetir',
                                  icon: Icon(
                                    state.repeatMode == VyroRepeatMode.one
                                        ? Icons.repeat_one_rounded
                                        : Icons.repeat_rounded,
                                    color:
                                        state.repeatMode != VyroRepeatMode.off
                                            ? tokens.primary
                                            : tokens.textSecondary,
                                    size: 23,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 22),

                            // Pro Tools Dock
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: tokens.surface,
                                borderRadius: VyroDimensions.radiusLarge,
                                border: Border.all(color: tokens.border),
                              ),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceAround,
                                children: [
                                  _ProToolButton(
                                    icon: Icons.speed_rounded,
                                    label: speedLabel,
                                    active:
                                        (state.playbackSpeed - 1.0).abs() > 0.01,
                                    tokens: tokens,
                                    onTap: () => _showSpeedSheet(
                                      context,
                                      tokens,
                                      state,
                                    ),
                                  ),
                                  _ProToolButton(
                                    icon: Icons.bedtime_outlined,
                                    label: sleepLabel,
                                    active: state.hasSleepTimerActive,
                                    tokens: tokens,
                                    onTap: () => _showSleepTimerSheet(
                                      context,
                                      tokens,
                                      state,
                                    ),
                                  ),
                                  _ProToolButton(
                                    icon: Icons.equalizer_rounded,
                                    label: 'EQ',
                                    active: state.equalizerEnabled,
                                    tokens: tokens,
                                    onTap: () => _openEqualizer(context),
                                  ),
                                  _ProToolButton(
                                    icon: Icons.queue_music_rounded,
                                    label: 'Cola (${state.queue.length})',
                                    active: false,
                                    tokens: tokens,
                                    onTap: () => _showQueueSheet(
                                      context,
                                      tokens,
                                      state,
                                    ),
                                  ),
                                  if (track.isStreamTrack &&
                                      track.shareableUrl != null)
                                    _ProToolButton(
                                      icon: Icons.download_rounded,
                                      label: 'Guardar',
                                      active: false,
                                      tokens: tokens,
                                      onTap: () => _downloadTrackPermanently(
                                        context,
                                        track,
                                        tokens,
                                      ),
                                    )
                                  else
                                    _ProToolButton(
                                      icon: Icons.info_outline_rounded,
                                      label: 'Info',
                                      active: false,
                                      tokens: tokens,
                                      onTap: () => _showTrackInfo(
                                        context,
                                        tokens,
                                        track,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildArtwork(VyroAudioTrack track, VyroThemeTokens tokens) {
    if (track.artworkPath != null && track.artworkPath!.isNotEmpty) {
      return Image.file(
        File(track.artworkPath!),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => _artworkFallback(tokens),
      );
    }
    if (track.thumbnailUrl != null && track.thumbnailUrl!.isNotEmpty) {
      return Image.network(
        track.thumbnailUrl!,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _artworkFallback(tokens),
      );
    }
    return _artworkFallback(tokens);
  }

  Widget _artworkFallback(VyroThemeTokens tokens) {
    return Container(
      color: tokens.elevated,
      child: Center(
        child: Icon(
          Icons.music_note_rounded,
          color: tokens.primary,
          size: 72,
        ),
      ),
    );
  }

  void _openEqualizer(BuildContext context) {
    final cubit = context.read<MusicPlayerCubit>();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BlocProvider<MusicPlayerCubit>.value(
        value: cubit,
        child: const VyroEqualizerSheet(),
      ),
    );
  }

  void _downloadTrackPermanently(
    BuildContext context,
    VyroAudioTrack track,
    VyroThemeTokens tokens,
  ) {
    final url = track.shareableUrl;
    if (url == null) return;
    try {
      final downloadBloc = context.read<DownloadBloc>();
      final format = SettingsService.instance.getAudioFormat();
      downloadBloc.add(
        EnqueueDownloadEvent(
          url: url,
          mediaType: MediaType.audio,
          quality: VideoQuality.best,
          fileExtension: format.extensionName,
          metadata: MediaMetadata(
            url: url,
            title: track.title,
            author: track.displayArtist,
            thumbnailUrl: track.thumbnailUrl ?? '',
            duration: track.duration,
            platform: 'YouTube Music',
          ),
        ),
      );
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Descargando "${track.title}" (${format.shortLabel}) en Descargas',
          ),
          behavior: SnackBarBehavior.floating,
        ),
      );
    } catch (_) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Servicio de descargas no disponible en esta vista'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _shareTrack(VyroAudioTrack track) {
    final shareUrl = track.shareableUrl;
    if (shareUrl != null) {
      SharePlus.instance.share(
        ShareParams(text: '${track.title} · ${track.displayArtist}\n$shareUrl'),
      );
      return;
    }
    final file = File(track.path);
    if (file.existsSync()) {
      SharePlus.instance.share(
        ShareParams(files: [XFile(track.path)], text: track.title),
      );
    }
  }

  void _showSpeedSheet(
    BuildContext context,
    VyroThemeTokens tokens,
    MusicPlayerState state,
  ) {
    const speeds = [0.75, 0.9, 1.0, 1.15, 1.25, 1.5, 2.0];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: tokens.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Velocidad de reproducción',
                  style: VyroTypography.headingSmall.copyWith(
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: speeds.map((s) {
                    final active = (state.playbackSpeed - s).abs() < 0.02;
                    return ChoiceChip(
                      label: Text('${s}x'),
                      selected: active,
                      selectedColor: tokens.primary,
                      labelStyle: VyroTypography.label.copyWith(
                        color: active ? tokens.onPrimary : tokens.textPrimary,
                      ),
                      onSelected: (_) {
                        Navigator.of(ctx).pop();
                        context.read<MusicPlayerCubit>().setPlaybackSpeed(s);
                      },
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showSleepTimerSheet(
    BuildContext context,
    VyroThemeTokens tokens,
    MusicPlayerState state,
  ) {
    final options = <(String, Duration?)>[
      ('15 min', const Duration(minutes: 15)),
      ('30 min', const Duration(minutes: 30)),
      ('45 min', const Duration(minutes: 45)),
      ('60 min', const Duration(minutes: 60)),
    ];
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: tokens.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Temporizador de apagado',
                  style: VyroTypography.headingSmall.copyWith(
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ...options.map((entry) {
                      return ActionChip(
                        label: Text(entry.$1),
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          context
                              .read<MusicPlayerCubit>()
                              .setSleepTimer(entry.$2);
                        },
                      );
                    }),
                    ActionChip(
                      label: const Text('Al terminar canción'),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        context
                            .read<MusicPlayerCubit>()
                            .setSleepAfterCurrentTrack(true);
                      },
                    ),
                    if (state.hasSleepTimerActive)
                      ActionChip(
                        label: const Text('Desactivar'),
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          context
                              .read<MusicPlayerCubit>()
                              .setSleepTimer(null);
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showQueueSheet(
    BuildContext context,
    VyroThemeTokens tokens,
    MusicPlayerState state,
  ) {
    final cubit = context.read<MusicPlayerCubit>();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: tokens.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.62,
          maxChildSize: 0.9,
          minChildSize: 0.35,
          expand: false,
          builder: (_, scrollController) {
            return BlocProvider<MusicPlayerCubit>.value(
              value: cubit,
              child: BlocBuilder<MusicPlayerCubit, MusicPlayerState>(
                builder: (_, liveState) {
                  return Column(
                    children: [
                      const SizedBox(height: 10),
                      Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: tokens.border,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 16, 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Cola · A continuación (${liveState.queue.length})',
                                style: VyroTypography.headingSmall.copyWith(
                                  color: tokens.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: liveState.queue.isEmpty
                            ? Center(
                                child: Text(
                                  'La cola está vacía',
                                  style: VyroTypography.bodyMedium.copyWith(
                                    color: tokens.textSecondary,
                                  ),
                                ),
                              )
                            : ListView.builder(
                                controller: scrollController,
                                itemCount: liveState.queue.length,
                                itemBuilder: (_, index) {
                                  final item = liveState.queue[index];
                                  final isCurrent =
                                      index == liveState.currentIndex;
                                  return ListTile(
                                    leading: Icon(
                                      isCurrent
                                          ? Icons.graphic_eq_rounded
                                          : Icons.music_note_rounded,
                                      color: isCurrent
                                          ? tokens.primary
                                          : tokens.textSecondary,
                                    ),
                                    title: Text(
                                      item.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: VyroTypography.label.copyWith(
                                        color: isCurrent
                                            ? tokens.primary
                                            : tokens.textPrimary,
                                      ),
                                    ),
                                    subtitle: Text(
                                      item.displayArtist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: VyroTypography.bodySmall.copyWith(
                                        color: tokens.textSecondary,
                                      ),
                                    ),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (item.isCachedOffline)
                                          Padding(
                                            padding:
                                                const EdgeInsets.only(right: 4),
                                            child: Icon(
                                              Icons.offline_pin_rounded,
                                              size: 16,
                                              color: tokens.primary,
                                            ),
                                          ),
                                        IconButton(
                                          onPressed: () =>
                                              cubit.removeFromQueue(index),
                                          icon: Icon(
                                            Icons.close_rounded,
                                            size: 18,
                                            color: tokens.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                    onTap: () {
                                      cubit.playQueueIndex(index);
                                      Navigator.of(ctx).pop();
                                    },
                                  );
                                },
                              ),
                      ),
                    ],
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  void _showTrackInfo(
    BuildContext context,
    VyroThemeTokens tokens,
    VyroAudioTrack track,
  ) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: tokens.surface,
        title: Text(
          'Detalles de pista',
          style: VyroTypography.headingSmall.copyWith(color: tokens.textPrimary),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _infoRow('Título', track.title, tokens),
            _infoRow('Artista', track.displayArtist, tokens),
            if (track.album != null && track.album!.isNotEmpty)
              _infoRow('Álbum', track.album!, tokens),
            _infoRow(
              'Origen',
              track.isStreamTrack
                  ? (track.isCachedOffline
                      ? 'YouTube Music · En caché offline'
                      : 'YouTube Music · Stream')
                  : 'Archivo guardado en dispositivo',
              tokens,
            ),
            if (track.durationMs > 0)
              _infoRow(
                'Duración',
                Formatters.formatDuration(track.duration),
                tokens,
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text('Cerrar', style: TextStyle(color: tokens.primary)),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value, VyroThemeTokens tokens) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: VyroTypography.bodySmall.copyWith(
              color: tokens.textSecondary,
            ),
          ),
          Text(
            value,
            style: VyroTypography.bodyMedium.copyWith(
              color: tokens.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _OriginStatusPill extends StatelessWidget {
  final VyroAudioTrack track;
  final bool isBuffering;
  final VyroThemeTokens tokens;

  const _OriginStatusPill({
    required this.track,
    required this.isBuffering,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    final String label;
    final IconData icon;
    final Color accent;

    if (isBuffering) {
      label = 'CARGANDO AUDIO...';
      icon = Icons.sync_rounded;
      accent = tokens.primary;
    } else if (track.isStreamTrack) {
      if (track.isCachedOffline) {
        label = 'EN CACHÉ OFFLINE';
        icon = Icons.offline_pin_rounded;
        accent = tokens.primary;
      } else {
        label = 'YOUTUBE MUSIC';
        icon = Icons.podcasts_rounded;
        accent = tokens.primary;
      }
    } else {
      label = 'GUARDADA EN DISPOSITIVO';
      icon = Icons.download_done_rounded;
      accent = tokens.textSecondary;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
      decoration: BoxDecoration(
        color: tokens.surface,
        borderRadius: VyroDimensions.radiusFull,
        border: Border.all(color: tokens.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: accent),
          const SizedBox(width: 6),
          Text(
            label,
            style: VyroTypography.metricSmall.copyWith(
              color: tokens.textPrimary,
              fontSize: 10,
              letterSpacing: 0.7,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProToolButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VyroThemeTokens tokens;
  final VoidCallback onTap;

  const _ProToolButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? tokens.primary : tokens.textSecondary;
    return InkWell(
      onTap: onTap,
      borderRadius: VyroDimensions.radiusMedium,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 20, color: color),
            const SizedBox(height: 3),
            Text(
              label,
              style: VyroTypography.bodySmall.copyWith(
                fontSize: 10,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyNowPlaying extends StatelessWidget {
  final VyroThemeTokens tokens;
  const _EmptyNowPlaying({required this.tokens});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.music_note_rounded,
              size: 48,
              color: tokens.textSecondary,
            ),
            const SizedBox(height: 14),
            Text(
              'Nada reproduciéndose',
              style: VyroTypography.headingMedium.copyWith(
                color: tokens.textPrimary,
              ),
            ),
            const SizedBox(height: 16),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text('Volver', style: TextStyle(color: tokens.primary)),
            ),
          ],
        ),
      ),
    );
  }
}
