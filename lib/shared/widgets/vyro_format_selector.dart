import 'package:flutter/material.dart';
import '../../core/services/settings_service.dart';
import '../../core/theme/vyro_colors.dart';
import '../../core/theme/vyro_dimensions.dart';
import '../../core/theme/vyro_typography.dart';
import '../../core/utils/formatters.dart';
import '../../features/downloader/data/models/download_task.dart';
import '../../features/downloader/data/models/media_metadata.dart';

class VyroFormatSelector extends StatelessWidget {
  final MediaType selectedMediaType;
  final VideoQuality selectedQuality;
  final ValueChanged<MediaType> onMediaTypeChanged;
  final ValueChanged<VideoQuality> onQualityChanged;
  final List<VideoQuality> availableQualities;
  final int? audioSizeBytes;
  final int? videoSizeBytes;
  final String audioExtensionLabel;
  final bool compact;

  final List<VideoStreamOption> videoOptions;
  final VideoStreamOption? selectedVideoOption;
  final ValueChanged<VideoStreamOption>? onVideoOptionChanged;
  final List<AudioStreamOption> audioOptions;
  final AudioStreamOption? selectedAudioOption;
  final ValueChanged<AudioStreamOption>? onAudioOptionChanged;
  final AudioFileFormat? selectedAudioFormat;
  final ValueChanged<AudioFileFormat>? onAudioFormatChanged;
  final bool isResolvingFormats;

