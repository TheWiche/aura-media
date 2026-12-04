import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/services/settings_service.dart';
import '../../../../core/theme/vyro_colors.dart';
import '../../../../core/theme/vyro_dimensions.dart';
import '../../../../core/theme/vyro_typography.dart';
import '../../../../core/utils/formatters.dart';
import '../../../../shared/widgets/vyro_button.dart';
import '../../../downloader/data/models/download_task.dart';
import '../../../downloader/data/models/media_metadata.dart';
import '../../../downloader/presentation/bloc/download_bloc.dart';
import '../../../downloader/presentation/bloc/download_event.dart';
import '../../../downloader/presentation/bloc/download_state.dart';
import '../../data/datasources/yt_music_service.dart';
import '../../data/models/vyro_audio_track.dart';
import '../bloc/music_player_cubit.dart';
import '../bloc/music_player_state.dart';
import '../widgets/vyro_equalizer_sheet.dart';
import 'vyro_now_playing_screen.dart';

enum _MusicSubTab {
  explore,
  offline,
  favorites,
  recents,
}

enum _OfflineFilter {
  all,
  saved,
  cached,
}

/// VYRO Music Hub — decouples discovery/streaming + offline cache/library from
/// the standalone [VyroNowPlayingScreen] player.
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
  _MusicSubTab _subTab = _MusicSubTab.explore;
  _OfflineFilter _offlineFilter = _OfflineFilter.all;
  final TextEditingController _onlineSearchController = TextEditingController();
  final TextEditingController _localSearchController = TextEditingController();
  Timer? _searchDebounce;
  String _localQuery = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context.read<MusicPlayerCubit>().prewarmConnections();
      }
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _onlineSearchController.dispose();
    _localSearchController.dispose();
    super.dispose();
  }

  void _refreshLibrary() {
    List<DownloadTask> completedAudio = const [];
    try {
      completedAudio = context
          .read<DownloadBloc>()
          .state
          .completedTasks
          .where((t) => t.mediaType == MediaType.audio)
          .toList();
    } catch (_) {}
    context.read<MusicPlayerCubit>().refreshLibrary(
          completedAudioTasks: completedAudio,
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

  void _submitOnlineSearch([String? overrideQuery]) {
    _searchDebounce?.cancel();
    final q = (overrideQuery ?? _onlineSearchController.text).trim();
    if (q.isEmpty) return;
    FocusScope.of(context).unfocus();
    context.read<MusicPlayerCubit>().searchOnlineMusic(q);
  }

  void _onOnlineSearchChanged(String rawText) {
    setState(() {});
    _searchDebounce?.cancel();
    final q = rawText.trim();
    final cubit = context.read<MusicPlayerCubit>();
    if (q.isEmpty) {
      cubit.searchOnlineMusic('');
      return;
    }
    if (q.length < 2) return;
    _searchDebounce = Timer(const Duration(milliseconds: 380), () {
      if (!mounted) return;
      final latest = _onlineSearchController.text.trim();
      if (latest.length >= 2 && latest != cubit.state.exploreQuery) {
        cubit.searchOnlineMusic(latest);
      }
    });
  }

  void _downloadTrackPermanently(
    BuildContext context,
    VyroAudioTrack track,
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
          content: Text('Servicio de descargas no disponible'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _showTrackContextMenu(
    BuildContext context,
    VyroThemeTokens tokens,
    VyroAudioTrack track,
  ) {
    final cubit = context.read<MusicPlayerCubit>();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: tokens.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                track.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: VyroTypography.headingSmall.copyWith(
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                track.displayArtist,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: VyroTypography.bodySmall.copyWith(
                  color: tokens.textSecondary,
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                leading: Icon(Icons.playlist_play_rounded, color: tokens.primary),
                title: Text(
                  'Reproducir siguiente',
                  style: VyroTypography.label.copyWith(color: tokens.textPrimary),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  cubit.playNextInQueue(track);
                },
              ),
              ListTile(
                leading: Icon(Icons.queue_music_rounded, color: tokens.textPrimary),
                title: Text(
                  'Añadir a la cola',
                  style: VyroTypography.label.copyWith(color: tokens.textPrimary),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  cubit.addToQueue(track);
                },
              ),
              if (track.isStreamTrack && track.shareableUrl != null)
                ListTile(
                  leading: Icon(Icons.download_rounded, color: tokens.primary),
                  title: Text(
                    'Descargar permanentemente',
                    style:
                        VyroTypography.label.copyWith(color: tokens.textPrimary),
                  ),
                  subtitle: Text(
                    'Guardar archivo permanente en tu almacenamiento',
                    style: VyroTypography.bodySmall.copyWith(
                      color: tokens.textSecondary,
                    ),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _downloadTrackPermanently(context, track);
                  },
                ),
            ],
          ),
        ),
      ),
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
        buildWhen: (prev, curr) =>
            prev.libraryTracks != curr.libraryTracks ||
            prev.exploreTracks != curr.exploreTracks ||
            prev.exploreQuery != curr.exploreQuery ||
            prev.exploreFilter != curr.exploreFilter ||
            prev.exploreContinuationToken != curr.exploreContinuationToken ||
            prev.activeCategoryId != curr.activeCategoryId ||
            prev.isSearchingOnline != curr.isSearchingOnline ||
            prev.isLoadingMoreOnline != curr.isLoadingMoreOnline ||
            prev.cacheSizeBytes != curr.cacheSizeBytes ||
            prev.cacheLimitMb != curr.cacheLimitMb ||
            prev.cachedTrackCount != curr.cachedTrackCount ||
            prev.currentIndex != curr.currentIndex ||
            prev.queue != curr.queue ||
            prev.isPlaying != curr.isPlaying ||
            prev.favoritePaths != curr.favoritePaths ||
            prev.recentPaths != curr.recentPaths ||
            prev.isScanning != curr.isScanning ||
            prev.errorMessage != curr.errorMessage ||
            prev.equalizerEnabled != curr.equalizerEnabled,
        builder: (context, playerState) {
          final hasActiveTrack = playerState.currentTrack != null;

          return Column(
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Música',
                        style: VyroTypography.headingLarge.copyWith(
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                    if (hasActiveTrack)
                      InkWell(
                        onTap: () => VyroNowPlayingScreen.open(context),
                        borderRadius: VyroDimensions.radiusFull,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.primary.withValues(alpha: 0.14),
                            borderRadius: VyroDimensions.radiusFull,
                            border: Border.all(
                              color: tokens.primary.withValues(alpha: 0.35),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.graphic_eq_rounded,
                                size: 15,
                                color: tokens.primary,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                'Reproductor',
                                style: VyroTypography.metricSmall.copyWith(
                                  color: tokens.primary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    IconButton(
                      onPressed: () => _openEqualizer(context),
                      tooltip: 'Ecualizador',
                      icon: Icon(
                        Icons.equalizer_rounded,
                        color: playerState.equalizerEnabled
                            ? tokens.primary
                            : tokens.textSecondary,
                        size: 22,
                      ),
                    ),
                    IconButton(
                      onPressed:
                          playerState.isScanning ? null : _refreshLibrary,
                      tooltip: 'Actualizar biblioteca',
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
                              size: 22,
                            ),
                    ),
                  ],
                ),
              ),

              // Unclipped 4-tab pill selector
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    _SubTabPill(
                      label: 'Explorar',
                      active: _subTab == _MusicSubTab.explore,
                      tokens: tokens,
                      onTap: () =>
                          setState(() => _subTab = _MusicSubTab.explore),
                    ),
                    const SizedBox(width: 8),
                    _SubTabPill(
                      label:
                          'Sin conexión (${playerState.libraryTracks.length})',
                      active: _subTab == _MusicSubTab.offline,
                      tokens: tokens,
                      onTap: () =>
                          setState(() => _subTab = _MusicSubTab.offline),
                    ),
                    const SizedBox(width: 8),
                    _SubTabPill(
                      label: 'Favoritos',
                      active: _subTab == _MusicSubTab.favorites,
                      tokens: tokens,
                      onTap: () =>
                          setState(() => _subTab = _MusicSubTab.favorites),
                    ),
                    const SizedBox(width: 8),
                    _SubTabPill(
                      label: 'Recientes',
                      active: _subTab == _MusicSubTab.recents,
                      tokens: tokens,
                      onTap: () =>
                          setState(() => _subTab = _MusicSubTab.recents),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              if (playerState.errorMessage != null &&
                  playerState.errorMessage!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: tokens.error.withValues(alpha: 0.14),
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
                child: _buildSubTabBody(context, tokens, playerState),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildSubTabBody(
    BuildContext context,
    VyroThemeTokens tokens,
    MusicPlayerState state,
  ) {
    if (_subTab == _MusicSubTab.explore) {
      return _buildExploreTab(context, tokens, state);
    }
    return _buildOfflineAndCollectionsTab(context, tokens, state);
  }

  Widget _buildExploreTab(
    BuildContext context,
    VyroThemeTokens tokens,
    MusicPlayerState state,
  ) {
    final cubit = context.read<MusicPlayerCubit>();
    final hasCache = state.cachedTrackCount > 0 || state.cacheSizeBytes > 0;

    return Column(
      children: [
        // YT Music Search Box
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: TextField(
            controller: _onlineSearchController,
            textInputAction: TextInputAction.search,
            onTap: cubit.prewarmConnections,
            onSubmitted: _submitOnlineSearch,
            style: VyroTypography.bodyMedium.copyWith(color: tokens.textPrimary),
            decoration: InputDecoration(
              hintText: 'Buscar canciones o artistas en YT Music',
              prefixIcon: Icon(
                Icons.search_rounded,
                color: tokens.primary,
                size: 20,
              ),
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_onlineSearchController.text.isNotEmpty)
                    IconButton(
                      onPressed: () {
                        _searchDebounce?.cancel();
                        _onlineSearchController.clear();
                        cubit.searchOnlineMusic('');
                        setState(() {});
                      },
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: tokens.textSecondary,
                      ),
                    ),
                  IconButton(
                    onPressed: _submitOnlineSearch,
                    tooltip: 'Buscar',
                    icon: Icon(
                      Icons.arrow_forward_rounded,
                      size: 20,
                      color: tokens.primary,
                    ),
                  ),
                ],
              ),
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 11,
              ),
            ),
            onChanged: _onOnlineSearchChanged,
          ),
        ),

        // Mood / Genre Chips when browsing idle OR compact result Filter Bar (Todo / Canciones / Videos) during search
        if (state.exploreQuery.isEmpty && state.exploreTracks.isEmpty) ...[
          SizedBox(
            height: 34,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              itemCount: YtMusicService.quickCategories.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, index) {
                final category = YtMusicService.quickCategories[index];
                final isSelected = state.exploreTracks.isNotEmpty &&
                    state.activeCategoryId == category.id;
                return ActionChip(
                  label: Text(category.label),
                  backgroundColor: isSelected ? tokens.primary : tokens.surface,
                  side: BorderSide(
                    color: isSelected ? tokens.primary : tokens.border,
                  ),
                  labelStyle: VyroTypography.bodySmall.copyWith(
                    color: isSelected ? tokens.onPrimary : tokens.textPrimary,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  ),
                  onPressed: () {
                    _searchDebounce?.cancel();
                    _onlineSearchController.text = category.searchQuery;
                    cubit.loadExploreCategory(category);
                  },
                );
              },
            ),
          ),
          const SizedBox(height: 10),
        ] else ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: YtMusicSearchFilter.values.map((filter) {
                        final active = state.exploreFilter == filter;
                        return Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: _SubTabPill(
                            label: filter.label,
                            active: active,
                            tokens: tokens,
                            onTap: () => cubit.setExploreFilter(filter),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ),
                if (state.exploreTracks.isNotEmpty)
                  Text(
                    '${state.exploreTracks.length}${state.exploreContinuationToken != null ? '+' : ''}',
                    style: VyroTypography.metricSmall.copyWith(
                      color: tokens.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ),
        ],

        if (hasCache &&
            state.exploreQuery.isEmpty &&
            state.exploreTracks.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: InkWell(
              onTap: () => setState(() {
                _subTab = _MusicSubTab.offline;
                _offlineFilter = _OfflineFilter.cached;
              }),
              borderRadius: VyroDimensions.radiusSmall,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: tokens.surface,
                  borderRadius: VyroDimensions.radiusSmall,
                  border: Border.all(color: tokens.border),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.offline_pin_rounded,
                      size: 16,
                      color: tokens.primary,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '${state.cachedTrackCount} en caché offline · ${Formatters.formatBytes(state.cacheSizeBytes)} / ${state.cacheLimitMb} MB',
                        style: VyroTypography.bodySmall.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      size: 18,
                      color: tokens.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),

        if (state.exploreTracks.isNotEmpty && state.isLoadingMoreOnline)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                minHeight: 2,
                color: tokens.primary,
                backgroundColor: tokens.border.withValues(alpha: 0.35),
              ),
            ),
          ),

        Expanded(
          child: state.isSearchingOnline
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(color: tokens.primary),
                      const SizedBox(height: 12),
                      Text(
                        'Buscando en YouTube Music...',
                        style: VyroTypography.bodyMedium.copyWith(
                          color: tokens.textSecondary,
                        ),
                      ),
                    ],
                  ),
                )
              : state.exploreTracks.isEmpty
                  ? _ExploreWelcomeView(
                      tokens: tokens,
                      hasOfflineMusic: state.libraryTracks.isNotEmpty,
                      onCategoryTap: (cat) {
                        _onlineSearchController.text = cat.searchQuery;
                        cubit.loadExploreCategory(cat);
                      },
                      onGoOffline: () =>
                          setState(() => _subTab = _MusicSubTab.offline),
                      onListenMusic: widget.onListenMusic,
                    )
                  : NotificationListener<ScrollNotification>(
                      onNotification: (notification) {
                        final metrics = notification.metrics;
                        if (metrics.pixels >= metrics.maxScrollExtent - 300) {
                          cubit.loadMoreOnlineMusic();
                        }
                        if (notification is ScrollEndNotification &&
                            state.exploreTracks.isNotEmpty) {
                          final firstIdx = (metrics.pixels / 70.0)
                              .floor()
                              .clamp(0, state.exploreTracks.length - 1);
                          final endIdx = (firstIdx + 5)
                              .clamp(0, state.exploreTracks.length);
                          cubit.warmVisibleExploreTracks(
                            state.exploreTracks.sublist(firstIdx, endIdx),
                          );
                        }
                        return false;
                      },
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                        itemExtent: 70,
                        itemCount: state.exploreTracks.length +
                            ((state.isLoadingMoreOnline ||
                                    state.exploreContinuationToken != null)
                                ? 1
                                : 0),
                        itemBuilder: (context, index) {
                          if (index >= state.exploreTracks.length) {
                            if (state.isLoadingMoreOnline) {
                              return Center(
                                child: SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: tokens.primary,
                                  ),
                                ),
                              );
                            }
                            return Center(
                              child: TextButton.icon(
                                onPressed: cubit.loadMoreOnlineMusic,
                                icon: Icon(
                                  Icons.expand_more_rounded,
                                  color: tokens.primary,
                                ),
                                label: Text(
                                  'Cargar más resultados',
                                  style: VyroTypography.label.copyWith(
                                    color: tokens.primary,
                                  ),
                                ),
                              ),
                            );
                          }

                          final track = state.exploreTracks[index];
                          final isActive =
                              state.currentTrack?.path == track.path;
                          return RepaintBoundary(
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 7),
                              child: _VyroTrackRow(
                                key: ValueKey('ytm_${track.path}'),
                                track: track,
                                isActive: isActive,
                                isPlaying: isActive && state.isPlaying,
                                isFavorite:
                                    state.favoritePaths.contains(track.path),
                                tokens: tokens,
                                onTap: () => cubit.playTrack(
                                  track,
                                  queue: state.exploreTracks,
                                ),
                                onFavoriteToggle: () =>
                                    cubit.toggleFavorite(track.path),
                                onDownloadTap: track.shareableUrl != null
                                    ? () => _downloadTrackPermanently(
                                          context,
                                          track,
                                        )
                                    : null,
                                onLongPress: () => _showTrackContextMenu(
                                  context,
                                  tokens,
                                  track,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
        ),
      ],
    );
  }

  Widget _buildOfflineAndCollectionsTab(
    BuildContext context,
    VyroThemeTokens tokens,
    MusicPlayerState state,
  ) {
    final List<VyroAudioTrack> source;
    if (_subTab == _MusicSubTab.favorites) {
      source = state.favoriteTracks;
    } else if (_subTab == _MusicSubTab.recents) {
      source = state.recentTracks;
    } else {
      source = switch (_offlineFilter) {
        _OfflineFilter.all => state.libraryTracks,
        _OfflineFilter.saved => state.localSavedTracks,
        _OfflineFilter.cached => state.cachedOfflineTracks,
      };
    }

    final q = _localQuery.trim().toLowerCase();
    final filtered = q.isEmpty
        ? source
        : source
            .where(
              (t) =>
                  t.title.toLowerCase().contains(q) ||
                  t.displayArtist.toLowerCase().contains(q),
            )
            .toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: TextField(
            controller: _localSearchController,
            onChanged: (v) => setState(() => _localQuery = v),
            style: VyroTypography.bodyMedium.copyWith(color: tokens.textPrimary),
            decoration: InputDecoration(
              hintText: 'Filtrar canciones, artistas o caché...',
              prefixIcon: Icon(
                Icons.search_rounded,
                color: tokens.textSecondary,
                size: 20,
              ),
              suffixIcon: _localQuery.isNotEmpty
                  ? IconButton(
                      onPressed: () {
                        _localSearchController.clear();
                        setState(() => _localQuery = '');
                      },
                      icon: Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: tokens.textSecondary,
                      ),
                    )
                  : null,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 14,
                vertical: 10,
              ),
            ),
          ),
        ),

        if (_subTab == _MusicSubTab.offline)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _SubTabPill(
                    label: 'Todas (${state.libraryTracks.length})',
                    active: _offlineFilter == _OfflineFilter.all,
                    tokens: tokens,
                    onTap: () =>
                        setState(() => _offlineFilter = _OfflineFilter.all),
                  ),
                  const SizedBox(width: 8),
                  _SubTabPill(
                    label: 'Guardadas (${state.localSavedTracks.length})',
                    active: _offlineFilter == _OfflineFilter.saved,
                    tokens: tokens,
                    onTap: () =>
                        setState(() => _offlineFilter = _OfflineFilter.saved),
                  ),
                  const SizedBox(width: 8),
                  _SubTabPill(
                    label: 'En caché (${state.cachedOfflineTracks.length})',
                    active: _offlineFilter == _OfflineFilter.cached,
                    tokens: tokens,
                    onTap: () =>
                        setState(() => _offlineFilter = _OfflineFilter.cached),
                  ),
                ],
              ),
            ),
          ),

        Expanded(
          child: filtered.isEmpty
              ? _EmptyCollectionView(
                  subTab: _subTab,
                  tokens: tokens,
                  onExploreYtMusic: () =>
                      setState(() => _subTab = _MusicSubTab.explore),
                  onGoToDownloads: widget.onGoToDownloads,
                  onRefresh: _refreshLibrary,
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
                  itemExtent: 76,
                  itemCount: filtered.length,
                  itemBuilder: (context, index) {
                    final track = filtered[index];
                    final isActive = state.currentTrack?.path == track.path;
                    final cubit = context.read<MusicPlayerCubit>();
                    return RepaintBoundary(
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: _VyroTrackRow(
                          key: ValueKey('lib_${track.path}'),
                          track: track,
                          isActive: isActive,
                          isPlaying: isActive && state.isPlaying,
                          isFavorite: state.favoritePaths.contains(track.path),
                          tokens: tokens,
                          onTap: () => cubit.playTrack(track, queue: filtered),
                          onFavoriteToggle: () =>
                              cubit.toggleFavorite(track.path),
                          onDownloadTap:
                              track.isStreamTrack && track.shareableUrl != null
                                  ? () =>
                                      _downloadTrackPermanently(context, track)
                                  : null,
                          onLongPress: () => _showTrackContextMenu(
                            context,
                            tokens,
                            track,
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

class _ExploreWelcomeView extends StatelessWidget {
  final VyroThemeTokens tokens;
  final bool hasOfflineMusic;
  final ValueChanged<YtMusicCategory> onCategoryTap;
  final VoidCallback onGoOffline;
  final VoidCallback onListenMusic;

  const _ExploreWelcomeView({
    required this.tokens,
    required this.hasOfflineMusic,
    required this.onCategoryTap,
    required this.onGoOffline,
    required this.onListenMusic,
  });

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: tokens.surface,
              borderRadius: VyroDimensions.radiusLarge,
              border: Border.all(color: tokens.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: tokens.primary.withValues(alpha: 0.14),
                        borderRadius: VyroDimensions.radiusSmall,
                      ),
                      child: Icon(
                        Icons.headphones_rounded,
                        color: tokens.primary,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Streaming con caché offline',
                        style: VyroTypography.headingSmall.copyWith(
                          color: tokens.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'Busca y reproduce música al instante. Todo lo que escuches se guarda automáticamente en caché para oírlo sin internet, o descárgalo en 1 toque cuando quieras conservar el archivo.',
                  style: VyroTypography.bodySmall.copyWith(
                    color: tokens.textSecondary,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (hasOfflineMusic)
                      VyroButton(
                        label: 'Ir a Sin conexión',
                        icon: Icons.offline_pin_outlined,
                        variant: VyroButtonVariant.secondary,
                        height: 38,
                        onPressed: onGoOffline,
                      ),
                    VyroButton(
                      label: 'Reconocer canción',
                      icon: Icons.graphic_eq_rounded,
                      variant: VyroButtonVariant.secondary,
                      height: 38,
                      onPressed: onListenMusic,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          Text(
            'Explorar rápido',
            style: VyroTypography.label.copyWith(color: tokens.textPrimary),
          ),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: YtMusicService.quickCategories.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 2.8,
            ),
            itemBuilder: (_, index) {
              final cat = YtMusicService.quickCategories[index];
              return InkWell(
                onTap: () => onCategoryTap(cat),
                borderRadius: VyroDimensions.radiusMedium,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: BoxDecoration(
                    color: tokens.surface,
                    borderRadius: VyroDimensions.radiusMedium,
                    border: Border.all(color: tokens.border),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.play_circle_outline_rounded,
                        color: tokens.primary,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          cat.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: VyroTypography.bodySmall.copyWith(
                            color: tokens.textPrimary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _EmptyCollectionView extends StatelessWidget {
  final _MusicSubTab subTab;
  final VyroThemeTokens tokens;
  final VoidCallback onExploreYtMusic;
  final VoidCallback onGoToDownloads;
  final VoidCallback onRefresh;

  const _EmptyCollectionView({
    required this.subTab,
    required this.tokens,
    required this.onExploreYtMusic,
    required this.onGoToDownloads,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final String message = switch (subTab) {
      _MusicSubTab.favorites => 'Aún no has marcado canciones como favoritas',
      _MusicSubTab.recents => 'Aún no has reproducido canciones recientemente',
      _MusicSubTab.offline =>
        'No hay música descargada ni en caché offline todavía',
      _MusicSubTab.explore => 'No hay resultados',
    };

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              subTab == _MusicSubTab.favorites
                  ? Icons.favorite_border_rounded
                  : Icons.library_music_outlined,
              size: 42,
              color: tokens.textSecondary,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: VyroTypography.bodyMedium.copyWith(
                color: tokens.textSecondary,
              ),
            ),
            if (subTab == _MusicSubTab.offline) ...[
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  VyroButton(
                    label: 'Explorar YT Music',
                    icon: Icons.explore_rounded,
                    height: 40,
                    onPressed: onExploreYtMusic,
                  ),
                  VyroButton(
                    label: 'Buscar archivos',
                    icon: Icons.refresh_rounded,
                    variant: VyroButtonVariant.secondary,
                    height: 40,
                    onPressed: onRefresh,
                  ),
                ],
              ),
            ],
          ],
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
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active ? tokens.primary : tokens.surface,
          borderRadius: VyroDimensions.radiusFull,
          border: Border.all(
            color: active ? tokens.primary : tokens.border,
          ),
        ),
        child: Text(
          label,
          style: VyroTypography.bodySmall.copyWith(
            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            color: active ? tokens.onPrimary : tokens.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _VyroTrackRow extends StatelessWidget {
  final VyroAudioTrack track;
  final bool isActive;
  final bool isPlaying;
  final bool isFavorite;
  final VyroThemeTokens tokens;
  final VoidCallback onTap;
  final VoidCallback onFavoriteToggle;
  final VoidCallback? onDownloadTap;
  final VoidCallback? onLongPress;

  const _VyroTrackRow({
    super.key,
    required this.track,
    required this.isActive,
    required this.isPlaying,
    required this.isFavorite,
    required this.tokens,
    required this.onTap,
    required this.onFavoriteToggle,
    this.onDownloadTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    Widget? thumb;
    if (track.artworkPath != null && track.artworkPath!.isNotEmpty) {
      thumb = Image.file(
        File(track.artworkPath!),
        fit: BoxFit.cover,
        cacheWidth: 96,
        cacheHeight: 96,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => Icon(
          isPlaying ? Icons.graphic_eq_rounded : Icons.music_note_rounded,
          color: isActive ? tokens.primary : tokens.textSecondary,
          size: 20,
        ),
      );
    } else if (track.thumbnailUrl != null && track.thumbnailUrl!.isNotEmpty) {
      thumb = Image.network(
        track.thumbnailUrl!,
        fit: BoxFit.cover,
        cacheWidth: 96,
        cacheHeight: 96,
        errorBuilder: (_, _, _) => Icon(
          isPlaying ? Icons.graphic_eq_rounded : Icons.music_note_rounded,
          color: isActive ? tokens.primary : tokens.textSecondary,
          size: 20,
        ),
      );
    }

    final durationText = track.durationMs > 0
        ? ' · ${Formatters.formatDuration(track.duration)}'
        : '';

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: VyroDimensions.radiusMedium,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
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
                mainAxisAlignment: MainAxisAlignment.center,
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
                      if (track.isCachedOffline) ...[
                        Icon(
                          Icons.offline_pin_rounded,
                          size: 12,
                          color: tokens.primary,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          '${track.displayArtist}$durationText',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: VyroTypography.bodySmall.copyWith(
                            color: tokens.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (onDownloadTap != null)
              IconButton(
                onPressed: onDownloadTap,
                tooltip: 'Descargar permanente',
                visualDensity: VisualDensity.compact,
                icon: Icon(
                  Icons.download_rounded,
                  size: 20,
                  color: tokens.textSecondary,
                ),
              ),
            IconButton(
              onPressed: onFavoriteToggle,
              tooltip:
                  isFavorite ? 'Quitar de favoritos' : 'Añadir a favoritos',
              visualDensity: VisualDensity.compact,
              icon: Icon(
                isFavorite
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                size: 19,
                color: isFavorite ? tokens.primary : tokens.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
