import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:http/http.dart' as http;
import 'package:youtube_explode_dart/youtube_explode_dart.dart' hide VideoQuality;
import '../../../../core/services/native_platform_service.dart';
import '../../../../core/services/settings_service.dart';
import '../models/download_task.dart';
import '../models/media_metadata.dart';
import '../models/playlist_preview.dart';

/// Mobile browser User-Agent used solely for oEmbed / public web endpoints.
const String kMobileUserAgent =
    'Mozilla/5.0 (Linux; Android 14; Pixel 8 Pro Build/UQ1A.240105.004) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

const String _kVisionOsUa =
    'com.google.visionos.youtube/1.04(RealityDevice17,1; U; CPU visionOS 26_6_0 like Mac OS X; en)';
const String _kYoutubeAndroidUa =
    'com.google.android.youtube/20.10.38 (Linux; U; Android 11) gzip';
const String _kYoutubeIosUa =
    'com.google.ios.youtube/21.02.3 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)';

/// Primary Innertube player client (visionOS over GAPIS) returning direct
/// un-gated adaptive audio/video URLs up to 4K without PO-Token 25% cutoffs.
const YoutubeApiClient kYoutubeVisionOsClient = YoutubeApiClient(
  {
    'context': {
      'client': {
        'clientName': 'VISIONOS',
        'clientVersion': '1.04',
        'clientScreen': 'WATCH',
        'platform': 'MOBILE',
        'deviceMake': 'Apple',
        'deviceModel': 'RealityDevice17,1',
        'osName': 'visionOS',
        'osVersion': '26.6.0.23O770',
        'hl': 'en',
        'gl': 'US',
        'utcOffsetMinutes': 0,
      },
    },
    'contentCheckOk': true,
    'racyCheckOk': true,
  },
  'https://youtubei.googleapis.com/youtubei/v1/player?prettyPrint=false',
  headers: {
    'X-Goog-Api-Format-Version': '2',
  },
);

String _randomIdChars(int length) {
  const alphabet =
      'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_';
  final rng = Random.secure();
  return List.generate(length, (_) => alphabet[rng.nextInt(alphabet.length)])
      .join();
}

/// HTTP client for general/oEmbed requests.
class MobileHttpClient extends http.BaseClient {
  final http.Client _inner;

  MobileHttpClient([http.Client? inner]) : _inner = inner ?? http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers['user-agent'] = kMobileUserAgent;
    request.headers['accept-language'] = 'es-419,es;q=0.9,en-US;q=0.8,en;q=0.7';
    return _inner.send(request);
  }

  @override
  void close() {
    _inner.close();
    super.close();
  }
}

/// YoutubeHttpClient tailored for `youtube_explode_dart`:
/// 1. Preserves each Innertube client's native User-Agent instead of injecting
///    conflicting Chrome `sec-ch-ua` headers onto Android/iOS/googlevideo URLs.
/// 2. Overrides `getStream` with safe 4 MB chunked Range transfers (`c=ANDROID`
///    and `c=ANDROID_VR`), per-request timeouts, and a strictly bounded 403
///    manifest refresh (fixing infinite hang loops at ~10 MB / 26%).
class AuraYoutubeHttpClient extends YoutubeHttpClient {
  final http.Client _rawClient;
  bool _isClosed = false;
  String? _visionOsVisitorData;
  final Map<String, String> _cpnByVideoId = {};

  AuraYoutubeHttpClient([super.client]) : _rawClient = client ?? http.Client();

  @override
  Map<String, String> get headers => const {
        'accept-language': 'en-US,en;q=0.9',
      };

  Future<String?> _ensureVisionOsVisitorData() async {
    if (_visionOsVisitorData != null) return _visionOsVisitorData;
    try {
      final res = await _rawClient
          .post(
            Uri.parse(
              'https://www.youtube.com/youtubei/v1/visitor_id?prettyPrint=false',
            ),
            headers: const {
              'Content-Type': 'application/json',
              'User-Agent': _kVisionOsUa,
              'X-Goog-Api-Format-Version': '2',
            },
            body: jsonEncode({
              'context': kYoutubeVisionOsClient.payload['context'],
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map<String, dynamic>) {
          final vd = decoded['responseContext']?['visitorData'] as String?;
          if (vd != null && vd.isNotEmpty) {
            _visionOsVisitorData = vd;
          }
        }
      }
    } catch (_) {}
    return _visionOsVisitorData;
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (_isClosed || closed) throw HttpClientClosedException();

    final uri = request.url;

    // Shape VISIONOS player requests to match GAPIS requirements (t, id, cpn, visitorData).
    if (uri.host == 'youtubei.googleapis.com' &&
        uri.path.contains('/youtubei/v1/player') &&
        request is http.Request) {
      try {
        final bodyMap = jsonDecode(request.body) as Map<String, dynamic>;
        final clientMap = (bodyMap['context'] as Map<String, dynamic>)['client']
            as Map<String, dynamic>;
        if (clientMap['clientName'] == 'VISIONOS') {
          final vd = await _ensureVisionOsVisitorData();
          if (vd != null && vd.isNotEmpty) {
            clientMap['visitorData'] = vd;
          }
          final videoId = bodyMap['videoId'] as String? ?? '';
          final cpn = _randomIdChars(16);
          if (videoId.isNotEmpty) {
            _cpnByVideoId[videoId] = cpn;
          }
          bodyMap['cpn'] = cpn;

          final gapiUri = Uri.parse(
            'https://youtubei.googleapis.com/youtubei/v1/player'
            '?prettyPrint=false&t=${_randomIdChars(12)}&id=$videoId',
          );
          final rebuilt = http.Request(request.method, gapiUri);
          rebuilt.body = jsonEncode(bodyMap);
          rebuilt.headers['Content-Type'] = 'application/json';
          rebuilt.headers['User-Agent'] = _kVisionOsUa;
          rebuilt.headers['X-Goog-Api-Format-Version'] = '2';
          return _rawClient.send(rebuilt);
        }
      } catch (_) {}
    }

    if (uri.host.contains('googlevideo.com')) {
      final c = uri.queryParameters['c'] ?? '';
      if (request.method.toUpperCase() == 'HEAD') {
        final ranged = (c == 'VISIONOS' || c == 'IOS') &&
                !uri.queryParameters.containsKey('range')
            ? uri.replace(
                queryParameters: {...uri.queryParameters, 'range': '0-1'},
              )
            : uri;
        final rebuilt = http.Request('HEAD', ranged)
          ..persistentConnection = false;
        if (c == 'VISIONOS') {
          rebuilt.headers['user-agent'] = _kVisionOsUa;
        } else if (c.startsWith('ANDROID')) {
          rebuilt.headers['user-agent'] = _kYoutubeAndroidUa;
        } else if (c == 'IOS') {
          rebuilt.headers['user-agent'] = _kYoutubeIosUa;
        }
        return _rawClient.send(rebuilt);
      }

      if (c == 'VISIONOS') {
        request.headers['user-agent'] = _kVisionOsUa;
      } else if (c.startsWith('ANDROID')) {
        request.headers['user-agent'] = _kYoutubeAndroidUa;
      } else if (c == 'IOS') {
        request.headers['user-agent'] = _kYoutubeIosUa;
      }
      request.headers.remove('sec-ch-ua');
      request.headers.remove('sec-ch-ua-mobile');
      request.headers.remove('sec-ch-ua-platform');
      request.headers.remove('cookie');
    } else if (!uri.path.contains('/youtubei/') &&
        !request.headers.containsKey('user-agent')) {
      request.headers['user-agent'] = kMobileUserAgent;
    }

    return _rawClient.send(request);
  }

  @override
  Stream<List<int>> getStream(
    StreamInfo streamInfo, {
    Map<String, String> headers = const {},
    bool validate = true,
    int start = 0,
    int errorCount = 0,
    required StreamClient streamClient,
  }) {
    if (streamInfo.fragments.isNotEmpty ||
        streamInfo is HlsMuxedStreamInfo ||
        streamInfo is HlsAudioStreamInfo ||
        streamInfo is HlsVideoStreamInfo) {
      return super.getStream(
        streamInfo,
        headers: headers,
        validate: validate,
        start: start,
        errorCount: errorCount,
        streamClient: streamClient,
      );
    }

    return _streamChunkedSafe(
      streamInfo,
      streamClient: streamClient,
      start: start,
    );
  }

  Stream<List<int>> _streamChunkedSafe(
    StreamInfo initialInfo, {
    required StreamClient streamClient,
    int start = 0,
  }) async* {
    const int chunkSize = 4 * 1024 * 1024; // 4 MB chunks avoid CDN stalls & limits
    const int maxManifestRefreshes = 2;
    const int maxTransientErrors = 3;

    var currentInfo = initialInfo;
    var url = initialInfo.url;
    final totalBytes = initialInfo.size.totalBytes;
    var bytesCount = start;
    int manifestRefreshes = 0;
    int transientErrors = 0;

    while (!_isClosed && !closed && (totalBytes <= 0 || bytesCount < totalBytes)) {
      final from = bytesCount;
      final to = totalBytes > 0
          ? ((from + chunkSize < totalBytes)
              ? (from + chunkSize - 1)
              : (totalBytes - 1))
          : (from + chunkSize - 1);

      http.StreamedResponse? response;
      try {
        final c = url.queryParameters['c'] ?? '';
        final usesRangeHeader = c.startsWith('ANDROID');
        final cpn = c == 'VISIONOS'
            ? _cpnByVideoId[currentInfo.videoId.value]
            : null;

        final Uri reqUri = usesRangeHeader
            ? url
            : url.replace(queryParameters: {
                ...url.queryParameters,
                if (cpn != null && !url.queryParameters.containsKey('cpn'))
                  'cpn': cpn,
                'range': '$from-$to',
              });

        final req = http.Request('GET', reqUri);
        if (usesRangeHeader) {
          req.headers['Range'] = 'bytes=$from-$to';
          req.headers['user-agent'] = _kYoutubeAndroidUa;
        } else if (c == 'VISIONOS') {
          req.headers['user-agent'] = _kVisionOsUa;
        } else if (c == 'IOS') {
          req.headers['user-agent'] = _kYoutubeIosUa;
        }

        response = await _rawClient
            .send(req)
            .timeout(const Duration(seconds: 20));

        if (response.statusCode >= 200 && response.statusCode < 300) {
          int chunkBytesReceived = 0;
          await for (final chunk
              in response.stream.timeout(const Duration(seconds: 25))) {
            if (_isClosed || closed) break;
            bytesCount += chunk.length;
            chunkBytesReceived += chunk.length;
            yield chunk;
          }
          transientErrors = 0;

          if (totalBytes <= 0) {
            break;
          }
          if (chunkBytesReceived == 0 && bytesCount < totalBytes) {
            throw const SocketException('Empty stream chunk before EOF');
          }
          continue;
        }

        final statusCode = response.statusCode;
        await response.stream.drain<void>().catchError((_) {});

        if (statusCode == 403 || statusCode == 410) {
          manifestRefreshes++;
          if (manifestRefreshes > maxManifestRefreshes) {
            throw Exception(
              'YouTube bloqueó el acceso a este flujo (HTTP $statusCode). '
              'Prueba otra calidad o formato.',
            );
          }

          _visionOsVisitorData = null;
          final refreshed = await _refreshStreamInfo(
            streamClient,
            currentInfo,
            attempt: manifestRefreshes,
          );
          if (refreshed == null) {
            throw Exception(
              'El enlace de descarga expiró (HTTP $statusCode) y no pudo renovarse.',
            );
          }
          currentInfo = refreshed;
          url = refreshed.url;
          continue;
        }

        if (statusCode == 429 || statusCode >= 500) {
          transientErrors++;
          if (transientErrors > maxTransientErrors) {
            throw Exception(
              'YouTube limitó temporalmente la descarga (HTTP $statusCode).',
            );
          }
          await Future.delayed(Duration(milliseconds: 500 * transientErrors));
          continue;
        }

        throw Exception('Error HTTP $statusCode al descargar flujo multimedia');
      } on HttpClientClosedException {
        break;
      } catch (e) {
        if (e.toString().contains('YouTube bloqueó') ||
            e.toString().contains('expiró') ||
            e.toString().contains('Error HTTP')) {
          rethrow;
        }
        transientErrors++;
        if (transientErrors > maxTransientErrors) {
          rethrow;
        }
        await Future.delayed(Duration(milliseconds: 450 * transientErrors));
      }
    }
  }

  Future<StreamInfo?> _refreshStreamInfo(
    StreamClient streamClient,
    StreamInfo target, {
    required int attempt,
  }) async {
    final clients = attempt == 1
        ? const [
            [kYoutubeVisionOsClient],
            [YoutubeApiClient.androidVr],
            [YoutubeApiClient.androidSdkless],
          ]
        : const [
            [YoutubeApiClient.androidSdkless],
            [kYoutubeVisionOsClient],
            [YoutubeApiClient.tv],
          ];

    for (final clientList in clients) {
      try {
        final manifest = await streamClient
            .getManifest(
              target.videoId,
              ytClients: clientList,
              requireWatchPage: false,
            )
            .timeout(const Duration(seconds: 10));
        for (final s in manifest.streams) {
          if (s.tag == target.tag) return s;
        }
      } catch (_) {}
    }
    return null;
  }

  @override
  void close() {
    _isClosed = true;
    _rawClient.close();
    super.close();
  }
}

class ResolvedStream {
  final StreamInfo streamInfo;
  final Stream<List<int>> stream;
  final StreamInfo? secondaryAudioInfo;
  final Stream<List<int>>? secondaryAudioStream;
  final int totalBytes;
  final int containerTotalBytes;
  final int secondaryAudioBytes;
  final String extension;
  final bool requiresAudioExtraction;
  final bool requiresVideoAudioMux;