  const VyroFormatSelector({
    super.key,
    required this.selectedMediaType,
    required this.selectedQuality,
    required this.onMediaTypeChanged,
    required this.onQualityChanged,
    this.availableQualities = const [
      VideoQuality.best,
      VideoQuality.p1080,
      VideoQuality.p720,
      VideoQuality.p480,
      VideoQuality.p360,
    ],
    this.audioSizeBytes,
    this.videoSizeBytes,
    this.audioExtensionLabel = 'MP3',
    this.compact = false,
    this.videoOptions = const [],
    this.selectedVideoOption,
    this.onVideoOptionChanged,
    this.audioOptions = const [],
    this.selectedAudioOption,
    this.onAudioOptionChanged,
    this.selectedAudioFormat,
    this.onAudioFormatChanged,
    this.isResolvingFormats = false,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = VyroThemeTokens.of(context);
    final effectiveQuality = availableQualities.contains(selectedQuality)
        ? selectedQuality
        : availableQualities.first;

    final activeAudioExt = selectedAudioOption?.extension.toUpperCase() ??
        selectedAudioFormat?.shortLabel ??
        audioExtensionLabel;

    final audioSubtitle = selectedAudioOption != null
        ? '$activeAudioExt · ${selectedAudioOption!.bitrateKbps} kbps · ${Formatters.formatBytes(selectedAudioOption!.sizeBytes)}'
        : (audioSizeBytes != null
            ? '$activeAudioExt · ${Formatters.formatBytes(audioSizeBytes!)}'
            : '$activeAudioExt · Alta calidad');

    final videoSubtitle = selectedVideoOption != null
        ? '${selectedVideoOption!.container.toUpperCase()} · ${selectedVideoOption!.videoCodec} · ${Formatters.formatBytes(selectedVideoOption!.totalSizeBytes)}'
        : (videoSizeBytes != null
            ? 'MP4 · ${Formatters.formatBytes(videoSizeBytes!)}'
            : 'MP4 · ${effectiveQuality.shortLabel}');

    final matchingVideoOpts = _matchingVideoOptions(effectiveQuality);
    final activeAudioFormat =
        selectedAudioFormat ?? SettingsService.instance.getAudioFormat();
    final matchingAudioOpts =
        audioOptions.where((o) => o.format == activeAudioFormat).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              'FORMATO',
              style: VyroTypography.bodySmall.copyWith(
                color: tokens.textSecondary,
                fontWeight: FontWeight.w600,
                letterSpacing: 0.9,
              ),
            ),
            if (isResolvingFormats) ...[
              const SizedBox(width: VyroDimensions.space2),
              SizedBox(
                width: 10,
                height: 10,
                child: CircularProgressIndicator(
                  strokeWidth: 1.5,
                  color: tokens.primary,
                ),
              ),
              const SizedBox(width: 5),
              Text(
                'Resolviendo...',
                style: VyroTypography.bodySmall.copyWith(
                  color: tokens.primary,
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: VyroDimensions.space2),
        Row(
          children: [
            Expanded(
              child: _FormatTile(
                title: 'Solo Audio',
                subtitle: audioSubtitle,
                icon: Icons.music_note_outlined,
                isSelected: selectedMediaType == MediaType.audio,
                compact: compact,
                onTap: () => onMediaTypeChanged(MediaType.audio),
              ),
            ),
            const SizedBox(width: VyroDimensions.space3),
            Expanded(
              child: _FormatTile(
                title: 'Video',
                subtitle: videoSubtitle,
                icon: Icons.videocam_outlined,
                isSelected: selectedMediaType == MediaType.video,
                compact: compact,
                onTap: () => onMediaTypeChanged(MediaType.video),
              ),
            ),
          ],
        ),

        if (selectedMediaType == MediaType.audio) ...[
          if (onAudioFormatChanged != null) ...[
            const SizedBox(height: VyroDimensions.space3),
            Text(
              'Formato de audio',
              style: VyroTypography.label.copyWith(color: tokens.textSecondary),
            ),
            const SizedBox(height: VyroDimensions.space2),
            Row(
              children: AudioFileFormat.values.map((fmt) {
                final selected = fmt == activeAudioFormat;
                final isLast = fmt == AudioFileFormat.values.last;
                return Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(right: isLast ? 0 : 8),
                    child: _FormatPillChip(
                      title: fmt.shortLabel,
                      subtitle: switch (fmt) {
                        AudioFileFormat.mp3 => 'Universal',
                        AudioFileFormat.m4a => 'AAC nativo',
                        AudioFileFormat.webm => 'Opus WebM',
                      },
                      selected: selected,
                      tokens: tokens,
                      onTap: () => onAudioFormatChanged!(fmt),
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
          if (matchingAudioOpts.isNotEmpty && onAudioOptionChanged != null) ...[
            const SizedBox(height: VyroDimensions.space2),
            Text(
              'Calidad y bitrate',
              style: VyroTypography.label.copyWith(color: tokens.textSecondary),
            ),
            const SizedBox(height: VyroDimensions.space1 + 2),
            if (compact)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: matchingAudioOpts.map((opt) {
                    final isSelected = selectedAudioOption?.id == opt.id ||
                        (selectedAudioOption == null &&
                            opt == matchingAudioOpts.first);
                    final langPart = (opt.trackLanguage != null &&
                            opt.trackLanguage!.isNotEmpty)
                        ? ' · ${opt.trackLanguage}'
                        : '';
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _CompactOptionChip(
                        title: '${opt.qualityTier} · ${opt.bitrateKbps}k$langPart',
                        subtitle:
                            '${opt.codecLabel} · ${Formatters.formatBytes(opt.sizeBytes)}',
                        selected: isSelected,
                        tokens: tokens,
                        onTap: () => onAudioOptionChanged!(opt),
                      ),
                    );
                  }).toList(),
                ),
              )
            else
              ...matchingAudioOpts.map((opt) {
                final isSelected = selectedAudioOption?.id == opt.id ||
                    (selectedAudioOption == null &&
                        opt == matchingAudioOpts.first);
                final langPart = (opt.trackLanguage != null &&
                        opt.trackLanguage!.isNotEmpty)
                    ? ' · ${opt.trackLanguage}'
                    : '';
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _DetailedStreamRow(
                    title:
                        '${opt.qualityTier} · ${opt.bitrateKbps} kbps$langPart',
                    subtitle: '${opt.codecLabel} · ${opt.note}',
                    badge: opt.extension.toUpperCase(),
                    sizeBytes: opt.sizeBytes,
                    selected: isSelected,
                    tokens: tokens,
                    compact: compact,
                    onTap: () => onAudioOptionChanged!(opt),
                  ),
                );
              }),
          ],
        ],

        if (selectedMediaType == MediaType.video) ...[
          const SizedBox(height: VyroDimensions.space3),
          Text(
            'Resolución de video',
            style: VyroTypography.label.copyWith(color: tokens.textSecondary),
          ),
          const SizedBox(height: VyroDimensions.space2),
          if (compact)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: availableQualities.map((quality) {
                  final selected = quality == effectiveQuality;
                  final hasHighFps = quality != VideoQuality.best &&
                      videoOptions.any(
                          (o) => o.quality == quality && o.fps >= 48);
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: _QualityChip(
                      quality: quality,
                      selected: selected,
                      hasHighFps: hasHighFps,
                      tokens: tokens,
                      onTap: () => onQualityChanged(quality),
                    ),
                  );
                }).toList(),
              ),
            )
          else
            Wrap(
              spacing: VyroDimensions.space2,
              runSpacing: VyroDimensions.space2,
              children: availableQualities.map((quality) {
                final selected = quality == effectiveQuality;
                final hasHighFps = quality != VideoQuality.best &&
                    videoOptions
                        .any((o) => o.quality == quality && o.fps >= 48);
                return _QualityChip(
                  quality: quality,
                  selected: selected,
                  hasHighFps: hasHighFps,
                  tokens: tokens,
                  onTap: () => onQualityChanged(quality),
                );
              }).toList(),
            ),

          if (matchingVideoOpts.isNotEmpty && onVideoOptionChanged != null) ...[
            const SizedBox(height: VyroDimensions.space2),
            Text(
              'Formato y códec',
              style: VyroTypography.label.copyWith(color: tokens.textSecondary),
            ),
            const SizedBox(height: VyroDimensions.space1 + 2),
            if (compact)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: matchingVideoOpts.map((opt) {
                    final isSelected = selectedVideoOption?.id == opt.id ||
                        (selectedVideoOption == null &&
                            opt == matchingVideoOpts.first);
                    final fpsTag = opt.isMuxed ? 'Directo' : '${opt.fps}fps';
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _CompactOptionChip(
                        title:
                            '${opt.container.toUpperCase()} · ${opt.videoCodec} + ${opt.audioCodec}',
                        subtitle:
                            '$fpsTag · ${Formatters.formatBytes(opt.totalSizeBytes)}',
                        selected: isSelected,
                        tokens: tokens,
                        onTap: () => onVideoOptionChanged!(opt),
                      ),
                    );
                  }).toList(),
                ),
              )
            else
              ...matchingVideoOpts.map((opt) {
                final isSelected = selectedVideoOption?.id == opt.id ||
                    (selectedVideoOption == null &&
                        opt == matchingVideoOpts.first);
                final fpsLabel = '${opt.fps}fps';
                final extraTag = opt.isHdr
                    ? '$fpsLabel · HDR'
                    : (opt.isMuxed ? '1 paso · directo' : fpsLabel);
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: _DetailedStreamRow(
                    title:
                        '${opt.container.toUpperCase()} · ${opt.videoCodec} + ${opt.audioCodec}',
                    subtitle: '$extraTag · ${opt.compatibilityNote}',
                    badge: opt.isMuxed ? 'RÁPIDO' : '${opt.height}p',
                    sizeBytes: opt.totalSizeBytes,
                    selected: isSelected,
                    tokens: tokens,
                    compact: compact,
                    onTap: () => onVideoOptionChanged!(opt),
                  ),
                );
              }),
          ],
        ],
      ],
    );
  }

  List<VideoStreamOption> _matchingVideoOptions(VideoQuality quality) {
    if (videoOptions.isEmpty) return const [];
    if (quality == VideoQuality.best) {
      final topH = videoOptions.first.height;
      return videoOptions.where((o) => o.height == topH).toList();
    }
    final exact = videoOptions.where((o) => o.quality == quality).toList();
    if (exact.isNotEmpty) return exact;
    final targetH = quality.heightPixels;
    if (targetH != null) {
      final lower = videoOptions.where((o) => o.height <= targetH).toList();
      if (lower.isNotEmpty) {
        final h = lower.first.height;
        return lower.where((o) => o.height == h).toList();
      }
    }
    final topH = videoOptions.first.height;
    return videoOptions.where((o) => o.height == topH).toList();
  }
}

