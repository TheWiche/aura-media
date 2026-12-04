import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/vyro_audio_track.dart';

enum YtMusicSearchFilter {
  all,
  songs,
  videos,
}

extension YtMusicSearchFilterExtension on YtMusicSearchFilter {
  String get label => switch (this) {
        YtMusicSearchFilter.all => 'Todo',
        YtMusicSearchFilter.songs => 'Canciones',
        YtMusicSearchFilter.videos => 'Videos',
      };
}

class YtMusicSearchPage {
  final List<VyroAudioTrack> tracks;
  final String? continuationToken;
  final bool isPartial;

  const YtMusicSearchPage({
    this.tracks = const [],
    this.continuationToken,
    this.isPartial = false,
  });
}

class _CachedSearchEntry {
  final YtMusicSearchPage page;
  final DateTime expiresAt;
  const _CachedSearchEntry({required this.page, required this.expiresAt});
}

YtMusicSearchPage _parseSearchPageIsolate(String body) {
  final json = jsonDecode(body);
  if (json is! Map<String, dynamic>) return const YtMusicSearchPage();
  return YtMusicService.parseSearchPageResponse(json);
}

class YtMusicCategory {
  final String id;
  final String label;
  final String searchQuery;

  const YtMusicCategory({
    required this.id,
    required this.label,
    required this.searchQuery,
  });
}

/// Innertube YouTube Music (`WEB_REMIX`) service modeled after Metrolist's
/// direct Innertube client: fast song/video search, continuation pagination,
/// and endless Up Next queues.
class YtMusicService {
  YtMusicService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  final Map<String, _CachedSearchEntry> _searchCache = {};
  DateTime? _lastWarmUpAt;

  static const String _baseUrl = 'https://music.youtube.com/youtubei/v1';
  static const String _songsSearchParams = 'EgWKAQIIAWoMEAMQBBAJEAoQBRAV';
  static const String _videosSearchParams = 'EgWKAQIQAWoMEAMQBBAJEAoQBRAV';
  static const Map<String, dynamic> _clientContext = {
    'client': {
      'clientName': 'WEB_REMIX',
      'clientVersion': '1.20250101.01.00',
      'hl': 'es',
      'gl': 'CO',
    },
  };

  static const List<YtMusicCategory> quickCategories = [
    YtMusicCategory(id: 'top', label: 'Éxitos hoy', searchQuery: 'top hits 2026 musica'),
    YtMusicCategory(id: 'urbano', label: 'Urbano & Reggaeton', searchQuery: 'reggaeton urbano exitos'),
    YtMusicCategory(id: 'pop', label: 'Pop Latino', searchQuery: 'pop latino musica'),
    YtMusicCategory(id: 'focus', label: 'Focus & Lo-Fi', searchQuery: 'lofi chill beats'),
    YtMusicCategory(id: 'workout', label: 'Gym & Energía', searchQuery: 'workout motivation music'),
    YtMusicCategory(id: 'rock', label: 'Rock & Alternativo', searchQuery: 'rock classics hits'),
  ];

  Map<String, String> get _headers => const {
        'Content-Type': 'application/json',
        'Origin': 'https://music.youtube.com',
        'Referer': 'https://music.youtube.com/',
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
      };

  /// Pre-warms TLS + HTTP keep-alive connection to music.youtube.com so the
  /// first user search skips cold handshake overhead.
  Future<void> warmUp() async {
    final now = DateTime.now();
    if (_lastWarmUpAt != null &&
        now.difference(_lastWarmUpAt!) < const Duration(minutes: 3)) {
      return;
    }
    _lastWarmUpAt = now;
    try {
      await _client
          .head(
            Uri.parse('https://music.youtube.com/generate_204'),
            headers: const {
              'User-Agent':
                  'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
            },
          )
          .timeout(const Duration(seconds: 3));
    } catch (_) {}
  }

  /// Streams progressive search waves as each Innertube batch returns (~0.5-0.8s
  /// for wave 1 instead of blocking until every page & filter finishes).
  Stream<YtMusicSearchPage> searchCatalogProgressive(
    String query, {
    YtMusicSearchFilter filter = YtMusicSearchFilter.all,
    bool Function()? isCancelled,
  }) async* {
    if (runtimeType != YtMusicService) {
      yield await searchCatalogPage(query, filter: filter);
      return;
    }

    final trimmed = query.trim();
    if (trimmed.isEmpty) return;

    final cacheKey = '${filter.name}:${trimmed.toLowerCase()}';
    final cached = _searchCache[cacheKey];
    if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
      yield cached.page;
      return;
    }