  ResolvedStream({
    required this.streamInfo,
    required this.stream,
    this.secondaryAudioInfo,
    this.secondaryAudioStream,
    required this.totalBytes,
    int? containerTotalBytes,
    this.secondaryAudioBytes = 0,
    required this.extension,
    this.requiresAudioExtraction = false,
    this.requiresVideoAudioMux = false,
  }) : containerTotalBytes = containerTotalBytes ?? totalBytes;

  bool get isDualAdaptive =>
      requiresVideoAudioMux &&
      secondaryAudioInfo != null &&
      secondaryAudioStream != null;
}

class YoutubeExtractor {
  final YoutubeExplode _yt;
  final http.Client _httpClient;

  YoutubeExtractor({YoutubeExplode? yt, http.Client? httpClient})
      : _httpClient = httpClient ?? MobileHttpClient(),
        _yt = yt ?? YoutubeExplode(httpClient: AuraYoutubeHttpClient());

  /// Extracts the 11-character YouTube video ID from any recognized URL format,
  /// including youtu.be short links, /shorts/, /embed/, and ?si= tracking params.
  static String? extractVideoId(String rawUrl) {
    final url = rawUrl.trim();
    final regex = RegExp(
      r'(?:youtube\.com\/(?:watch\?(?:.*&)?v=|embed\/|shorts\/|live\/|v\/)|youtu\.be\/)([a-zA-Z0-9_-]{11})',
      caseSensitive: false,
    );
    final match = regex.firstMatch(url);
    return match?.group(1);
  }

  /// Extracts a YouTube playlist ID from `list=...` query parameter if present.
  static String? extractPlaylistId(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return null;
    final uriMatch = RegExp(r'https?:\/\/[^\s]+', caseSensitive: false)
        .firstMatch(trimmed)
        ?.group(0);
    final candidate = uriMatch ?? trimmed;
    final uri = Uri.tryParse(candidate);
    final listParam = uri?.queryParameters['list']?.trim();
    if (listParam != null && listParam.isNotEmpty) {
      return listParam;
    }
    final regex = RegExp(r'[?&]list=([a-zA-Z0-9_-]+)', caseSensitive: false);
    return regex.firstMatch(trimmed)?.group(1);
  }

  static bool isPlaylistUrl(String rawUrl) => extractPlaylistId(rawUrl) != null;

  static bool hasBothVideoAndPlaylist(String rawUrl) {
    final vid = extractVideoId(rawUrl);
    final list = extractPlaylistId(rawUrl);
    return vid != null && vid.length == 11 && list != null && list.isNotEmpty;
  }

  /// Cleans and returns a canonical YouTube watch URL without tracking garbage.
  static String cleanUrl(String rawUrl) {
    final videoId = extractVideoId(rawUrl);
    if (videoId != null && videoId.length == 11) {
      return 'https://www.youtube.com/watch?v=$videoId';
    }
    final listId = extractPlaylistId(rawUrl);
    if (listId != null && listId.isNotEmpty) {
      return 'https://www.youtube.com/playlist?list=$listId';
    }
    return rawUrl.trim();
  }

  /// Check if the URL is a recognized YouTube URL (video or playlist)
  static bool isYoutubeUrl(String url) {
    if (extractVideoId(url) != null || extractPlaylistId(url) != null) {
      return true;
    }
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    return host.contains('youtube.com') ||
        host.contains('youtu.be') ||
        host.contains('music.youtube.com');
  }

  /// Awaits complete metadata and stream options (compatible with existing callers/tests).
  Future<MediaMetadata> fetchMetadata(String url) {
    return fetchMetadataProgressive(url, onProgress: (_) {});
  }

