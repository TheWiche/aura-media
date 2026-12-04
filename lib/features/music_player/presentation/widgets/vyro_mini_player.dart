import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/theme/vyro_colors.dart';
import '../../../../core/theme/vyro_dimensions.dart';
import '../../../../core/theme/vyro_typography.dart';
import '../bloc/music_player_cubit.dart';
import '../bloc/music_player_state.dart';
import '../../data/models/vyro_audio_track.dart';

/// Compact VYRO mini-player displayed right above bottom navigation when an audio
/// track is loaded and the user is browsing another tab.
class VyroMiniPlayer extends StatelessWidget {
  final VoidCallback onOpenFullPlayer;

  const VyroMiniPlayer({
    super.key,
    required this.onOpenFullPlayer,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = VyroThemeTokens.of(context);

    return BlocBuilder<MusicPlayerCubit, MusicPlayerState>(
      builder: (context, state) {
        final track = state.currentTrack;
        if (track == null) return const SizedBox.shrink();

        return GestureDetector(
          onTap: onOpenFullPlayer,
          child: Container(
            margin: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: VyroDimensions.radiusMedium,
              border: Border.all(color: tokens.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (state.isBuffering)
                  LinearProgressIndicator(
                    minHeight: 2.5,
                    backgroundColor: tokens.progressTrack,
                    valueColor: AlwaysStoppedAnimation<Color>(tokens.primary),
                  )
                else
                  LinearProgressIndicator(
                    value: state.progress,
                    minHeight: 2.5,
                    backgroundColor: tokens.progressTrack,
                    valueColor: AlwaysStoppedAnimation<Color>(tokens.primary),
                  ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  child: Row(
                    children: [
                      _MiniArtwork(track: track, tokens: tokens),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    track.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: VyroTypography.label.copyWith(
                                      color: tokens.textPrimary,
                                    ),
                                  ),
                                ),
                                if (track.isCachedOffline) ...[
                                  const SizedBox(width: 6),
                                  Icon(
                                    Icons.offline_pin_rounded,
                                    size: 13,
                                    color: tokens.primary,
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 1),
                            Text(
                              state.isBuffering
                                  ? '${track.displayArtist} · Cargando...'
                                  : track.displayArtist,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: VyroTypography.bodySmall.copyWith(
                                color: tokens.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        onPressed: () =>
                            context.read<MusicPlayerCubit>().togglePlayPause(),
                        tooltip: state.isPlaying ? 'Pausar' : 'Reproducir',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          state.isPlaying
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          color: tokens.primary,
                          size: 26,
                        ),
                      ),
                      IconButton(
                        onPressed: () =>
                            context.read<MusicPlayerCubit>().nextTrack(),
                        tooltip: 'Siguiente',
                        visualDensity: VisualDensity.compact,
                        icon: Icon(
                          Icons.skip_next_rounded,
                          color: tokens.textPrimary,
                          size: 22,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _MiniArtwork extends StatelessWidget {
  final VyroAudioTrack track;
  final VyroThemeTokens tokens;

  const _MiniArtwork({
    required this.track,
    required this.tokens,
  });

  @override
  Widget build(BuildContext context) {
    Widget? image;
    if (track.artworkPath != null && track.artworkPath!.isNotEmpty) {
      image = Image.file(
        File(track.artworkPath!),
        width: 40,
        height: 40,
        cacheWidth: 96,
        cacheHeight: 96,
        gaplessPlayback: true,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _fallback(),
      );
    } else if (track.thumbnailUrl != null && track.thumbnailUrl!.isNotEmpty) {
      image = Image.network(
        track.thumbnailUrl!,
        width: 40,
        height: 40,
        cacheWidth: 96,
        cacheHeight: 96,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _fallback(),
      );
    }

    return ClipRRect(
      borderRadius: VyroDimensions.radiusSmall,
      child: SizedBox(
        width: 40,
        height: 40,
        child: image ?? _fallback(),
      ),
    );
  }

  Widget _fallback() {
    return Container(
      color: tokens.elevated,
      child: Icon(
        Icons.music_note_rounded,
        color: tokens.primary,
        size: 20,
      ),
    );
  }
}
