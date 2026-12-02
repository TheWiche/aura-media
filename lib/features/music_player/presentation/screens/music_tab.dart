import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/theme/vyro_colors.dart';
import '../../../../core/theme/vyro_dimensions.dart';
import '../../../../core/theme/vyro_typography.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../shared/widgets/vyro_button.dart';
import '../../../downloader/data/models/download_task.dart';
import '../../../downloader/presentation/bloc/download_bloc.dart';
import '../../../downloader/presentation/bloc/download_state.dart';
import '../../data/models/vyro_audio_track.dart';
import '../bloc/music_player_cubit.dart';
import '../bloc/music_player_state.dart';

enum _MusicSubTab {
  player,
  songs,
  favorites,
  recents,
}

/// VYRO Music Tab — follows the VYRO 3rd mockup with a focused player view
/// (centered artwork, track metadata, Mint slider, 5 clean controls) plus
/// Canciones, Favoritos, and Recientes views.
class MusicTab extends StatefulWidget {
  final VoidCallback onGoToDownloads;
  final VoidCallback onListenMusic;

  const MusicTab({
    super.key,
    required this.onGoToDownloads,
    required this.onListenMusic,
  });

  @override
  State<MusicTab> createState() => _MusicTabState();
}

class _MusicTabState extends State<MusicTab> {
  _MusicSubTab _subTab = _MusicSubTab.player;
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  double? _scrubValueMs;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _refreshLibrary() {
    final completedAudio = context
        .read<DownloadBloc>()
        .state
        .completedTasks
        .where((t) => t.mediaType == MediaType.audio)
        .toList();
    context.read<MusicPlayerCubit>().refreshLibrary(
          completedAudioTasks: completedAudio,
        );
  }