  /// Progressive multi-stage extraction:
  /// - Stage 0 (`instant`, 0 ms): Video ID, canonical URL & immediate HQ thumbnail.
  /// - Stage 1A (`basicInfo`, ~250-400 ms): oEmbed title, author, thumbnail.
  /// - Stage 1B (`streamsReady`, ~300-600 ms in parallel): Innertube `androidVr`
  ///   manifest with full resolutions (up to 4K60), codecs & audio bitrates.
  /// - Stage 2 (`enriching` -> `complete`): duration + complementary fallback merge.
  Future<MediaMetadata> fetchMetadataProgressive(
    String url, {
    required void Function(MediaMetadata partial) onProgress,
  }) async {
    try {
      final videoIdStr = extractVideoId(url) ?? url.trim();
      final videoId = VideoId(videoIdStr);
      final canonicalUrl = cleanUrl(url);
      final defaultThumb =
          'https://i.ytimg.com/vi/${videoId.value}/hqdefault.jpg';

      var snapshot = MediaMetadata(
        url: canonicalUrl,
        title: 'Cargando video de YouTube...',
        author: 'YouTube',
        thumbnailUrl: defaultThumb,
        platform: 'YouTube',
        availableQualities: const [VideoQuality.best],
        analysisStage: AnalysisStage.instant,
      );
      onProgress(snapshot);

      final sdkInt = await NativePlatformService.instance.getAndroidSdkInt();
      final allowAv1InMp4 = sdkInt >= 29;

      final oembedFuture = _fetchOembed(videoId.value).then((data) {
        if (data == null) return false;
        final title = (data['title'] as String?)?.trim();
        final author = (data['author_name'] as String?)?.trim();
        final thumb = (data['thumbnail_url'] as String?)?.trim();

        final nextStage = snapshot.analysisStage.hasStreams
            ? snapshot.analysisStage
            : AnalysisStage.basicInfo;

        snapshot = snapshot.copyWith(
          title: (title != null && title.isNotEmpty) ? title : snapshot.title,
          author:
              (author != null && author.isNotEmpty) ? author : snapshot.author,
          thumbnailUrl: (thumb != null && thumb.isNotEmpty)
              ? thumb
              : snapshot.thumbnailUrl,
          analysisStage: nextStage,
        );
        onProgress(snapshot);
        return true;
      }).catchError((_) => false);

      final watchDetailsFuture = _yt.videos
          .get(videoId)
          .timeout(const Duration(seconds: 5))
          .then<Video?>((video) {
        final nextStage = snapshot.analysisStage;
        snapshot = snapshot.copyWith(
          title: video.title.isNotEmpty &&
                  snapshot.title == 'Cargando video de YouTube...'
              ? video.title
              : (video.title.isNotEmpty && !snapshot.analysisStage.hasBasicInfo
                  ? video.title
                  : snapshot.title),
          author: video.author.isNotEmpty ? video.author : snapshot.author,
          duration: video.duration ?? snapshot.duration,
          analysisStage: nextStage,
        );
        onProgress(snapshot);
        return video;
      }).catchError((_) => null);

      final manifestResult = await _getFastManifest(videoId);
      final manifest = manifestResult.manifest;

      var parsed = _buildOptionsFromManifest(
        manifest,
        allowAv1InMp4: allowAv1InMp4,
      );

      if (snapshot.title == 'Cargando video de YouTube...') {
        await oembedFuture.timeout(
          const Duration(milliseconds: 250),
          onTimeout: () => false,
        );
      }

      final resolvedTitle = snapshot.title == 'Cargando video de YouTube...'
          ? 'Video de YouTube (${videoId.value})'
          : snapshot.title;

      snapshot = snapshot.copyWith(
        title: resolvedTitle,
        availableQualities: parsed.availableQualities,
        videoOptions: parsed.videoOptions,
        audioOptions: parsed.audioOptions,
        audioSizeBytes: parsed.defaultAudioSizeBytes,
        videoSizeBytes: parsed.defaultVideoSizeBytes,
        analysisStage: AnalysisStage.streamsReady,
      );
      onProgress(snapshot);

      final needsFallbackMerge = parsed.videoOptions.every((v) => v.height <= 360) ||
          parsed.audioOptions.length <= 1;

      if (needsFallbackMerge &&
          manifestResult.client != YoutubeApiClient.androidSdkless) {
        snapshot = snapshot.copyWith(analysisStage: AnalysisStage.enriching);
        onProgress(snapshot);

        try {
          final secondary = await _yt.videos.streamsClient
              .getManifest(
                videoId,
                ytClients: const [YoutubeApiClient.androidSdkless],
                requireWatchPage: false,
              )
              .timeout(const Duration(seconds: 6));
          final mergedStreams = <StreamInfo>[
            ...manifest.streams,
            ...secondary.streams,
          ];
          parsed = _buildOptionsFromManifest(
            StreamManifest(mergedStreams),
            allowAv1InMp4: allowAv1InMp4,
          );
          snapshot = snapshot.copyWith(
            availableQualities: parsed.availableQualities,
            videoOptions: parsed.videoOptions,
            audioOptions: parsed.audioOptions,
            audioSizeBytes: parsed.defaultAudioSizeBytes,
            videoSizeBytes: parsed.defaultVideoSizeBytes,
          );
          onProgress(snapshot);
        } catch (_) {}
      }

      await Future.wait([
        oembedFuture,
        watchDetailsFuture,
      ]);

      final finalTitle = snapshot.title == 'Cargando video de YouTube...'
          ? 'Video de YouTube (${videoId.value})'
          : snapshot.title;

      snapshot = snapshot.copyWith(
        title: finalTitle,
        analysisStage: AnalysisStage.complete,
      );
      onProgress(snapshot);
      return snapshot;
    } on SocketException {
      throw Exception('Error de red: Comprueba tus datos móviles o Wi-Fi');
    } on VideoUnavailableException {
      throw Exception('El video no está disponible o es privado.');
    } on VideoUnplayableException {
      throw Exception(
        'El video tiene restricciones de edad o está bloqueado por YouTube',
      );
    } on TransientFailureException {
      throw Exception(
        'El video tiene restricciones de edad o está bloqueado por YouTube',
      );
    } on RequestLimitExceededException {
      throw Exception(
        'YouTube ha limitado las solicitudes temporalmente. '
        'Espera unos minutos e inténtalo de nuevo.',
      );
    } catch (e) {
      throw _mapFriendlyException(e);
    }
  }

  /// Resolves either a single stream (muxed video, WebM Opus, M4A/MP3 audio)
  /// or a dual adaptive pair (high-res videoOnly + compatible audioOnly) to mux natively.
  Future<ResolvedStream> resolveStream({
    required String url,
    required MediaType mediaType,
    VideoQuality quality = VideoQuality.best,
    String audioExtension = 'mp3',
    VideoFormatPreference preferredVideoFormat = VideoFormatPreference.auto,
    int? videoItag,
    int? audioItag,
    String? audioLanguage,
    bool forceMuxedFallback = false,
  }) async {
    try {
      final videoIdStr = extractVideoId(url) ?? url.trim();
      final videoId = VideoId(videoIdStr);
      final manifestResult = await _getFastManifest(
        videoId,
        requireMuxed: forceMuxedFallback,
      );
      var manifest = manifestResult.manifest;
      final sdkInt = await NativePlatformService.instance.getAndroidSdkInt();

      if (mediaType == MediaType.audio) {
        if (!forceMuxedFallback && manifest.audioOnly.isNotEmpty) {
          final selectedAudio = _pickAudioStream(
            manifest,
            audioExtension: audioExtension,
            requestedItag: audioItag,
            audioLanguage: audioLanguage,
          );

          if (selectedAudio != null) {
            final isWebm = audioExtension.toLowerCase() == 'webm' ||
                selectedAudio.container.name.toLowerCase() == 'webm';

            final effectiveExt = isWebm
                ? 'webm'
                : (audioExtension.toLowerCase() == 'm4a' ? 'm4a' : 'mp3');

            return ResolvedStream(
              streamInfo: selectedAudio,
              stream: _yt.videos.streamsClient.get(selectedAudio),
              totalBytes: selectedAudio.size.totalBytes,
              containerTotalBytes: selectedAudio.size.totalBytes,
              extension: effectiveExt,
              requiresAudioExtraction: !isWebm,
              requiresVideoAudioMux: false,
            );
          }
        }

        // Fallback: ensure muxed itag 18 is present (visionOS doesn't emit muxed)
        if (manifest.muxed.isEmpty) {
          try {
            manifest = (await _getFastManifest(videoId, requireMuxed: true))
                .manifest;
          } catch (_) {}
        }
        final muxedStreams = manifest.muxed.sortByVideoQuality();
        if (muxedStreams.isNotEmpty) {
          final selectedStream = muxedStreams.firstWhere(
            (s) => s.tag == 18,
            orElse: () => muxedStreams.last,
          );
          final audioStreams = manifest.audioOnly;
          final estimatedAudioBytes = audioStreams.isNotEmpty
              ? audioStreams.withHighestBitrate().size.totalBytes
              : (selectedStream.size.totalBytes * 0.18).round();

          return ResolvedStream(
            streamInfo: selectedStream,
            stream: _yt.videos.streamsClient.get(selectedStream),
            totalBytes: estimatedAudioBytes,
            containerTotalBytes: selectedStream.size.totalBytes,
            extension: audioExtension == 'webm' ? 'm4a' : audioExtension,
            requiresAudioExtraction: true,
            requiresVideoAudioMux: false,
          );
        }

        throw Exception('No se encontraron pistas de audio disponibles');
      }

      // ─── VIDEO RESOLUTION ────────────────────────────────────────────────
      if (videoItag != null) {
        final muxedMatch =
            manifest.muxed.where((s) => s.tag == videoItag).toList();
        if (muxedMatch.isNotEmpty) {
          final m = muxedMatch.first;
          return ResolvedStream(
            streamInfo: m,
            stream: _yt.videos.streamsClient.get(m),
            totalBytes: m.size.totalBytes,
            containerTotalBytes: m.size.totalBytes,
            extension: 'mp4',
          );
        }

        final videoOnlyMatch =
            manifest.videoOnly.where((s) => s.tag == videoItag).toList();
        if (videoOnlyMatch.isNotEmpty) {
          final v = videoOnlyMatch.first;
          return _buildAdaptiveVideoPlan(
            manifest,
            v,
            requestedAudioItag: audioItag,
            audioLanguage: audioLanguage,
          );
        }
      }

      if (!forceMuxedFallback && manifest.videoOnly.isNotEmpty) {
        final bestVideoOnly = _pickVideoOnlyStream(
          manifest,
          quality: quality,
          preference: preferredVideoFormat,
          allowAv1InMp4: sdkInt >= 29,
        );

        if (bestVideoOnly != null) {
          final is360Mp4 = quality == VideoQuality.p360 &&
              preferredVideoFormat != VideoFormatPreference.webm &&
              manifest.muxed.any((m) => m.videoResolution.height == 360);
          if (!is360Mp4) {
            return _buildAdaptiveVideoPlan(
              manifest,
              bestVideoOnly,
              requestedAudioItag: audioItag,
              audioLanguage: audioLanguage,
            );
          }
        }
      }

      final muxedStreams = manifest.muxed.sortByVideoQuality();
      if (muxedStreams.isNotEmpty) {
        final targetHeight = quality.heightPixels;
        final selectedStream =
            (targetHeight == null || quality == VideoQuality.best)
                ? muxedStreams.first
                : muxedStreams.firstWhere(
                    (s) => s.videoResolution.height <= targetHeight,
                    orElse: () => muxedStreams.last,
                  );

        return ResolvedStream(
          streamInfo: selectedStream,
          stream: _yt.videos.streamsClient.get(selectedStream),
          totalBytes: selectedStream.size.totalBytes,
          containerTotalBytes: selectedStream.size.totalBytes,
          extension: selectedStream.container.name.toLowerCase(),
        );
      }

      throw Exception('No se encontraron pistas de video disponibles');
    } on SocketException {
      throw Exception('Error de red: Comprueba tus datos móviles o Wi-Fi');
    } on VideoUnplayableException {
      throw Exception(
        'El video tiene restricciones de edad o está bloqueado por YouTube',
      );
    } on TransientFailureException {
      throw Exception(
        'El video tiene restricciones de edad o está bloqueado por YouTube',
      );
    } on RequestLimitExceededException {
      throw Exception(
        'YouTube ha limitado las solicitudes temporalmente. '
        'Espera unos minutos e inténtalo de nuevo.',
      );
    } catch (e) {
      final mapped = _mapFriendlyException(e);
      if (mapped == e) rethrow;
      throw mapped;
    }
  }

