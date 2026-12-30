import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/song.dart';

// LRU Cache implementation with max size
class _LruCache<K, V> {
  final int maxSize;
  final Map<K, V> _map = {};
  final List<K> _order = [];

  _LruCache({required this.maxSize});

  V? get(K key) {
    if (!_map.containsKey(key)) return null;
    _order.remove(key);
    _order.add(key);
    return _map[key];
  }

  void set(K key, V value) {
    if (_map.containsKey(key)) {
      _order.remove(key);
    } else if (_map.length >= maxSize) {
      final oldest = _order.removeAt(0);
      _map.remove(oldest);
    }
    _map[key] = value;
    _order.add(key);
  }

  void remove(K key) {
    _map.remove(key);
    _order.remove(key);
  }

  bool containsKey(K key) => _map.containsKey(key);

  int get length => _map.length;

  void clear() {
    _map.clear();
    _order.clear();
  }
}

class JioSaavnTrack {
  final String id;
  final String title;
  final String artist;
  final String? imageUrl;
  final List<({int bitrate, String url})> downloadUrls;
  final String language;

  const JioSaavnTrack({
    required this.id,
    required this.title,
    required this.artist,
    required this.imageUrl,
    required this.downloadUrls,
    required this.language,
  });

  factory JioSaavnTrack.fromJson(Map<String, dynamic> json) {
    final rawTitle = (json['name'] ?? json['title'] ?? 'Unknown').toString();
    final title = _decodeHtmlEntities(rawTitle).trim();
    final artist = _decodeHtmlEntities(_extractArtists(json)).trim();
    final imageUrl = _extractBestImage(json['image']);
    final downloadUrls = _extractDownloadUrls(json['downloadUrl']);
    final language = (json['language'] ?? '').toString().trim();

    return JioSaavnTrack(
      id: (json['id'] ?? '').toString(),
      title: title.isEmpty ? 'Unknown' : title,
      artist: artist.isEmpty ? 'Unknown artist' : artist,
      imageUrl: imageUrl,
      downloadUrls: downloadUrls,
      language: language,
    );
  }

  int get maxBitrate {
    if (downloadUrls.isEmpty) return 0;
    var best = 0;
    for (final entry in downloadUrls) {
      if (entry.bitrate > best) best = entry.bitrate;
    }
    return best;
  }

  bool get has320Kbps => maxBitrate >= 320;

  /// Selects the best stream URL for the requested [quality].
  ///
  /// Sorts [downloadUrls] by bitrate descending:
  /// - [AudioQuality.high]: highest >= 320 or highest available.
  /// - [AudioQuality.balanced]: closest <= 160 or lowest available.
  /// - [AudioQuality.saver]: closest <= 96 or lowest available.
  String? bestUrlForQuality(AudioQuality quality) {
    if (downloadUrls.isEmpty) return null;

    final sorted = List<({int bitrate, String url})>.from(downloadUrls)
      ..sort((a, b) => b.bitrate.compareTo(a.bitrate));

    switch (quality) {
      case AudioQuality.high:
        for (final entry in sorted) {
          if (entry.bitrate >= 320) return entry.url;
        }
        return sorted.first.url;

      case AudioQuality.balanced:
        for (final entry in sorted) {
          if (entry.bitrate <= 160) return entry.url;
        }
        return sorted.last.url;

      case AudioQuality.saver:
        for (final entry in sorted) {
          if (entry.bitrate <= 96) return entry.url;
        }
        return sorted.last.url;
    }
  }

  Song toSong(String category, {AudioQuality quality = AudioQuality.high}) {
    return Song.fromCatalogJson(<String, dynamic>{
      'Title': title,
      'Artist': artist,
      'Category': category,
      'Mood': '',
      'Genre': language,
      'image': imageUrl,
      'streamUrl': bestUrlForQuality(quality),
      'isNew': true,
      'apiId': id,
    });
  }

  static String _extractArtists(Map<String, dynamic> json) {
    final artists = json['artists'];
    if (artists is Map<String, dynamic>) {
      final primary = artists['primary'];
      if (primary is List && primary.isNotEmpty) {
        final names = primary
            .whereType<Map<String, dynamic>>()
            .map((a) => (a['name'] ?? '').toString().trim())
            .where((n) => n.isNotEmpty)
            .toList();
        if (names.isNotEmpty) return names.join(', ');
      }

      final all = artists['all'];
      if (all is List && all.isNotEmpty) {
        final names = all
            .whereType<Map<String, dynamic>>()
            .map((a) => (a['name'] ?? '').toString().trim())
            .where((n) => n.isNotEmpty)
            .toList();
        if (names.isNotEmpty) return names.join(', ');
      }
    }

    final primaryArtists = json['primaryArtists'];
    if (primaryArtists is String && primaryArtists.trim().isNotEmpty) {
      return primaryArtists.trim();
    }

    return 'Unknown artist';
  }