    try {
      if (filter == YtMusicSearchFilter.all) {
        final ctrl = StreamController<YtMusicSearchPage>();
        final merged = <VyroAudioTrack>[];
        final seenIds = <String>{};
        String? songsCont;
        String? videosCont;
        int remaining = 2;

        void onBatch(YtMusicSearchPage page, {required bool isSongs}) {
          if (isCancelled?.call() ?? false) {
            remaining--;
            if (remaining <= 0 && !ctrl.isClosed) ctrl.close();
            return;
          }
          if (isSongs) {
            songsCont = page.continuationToken ?? songsCont;
          } else {
            videosCont = page.continuationToken ?? videosCont;
          }
          bool addedAny = false;
          for (final t in page.tracks) {
            final key = t.effectiveVideoId ?? t.path;
            if (seenIds.add(key)) {
              merged.add(t);
              addedAny = true;
            }
          }
          remaining--;
          final stillFetching = remaining > 0;
          if (!ctrl.isClosed && (addedAny || (!stillFetching && merged.isNotEmpty))) {
            ctrl.add(
              YtMusicSearchPage(
                tracks: List<VyroAudioTrack>.unmodifiable(merged),
                continuationToken: songsCont ?? videosCont,
                isPartial: stillFetching,
              ),
            );
          }
          if (remaining <= 0 && !ctrl.isClosed) {
            ctrl.close();
          }
        }

        unawaited(
          _postSearchPage(query: trimmed, params: _songsSearchParams)
              .then((p) => onBatch(p, isSongs: true))
              .catchError((_) => onBatch(const YtMusicSearchPage(), isSongs: true)),
        );
        unawaited(
          _postSearchPage(query: trimmed, params: _videosSearchParams)
              .then((p) => onBatch(p, isSongs: false))
              .catchError((_) => onBatch(const YtMusicSearchPage(), isSongs: false)),
        );

        YtMusicSearchPage? lastPage;
        await for (final wave in ctrl.stream) {
          if (isCancelled?.call() ?? false) return;
          lastPage = wave;
          yield wave;
        }

        if (isCancelled?.call() ?? false) return;
        if (lastPage == null || lastPage.tracks.isEmpty) {
          final fallback = await _postSearchPage(query: trimmed);
          if (isCancelled?.call() ?? false) return;
          if (fallback.tracks.isNotEmpty) {
            _saveSearchCache(cacheKey, fallback);
          }
          yield fallback;
          return;
        }
        _saveSearchCache(
          cacheKey,
          YtMusicSearchPage(
            tracks: lastPage.tracks,
            continuationToken: lastPage.continuationToken,
            isPartial: false,
          ),
        );
        return;
      }

      final params = filter == YtMusicSearchFilter.videos
          ? _videosSearchParams
          : _songsSearchParams;
      final page1 = await _postSearchPage(query: trimmed, params: params);
      if (isCancelled?.call() ?? false) return;

      if (page1.tracks.isEmpty) {
        final fallback = await _postSearchPage(query: trimmed);
        if (isCancelled?.call() ?? false) return;
        if (fallback.tracks.isNotEmpty) {
          _saveSearchCache(cacheKey, fallback);
        }
        yield fallback;
        return;
      }

      final hasCont =
          page1.continuationToken != null && page1.continuationToken!.isNotEmpty;
      yield YtMusicSearchPage(
        tracks: page1.tracks,
        continuationToken: page1.continuationToken,
        isPartial: hasCont,
      );

      if (!hasCont) {
        _saveSearchCache(cacheKey, page1);
        return;
      }

      if (isCancelled?.call() ?? false) return;
      final page2 = await _postSearchPage(
        continuationToken: page1.continuationToken,
      );
      if (isCancelled?.call() ?? false) return;

      final combined = _appendUniqueTracks(page1.tracks, page2.tracks);
      final finalPage = YtMusicSearchPage(
        tracks: combined,
        continuationToken: page2.continuationToken ?? page1.continuationToken,
        isPartial: false,
      );
      _saveSearchCache(cacheKey, finalPage);
      yield finalPage;
    } catch (_) {
      return;
    }
  }

  void _saveSearchCache(String key, YtMusicSearchPage page) {
    if (page.tracks.isEmpty) return;
    if (_searchCache.length >= 30) {
      _searchCache.remove(_searchCache.keys.first);
    }
    _searchCache[key] = _CachedSearchEntry(
      page: YtMusicSearchPage(
        tracks: page.tracks,
        continuationToken: page.continuationToken,
        isPartial: false,
      ),
      expiresAt: DateTime.now().add(const Duration(minutes: 5)),
    );
  }

  static List<VyroAudioTrack> _appendUniqueTracks(
    List<VyroAudioTrack> base,
    List<VyroAudioTrack> extra,
  ) {
    final seen = <String>{};
    final out = <VyroAudioTrack>[];
    for (final t in base) {
      if (seen.add(t.effectiveVideoId ?? t.path)) {
        out.add(t);
      }
    }
    for (final t in extra) {
      if (seen.add(t.effectiveVideoId ?? t.path)) {
        out.add(t);
      }
    }
    return out;
  }

  /// Searches YT Music catalog with filter support & continuation pagination.
  Future<YtMusicSearchPage> searchCatalogPage(
    String query, {
    YtMusicSearchFilter filter = YtMusicSearchFilter.all,
    String? continuationToken,
  }) async {
    if (continuationToken != null && continuationToken.isNotEmpty) {
      try {
        return await _postSearchPage(continuationToken: continuationToken);
      } catch (_) {
        return const YtMusicSearchPage();
      }
    }

    final trimmed = query.trim();
    if (trimmed.isEmpty) return const YtMusicSearchPage();

    try {
      if (filter == YtMusicSearchFilter.all) {
        final results = await Future.wait([
          _postSearchPage(query: trimmed, params: _songsSearchParams),
          _postSearchPage(query: trimmed, params: _videosSearchParams),
        ]);
        final songsPage = results[0];
        final videosPage = results[1];
        final merged = _mergeUniqueTracks([songsPage.tracks, videosPage.tracks]);
        if (merged.isNotEmpty) {
          return YtMusicSearchPage(
            tracks: merged,
            continuationToken: songsPage.continuationToken ?? videosPage.continuationToken,
          );
        }
        return await _postSearchPage(query: trimmed);
      }

      final params = filter == YtMusicSearchFilter.videos
          ? _videosSearchParams
          : _songsSearchParams;
      final page1 = await _postSearchPage(query: trimmed, params: params);
      if (page1.tracks.isEmpty) {
        return await _postSearchPage(query: trimmed);
      }

      // Auto-fetch page 2 immediately if page 1 has continuation so users get ~40 items upfront
      if (page1.continuationToken != null) {
        final page2 = await _postSearchPage(
          continuationToken: page1.continuationToken,
        );
        final merged = _mergeUniqueTracks([page1.tracks, page2.tracks]);
        return YtMusicSearchPage(
          tracks: merged,
          continuationToken: page2.continuationToken ?? page1.continuationToken,
        );
      }
      return page1;
    } catch (_) {
      return const YtMusicSearchPage();
    }
  }

  /// Backward-compatible wrapper returning up to [limit] tracks.
  Future<List<VyroAudioTrack>> searchSongs(
    String query, {
    int limit = 40,
  }) async {
    final page = await searchCatalogPage(
      query,
      filter: YtMusicSearchFilter.songs,
    );
    return page.tracks.take(limit).toList();
  }

  Future<YtMusicSearchPage> _postSearchPage({
    String? query,
    String? params,
    String? continuationToken,
  }) async {
    final payload = <String, dynamic>{
      'context': _clientContext,
      if (continuationToken != null && continuationToken.isNotEmpty)
        'continuation': continuationToken
      else ...{
        'query': query ?? '',
        'params': ?params,
      },
    };
    final response = await _client
        .post(
          Uri.parse('$_baseUrl/search?prettyPrint=false'),
          headers: _headers,
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 10));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      return const YtMusicSearchPage();
    }
    if (response.body.length > 24576) {
      return compute(_parseSearchPageIsolate, response.body);
    }
    final json = jsonDecode(response.body);
    if (json is! Map<String, dynamic>) return const YtMusicSearchPage();
    return parseSearchPageResponse(json);
  }

  static List<VyroAudioTrack> _mergeUniqueTracks(
    List<List<VyroAudioTrack>> groups,
  ) {
    final seen = <String>{};
    final out = <VyroAudioTrack>[];
    final maxLen = groups.fold<int>(
      0,
      (prev, g) => g.length > prev ? g.length : prev,
    );
    for (int i = 0; i < maxLen; i++) {
      for (final g in groups) {
        if (i >= g.length) continue;
        final t = g[i];
        final key = t.effectiveVideoId ?? t.path;
        if (seen.add(key)) {
          out.add(t);
        }
      }
    }
    return out;
  }

  /// Fetches YT Music Up Next radio recommendations for a seed [videoId].
  Future<List<VyroAudioTrack>> getUpNext(
    String videoId, {
    int limit = 20,
  }) async {
    final vid = videoId.trim();
    if (vid.isEmpty) return const [];

    try {
      final response = await _client
          .post(
            Uri.parse('$_baseUrl/next?prettyPrint=false'),
            headers: _headers,
            body: jsonEncode({
              'context': _clientContext,
              'videoId': vid,
              'isAudioOnly': true,
            }),
          )
          .timeout(const Duration(seconds: 10));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return const [];
      }
      final json = jsonDecode(response.body);
      if (json is! Map<String, dynamic>) return const [];
      return parseUpNextResponse(json, excludeVideoId: vid).take(limit).toList();
    } catch (_) {
      return const [];
    }
  }

  /// Parses both tracks and continuation token out of Innertube `/search` JSON
  /// in a single tree traversal.
  static YtMusicSearchPage parseSearchPageResponse(Map<String, dynamic> root) {
    final renderers = <Map<String, dynamic>>[];
    final contHolders = <Map<String, dynamic>>[];
    _collectSearchNodes(root, renderers, contHolders);

    final seen = <String>{};
    final tracks = <VyroAudioTrack>[];
    for (final r in renderers) {
      final track = _parseResponsiveListItem(r);
      if (track == null) continue;
      final vid = track.effectiveVideoId;
      if (vid == null || !seen.add(vid)) continue;
      tracks.add(track);
    }

    String? token;
    for (final c in contHolders) {
      final candidate = (c['continuation'] as String?)?.trim();
      if (candidate != null && candidate.isNotEmpty) {
        token = candidate;
        break;
      }
    }
    return YtMusicSearchPage(tracks: tracks, continuationToken: token);
  }

  static void _collectSearchNodes(
    dynamic node,
    List<Map<String, dynamic>> renderersOut,
    List<Map<String, dynamic>> contOut,
  ) {
    if (node is Map<String, dynamic>) {
      final item = node['musicResponsiveListItemRenderer'];
      if (item is Map<String, dynamic>) {
        renderersOut.add(item);
      }
      final cont = node['nextContinuationData'];
      if (cont is Map<String, dynamic>) {
        contOut.add(cont);
      }
      for (final value in node.values) {
        _collectSearchNodes(value, renderersOut, contOut);
      }
    } else if (node is List) {
      for (final item in node) {
        _collectSearchNodes(item, renderersOut, contOut);
      }
    }
  }

  /// Parses `musicResponsiveListItemRenderer` objects out of Innertube `/search` JSON.
  static List<VyroAudioTrack> parseSearchSongsResponse(Map<String, dynamic> root) {
    final renderers = <Map<String, dynamic>>[];
    _collectMapsByKey(root, 'musicResponsiveListItemRenderer', renderers);

    final seen = <String>{};
    final tracks = <VyroAudioTrack>[];

    for (final r in renderers) {
      final track = _parseResponsiveListItem(r);
      if (track == null) continue;
      final vid = track.effectiveVideoId;
      if (vid == null || !seen.add(vid)) continue;
      tracks.add(track);
    }
    return tracks;
  }

  /// Parses `playlistPanelVideoRenderer` entries out of Innertube `/next` JSON.
  static List<VyroAudioTrack> parseUpNextResponse(
    Map<String, dynamic> root, {
    String? excludeVideoId,
  }) {
    final renderers = <Map<String, dynamic>>[];
    _collectMapsByKey(root, 'playlistPanelVideoRenderer', renderers);

    final seen = <String>{};
    if (excludeVideoId != null && excludeVideoId.isNotEmpty) {
      seen.add(excludeVideoId);
    }
    final tracks = <VyroAudioTrack>[];

    for (final r in renderers) {
      final track = _parsePlaylistPanelVideo(r);
      if (track == null) continue;
      final vid = track.effectiveVideoId;
      if (vid == null || !seen.add(vid)) continue;
      tracks.add(track);
    }
    return tracks;
  }

  static VyroAudioTrack? _parseResponsiveListItem(Map<String, dynamic> r) {
    String? videoId = _readString(r, ['playlistItemData', 'videoId']);
    videoId ??= _readString(
      r,
      ['overlay', 'musicItemThumbnailOverlayRenderer', 'content', 'musicPlayButtonRenderer', 'playNavigationEndpoint', 'watchEndpoint', 'videoId'],
    );
    videoId ??= _readString(
      r,
      ['navigationEndpoint', 'watchEndpoint', 'videoId'],
    );
    if (videoId == null || videoId.isEmpty) return null;

    final flexCols = r['flexColumns'];
    String title = '';
    String? artist;
    String? album;
    int durationMs = 0;

    if (flexCols is List && flexCols.isNotEmpty) {
      final col0 = flexCols[0];
      title = _extractRunsText(
        col0 is Map ? col0['musicResponsiveListItemFlexColumnRenderer'] : null,
      );

      if (flexCols.length > 1) {
        final col1 = flexCols[1];
        final runs = _extractRunsList(
          col1 is Map ? col1['musicResponsiveListItemFlexColumnRenderer'] : null,
        );
        final parts = <String>[];
        for (final run in runs) {
          final text = (run['text'] as String? ?? '').trim();
          if (text.isEmpty || text == '•' || text == '&' || text == ',') {
            continue;
          }
          if (_looksLikeDuration(text)) {
            durationMs = parseDurationLabelToMs(text);
          } else if (!_isCategoryLabel(text)) {
            parts.add(text);
          }
        }
        if (parts.isNotEmpty) {
          artist = parts.first;
        }
        if (parts.length > 1) {
          album = parts[1];
        }
      }
    }

    if (title.isEmpty) return null;

    if (durationMs == 0) {
      final fixedCols = r['fixedColumns'];
      if (fixedCols is List && fixedCols.isNotEmpty) {
        final col0 = fixedCols[0];
        final durText = _extractRunsText(
          col0 is Map ? col0['musicResponsiveListItemFixedColumnRenderer'] : null,
        );
        if (_looksLikeDuration(durText)) {
          durationMs = parseDurationLabelToMs(durText);
        }
      }
    }

    final thumbUrl = _extractBestThumbnail(
      _readMap(r, ['thumbnail', 'musicThumbnailRenderer', 'thumbnail']),
    );

    return VyroAudioTrack(
      path: 'ytm://$videoId',
      videoId: videoId,
      title: title,
      artist: artist,
      album: album,
      durationMs: durationMs,
      thumbnailUrl: thumbUrl,
      isOnlineTrack: true,
    );
  }

  static VyroAudioTrack? _parsePlaylistPanelVideo(Map<String, dynamic> r) {
    final videoId = (r['videoId'] as String?)?.trim() ??
        _readString(r, ['navigationEndpoint', 'watchEndpoint', 'videoId']);
    if (videoId == null || videoId.isEmpty) return null;

    final title = _extractRunsTextFromRunsHolder(r['title']);
    if (title.isEmpty) return null;

    final bylineRuns = _extractRunsRawList(r['shortBylineText']) ??
        _extractRunsRawList(r['longBylineText']);
    String? artist;
    if (bylineRuns != null) {
      for (final run in bylineRuns) {
        final t = (run['text'] as String? ?? '').trim();
        if (t.isNotEmpty && t != '•' && !_looksLikeDuration(t)) {
          artist = t;
          break;
        }
      }
    }

    final durText = _extractRunsTextFromRunsHolder(r['lengthText']);
    final durationMs =
        _looksLikeDuration(durText) ? parseDurationLabelToMs(durText) : 0;
    final thumbUrl = _extractBestThumbnail(r['thumbnail'] as Map<String, dynamic>?);

    return VyroAudioTrack(
      path: 'ytm://$videoId',
      videoId: videoId,
      title: title,
      artist: artist,
      durationMs: durationMs,
      thumbnailUrl: thumbUrl,
      isOnlineTrack: true,
    );
  }

  static void _collectMapsByKey(
    dynamic node,
    String targetKey,
    List<Map<String, dynamic>> out,
  ) {
    if (node is Map<String, dynamic>) {
      final candidate = node[targetKey];
      if (candidate is Map<String, dynamic>) {
        out.add(candidate);
      }
      for (final value in node.values) {
        _collectMapsByKey(value, targetKey, out);
      }
    } else if (node is List) {
      for (final item in node) {
        _collectMapsByKey(item, targetKey, out);
      }
    }
  }

  static String? _readString(Map<String, dynamic> map, List<String> path) {
    dynamic cur = map;
    for (final key in path) {
      if (cur is Map && cur.containsKey(key)) {
        cur = cur[key];
      } else {
        return null;
      }
    }
    return cur is String ? cur.trim() : null;
  }

  static Map<String, dynamic>? _readMap(
    Map<String, dynamic> map,
    List<String> path,
  ) {
    dynamic cur = map;
    for (final key in path) {
      if (cur is Map && cur.containsKey(key)) {
        cur = cur[key];
      } else {
        return null;
      }
    }
    return cur is Map<String, dynamic> ? cur : null;
  }

  static String _extractRunsText(dynamic renderer) {
    if (renderer is! Map) return '';
    return _extractRunsTextFromRunsHolder(renderer['text']);
  }

  static String _extractRunsTextFromRunsHolder(dynamic textHolder) {
    final runs = _extractRunsRawList(textHolder);
    if (runs == null) {
      if (textHolder is Map && textHolder['simpleText'] is String) {
        return (textHolder['simpleText'] as String).trim();
      }
      return '';
    }
    return runs
        .map((e) => (e['text'] as String? ?? ''))
        .join()
        .trim();
  }

  static List<Map<String, dynamic>> _extractRunsList(dynamic renderer) {
    if (renderer is! Map) return const [];
    return _extractRunsRawList(renderer['text']) ?? const [];
  }

  static List<Map<String, dynamic>>? _extractRunsRawList(dynamic textHolder) {
    if (textHolder is! Map) return null;
    final runs = textHolder['runs'];
    if (runs is! List) return null;
    return runs.whereType<Map<String, dynamic>>().toList();
  }

  static String? _extractBestThumbnail(Map<String, dynamic>? thumbnailMap) {
    if (thumbnailMap == null) return null;
    final thumbs = thumbnailMap['thumbnails'];
    if (thumbs is! List || thumbs.isEmpty) return null;
    Map<String, dynamic>? best;
    int bestWidth = -1;
    for (final item in thumbs) {
      if (item is Map<String, dynamic>) {
        final w = (item['width'] as num?)?.toInt() ?? 0;
        if (w >= bestWidth) {
          bestWidth = w;
          best = item;
        }
      }
    }
    final url = (best?['url'] as String?)?.trim();
    if (url == null || url.isEmpty) return null;
    if (url.startsWith('//')) return 'https:$url';
    return url;
  }

  static bool _looksLikeDuration(String text) {
    return RegExp(r'^\d{1,2}(:\d{2}){1,2}$').hasMatch(text.trim());
  }

  static bool _isCategoryLabel(String text) {
    final lower = text.toLowerCase();
    return lower == 'song' ||
        lower == 'canción' ||
        lower == 'video' ||
        lower == 'album' ||
        lower == 'álbum' ||
        lower == 'single' ||
        lower == 'ep' ||
        lower.contains('plays') ||
        lower.contains('reproducciones') ||
        lower.contains('views') ||
        lower.contains('vistas');
  }

  static int parseDurationLabelToMs(String text) {
    final parts = text.trim().split(':');
    if (parts.length < 2 || parts.length > 3) return 0;
    try {
      final nums = parts.map(int.parse).toList();
      if (nums.length == 2) {
        return (nums[0] * 60 + nums[1]) * 1000;
      }
      return (nums[0] * 3600 + nums[1] * 60 + nums[2]) * 1000;
    } catch (_) {
      return 0;
    }
  }
}