  ResolvedStream _buildAdaptiveVideoPlan(
    StreamManifest manifest,
    VideoOnlyStreamInfo video, {
    int? requestedAudioItag,
    String? audioLanguage,
  }) {
    final container = video.container.name.toLowerCase();
    final isWebm = container == 'webm';

    AudioOnlyStreamInfo? audio;
    if (requestedAudioItag != null) {
      final exact =
          manifest.audioOnly.where((s) => s.tag == requestedAudioItag).toList();
      if (exact.isNotEmpty) {
        final candidate = exact.first;
        final candidateWebm = candidate.container.name.toLowerCase() == 'webm';
        if (candidateWebm == isWebm) {
          audio = candidate;
        }
      }
    }

    audio ??= _pickAudioStream(
      manifest,
      audioExtension: isWebm ? 'webm' : 'm4a',
      audioLanguage: audioLanguage,
    );

    if (audio == null && manifest.audioOnly.isNotEmpty) {
      audio = manifest.audioOnly.withHighestBitrate();
    }

    if (audio != null) {
      final vBytes = video.size.totalBytes;
      final aBytes = audio.size.totalBytes;
      return ResolvedStream(
        streamInfo: video,
        stream: _yt.videos.streamsClient.get(video),
        secondaryAudioInfo: audio,
        secondaryAudioStream: _yt.videos.streamsClient.get(audio),
        totalBytes: vBytes + aBytes,
        containerTotalBytes: vBytes,
        secondaryAudioBytes: aBytes,
        extension: isWebm ? 'webm' : 'mp4',
        requiresAudioExtraction: false,
        requiresVideoAudioMux: true,
      );
    }

    return ResolvedStream(
      streamInfo: video,
      stream: _yt.videos.streamsClient.get(video),
      totalBytes: video.size.totalBytes,
      containerTotalBytes: video.size.totalBytes,
      extension: isWebm ? 'webm' : 'mp4',
      requiresVideoAudioMux: false,
    );
  }

  Future<Map<String, dynamic>?> _fetchOembed(String videoId) async {
    try {
      final uri = Uri.parse(
        'https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v=$videoId&format=json',
      );
      final res =
          await _httpClient.get(uri).timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        return jsonDecode(res.body) as Map<String, dynamic>;
      }
    } catch (_) {}
    return null;
  }

  Future<_ManifestFetchResult> _getFastManifest(
    VideoId videoId, {
    bool requireMuxed = false,
  }) async {
    final clients = requireMuxed
        ? const [
            YoutubeApiClient.androidSdkless,
            YoutubeApiClient.androidVr,
            YoutubeApiClient.tv,
          ]
        : const [
            kYoutubeVisionOsClient,
            YoutubeApiClient.androidVr,
            YoutubeApiClient.androidSdkless,
            YoutubeApiClient.tv,
          ];
    for (final client in clients) {
      try {
        final manifest = await _yt.videos.streamsClient
            .getManifest(
              videoId,
              ytClients: [client],
              requireWatchPage: false,
            )
            .timeout(const Duration(seconds: 9));
        if (requireMuxed && manifest.muxed.isEmpty) {
          continue;
        }
        if (manifest.streams.isNotEmpty) {
          return _ManifestFetchResult(manifest: manifest, client: client);
        }
      } catch (e) {
        if (client == clients.last) rethrow;
      }
    }
    throw VideoUnavailableException('No streams available for $videoId');
  }

  static _ParsedManifestOptions _buildOptionsFromManifest(
    StreamManifest manifest, {
    required bool allowAv1InMp4,
  }) {
    final allAudio = manifest.audioOnly.toList()
      ..sort(
        (a, b) => b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond),
      );

    final aacStreams = allAudio.where((s) {
      final c = s.container.name.toLowerCase();
      final codec = s.audioCodec.toLowerCase();
      return c == 'mp4' &&
          (codec.contains('mp4a') || codec.contains('aac')) &&
          s.tag != 258 &&
          s.tag != 328 &&
          s.tag != 380;
    }).toList();

    final opusStreams = allAudio.where((s) {
      final c = s.container.name.toLowerCase();
      final codec = s.audioCodec.toLowerCase();
      return c == 'webm' && codec.contains('opus');
    }).toList();

    final defaultAac = aacStreams.isNotEmpty
        ? aacStreams.firstWhere(
            (s) => s.tag == 140,
            orElse: () => aacStreams.first,
          )
        : null;
    final defaultOpus = opusStreams.isNotEmpty
        ? opusStreams.firstWhere(
            (s) => s.tag == 251,
            orElse: () => opusStreams.first,
          )
        : null;

    final audioOptions = <AudioStreamOption>[];
    final seenAudioKeys = <String>{};

    void addAudioOption(
      AudioOnlyStreamInfo s,
      AudioFileFormat format,
      String ext,
    ) {
      final kbps = s.bitrate.kiloBitsPerSecond.round();
      final lang = s.audioTrack?.displayName;
      final isDefault = s.audioTrack?.audioIsDefault ?? true;
      final key = '${format.name}_${s.tag}_${lang ?? ''}';
      if (!seenAudioKeys.add(key)) return;

      final tier = _audioTierLabel(kbps, format);
      final codecLabel = switch (format) {
        AudioFileFormat.mp3 => 'Audio MP3 compat.',
        AudioFileFormat.m4a =>
          s.audioCodec.contains('.5') ? 'HE-AAC (M4A)' : 'AAC-LC (M4A)',
        AudioFileFormat.webm => 'Opus (WebM)',
      };
      final note = switch (format) {
        AudioFileFormat.mp3 => kbps <= 65
            ? 'Peso reducido · funciona en cualquier equipo'
            : 'Máxima compatibilidad (radios, TV y apps)',
        AudioFileFormat.m4a => kbps >= 180
            ? 'AAC alta tasa · ideal para equipo de audio'
            : (kbps <= 65
                ? 'HE-AAC compacto · ideal para voz y datos'
                : 'Audio AAC nativo (Android, iOS y galería)'),
        AudioFileFormat.webm => kbps >= 110
            ? 'Audio directo de YouTube · apps modernas'
            : 'Opus compacto · requiere app moderna',
      };

      audioOptions.add(
        AudioStreamOption(
          id: key,
          format: format,
          extension: ext,
          codecLabel: codecLabel,
          bitrateKbps: kbps,
          qualityTier: tier,
          sizeBytes: s.size.totalBytes,
          itag: s.tag,
          trackLanguage: lang,
          isDefaultTrack: isDefault,
          note: note,
        ),
      );
    }

    for (final s in aacStreams) {
      addAudioOption(s, AudioFileFormat.mp3, 'mp3');
      addAudioOption(s, AudioFileFormat.m4a, 'm4a');
    }
    for (final s in opusStreams) {
      addAudioOption(s, AudioFileFormat.webm, 'webm');
    }