  @override
  Widget build(BuildContext context) {
    final tokens = VyroThemeTokens.of(context);

    return BlocListener<DownloadBloc, DownloadState>(
      listenWhen: (prev, curr) =>
          prev.completedTasks.length != curr.completedTasks.length,
      listener: (context, state) {
        final completedAudio = state.completedTasks
            .where((t) => t.mediaType == MediaType.audio)
            .toList();
        context.read<MusicPlayerCubit>().refreshLibrary(
              completedAudioTasks: completedAudio,
            );
      },
      child: BlocBuilder<MusicPlayerCubit, MusicPlayerState>(
        builder: (context, playerState) {
          final hasActiveTrack = playerState.currentTrack != null;

          return Column(
            children: [
              // Clean pill switcher
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _SubTabPill(
                              label: 'Reproductor',
                              active: _subTab == _MusicSubTab.player,
                              tokens: tokens,
                              onTap: () =>
                                  setState(() => _subTab = _MusicSubTab.player),
                            ),
                            const SizedBox(width: 8),
                            _SubTabPill(
                              label:
                                  'Canciones (${playerState.libraryTracks.length})',
                              active: _subTab == _MusicSubTab.songs,
                              tokens: tokens,
                              onTap: () =>
                                  setState(() => _subTab = _MusicSubTab.songs),
                            ),
                            const SizedBox(width: 8),
                            _SubTabPill(
                              label: 'Favoritos',
                              active: _subTab == _MusicSubTab.favorites,
                              tokens: tokens,
                              onTap: () => setState(
                                () => _subTab = _MusicSubTab.favorites,
                              ),
                            ),
                            const SizedBox(width: 8),
                            _SubTabPill(
                              label: 'Recientes',
                              active: _subTab == _MusicSubTab.recents,
                              tokens: tokens,
                              onTap: () => setState(
                                () => _subTab = _MusicSubTab.recents,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      onPressed: playerState.isScanning ? null : _refreshLibrary,
                      tooltip: 'Actualizar biblioteca',
                      visualDensity: VisualDensity.compact,
                      icon: playerState.isScanning
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: tokens.primary,
                              ),
                            )
                          : Icon(
                              Icons.refresh_rounded,
                              color: tokens.textSecondary,
                              size: 20,
                            ),
                    ),
                  ],
                ),
              ),

              if (playerState.errorMessage != null)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Container(
                    width: double.infinity,
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.error.withValues(alpha: 0.1),
                      borderRadius: VyroDimensions.radiusSmall,
                      border: Border.all(
                        color: tokens.error.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      playerState.errorMessage!,
                      style: VyroTypography.bodySmall.copyWith(
                        color: tokens.error,
                      ),
                    ),
                  ),
                ),

              Expanded(
                child: _subTab == _MusicSubTab.player
                    ? (hasActiveTrack
                        ? _buildNowPlaying(context, tokens, playerState)
                        : _buildPlayerEmptyOrQueue(
                            context,
                            tokens,
                            playerState,
                          ))
                    : _buildTrackListView(context, tokens, playerState),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildNowPlaying(
    BuildContext context,
    VyroThemeTokens tokens,
    MusicPlayerState state,
  ) {
    final track = state.currentTrack!;
    final isFav = state.favoritePaths.contains(track.path);
    final totalMs = state.duration.inMilliseconds > 0
        ? state.duration.inMilliseconds.toDouble()
        : 1.0;
    final sliderValueMs = (_scrubValueMs ?? state.position.inMilliseconds.toDouble())
        .clamp(0.0, totalMs);

    return LayoutBuilder(
      builder: (context, constraints) {
        final artworkSize =
            (constraints.maxWidth - 72).clamp(180.0, 290.0);

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 10, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Top bar (back to songs list + queue sheet)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    onPressed: () =>
                        setState(() => _subTab = _MusicSubTab.songs),
                    tooltip: 'Ver canciones',
                    icon: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: tokens.textSecondary,
                      size: 28,
                    ),
                  ),
                  Text(
                    'REPRODUCIENDO',
                    style: VyroTypography.bodySmall.copyWith(
                      color: tokens.textSecondary,
                      letterSpacing: 1.3,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  IconButton(
                    onPressed: () => _showQueueSheet(context, tokens, state),
                    tooltip: 'Cola de reproducción',
                    icon: Icon(
                      Icons.queue_music_rounded,
                      color: tokens.textSecondary,
                      size: 22,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // Protagonist Album Artwork
              Container(
                width: artworkSize,
                height: artworkSize,
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: VyroDimensions.radiusExtraLarge,
                  border: Border.all(color: tokens.border),
                ),
                clipBehavior: Clip.antiAlias,
                child: _buildArtwork(track, tokens, iconSize: 64),
              ),
              const SizedBox(height: 24),

              // Title, Artist & Favorite Heart
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          track.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: VyroTypography.headingMedium.copyWith(
                            color: tokens.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          track.displayArtist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: VyroTypography.bodyMedium.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  IconButton(
                    onPressed: () => context
                        .read<MusicPlayerCubit>()
                        .toggleFavorite(track.path),
                    tooltip:
                        isFav ? 'Quitar de favoritos' : 'Añadir a favoritos',
                    icon: Icon(
                      isFav
                          ? Icons.favorite_rounded
                          : Icons.favorite_border_rounded,
                      color: isFav ? tokens.primary : tokens.textSecondary,
                      size: 24,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Mint Progress Slider + Timestamps
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 4,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 6.5,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 14,
                  ),
                  activeTrackColor: tokens.primary,
                  inactiveTrackColor: tokens.progressTrack,
                  thumbColor: tokens.primary,
                ),
                child: Slider(
                  value: sliderValueMs,
                  min: 0,
                  max: totalMs,
                  onChanged: (val) => setState(() => _scrubValueMs = val),
                  onChangeEnd: (val) {
                    setState(() => _scrubValueMs = null);
                    context
                        .read<MusicPlayerCubit>()
                        .seekTo(Duration(milliseconds: val.round()));
                  },
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      Formatters.formatDuration(
                        Duration(milliseconds: sliderValueMs.round()),
                      ),
                      style: VyroTypography.metricSmall.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                    Text(
                      Formatters.formatDuration(state.duration),
                      style: VyroTypography.metricSmall.copyWith(
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // 5 Controls matching VYRO Player Mockup
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    onPressed: () =>
                        context.read<MusicPlayerCubit>().toggleShuffle(),
                    tooltip: 'Aleatorio',
                    icon: Icon(
                      Icons.shuffle_rounded,
                      color: state.shuffleEnabled
                          ? tokens.primary
                          : tokens.textSecondary,
                      size: 22,
                    ),
                  ),
                  IconButton(
                    onPressed: () =>
                        context.read<MusicPlayerCubit>().previousTrack(),
                    tooltip: 'Anterior',
                    icon: Icon(
                      Icons.skip_previous_rounded,
                      color: tokens.textPrimary,
                      size: 32,
                    ),
                  ),
                  GestureDetector(
                    onTap: () =>
                        context.read<MusicPlayerCubit>().togglePlayPause(),
                    child: Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: tokens.primary,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        state.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        color: tokens.onPrimary,
                        size: 34,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () =>
                        context.read<MusicPlayerCubit>().nextTrack(),
                    tooltip: 'Siguiente',
                    icon: Icon(
                      Icons.skip_next_rounded,
                      color: tokens.textPrimary,
                      size: 32,
                    ),
                  ),
                  IconButton(
                    onPressed: () =>
                        context.read<MusicPlayerCubit>().cycleRepeatMode(),
                    tooltip: 'Repetir',
                    icon: Icon(
                      state.repeatMode == VyroRepeatMode.one
                          ? Icons.repeat_one_rounded
                          : Icons.repeat_rounded,
                      color: state.repeatMode != VyroRepeatMode.off
                          ? tokens.primary
                          : tokens.textSecondary,
                      size: 22,
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPlayerEmptyOrQueue(
    BuildContext context,
    VyroThemeTokens tokens,
    MusicPlayerState state,
  ) {
    if (state.libraryTracks.isNotEmpty) {
      final first = state.libraryTracks.first;
      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
        child: Column(
          children: [
            Container(
              width: 190,
              height: 190,
              decoration: BoxDecoration(
                color: tokens.surface,
                borderRadius: VyroDimensions.radiusExtraLarge,
                border: Border.all(color: tokens.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: _buildArtwork(first, tokens, iconSize: 54),
            ),
            const SizedBox(height: 20),
            Text(
              'Listo para reproducir',
              style: VyroTypography.headingSmall.copyWith(
                color: tokens.textPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '${state.libraryTracks.length} canciones en tu dispositivo',
              style: VyroTypography.bodyMedium.copyWith(
                color: tokens.textSecondary,
              ),
            ),
            const SizedBox(height: 20),
            VyroButton(
              label: 'Reproducir todo',
              icon: Icons.play_arrow_rounded,
              onPressed: () => context.read<MusicPlayerCubit>().playTrack(
                    first,
                    queue: state.libraryTracks,
                  ),
            ),
            const SizedBox(height: 20),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Siguientes en biblioteca',
                style: VyroTypography.label.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
            ),
            const SizedBox(height: 8),
            ...state.libraryTracks.take(5).map(
                  (track) => _TrackRow(
                    track: track,
                    isActive: false,
                    isPlaying: false,
                    isFavorite: state.favoritePaths.contains(track.path),
                    tokens: tokens,
                    onTap: () => context.read<MusicPlayerCubit>().playTrack(
                          track,
                          queue: state.libraryTracks,
                        ),
                    onFavoriteToggle: () => context
                        .read<MusicPlayerCubit>()
                        .toggleFavorite(track.path),
                  ),
                ),
          ],
        ),
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: tokens.surface,
                shape: BoxShape.circle,
                border: Border.all(color: tokens.border),
              ),
              child: Icon(
                Icons.music_note_rounded,
                color: tokens.primary,
                size: 32,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Aún no tienes música guardada',
              textAlign: TextAlign.center,
              style: VyroTypography.headingSmall.copyWith(
                color: tokens.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Descarga audio desde Inicio o identifica una canción para escucharla aquí sin conexión.',
              textAlign: TextAlign.center,
              style: VyroTypography.bodyMedium.copyWith(
                color: tokens.textSecondary,
              ),
            ),
            const SizedBox(height: 20),
            VyroButton(
              label: 'Identificar canción',
              icon: Icons.mic_none_rounded,
              onPressed: widget.onListenMusic,
            ),
            const SizedBox(height: 10),
            VyroButton(
              label: 'Ir a descargas',
              variant: VyroButtonVariant.secondary,
              onPressed: widget.onGoToDownloads,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTrackListView(
    BuildContext context,
    VyroThemeTokens tokens,
    MusicPlayerState state,
  ) {
    final baseList = switch (_subTab) {
      _MusicSubTab.favorites => state.favoriteTracks,
      _MusicSubTab.recents => state.recentTracks,
      _ => state.libraryTracks,
    };

    final filtered = _query.trim().isEmpty
        ? baseList
        : baseList.where((t) {
            final q = _query.toLowerCase();
            return t.title.toLowerCase().contains(q) ||
                t.displayArtist.toLowerCase().contains(q);
          }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
          child: TextField(
            controller: _searchController,
            onChanged: (v) => setState(() => _query = v),
            style: VyroTypography.bodyMedium.copyWith(color: tokens.textPrimary),
            decoration: InputDecoration(
              hintText: 'Buscar canción o artista...',
              prefixIcon: Icon(
                Icons.search_rounded,
                color: tokens.textSecondary,
                size: 20,
              ),
              suffixIcon: _query.isNotEmpty
                  ? IconButton(
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _query = '');
                      },
                      icon: Icon(
                        Icons.close_rounded,
                        color: tokens.textSecondary,
                        size: 18,
                      ),
                    )
                  : null,
            ),
          ),
        ),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Text(
                    _subTab == _MusicSubTab.favorites
                        ? 'Aún no has marcado favoritos'
                        : (_subTab == _MusicSubTab.recents
                            ? 'Sin reproducciones recientes'
                            : 'No se encontraron canciones'),
                    style: VyroTypography.bodyMedium.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                  itemCount: filtered.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final track = filtered[index];
                    final isActive = state.currentTrack?.path == track.path;
                    return _TrackRow(
                      track: track,
                      isActive: isActive,
                      isPlaying: isActive && state.isPlaying,
                      isFavorite: state.favoritePaths.contains(track.path),
                      tokens: tokens,
                      onTap: () {
                        context.read<MusicPlayerCubit>().playTrack(
                              track,
                              queue: filtered,
                            );
                        setState(() => _subTab = _MusicSubTab.player);
                      },
                      onFavoriteToggle: () => context
                          .read<MusicPlayerCubit>()
                          .toggleFavorite(track.path),
                    );
                  },
                ),
        ),
      ],
    );
  }

  void _showQueueSheet(
    BuildContext context,
    VyroThemeTokens tokens,
    MusicPlayerState state,
  ) {
    showModalBottomSheet(
      context: context,
      backgroundColor: tokens.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Cola (${state.queue.length})',
                      style: VyroTypography.headingSmall.copyWith(
                        color: tokens.textPrimary,
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(ctx).pop(),
                      icon: Icon(Icons.close_rounded, color: tokens.textSecondary),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                  itemCount: state.queue.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 6),
                  itemBuilder: (_, index) {
                    final track = state.queue[index];
                    final isCurrent = index == state.currentIndex;
                    return _TrackRow(
                      track: track,
                      isActive: isCurrent,
                      isPlaying: isCurrent && state.isPlaying,
                      isFavorite: state.favoritePaths.contains(track.path),
                      tokens: tokens,
                      onTap: () {
                        Navigator.of(ctx).pop();
                        context.read<MusicPlayerCubit>().playTrack(
                              track,
                              queue: state.queue,
                            );
                      },
                      onFavoriteToggle: () => context
                          .read<MusicPlayerCubit>()
                          .toggleFavorite(track.path),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildArtwork(
    VyroAudioTrack track,
    VyroThemeTokens tokens, {
    double iconSize = 24,
  }) {
    if (track.artworkPath != null && File(track.artworkPath!).existsSync()) {
      return Image.file(
        File(track.artworkPath!),
        fit: BoxFit.cover,
      );
    }
    if (track.thumbnailUrl != null && track.thumbnailUrl!.isNotEmpty) {
      return Image.network(
        track.thumbnailUrl!,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _defaultArtwork(tokens, iconSize),
      );
    }
    return _defaultArtwork(tokens, iconSize);
  }

  Widget _defaultArtwork(VyroThemeTokens tokens, double iconSize) {
    return Container(
      color: tokens.elevated,
      child: Center(
        child: Icon(
          Icons.music_note_rounded,
          color: tokens.primary,
          size: iconSize,
        ),
      ),
    );
  }
}

class _SubTabPill extends StatelessWidget {
  final String label;
  final bool active;
  final VyroThemeTokens tokens;
  final VoidCallback onTap;

  const _SubTabPill({
    required this.label,
    required this.active,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: VyroDimensions.radiusFull,
      child: AnimatedContainer(
        duration: Duration(milliseconds: tokens.reduceAnimations ? 0 : 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: active ? tokens.primary : tokens.surface,
          borderRadius: VyroDimensions.radiusFull,
          border: Border.all(
            color: active ? tokens.primary : tokens.border,
          ),
        ),
        child: Text(
          label,
          style: VyroTypography.label.copyWith(
            fontSize: 12,
            color: active ? tokens.onPrimary : tokens.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _TrackRow extends StatelessWidget {
  final VyroAudioTrack track;
  final bool isActive;
  final bool isPlaying;
  final bool isFavorite;
  final VyroThemeTokens tokens;
  final VoidCallback onTap;
  final VoidCallback onFavoriteToggle;

  const _TrackRow({
    required this.track,
    required this.isActive,
    required this.isPlaying,
    required this.isFavorite,
    required this.tokens,
    required this.onTap,
    required this.onFavoriteToggle,
  });

  @override
  Widget build(BuildContext context) {
    Widget? thumb;
    if (track.artworkPath != null && File(track.artworkPath!).existsSync()) {
      thumb = Image.file(File(track.artworkPath!), fit: BoxFit.cover);
    } else if (track.thumbnailUrl != null && track.thumbnailUrl!.isNotEmpty) {
      thumb = Image.network(
        track.thumbnailUrl!,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => Icon(
          isPlaying ? Icons.graphic_eq_rounded : Icons.music_note_rounded,
          color: isActive ? tokens.primary : tokens.textSecondary,
          size: 20,
        ),
      );
    }

    return InkWell(
      onTap: onTap,
      borderRadius: VyroDimensions.radiusMedium,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: isActive ? tokens.elevated : tokens.surface,
          borderRadius: VyroDimensions.radiusMedium,
          border: Border.all(
            color: isActive
                ? tokens.primary.withValues(alpha: 0.55)
                : tokens.border,
          ),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: VyroDimensions.radiusSmall,
              child: Container(
                width: 44,
                height: 44,
                color: tokens.elevated,
                child: thumb ??
                    Icon(
                      isPlaying
                          ? Icons.graphic_eq_rounded
                          : Icons.music_note_rounded,
                      color: isActive ? tokens.primary : tokens.textSecondary,
                      size: 20,
                    ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: VyroTypography.label.copyWith(
                      color: isActive ? tokens.primary : tokens.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          track.displayArtist,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: VyroTypography.bodySmall.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                      if (track.durationMs > 0) ...[
                        const SizedBox(width: 8),
                        Text(
                          Formatters.formatDuration(track.duration),
                          style: VyroTypography.metricSmall.copyWith(
                            color: tokens.textSecondary,
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              onPressed: onFavoriteToggle,
              visualDensity: VisualDensity.compact,
              icon: Icon(
                isFavorite
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                color: isFavorite ? tokens.primary : tokens.textSecondary,
                size: 18,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