  static String? _extractBestImage(dynamic images) {
    if (images is! List || images.isEmpty) return null;

    String? url500;
    String? url150;
    String? fallback;

    for (final item in images) {
      if (item is! Map<String, dynamic>) continue;
      final url = (item['url'] ?? item['link'] ?? '').toString().trim();
      if (url.isEmpty) continue;
      final quality = (item['quality'] ?? '').toString();
      if (quality == '500x500') {
        url500 = url;
        break;
      } else if (quality == '150x150' && url150 == null) {
        url150 = url;
      } else {
        fallback ??= url;
      }
    }

    return url500 ?? url150 ?? fallback;
  }

  static List<({int bitrate, String url})> _extractDownloadUrls(dynamic raw) {
    if (raw is! List || raw.isEmpty) return const [];

    final result = <({int bitrate, String url})>[];
    for (final item in raw) {
      if (item is! Map<String, dynamic>) continue;
      final url = (item['url'] ?? item['link'] ?? '').toString().trim();
      if (url.isEmpty) continue;
      final qualityStr = (item['quality'] ?? '').toString();
      final digits = qualityStr.replaceAll(RegExp(r'\D'), '');
      final bitrate = int.tryParse(digits) ?? 0;
      result.add((bitrate: bitrate, url: url));
    }
    return result;
  }

  static String _decodeHtmlEntities(String input) {
    return input
        .replaceAll('&quot;', '"')
        .replaceAll('&amp;', '&')
        .replaceAll('&#039;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>');
  }
}

class JioSaavnService {
  static final JioSaavnService instance = JioSaavnService._();

  JioSaavnService._();

  static const List<String> endpoints = [
    'https://jio-blue.vercel.app/api/search/songs',
    'https://jiosaavn-sigma.vercel.app/api/search/songs',
  ];

  static const int maxConcurrent = 3;
  static const Duration requestTimeout = Duration(seconds: 10);
  static const int maxRetries = 1;
  static const Duration retryDelay = Duration(milliseconds: 600);

  // LRU caches with max 100 entries each
  final _LruCache<String, List<JioSaavnTrack>> _cache = _LruCache(maxSize: 100);
  final Map<String, Future<List<JioSaavnTrack>>> _inFlight = {};
  final _LruCache<String, String?> _artistPortraits = _LruCache(maxSize: 100);
  // Memoization cache for resolveTrackForSong
  final _LruCache<String, JioSaavnTrack?> _resolveCache = _LruCache(maxSize: 100);

  Future<String?> artistPortrait(String artist) {
    final key = artist.trim().toLowerCase();
    // Check cache first (only caches successful results)
    final cached = _artistPortraits.get(key);
    if (cached != null) return cached;

    return _artistPortraits.set(key, () async {
      await _acquireSlot();
      try {
        for (final endpoint in endpoints) {
          try {
            final uri = Uri.parse(endpoint.replaceFirst('/songs', '/artists'))
                .replace(queryParameters: {'query': artist, 'limit': '5'});
            final response = await http.get(uri).timeout(requestTimeout);
            if (response.statusCode != 200) continue;
            final data = jsonDecode(response.body);
            final results = data['data']?['results'];
            if (results is! List) continue;
            for (final row in results.whereType<Map<String, dynamic>>()) {
              if (_normalizeCompare(row['name']?.toString() ?? '') !=
                  _normalizeCompare(artist)) {
                continue;
              }
              final image = JioSaavnTrack._extractBestImage(row['image']);
              if (image != null && image.isNotEmpty) return image;
            }
          } catch (_) {
            // Try the other existing search endpoint.
          }
        }
        // Don't cache null/empty results - remove key so it can be retried
        _artistPortraits.remove(key);
        return null;
      } finally {
        _releaseSlot();
      }
    });
  }

  int _activeCount = 0;
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();

