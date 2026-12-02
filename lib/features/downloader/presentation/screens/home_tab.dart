import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../../core/services/permission_service.dart';
import '../../../../core/services/settings_service.dart';
import '../../../../core/services/share_intent_service.dart';
import '../../../../core/theme/vyro_colors.dart';
import '../../../../core/theme/vyro_dimensions.dart';
import '../../../../core/theme/vyro_typography.dart';
import '../../../../shared/widgets/vyro_button.dart';
import '../../../../shared/widgets/vyro_card.dart';
import '../../../../shared/widgets/vyro_format_selector.dart';
import '../../../music_recognition/data/models/recognized_track.dart';
import '../../../music_recognition/presentation/bloc/music_recognition_cubit.dart';
import '../../../music_recognition/presentation/widgets/music_recognition_sheet.dart';
import '../../data/datasources/youtube_extractor.dart';
import '../../data/models/download_task.dart';
import '../../data/models/media_metadata.dart';
import '../bloc/download_bloc.dart';
import '../bloc/download_event.dart';
import '../bloc/download_state.dart';
import '../widgets/media_preview_card.dart';

class HomeTab extends StatefulWidget {
  final VoidCallback onNavigateToQueue;
  final VoidCallback? onOpenSettings;

  const HomeTab({
    super.key,
    required this.onNavigateToQueue,
    this.onOpenSettings,
  });

  @override
  State<HomeTab> createState() => HomeTabState();
}

class HomeTabState extends State<HomeTab> {
  final TextEditingController _urlController = TextEditingController();

  MediaType _selectedMediaType = MediaType.audio;
  VideoQuality _selectedQuality = VideoQuality.p1080;
  VideoFormatPreference _selectedVideoFormat = VideoFormatPreference.auto;
  AudioFileFormat _selectedAudioFormat = AudioFileFormat.mp3;
  VideoStreamOption? _selectedVideoOption;
  AudioStreamOption? _selectedAudioOption;

  String? _localError;
  RecognizedTrack? _lastRecognizedTrack;

  @override
  void initState() {
    super.initState();
    _loadDefaultPreferences();
  }

  void _loadDefaultPreferences() {
    final settings = SettingsService.instance;
    if (!settings.isInitialized) return;
    _selectedMediaType = settings.getDefaultMediaType();
    _selectedQuality = settings.getDefaultQuality();
    _selectedVideoFormat = settings.getDefaultVideoFormat();
    _selectedAudioFormat = settings.getAudioFormat();
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  void handleIncomingUrl(String rawUrl) => handleExternalUrl(rawUrl);

  void handleExternalUrl(String rawUrl) {
    final normalized = _normalizeSupportedUrl(rawUrl);
    if (normalized == null) return;
    setState(() {
      _urlController.text = normalized;
      _localError = null;
      _lastRecognizedTrack = null;
      _selectedVideoOption = null;
      _selectedAudioOption = null;
    });
    context.read<DownloadBloc>().add(FetchMetadataEvent(normalized));
  }

  Future<void> pasteAndAnalyzeFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final clipText = data?.text;
    if (clipText == null || clipText.trim().isEmpty) {
      setState(() => _localError = 'El portapapeles está vacío.');
      return;
    }

    final normalized = _normalizeSupportedUrl(clipText);
    if (normalized == null) {
      setState(() {
        _urlController.text = clipText.trim();
        _localError = 'No se encontró un enlace válido en el portapapeles.';
      });
      return;
    }

    setState(() {
      _urlController.text = normalized;
      _localError = null;
      _lastRecognizedTrack = null;
      _selectedVideoOption = null;
      _selectedAudioOption = null;
    });
    if (mounted) {
      context.read<DownloadBloc>().add(FetchMetadataEvent(normalized));
    }
  }