    final videoOptions = <VideoStreamOption>[];
    final seenVideoKeys = <String>{};

    final sortedVideoOnly = manifest.videoOnly.sortByVideoQuality();
    for (final v in sortedVideoOnly) {
      final container = v.container.name.toLowerCase();
      final rawCodec = v.videoCodec.toLowerCase();
      final readableCodec = _readableVideoCodec(rawCodec);

      if (readableCodec == 'AV1' && !allowAv1InMp4 && container == 'mp4') {
        continue;
      }

      final isWebm = container == 'webm';
      if (isWebm && readableCodec != 'VP9' && readableCodec != 'VP8') continue;
      if (!isWebm &&
          readableCodec != 'H.264' &&
          readableCodec != 'AV1' &&
          readableCodec != 'H.265') {
        continue;
      }

      final pairedAudio = isWebm ? (defaultOpus ?? defaultAac) : defaultAac;
      if (pairedAudio == null && manifest.muxed.isEmpty) continue;

      final height = v.videoResolution.height;
      final quality = VideoQualityExtension.fromHeight(height);
      final fps = v.framerate.framesPerSecond.round();
      final isHdr = v.qualityLabel.toUpperCase().contains('HDR');
      final fpsBucket = fps >= 48 ? 60 : 30;
      final key = '${height}_${fpsBucket}_${container}_${readableCodec}_$isHdr';
      if (!seenVideoKeys.add(key)) continue;

      final compatNote = switch (readableCodec) {
        'H.264' => 'Compatible con galería, TV y redes sociales',
        'VP9' => height >= 1440
            ? 'Soporta 2K/4K/HDR · reproductor moderno'
            : 'Contenedor WebM con Opus · reproductor moderno',
        'AV1' => 'Códec moderno · Android 10+ (menor compat. TV)',
        _ => 'Video adaptativo en pistas separadas',
      };

      videoOptions.add(
        VideoStreamOption(
          id: '${v.tag}+${pairedAudio?.tag ?? 0}',
          quality: quality,
          height: height,
          width: v.videoResolution.width,
          fps: fps,
          container: isWebm ? 'webm' : 'mp4',
          videoCodec: readableCodec,
          rawVideoCodec: v.videoCodec,
          audioCodec: isWebm ? 'Opus' : 'AAC',
          videoItag: v.tag,
          audioItag: pairedAudio?.tag,
          isMuxed: false,
          isHdr: isHdr,
          videoSizeBytes: v.size.totalBytes,
          audioSizeBytes: pairedAudio?.size.totalBytes ?? 0,
          bitrateKbps: v.bitrate.kiloBitsPerSecond.round(),
          compatibilityNote: compatNote,
        ),
      );
    }

    for (final m in manifest.muxed.sortByVideoQuality()) {
      final height = m.videoResolution.height;
      final quality = VideoQualityExtension.fromHeight(height);
      final fps = m.framerate.framesPerSecond.round();
      final key = '${height}_muxed_${m.tag}';
      if (!seenVideoKeys.add(key)) continue;

      videoOptions.add(
        VideoStreamOption(
          id: '${m.tag}',
          quality: quality,
          height: height,
          width: m.videoResolution.width,
          fps: fps,
          container: 'mp4',
          videoCodec: 'H.264 Directo',
          rawVideoCodec: m.videoCodec,
          audioCodec: 'AAC',
          videoItag: m.tag,
          audioItag: null,
          isMuxed: true,
          videoSizeBytes: m.size.totalBytes,
          audioSizeBytes: 0,
          bitrateKbps: m.bitrate.kiloBitsPerSecond.round(),
          compatibilityNote: 'Descarga en 1 paso · listo sin combinar pistas',
        ),
      );
    }

    videoOptions.sort((a, b) {
      final h = b.height.compareTo(a.height);
      if (h != 0) return h;
      final f = b.fps.compareTo(a.fps);
      if (f != 0) return f;
      int codecRank(VideoStreamOption o) {
        if (o.isMuxed && o.height <= 360) return 0;
        if (o.videoCodec == 'H.264') return 1;
        if (o.videoCodec == 'VP9') return 2;
        if (o.videoCodec == 'AV1') return 3;
        return 4;
      }

      return codecRank(a).compareTo(codecRank(b));
    });

    final qualities = <VideoQuality>{VideoQuality.best};
    for (final opt in videoOptions) {
      qualities.add(opt.quality);
    }