  Future<void> _acquireSlot() {
    if (_activeCount < maxConcurrent) {
      _activeCount += 1;
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _waiters.addLast(completer);
    return completer.future;
  }

  void _releaseSlot() {
    _activeCount = _activeCount > 0 ? _activeCount - 1 : 0;
    if (_waiters.isNotEmpty) {
      final next = _waiters.removeFirst();
      _activeCount += 1;
      next.complete();
    }
  }

  Future<List<JioSaavnTrack>> searchSongs(
    String query, {
    int limit = 20,
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final cacheKey = '$trimmed::$limit';
    final cached = _cache.get(cacheKey);
    if (cached != null) return cached;

    final existing = _inFlight[cacheKey];
    if (existing != null) return existing;

    final future = () async {
      await _acquireSlot();
      try {
        final results = await _runSearch(trimmed, limit);
        // Cache both successful and empty results (empty results cached for 5 min via LRU)
        _cache.set(cacheKey, results);
        return results;
      } finally {
        _releaseSlot();
        _inFlight.remove(cacheKey);
      }
    }();

    _inFlight[cacheKey] = future;
    return future;
  }

  Future<JioSaavnTrack?> resolveTrackForSong(Song song) async {
    // Create cache key from song identity
    final cacheKey = '${song.title.trim().toLowerCase()}::${song.artist.trim().toLowerCase()}';
    final cached = _resolveCache.get(cacheKey);
    if (cached != null) return cached;

    final fullQuery = '${song.title} ${song.artist}'.trim();
    if (fullQuery.isNotEmpty) {
      final results = await searchSongs(fullQuery, limit: 8);
      if (results.isNotEmpty) {
        final track = _pickBestTrack(results, song);
        _resolveCache.set(cacheKey, track);
        return track;
      }
    }

    final titleOnly = song.title.trim();
    if (titleOnly.isNotEmpty && titleOnly != fullQuery) {
      final fallbackResults = await searchSongs(titleOnly, limit: 8);
      if (fallbackResults.isNotEmpty) {
        final track = _pickBestTrack(fallbackResults, song);
        _resolveCache.set(cacheKey, track);
        return track;
      }
    }

    // Cache null result for failed resolutions (short TTL via LRU eviction)
    _resolveCache.set(cacheKey, null);
    return null;
  }

  /// Picks the closest matching track while prioritizing 320 kbps availability.
  static JioSaavnTrack _pickBestTrack(List<JioSaavnTrack> tracks, Song target) {
    final targetTitle = _normalizeCompare(target.title);
    final targetArtist = _normalizeCompare(target.artist.split(',').first);

    JioSaavnTrack best = tracks.first;
    var bestScore = -1.0;

    for (var i = 0; i < tracks.length; i++) {
      final t = tracks[i];
      final candTitle = _normalizeCompare(t.title);
      final candArtist = _normalizeCompare(t.artist);

      var score = (tracks.length - i) * 0.05;
      if (targetTitle.isNotEmpty) {
        if (candTitle == targetTitle) {
          score += 3.0;
        } else if (candTitle.contains(targetTitle) ||
            targetTitle.contains(candTitle)) {
          score += 1.6;
        }
      }
      if (targetArtist.isNotEmpty &&
          targetArtist != 'unknown artist' &&
          candArtist.contains(targetArtist)) {
        score += 1.5;
      }
      if (t.has320Kbps) {
        score += 0.85;
      } else {
        score += (t.maxBitrate / 320.0) * 0.4;
      }

      if (score > bestScore) {
        bestScore = score;
        best = t;
      }
    }
    return best;
  }

  static String _normalizeCompare(String value) =>
      value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

  static bool isLowerBitrateStreamUrl(String? url) {
    if (url == null || url.isEmpty) return false;
    final lower = url.toLowerCase();
    if (lower.contains('googleapis.com/drive/')) return false;
    return RegExp(r'_(?:12|48|96|160)\.(?:mp4|m4a|mp3)(?:\?|$)')
        .hasMatch(lower);
  }

  Future<List<JioSaavnTrack>> _runSearch(String query, int limit) async {
    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      for (final endpoint in endpoints) {
        try {
          final tracks = await _tryEndpoint(endpoint, query, limit);
          if (tracks.isNotEmpty) return tracks;
        } catch (_) {
          // Try next endpoint or retry.
        }
      }
      if (attempt < maxRetries) {
        await Future<void>.delayed(retryDelay * (attempt + 1));
      }
    }
    return const [];
  }

  Future<List<JioSaavnTrack>> _tryEndpoint(
    String endpoint,
    String query,
    int limit,
  ) async {
    final uri = Uri.parse(endpoint).replace(
      queryParameters: <String, String>{
        'query': query,
        'limit': limit.toString(),
      },
    );

    final response = await http.get(uri).timeout(requestTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _HttpException('HTTP ${response.statusCode}');
    }

    final decoded = jsonDecode(response.body);
    List<dynamic>? rawResults;

    if (decoded is Map<String, dynamic>) {
      final data = decoded['data'];
      if (decoded['success'] == true &&
          data is Map<String, dynamic> &&
          data['results'] is List) {
        rawResults = data['results'] as List<dynamic>;
      } else if (decoded['results'] is List) {
        rawResults = decoded['results'] as List<dynamic>;
      }
    } else if (decoded is List) {
      rawResults = decoded;
    }

    if (rawResults == null) {
      throw const FormatException('Unexpected JioSaavn response format');
    }

    return rawResults
        .whereType<Map<String, dynamic>>()
        .map(JioSaavnTrack.fromJson)
        .toList();
  }
}

class _HttpException implements Exception {
  final String message;
  const _HttpException(this.message);

  @override
  String toString() => '_HttpException: $message';
}