  Future<void> openMusicRecognition() async {
    final cubit = context.read<MusicRecognitionCubit>();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BlocProvider.value(
        value: cubit,
        child: MusicRecognitionSheet(
          onUseTrackUrl: _applyRecognizedTrack,
          onQuickDownloadTrack: _quickDownloadRecognizedTrack,
          onOpenSettings: widget.onOpenSettings,
        ),
      ),
    );
  }

  void _applyRecognizedTrack(RecognizedTrack track) {
    final targetUrl = track.youtubeUrl?.trim();
    if (targetUrl == null || targetUrl.isEmpty) return;

    setState(() {
      _urlController.text = targetUrl;
      _selectedMediaType = MediaType.audio;
      _localError = null;
      _lastRecognizedTrack = track;
      _selectedVideoOption = null;
      _selectedAudioOption = null;
    });
    context.read<DownloadBloc>().add(FetchMetadataEvent(targetUrl));
  }

  Future<void> _quickDownloadRecognizedTrack(RecognizedTrack track) async {
    final targetUrl = track.youtubeUrl?.trim();
    if (targetUrl == null || targetUrl.isEmpty) return;

    final storageOk = await PermissionService.instance.requestStoragePermission();
    if (!storageOk && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Concede permiso de almacenamiento para guardar archivos en tu dispositivo.',
          ),
        ),
      );
      return;
    }
    if (!mounted) return;

    final settings = SettingsService.instance;
    final audioFmt = settings.getAudioFormat();
    final safeArtist = track.artist.trim();
    final fallbackTitle = safeArtist.isNotEmpty
        ? '$safeArtist - ${track.title}'
        : track.title;

    final quickMeta = MediaMetadata(
      url: targetUrl,
      title: fallbackTitle,
      author: safeArtist.isNotEmpty ? safeArtist : 'VYRO Music',
      thumbnailUrl: track.coverArtUrl,
      platform: 'YouTube',
      analysisStage: AnalysisStage.basicInfo,
    );

    setState(() {
      _urlController.text = targetUrl;
      _selectedMediaType = MediaType.audio;
      _localError = null;
      _lastRecognizedTrack = track;
    });

    context.read<DownloadBloc>().add(
          EnqueueDownloadEvent(
            url: targetUrl,
            mediaType: MediaType.audio,
            quality: _selectedQuality,
            metadata: quickMeta,
            fileExtension: audioFmt.extensionName,
            specSummary: '${audioFmt.shortLabel} · Alta calidad',
          ),
        );

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Descargando "${track.title}" (${audioFmt.shortLabel})...'),
        action: SnackBarAction(
          label: 'Ver descargas',
          onPressed: widget.onNavigateToQueue,
        ),
      ),
    );
  }

  String? _normalizeSupportedUrl(String input) {
    final fromShare = ShareIntentService.extractUrlFromText(input);
    if (fromShare != null && fromShare.isNotEmpty) return fromShare;
    final trimmed = input.trim();
    if (trimmed.isEmpty) return null;
    if (YoutubeExtractor.isYoutubeUrl(trimmed)) return trimmed;
    final uri = Uri.tryParse(trimmed);
    if (uri != null &&
        uri.hasScheme &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty) {
      return trimmed;
    }
    return null;
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null && data!.text!.trim().isNotEmpty) {
      final raw = data.text!.trim();
      final extracted = ShareIntentService.extractUrlFromText(raw) ?? raw;
      setState(() {
        _urlController.text = extracted;
        _localError = null;
      });
      _analyzeUrl();
    }
  }

  void _analyzeUrl() {
    final raw = _urlController.text.trim();
    if (raw.isEmpty) {
      setState(() => _localError = 'Pega un enlace válido para continuar.');
      return;
    }

    final url = _normalizeSupportedUrl(raw);
    if (url == null) {
      setState(
        () => _localError =
            'El enlace no parece válido. Acepta URLs http/https o de YouTube.',
      );
      return;
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _urlController.text = url;
      _localError = null;
      _selectedVideoOption = null;
      _selectedAudioOption = null;
    });
    context.read<DownloadBloc>().add(FetchMetadataEvent(url));
  }

  VideoStreamOption? _resolveVideoOption(MediaMetadata? meta) {
    if (meta == null || meta.videoOptions.isEmpty) return null;
    if (_selectedVideoOption != null &&
        meta.videoOptions.any((o) => o.id == _selectedVideoOption!.id)) {
      return _selectedVideoOption;
    }
    return meta.bestVideoOptionFor(_selectedQuality, _selectedVideoFormat);
  }

  AudioStreamOption? _resolveAudioOption(MediaMetadata? meta) {
    if (meta == null || meta.audioOptions.isEmpty) return null;
    if (_selectedAudioOption != null &&
        _selectedAudioOption!.format == _selectedAudioFormat &&
        meta.audioOptions.any((o) => o.id == _selectedAudioOption!.id)) {
      return _selectedAudioOption;
    }
    return meta.bestAudioOptionFor(_selectedAudioFormat);
  }

  Future<void> _addToQueue(MediaMetadata? meta) async {
    final url = meta?.url ?? _urlController.text.trim();
    if (url.isEmpty) {
      _analyzeUrl();
      return;
    }

    final storageOk = await PermissionService.instance.requestStoragePermission();
    if (!storageOk && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Concede permiso de almacenamiento para guardar archivos en tu dispositivo.',
          ),
        ),
      );
      return;
    }
    if (!mounted) return;

    final chosenAudio = _resolveAudioOption(meta);
    final chosenVideo = _resolveVideoOption(meta);
    final isAudio = _selectedMediaType == MediaType.audio;

    final fileExt = isAudio
        ? (chosenAudio?.extension ?? _selectedAudioFormat.extensionName)
        : (chosenVideo?.container ?? 'mp4');
    final specSummary = isAudio
        ? (chosenAudio?.specSummary ?? '${_selectedAudioFormat.shortLabel} · Alta')
        : (chosenVideo?.specSummary ?? '${_selectedQuality.label} · MP4');

    context.read<DownloadBloc>().add(
          EnqueueDownloadEvent(
            url: url,
            mediaType: _selectedMediaType,
            quality: chosenVideo?.quality ?? _selectedQuality,
            metadata: meta,
            fileExtension: fileExt,
            videoItag: isAudio ? null : chosenVideo?.videoItag,
            audioItag: isAudio ? chosenAudio?.itag : chosenVideo?.audioItag,
            audioLanguage: chosenAudio?.trackLanguage,
            specSummary: specSummary,
            estimatedTotalBytes: isAudio
                ? (chosenAudio?.sizeBytes ?? meta?.audioSizeBytes)
                : (chosenVideo?.totalSizeBytes ?? meta?.videoSizeBytes),
          ),
        );

    final label = isAudio
        ? _selectedAudioFormat.shortLabel
        : (chosenVideo?.resolutionTag ?? _selectedQuality.shortLabel);

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Añadido a descargas ($label)'),
        action: SnackBarAction(
          label: 'Ver descargas',
          onPressed: widget.onNavigateToQueue,
        ),
      ),
    );

    setState(() {
      _urlController.clear();
      _localError = null;
      _selectedVideoOption = null;
      _selectedAudioOption = null;
      _lastRecognizedTrack = null;
    });
  }

  void _cycleQuickFormat() {
    setState(() {
      _selectedMediaType = _selectedMediaType == MediaType.audio
          ? MediaType.video
          : MediaType.audio;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = VyroThemeTokens.of(context);
    final quickFormatLabel = _selectedMediaType == MediaType.audio
        ? _selectedAudioFormat.shortLabel
        : _selectedVideoFormat.shortLabel;

    return BlocBuilder<DownloadBloc, DownloadState>(
      builder: (context, state) {
        final meta = state.previewMetadata;
        final isAnalyzing = state.isLoadingMetadata;
        final errorText = _localError ?? state.metadataError;
        final activeAudioOpt = _resolveAudioOption(meta);
        final activeVideoOpt = _resolveVideoOption(meta);
        final qualities = (meta != null && meta.availableQualities.isNotEmpty)
            ? meta.availableQualities
            : const [
                VideoQuality.best,
                VideoQuality.p1080,
                VideoQuality.p720,
                VideoQuality.p480,
                VideoQuality.p360,
              ];
        final effectiveQuality = qualities.contains(_selectedQuality)
            ? _selectedQuality
            : qualities.first;

        return SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // ── Card 1: Descargar contenido (VYRO 2nd mockup) ───────────────
              VyroCard(
                padding: const EdgeInsets.all(18),
                borderRadius: VyroDimensions.radiusLarge,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.link_rounded,
                          color: tokens.primary,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Descargar contenido',
                            style: VyroTypography.headingSmall.copyWith(
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: _pasteFromClipboard,
                          style: TextButton.styleFrom(
                            minimumSize: const Size(0, 32),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                          ),
                          child: Text(
                            'Pegar',
                            style: VyroTypography.label.copyWith(
                              color: tokens.primary,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _urlController,
                      style: VyroTypography.bodyMedium.copyWith(
                        color: tokens.textPrimary,
                      ),
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _analyzeUrl(),
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        hintText: 'Pega aquí tu enlace',
                        suffixIcon: _urlController.text.isNotEmpty
                            ? IconButton(
                                onPressed: () {
                                  context
                                      .read<DownloadBloc>()
                                      .add(const ClearMetadataEvent());
                                  setState(() {
                                    _urlController.clear();
                                    _localError = null;
                                    _selectedVideoOption = null;
                                    _selectedAudioOption = null;
                                    _lastRecognizedTrack = null;
                                  });
                                },
                                icon: Icon(
                                  Icons.close_rounded,
                                  size: 18,
                                  color: tokens.textSecondary,
                                ),
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        InkWell(
                          onTap: _cycleQuickFormat,
                          borderRadius: VyroDimensions.radiusMedium,
                          child: Container(
                            height: 48,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            decoration: BoxDecoration(
                              color: tokens.elevated,
                              borderRadius: VyroDimensions.radiusMedium,
                              border: Border.all(color: tokens.border),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _selectedMediaType == MediaType.audio
                                      ? Icons.music_note_rounded
                                      : Icons.videocam_outlined,
                                  size: 16,
                                  color: tokens.primary,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  quickFormatLabel,
                                  style: VyroTypography.label.copyWith(
                                    color: tokens.textPrimary,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 18,
                                  color: tokens.textSecondary,
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: SizedBox(
                            height: 48,
                            child: VyroButton(
                              label: isAnalyzing
                                  ? 'Analizando...'
                                  : (meta != null
                                      ? 'Descargar'
                                      : 'Analizar enlace'),
                              icon: meta != null
                                  ? Icons.download_rounded
                                  : Icons.search_rounded,
                              isLoading: isAnalyzing,
                              onPressed: isAnalyzing
                                  ? null
                                  : (meta != null
                                      ? () => _addToQueue(meta)
                                      : _analyzeUrl),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              if (errorText != null) ...[
                const SizedBox(height: 12),
                VyroCard(
                  borderColor: tokens.error.withValues(alpha: 0.45),
                  backgroundColor: tokens.error.withValues(alpha: 0.08),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        color: tokens.error,
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          errorText,
                          style: VyroTypography.bodySmall.copyWith(
                            color: tokens.error,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              if (_lastRecognizedTrack != null) ...[
                const SizedBox(height: 12),
                VyroCard(
                  borderColor: tokens.primary.withValues(alpha: 0.4),
                  backgroundColor: tokens.primary.withValues(alpha: 0.07),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.graphic_eq_rounded,
                        color: tokens.primary,
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Identificada: ${_lastRecognizedTrack!.artist} — ${_lastRecognizedTrack!.title}',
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
              ],

              // ── Card 2: ¿Qué canción está sonando? ─────────────────────────
              if (meta == null) ...[
                const SizedBox(height: 14),
                VyroCard(
                  padding: const EdgeInsets.all(18),
                  borderRadius: VyroDimensions.radiusLarge,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: tokens.elevated,
                              shape: BoxShape.circle,
                              border: Border.all(color: tokens.border),
                            ),
                            child: Icon(
                              Icons.graphic_eq_rounded,
                              color: tokens.primary,
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '¿Qué canción está sonando?',
                                  style: VyroTypography.headingSmall.copyWith(
                                    fontSize: 16,
                                    color: tokens.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Reconoce música al instante',
                                  style: VyroTypography.bodySmall.copyWith(
                                    color: tokens.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        height: 48,
                        child: VyroButton(
                          label: 'Escuchar ahora',
                          icon: Icons.mic_none_rounded,
                          onPressed: openMusicRecognition,
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              // ── Progressive Media Preview & Format Selector ────────────────
              if (meta != null) ...[
                const SizedBox(height: 16),
                MediaPreviewCard(
                  metadata: meta,
                  onClear: () {
                    context
                        .read<DownloadBloc>()
                        .add(const ClearMetadataEvent());
                    setState(() {
                      _selectedVideoOption = null;
                      _selectedAudioOption = null;
                    });
                  },
                ),
                const SizedBox(height: 16),
                VyroFormatSelector(
                  selectedMediaType: _selectedMediaType,
                  selectedQuality: effectiveQuality,
                  availableQualities: qualities,
                  audioSizeBytes: meta.audioSizeBytes,
                  videoSizeBytes: meta.videoSizeBytes,
                  audioExtensionLabel: _selectedAudioFormat.shortLabel,
                  videoOptions: meta.videoOptions,
                  selectedVideoOption: activeVideoOpt,
                  onVideoOptionChanged: (opt) => setState(() {
                    _selectedVideoOption = opt;
                    _selectedQuality = opt.quality;
                  }),
                  audioOptions: meta.audioOptions,
                  selectedAudioOption: activeAudioOpt,
                  onAudioOptionChanged: (opt) => setState(() {
                    _selectedAudioOption = opt;
                    _selectedAudioFormat = opt.format;
                  }),
                  selectedAudioFormat: _selectedAudioFormat,
                  onAudioFormatChanged: (fmt) => setState(() {
                    _selectedAudioFormat = fmt;
                    _selectedAudioOption = meta.bestAudioOptionFor(fmt);
                  }),
                  isResolvingFormats: !meta.analysisStage.hasStreams,
                  onMediaTypeChanged: (type) =>
                      setState(() => _selectedMediaType = type),
                  onQualityChanged: (q) => setState(() {
                    _selectedQuality = q;
                    _selectedVideoOption =
                        meta.bestVideoOptionFor(q, _selectedVideoFormat);
                  }),
                ),
                const SizedBox(height: 16),
                VyroButton(
                  label: 'Añadir a descargas',
                  icon: Icons.download_rounded,
                  onPressed: () => _addToQueue(meta),
                ),
              ],

              // ── Active Downloads Quick Pill ────────────────────────────────
              if (state.activeTasks.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: VyroCard(
                    onTap: widget.onNavigateToQueue,
                    borderColor: tokens.primary.withValues(alpha: 0.4),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.downloading_rounded,
                          color: tokens.primary,
                          size: 20,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            '${state.activeTasks.length} descarga(s) en curso',
                            style: VyroTypography.label.copyWith(
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.chevron_right_rounded,
                          color: tokens.textSecondary,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