    return _ParsedManifestOptions(
      availableQualities: qualities.toList(),
      videoOptions: videoOptions,
      audioOptions: audioOptions,
      defaultAudioSizeBytes:
          defaultAac?.size.totalBytes ?? defaultOpus?.size.totalBytes,
      defaultVideoSizeBytes:
          videoOptions.isNotEmpty ? videoOptions.first.totalSizeBytes : null,
    );
  }

  static AudioOnlyStreamInfo? _pickAudioStream(
    StreamManifest manifest, {
    required String audioExtension,
    int? requestedItag,
    String? audioLanguage,
  }) {
    final audioStreams = manifest.audioOnly.toList()
      ..sort(
        (a, b) => b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond),
      );
    if (audioStreams.isEmpty) return null;

    if (requestedItag != null) {
      final exact = audioStreams.where((s) => s.tag == requestedItag).toList();
      if (exact.isNotEmpty) return exact.first;
    }

    final wantWebm = audioExtension.toLowerCase() == 'webm';
    final filtered = audioStreams.where((s) {
      final c = s.container.name.toLowerCase();
      final codec = s.audioCodec.toLowerCase();
      if (wantWebm) return c == 'webm' && codec.contains('opus');
      return c == 'mp4' &&
          (codec.contains('mp4a') || codec.contains('aac')) &&
          s.tag != 258 &&
          s.tag != 328 &&
          s.tag != 380;
    }).toList();

    final pool = filtered.isNotEmpty ? filtered : audioStreams;

    if (audioLanguage != null && audioLanguage.isNotEmpty) {
      final langMatches = pool
          .where((s) => s.audioTrack?.displayName == audioLanguage)
          .toList();
      if (langMatches.isNotEmpty) {
        return langMatches.firstWhere(
          (s) => wantWebm ? s.tag == 251 : s.tag == 140,
          orElse: () => langMatches.first,
        );
      }
    }

    return pool.firstWhere(
      (s) => wantWebm ? s.tag == 251 : s.tag == 140,
      orElse: () => pool.first,
    );
  }

  static VideoOnlyStreamInfo? _pickVideoOnlyStream(
    StreamManifest manifest, {
    required VideoQuality quality,
    required VideoFormatPreference preference,
    required bool allowAv1InMp4,
  }) {
    final all = manifest.videoOnly.sortByVideoQuality();
    if (all.isEmpty) return null;

    final targetHeight = quality.heightPixels;
    final heightFiltered = (targetHeight == null || quality == VideoQuality.best)
        ? all
        : all.where((s) => s.videoResolution.height <= targetHeight).toList();

    final pool = heightFiltered.isNotEmpty ? heightFiltered : all;

    final topHeight = pool.first.videoResolution.height;
    final topCandidates =
        pool.where((s) => s.videoResolution.height == topHeight).toList();

    bool isH264(VideoOnlyStreamInfo s) =>
        s.videoCodec.toLowerCase().contains('avc');
    bool isVp9(VideoOnlyStreamInfo s) =>
        s.container.name.toLowerCase() == 'webm' &&
        s.videoCodec.toLowerCase().contains('vp9');
    bool isAv1(VideoOnlyStreamInfo s) =>
        allowAv1InMp4 && s.videoCodec.toLowerCase().contains('av01');

    if (preference == VideoFormatPreference.mp4) {
      return topCandidates.firstWhere(
        isH264,
        orElse: () => topCandidates.firstWhere(
          isAv1,
          orElse: () =>
              pool.firstWhere(isH264, orElse: () => topCandidates.first),
        ),
      );
    }

    if (preference == VideoFormatPreference.webm) {
      return topCandidates.firstWhere(
        isVp9,
        orElse: () => pool.firstWhere(isVp9, orElse: () => topCandidates.first),
      );
    }

    if (topHeight >= 1440) {
      return topCandidates.firstWhere(
        isVp9,
        orElse: () => topCandidates.firstWhere(
          isAv1,
          orElse: () => topCandidates.first,
        ),
      );
    }

    return topCandidates.firstWhere(
      isH264,
      orElse: () => topCandidates.firstWhere(
        isVp9,
        orElse: () => topCandidates.first,
      ),
    );
  }

  static String _readableVideoCodec(String raw) {
    final c = raw.toLowerCase();
    if (c.contains('avc')) return 'H.264';
    if (c.contains('vp09') || c.contains('vp9')) return 'VP9';
    if (c.contains('vp8')) return 'VP8';
    if (c.contains('av01')) return 'AV1';
    if (c.contains('hev') || c.contains('hvc')) return 'H.265';
    return raw.toUpperCase();
  }

  static String _audioTierLabel(int kbps, AudioFileFormat format) {
    if (kbps >= 180) return 'Máxima';
    if (kbps >= 110) return 'Alta';
    if (kbps >= 65) return 'Media';
    return 'Ligera';
  }

  static Exception _mapFriendlyException(Object e) {
    if (e is Exception) {
      final msg = e.toString();
      if (msg.contains('Error de red:') ||
          msg.contains('restricciones de edad') ||
          msg.contains('no está disponible') ||
          msg.contains('ha limitado las solicitudes') ||
          msg.contains('YouTube bloqueó') ||
          msg.contains('expiró')) {
        return e;
      }
    }
    final str = e.toString().toLowerCase();
    if (str.contains('failed host lookup') ||
        str.contains('socket') ||
        str.contains('network') ||
        str.contains('errno = 7') ||
        str.contains('connection refused') ||
        str.contains('handshake failed') ||
        str.contains('timed out')) {
      return Exception('Error de red: Comprueba tus datos móviles o Wi-Fi');
    }
    if (str.contains('unplayable') ||
        str.contains('age') ||
        str.contains('restricted') ||
        str.contains('login_required') ||
        str.contains('sign in') ||
        str.contains('transientfailure') ||
        str.contains('bot')) {
      return Exception(
        'El video tiene restricciones de edad o está bloqueado por YouTube',
      );
    }
    return Exception('No se pudo obtener la información del enlace: $e');
  }

  static String normalizeSearchText(String input) {
    return input
        .replaceAll('\u00A0', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String extractCoreTrackTitle(String rawTitle) {
    var core = normalizeSearchText(rawTitle);
    core = core.replaceAll(
      RegExp(
        r'\s*[\(\[]\s*(?:feat\.?|ft\.?|with|prod\.?|from\b|remaster(?:ed)?|explicit|radio edit|album version|bonus track)[^\)\]]*[\)\]]',
        caseSensitive: false,
      ),
      '',
    );
    core = core.replaceAll(
      RegExp(
        r'\s+-\s+(?:remaster(?:ed)?|single version|album version|radio edit|explicit).*$',
        caseSensitive: false,
      ),
      '',
    );
    final trimmed = normalizeSearchText(core);
    return trimmed.isNotEmpty ? trimmed : normalizeSearchText(rawTitle);
  }

  static String extractPrimaryArtist(String rawArtist) {
    final clean = normalizeSearchText(rawArtist);
    if (clean.isEmpty) return '';
    return clean
        .split(RegExp(r'[,;&/]|feat\.?|ft\.?', caseSensitive: false))
        .first
        .trim();
  }

  /// Searches YouTube for the best official audio/video match for [artist] and [title].
  Future<YoutubeSearchMatch?> searchTrackOnYoutube(
    String artist,
    String title,
  ) async {
    final cleanArtist = normalizeSearchText(artist);
    final cleanTitle = normalizeSearchText(title);
    if (cleanTitle.isEmpty && cleanArtist.isEmpty) return null;

    final primaryArtist = extractPrimaryArtist(cleanArtist);
    final coreTitle = extractCoreTrackTitle(cleanTitle);

    final queries = <String>[
      if (primaryArtist.isNotEmpty)
        '$primaryArtist - $coreTitle Official Audio'
      else
        '$coreTitle Official Audio',
      if (primaryArtist.isNotEmpty) '$primaryArtist $coreTitle' else coreTitle,
      if (cleanArtist.isNotEmpty &&
          (cleanArtist != primaryArtist || cleanTitle != coreTitle))
        '$cleanArtist $cleanTitle',
    ];
    final dedupedQueries = <String>[];
    for (final q in queries) {
      final norm = normalizeSearchText(q);
      if (norm.isNotEmpty && !dedupedQueries.contains(norm)) {
        dedupedQueries.add(norm);
      }
    }

    // 1. Fast Innertube JSON search (avoids mobile HTML scraping returning 0 results)
    for (final query in dedupedQueries) {
      final candidates = await _searchInnertubeCandidates(query);
      if (candidates.isNotEmpty) {
        return _pickBestSearchMatch(
          candidates,
          cleanArtist: cleanArtist,
          cleanTitle: cleanTitle,
          coreTitle: coreTitle,
        );
      }
    }

    // 2. Fallback via youtube_explode_dart SearchClient
    final fallbackSearch =
        dedupedQueries.length >= 2 ? dedupedQueries[1] : dedupedQueries.first;
    try {
      final results = await _yt.search
          .search(fallbackSearch)
          .timeout(const Duration(seconds: 8));
      final candidates = results
          .where((v) => !v.isLive)
          .take(10)
          .map(
            (v) => YoutubeSearchMatch(
              url: 'https://www.youtube.com/watch?v=${v.id.value}',
              title: v.title,
              author: v.author,
              duration: v.duration,
            ),
          )
          .toList();
      if (candidates.isNotEmpty) {
        return _pickBestSearchMatch(
          candidates,
          cleanArtist: cleanArtist,
          cleanTitle: cleanTitle,
          coreTitle: coreTitle,
        );
      }
    } catch (_) {}

    return null;
  }

  Future<List<YoutubeSearchMatch>> _searchInnertubeCandidates(
    String query,
  ) async {
    try {
      final res = await _httpClient
          .post(
            Uri.parse(
              'https://www.youtube.com/youtubei/v1/search?prettyPrint=false',
            ),
            headers: const {
              'Content-Type': 'application/json',
              'Origin': 'https://www.youtube.com',
              'Referer': 'https://www.youtube.com/',
            },
            body: jsonEncode({
              'context': {
                'client': {
                  'clientName': 'WEB',
                  'clientVersion': '2.20241126.01.00',
                  'hl': 'es',
                  'gl': 'US',
                },
              },
              'query': query,
            }),
          )
          .timeout(const Duration(seconds: 7));

      if (res.statusCode != 200 || res.body.isEmpty) return const [];
      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic>) return const [];
      return parseInnertubeSearchResults(decoded);
    } catch (_) {
      return const [];
    }
  }

  /// Extracts video candidates from YouTube's Innertube `/youtubei/v1/search` JSON.
  static List<YoutubeSearchMatch> parseInnertubeSearchResults(
    Map<String, dynamic> root,
  ) {
    final matches = <YoutubeSearchMatch>[];
    final seenIds = <String>{};

    void walk(dynamic node) {
      if (matches.length >= 12) return;
      if (node is Map<String, dynamic>) {
        final vr = node['videoRenderer'];
        if (vr is Map<String, dynamic>) {
          final videoId = (vr['videoId'] as String?)?.trim() ?? '';
          if (videoId.length == 11 && seenIds.add(videoId)) {
            final isLive = _isInnertubeLive(vr);
            if (!isLive) {
              final title = _extractRunsText(vr['title']);
              final author = _extractRunsText(vr['ownerText']) ??
                  _extractRunsText(vr['longBylineText']) ??
                  'YouTube';
              final lengthText = (vr['lengthText'] is Map<String, dynamic>)
                  ? (vr['lengthText']['simpleText'] as String?)
                  : null;
              if (title != null && title.isNotEmpty) {
                matches.add(
                  YoutubeSearchMatch(
                    url: 'https://www.youtube.com/watch?v=$videoId',
                    title: title,
                    author: author,
                    duration: _parseClockDuration(lengthText),
                  ),
                );
              }
            }
          }
          return;
        }
        for (final value in node.values) {
          walk(value);
        }
      } else if (node is List) {
        for (final item in node) {
          walk(item);
        }
      }
    }

    walk(root);
    return matches;
  }

  static String? _extractRunsText(dynamic node) {
    if (node is! Map<String, dynamic>) return null;
    final simple = node['simpleText'];
    if (simple is String && simple.trim().isNotEmpty) return simple.trim();
    final runs = node['runs'];
    if (runs is List) {
      final buf = StringBuffer();
      for (final r in runs) {
        if (r is Map<String, dynamic> && r['text'] is String) {
          buf.write(r['text']);
        }
      }
      final joined = buf.toString().trim();
      if (joined.isNotEmpty) return joined;
    }
    return null;
  }

  static bool _isInnertubeLive(Map<String, dynamic> vr) {
    final badges = vr['badges'];
    if (badges is List) {
      for (final b in badges) {
        if (b is Map<String, dynamic>) {
          final style = b['metadataBadgeRenderer']?['style'] as String? ?? '';
          if (style.contains('LIVE')) return true;
        }
      }
    }
    return vr['lengthText'] == null;
  }

  static Duration? _parseClockDuration(String? text) {
    if (text == null || text.trim().isEmpty) return null;
    final parts = text.trim().split(':').map(int.tryParse).toList();
    if (parts.any((p) => p == null)) return null;
    if (parts.length == 2) {
      return Duration(minutes: parts[0]!, seconds: parts[1]!);
    }
    if (parts.length == 3) {
      return Duration(hours: parts[0]!, minutes: parts[1]!, seconds: parts[2]!);
    }
    return null;
  }

  static YoutubeSearchMatch _pickBestSearchMatch(
    List<YoutubeSearchMatch> candidates, {
    required String cleanArtist,
    required String cleanTitle,
    String? coreTitle,
  }) {
    final titleLower = cleanTitle.toLowerCase();
    final coreLower = (coreTitle ?? cleanTitle).toLowerCase();
    final primaryArtist = extractPrimaryArtist(cleanArtist).toLowerCase();
    final coreWords = coreLower
        .split(RegExp(r'[^a-z0-9áéíóúüñ]+'))
        .where((w) => w.length >= 2)
        .toSet();
    final wantsRemix = titleLower.contains('remix');
    final wantsLive = titleLower.contains('live') || titleLower.contains('vivo');

    YoutubeSearchMatch best = candidates.first;
    int bestScore = -9999;

    for (final video in candidates) {
      int score = 0;
      final vTitle = video.title.toLowerCase();
      final vAuthor = video.author.toLowerCase();
      final dur = video.duration;

      if (dur != null && dur.inSeconds < 35) {
        score -= 40;
      } else if (dur != null && dur.inSeconds <= 600) {
        score += 10;
      }

      if (cleanTitle.isNotEmpty && vTitle.contains(titleLower)) {
        score += 35;
      } else if (coreLower.isNotEmpty && vTitle.contains(coreLower)) {
        score += 30;
      } else if (coreWords.isNotEmpty) {
        final matchedWords = coreWords.where((w) => vTitle.contains(w)).length;
        score += ((matchedWords / coreWords.length) * 24).round();
      }

      if (primaryArtist.isNotEmpty &&
          (vTitle.contains(primaryArtist) || vAuthor.contains(primaryArtist))) {
        score += 25;
      }

      if (vTitle.contains('official audio')) score += 22;
      if (vTitle.contains('official video') ||
          vTitle.contains('official music video')) {
        score += 16;
      }
      if (vAuthor.endsWith(' - topic')) score += 24;
      if (vTitle.contains('audio')) score += 8;
      if (vTitle.contains('lyrics') || vTitle.contains('letra')) score += 5;

      if (!wantsRemix && vTitle.contains('remix')) score -= 18;
      if (!wantsLive &&
          (vTitle.contains('live') || vTitle.contains('en vivo'))) {
        score -= 14;
      }
      if (vTitle.contains('cover') ||
          vTitle.contains('karaoke') ||
          vTitle.contains('slowed') ||
          vTitle.contains('nightcore') ||
          vTitle.contains('reaction')) {
        score -= 25;
      }

      if (score > bestScore) {
        bestScore = score;
        best = video;
      }
    }

    return best;
  }

  /// Streams a YouTube / YouTube Music playlist progressively so tracks appear
  /// live in the UI immediately instead of blocking until the entire list finishes.
  Stream<PlaylistPreview> streamPlaylist(String rawUrl) async* {
    final listId = extractPlaylistId(rawUrl);
    if (listId == null || listId.isEmpty) {
      throw Exception('El enlace no contiene una playlist de YouTube válida.');
    }

    final isYtMusic = rawUrl.toLowerCase().contains('music.youtube.com');
    final platformLabel =
        isYtMusic ? 'YouTube Music Playlist' : 'YouTube Playlist';
    final canonicalPlaylistUrl = isYtMusic
        ? 'https://music.youtube.com/playlist?list=$listId'
        : 'https://www.youtube.com/playlist?list=$listId';

    var currentTitle = 'Cargando playlist...';
    var currentAuthor = isYtMusic ? 'YouTube Music' : 'YouTube';
    String? currentThumb;
    int? expectedCount;
    final items = <PlaylistTrackItem>[];
    final seenVideoIds = <String>{};

    yield PlaylistPreview(
      sourceUrl: canonicalPlaylistUrl,
      title: currentTitle,
      author: currentAuthor,
      thumbnailUrl: currentThumb,
      platformLabel: platformLabel,
      isSpotifySource: false,
      isLoadingItems: true,
    );

    final playlistIdObj = PlaylistId(listId);
    // Start playlist header fetch in parallel with video streaming
    final headerFuture = _yt.playlists
        .get(playlistIdObj)
        .timeout(const Duration(seconds: 8))
        .then<Playlist?>((p) => p)
        .catchError((_) => null);

    headerFuture.then((p) {
      if (p == null) return;
      if (p.title.trim().isNotEmpty) currentTitle = p.title.trim();
      if (p.author.trim().isNotEmpty) currentAuthor = p.author.trim();
      currentThumb ??= p.thumbnails.highResUrl.isNotEmpty
          ? p.thumbnails.highResUrl
          : p.thumbnails.mediumResUrl;
      expectedCount = p.videoCount;
    });

    await for (final video in _yt.playlists.getVideos(playlistIdObj)) {
      final vid = video.id.value;
      if (seenVideoIds.contains(vid)) continue;
      seenVideoIds.add(vid);

      final thumb = video.thumbnails.mediumResUrl.isNotEmpty
          ? video.thumbnails.mediumResUrl
          : 'https://i.ytimg.com/vi/$vid/hqdefault.jpg';
      currentThumb ??= thumb;

      items.add(
        PlaylistTrackItem(
          id: vid,
          title: video.title,
          artist: video.author,
          duration: video.duration,
          thumbnailUrl: thumb,
          youtubeUrl: 'https://www.youtube.com/watch?v=$vid',
          selected: true,
          resolutionStatus: PlaylistItemResolutionStatus.resolved,
        ),
      );

      // Yield first items immediately, then batch every 4 tracks for 60fps UI updates
      if (items.length <= 2 || items.length % 4 == 0) {
        yield PlaylistPreview(
          sourceUrl: canonicalPlaylistUrl,
          title: currentTitle,
          author: currentAuthor,
          thumbnailUrl: currentThumb,
          platformLabel: platformLabel,
          isSpotifySource: false,
          isLoadingItems: true,
          expectedTotalCount: expectedCount,
          items: List<PlaylistTrackItem>.unmodifiable(items),
        );
      }

      if (items.length >= 250) break;
    }

    // Ensure header metadata settled before emitting final snapshot
    final header = await headerFuture;
    if (header != null) {
      if (header.title.trim().isNotEmpty) currentTitle = header.title.trim();
      if (header.author.trim().isNotEmpty) currentAuthor = header.author.trim();
      if (header.thumbnails.highResUrl.isNotEmpty) {
        currentThumb = header.thumbnails.highResUrl;
      }
      expectedCount = header.videoCount ?? expectedCount;
    }

    if (items.isEmpty) {
      throw Exception('No se encontraron videos públicos en esta playlist.');
    }

    yield PlaylistPreview(
      sourceUrl: canonicalPlaylistUrl,
      title: currentTitle,
      author: currentAuthor,
      thumbnailUrl: currentThumb,
      platformLabel: platformLabel,
      isSpotifySource: false,
      isLoadingItems: false,
      expectedTotalCount: expectedCount ?? items.length,
      items: List<PlaylistTrackItem>.unmodifiable(items),
    );
  }

  static final http.Client _fastDirectHttp = http.Client();
  static final Map<String, _CachedPlaybackEntry> _playbackUrlCache = {};
  static final Map<String, Future<PlaybackStreamInfo>> _inflightPlayback = {};
  static DateTime? _lastWarmupAt;
  static const String _kAndroidVrUa =
      'com.google.android.apps.youtube.vr.oculus/1.60.19 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip';

  /// Opens a persistent HTTP/TLS socket to youtubei.googleapis.com in advance
  /// so the very first track tap pays zero TCP/TLS handshake cost.
  static void warmUpConnections() {
    final now = DateTime.now();
    if (_lastWarmupAt != null &&
        now.difference(_lastWarmupAt!) < const Duration(minutes: 2)) {
      return;
    }
    _lastWarmupAt = now;
    _fastDirectHttp
        .get(Uri.parse('https://youtubei.googleapis.com/generate_204'))
        .timeout(const Duration(seconds: 3))
        .then<void>((_) {}, onError: (_) {});
  }

  /// Returns a valid in-memory cached stream if resolved within the last 90 minutes.
  PlaybackStreamInfo? getCachedPlaybackStream(
    String videoIdOrUrl, {
    StreamingAudioQuality quality = StreamingAudioQuality.auto,
  }) {
    final vid = extractVideoId(videoIdOrUrl) ?? videoIdOrUrl.trim();
    final key = '${vid}_${quality.name}';
    final cached = _playbackUrlCache[key];
    if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
      return cached.info;
    }
    _playbackUrlCache.remove(key);
    return null;
  }

  /// Resolves a direct streamable audio URL + matching User-Agent for Media3
  /// ExoPlayer streaming & automatic offline caching.
  /// Uses a fast direct Innertube ANDROID_VR request (~350-450ms) with
  /// keep-alive + in-memory caching, falling back to full manifest only if needed.
  Future<PlaybackStreamInfo> resolveAudioStreamForPlayback(
    String videoIdOrUrl, {
    StreamingAudioQuality quality = StreamingAudioQuality.auto,
  }) {
    final videoIdStr = extractVideoId(videoIdOrUrl) ?? videoIdOrUrl.trim();
    final cacheKey = '${videoIdStr}_${quality.name}';

    final hit = getCachedPlaybackStream(videoIdStr, quality: quality);
    if (hit != null) return Future<PlaybackStreamInfo>.value(hit);

    final inflight = _inflightPlayback[cacheKey];
    if (inflight != null) return inflight;

    final future = _resolveAudioStreamInternal(videoIdStr, quality).then((info) {
      if (_playbackUrlCache.length >= 120) {
        _playbackUrlCache.remove(_playbackUrlCache.keys.first);
      }
      _playbackUrlCache[cacheKey] = _CachedPlaybackEntry(
        info: info,
        expiresAt: DateTime.now().add(const Duration(minutes: 90)),
      );
      return info;
    }).whenComplete(() {
      _inflightPlayback.remove(cacheKey);
    });

    _inflightPlayback[cacheKey] = future;
    return future;
  }

  Future<PlaybackStreamInfo> _resolveAudioStreamInternal(
    String videoIdStr,
    StreamingAudioQuality quality,
  ) async {
    final fast = await _fastDirectInnertubeAudio(videoIdStr, quality);
    if (fast != null) return fast;

    final videoId = VideoId(videoIdStr);
    final manifestResult = await _getFastManifest(videoId);
    var manifest = manifestResult.manifest;
    var client = manifestResult.client;

    if (manifest.audioOnly.isEmpty && manifest.muxed.isEmpty) {
      final fallbackResult = await _getFastManifest(videoId, requireMuxed: true);
      manifest = fallbackResult.manifest;
      client = fallbackResult.client;
    }

    final audioStreams = manifest.audioOnly.toList();
    StreamInfo? selected;

    if (audioStreams.isNotEmpty) {
      audioStreams.sort(
        (a, b) => b.bitrate.bitsPerSecond.compareTo(a.bitrate.bitsPerSecond),
      );
      final usable = audioStreams.where((s) => s.bitrate.bitsPerSecond > 0).toList();
      final pool = usable.isNotEmpty ? usable : audioStreams;

      switch (quality) {
        case StreamingAudioQuality.low:
          final aboveFloor = pool.where((s) => s.bitrate.bitsPerSecond >= 44000).toList();
          selected = (aboveFloor.isNotEmpty ? aboveFloor : pool).last;
          break;
        case StreamingAudioQuality.medium:
          selected = pool.reduce((best, item) {
            final bestDiff = (best.bitrate.bitsPerSecond - 132000).abs();
            final itemDiff = (item.bitrate.bitsPerSecond - 132000).abs();
            return itemDiff < bestDiff ? item : best;
          });
          break;
        case StreamingAudioQuality.high:
        case StreamingAudioQuality.auto:
          final aacHigh = pool
              .where(
                (s) =>
                    s.container.name.toLowerCase() == 'mp4' &&
                    s.bitrate.bitsPerSecond >= 110000,
              )
              .toList();
          selected = aacHigh.isNotEmpty ? aacHigh.first : pool.first;
          break;
      }
    } else if (manifest.muxed.isNotEmpty) {
      selected = manifest.muxed.sortByVideoQuality().last;
    }

    if (selected == null) {
      throw Exception('No se pudo obtener una URL de audio reproducible');
    }

    final ua = client.headers['User-Agent'] ??
        (client == kYoutubeVisionOsClient ? _kVisionOsUa : _kYoutubeAndroidUa);

    return PlaybackStreamInfo(
      videoId: videoId.value,
      streamUrl: selected.url.toString(),
      userAgent: ua,
      sizeBytes: selected.size.totalBytes,
    );
  }

  Future<PlaybackStreamInfo?> _fastDirectInnertubeAudio(
    String videoId,
    StreamingAudioQuality quality,
  ) async {
    try {
      final response = await _fastDirectHttp
          .post(
            Uri.parse(
              'https://youtubei.googleapis.com/youtubei/v1/player?prettyPrint=false',
            ),
            headers: const {
              'Content-Type': 'application/json',
              'User-Agent': _kAndroidVrUa,
            },
            body: jsonEncode({
              'context': {
                'client': {
                  'clientName': 'ANDROID_VR',
                  'clientVersion': '1.60.19',
                  'deviceMake': 'Oculus',
                  'deviceModel': 'Quest 3',
                  'androidSdkVersion': 32,
                  'osName': 'Android',
                  'osVersion': '12L',
                  'hl': 'en',
                  'gl': 'US',
                },
              },
              'videoId': videoId,
              'contentCheckOk': true,
              'racyCheckOk': true,
            }),
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      final root = jsonDecode(response.body);
      if (root is! Map<String, dynamic>) return null;

      final playability =
          root['playabilityStatus'] as Map<String, dynamic>?;
      if (playability?['status'] != 'OK') return null;

      final streamingData = root['streamingData'] as Map<String, dynamic>?;
      final rawAdaptive = streamingData?['adaptiveFormats'];
      if (rawAdaptive is! List || rawAdaptive.isEmpty) return null;

      final candidates = <_FastAudioFormat>[];
      for (final item in rawAdaptive) {
        if (item is! Map<String, dynamic>) continue;
        final mime = (item['mimeType'] as String? ?? '').toLowerCase();
        if (!mime.startsWith('audio/')) continue;
        final url = (item['url'] as String?)?.trim();
        if (url == null || url.isEmpty) continue;
        final bitrate = (item['bitrate'] as num?)?.toInt() ?? 0;
        final itag = (item['itag'] as num?)?.toInt() ?? 0;
        final contentLength =
            int.tryParse((item['contentLength'] ?? '').toString()) ?? 0;
        final audioTrack = item['audioTrack'] as Map<String, dynamic>?;
        final isDefaultTrack =
            audioTrack == null || audioTrack['audioIsDefault'] == true;
        final audioChannels = (item['audioChannels'] as num?)?.toInt() ?? 2;
        final isDrc = item['isDrc'] == true;
        candidates.add(
          _FastAudioFormat(
            itag: itag,
            url: url,
            mimeType: mime,
            bitrate: bitrate,
            contentLength: contentLength,
            audioChannels: audioChannels,
            isDefaultTrack: isDefaultTrack,
            isDrc: isDrc,
          ),
        );
      }
      if (candidates.isEmpty) return null;

      final defaultPool = candidates.where((c) => c.isDefaultTrack).toList();
      final primaryPool = defaultPool.isNotEmpty ? defaultPool : candidates;
      final stereoPool = primaryPool.where((c) => c.audioChannels <= 2).toList();
      final stereoOrPrimary = stereoPool.isNotEmpty ? stereoPool : primaryPool;
      final nonDrcPool = stereoOrPrimary.where((c) => !c.isDrc).toList();
      final pool = nonDrcPool.isNotEmpty ? nonDrcPool : stereoOrPrimary;
      pool.sort((a, b) => b.bitrate.compareTo(a.bitrate));

      _FastAudioFormat picked;
      switch (quality) {
        case StreamingAudioQuality.low:
          final aboveFloor = pool.where((s) => s.bitrate >= 44000).toList();
          picked = (aboveFloor.isNotEmpty ? aboveFloor : pool).last;
          break;
        case StreamingAudioQuality.medium:
          picked = pool.reduce((best, item) {
            final bestDiff = (best.bitrate - 128000).abs();
            final itemDiff = (item.bitrate - 128000).abs();
            return itemDiff < bestDiff ? item : best;
          });
          break;
        case StreamingAudioQuality.auto:
          final aac140 = pool.where(
            (s) => s.mimeType.startsWith('audio/mp4') && s.bitrate >= 96000,
          );
          if (aac140.isNotEmpty) {
            picked = aac140.first;
          } else {
            final opusFast = pool.where(
              (s) => s.mimeType.startsWith('audio/webm') && s.bitrate >= 90000,
            );
            picked = opusFast.isNotEmpty ? opusFast.first : pool.first;
          }
          break;
        case StreamingAudioQuality.high:
          picked = pool.first;
          break;
      }

      return PlaybackStreamInfo(
        videoId: videoId,
        streamUrl: picked.url,
        userAgent: _kAndroidVrUa,
        sizeBytes: picked.contentLength,
      );
    } catch (_) {
      return null;
    }
  }

  void close() {
    _yt.close();
    _httpClient.close();
  }
}