class _FormatTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final bool isSelected;
  final bool compact;
  final VoidCallback onTap;

  const _FormatTile({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.isSelected,
    required this.compact,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final tokens = VyroThemeTokens.of(context);
    final bg = isSelected
        ? tokens.primary.withValues(alpha: tokens.isDark ? 0.11 : 0.08)
        : tokens.elevated;
    final border = isSelected ? tokens.primary : tokens.border;

    return Material(
      color: bg,
      shape: RoundedRectangleBorder(
        borderRadius: VyroDimensions.radiusMedium,
        side: BorderSide(color: border, width: isSelected ? 1.5 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: VyroDimensions.radiusMedium,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: VyroDimensions.space3,
            vertical: compact ? VyroDimensions.space3 : 14,
          ),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: isSelected
                      ? tokens.primary.withValues(alpha: 0.18)
                      : tokens.surface,
                  borderRadius: VyroDimensions.radiusSmall,
                ),
                child: Icon(
                  icon,
                  color: isSelected ? tokens.primary : tokens.textSecondary,
                  size: 19,
                ),
              ),
              const SizedBox(width: VyroDimensions.space3),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: VyroTypography.label.copyWith(
                        color: tokens.textPrimary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: VyroTypography.metricSmall.copyWith(
                        color:
                            isSelected ? tokens.primary : tokens.textSecondary,
                        fontSize: 10.5,
                      ),
                    ),
                  ],
                ),
              ),
              if (isSelected)
                Icon(
                  Icons.check_circle_rounded,
                  size: 18,
                  color: tokens.primary,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FormatPillChip extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool selected;
  final VyroThemeTokens tokens;
  final VoidCallback onTap;

  const _FormatPillChip({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? tokens.primary.withValues(alpha: tokens.isDark ? 0.15 : 0.1)
          : tokens.elevated,
      shape: RoundedRectangleBorder(
        borderRadius: VyroDimensions.radiusSmall,
        side: BorderSide(
          color: selected ? tokens.primary : tokens.border,
          width: selected ? 1.4 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: VyroDimensions.radiusSmall,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: VyroTypography.metricSmall.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: selected ? tokens.primary : tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: VyroTypography.bodySmall.copyWith(
                  fontSize: 9.5,
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailedStreamRow extends StatelessWidget {
  final String title;
  final String subtitle;
  final String badge;
  final int sizeBytes;
  final bool selected;
  final VyroThemeTokens tokens;
  final bool compact;
  final VoidCallback onTap;

  const _DetailedStreamRow({
    required this.title,
    required this.subtitle,
    required this.badge,
    required this.sizeBytes,
    required this.selected,
    required this.tokens,
    required this.compact,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? tokens.primary.withValues(alpha: tokens.isDark ? 0.12 : 0.08)
          : tokens.elevated,
      shape: RoundedRectangleBorder(
        borderRadius: VyroDimensions.radiusSmall,
        side: BorderSide(
          color: selected ? tokens.primary : tokens.border,
          width: selected ? 1.3 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: VyroDimensions.radiusSmall,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: VyroDimensions.space3,
            vertical: compact ? 8 : 10,
          ),
          child: Row(
            children: [
              Container(
                width: 18,
                height: 18,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? tokens.primary : tokens.disabled,
                    width: selected ? 5 : 1.5,
                  ),
                ),
              ),
              const SizedBox(width: VyroDimensions.space3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: VyroTypography.label.copyWith(
                              fontSize: compact ? 12.5 : 13,
                              color: tokens.textPrimary,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: tokens.primary.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            badge,
                            style: VyroTypography.metricSmall.copyWith(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: tokens.primary,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: VyroTypography.bodySmall.copyWith(
                        fontSize: 11,
                        color: tokens.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: VyroDimensions.space2),
              Text(
                sizeBytes > 0 ? Formatters.formatBytes(sizeBytes) : '...',
                style: VyroTypography.metricSmall.copyWith(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: selected ? tokens.primary : tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QualityChip extends StatelessWidget {
  final VideoQuality quality;
  final bool selected;
  final bool hasHighFps;
  final VyroThemeTokens tokens;
  final VoidCallback onTap;

  const _QualityChip({
    required this.quality,
    required this.selected,
    required this.hasHighFps,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? tokens.primary.withValues(alpha: tokens.isDark ? 0.16 : 0.12)
          : tokens.elevated,
      shape: RoundedRectangleBorder(
        borderRadius: VyroDimensions.radiusSmall,
        side: BorderSide(
          color: selected ? tokens.primary : tokens.border,
          width: selected ? 1.4 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: VyroDimensions.radiusSmall,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: VyroDimensions.space3,
            vertical: VyroDimensions.space2,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                quality.shortLabel,
                style: VyroTypography.metricSmall.copyWith(
                  color: selected ? tokens.primary : tokens.textPrimary,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
              if (hasHighFps) ...[
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 1,
                  ),
                  decoration: BoxDecoration(
                    color: tokens.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    '60',
                    style: VyroTypography.metricSmall.copyWith(
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                      color: tokens.primary,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactOptionChip extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool selected;
  final VyroThemeTokens tokens;
  final VoidCallback onTap;

  const _CompactOptionChip({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.tokens,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? tokens.primary.withValues(alpha: tokens.isDark ? 0.16 : 0.12)
          : tokens.elevated,
      shape: RoundedRectangleBorder(
        borderRadius: VyroDimensions.radiusSmall,
        side: BorderSide(
          color: selected ? tokens.primary : tokens.border,
          width: selected ? 1.3 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        borderRadius: VyroDimensions.radiusSmall,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: VyroTypography.label.copyWith(
                  fontSize: 11.5,
                  color: selected ? tokens.primary : tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 1),
              Text(
                subtitle,
                style: VyroTypography.metricSmall.copyWith(
                  fontSize: 10,
                  color: tokens.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