class _CachedPlaybackEntry {
  final PlaybackStreamInfo info;
  final DateTime expiresAt;
  const _CachedPlaybackEntry({required this.info, required this.expiresAt});
}

class _FastAudioFormat {
  final int itag;
  final String url;
  final String mimeType;
  final int bitrate;
  final int contentLength;
  final int audioChannels;
  final bool isDefaultTrack;
  final bool isDrc;

  const _FastAudioFormat({
    required this.itag,
    required this.url,
    required this.mimeType,
    required this.bitrate,
    required this.contentLength,
    required this.audioChannels,
    required this.isDefaultTrack,
    required this.isDrc,
  });
}

class PlaybackStreamInfo {
  final String videoId;
  final String streamUrl;
  final String userAgent;
  final int sizeBytes;

  const PlaybackStreamInfo({
    required this.videoId,
    required this.streamUrl,
    required this.userAgent,
    this.sizeBytes = 0,
  });
}

class YoutubeSearchMatch {
  final String url;
  final String title;
  final String author;
  final Duration? duration;

  const YoutubeSearchMatch({
    required this.url,
    required this.title,
    required this.author,
    this.duration,
  });
}

class _ManifestFetchResult {
  final StreamManifest manifest;
  final YoutubeApiClient client;
  const _ManifestFetchResult({required this.manifest, required this.client});
}

class _ParsedManifestOptions {
  final List<VideoQuality> availableQualities;
  final List<VideoStreamOption> videoOptions;
  final List<AudioStreamOption> audioOptions;
  final int? defaultAudioSizeBytes;
  final int? defaultVideoSizeBytes;

  const _ParsedManifestOptions({
    required this.availableQualities,
    required this.videoOptions,
    required this.audioOptions,
    this.defaultAudioSizeBytes,
    this.defaultVideoSizeBytes,
  });
}
