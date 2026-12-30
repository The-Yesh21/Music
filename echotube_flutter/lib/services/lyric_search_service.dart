import 'dart:convert';

import 'package:http/http.dart' as http;

class LyricMatchResult {
  const LyricMatchResult({
    required this.title,
    required this.artist,
    required this.source,
    this.matchedLine,
  });

  final String title;
  final String artist;
  final String source;
  final String? matchedLine;
}

/// Resolves partial lyric snippets to canonical Song Title + Artist via LRCLIB
/// (no API key required) with an optional Genius API fallback if configured.
class LyricSearchService {
  LyricSearchService._();

  static final LyricSearchService instance = LyricSearchService._();

  static const String geniusAccessToken =
      String.fromEnvironment('GENIUS_ACCESS_TOKEN');

  static const Duration _timeout = Duration(seconds: 8);
  static const Map<String, String> _lrclibHeaders = {
    'User-Agent': 'EchoTube/1.0 (https://music-53zs.vercel.app)',
    'Accept': 'application/json',
  };

  Future<List<LyricMatchResult>> searchByLyrics(String snippet) async {
    final trimmed = snippet.trim();
    if (trimmed.isEmpty) return const [];

    final results = <LyricMatchResult>[];
    final seen = <String>{};

    void addAll(List<LyricMatchResult> items) {
      for (final item in items) {
        final key =
            '${item.title.toLowerCase()}::${item.artist.toLowerCase()}';
        if (seen.add(key)) {
          results.add(item);
        }
      }
    }

    try {
      final lrclib = await _queryLrcLib(trimmed);
      addAll(lrclib);
    } catch (e) {
      debugPrint('LyricSearch: LRCLIB query failed: $e');
    }

    if (results.length < 3 && geniusAccessToken.trim().isNotEmpty) {
      try {
        final genius = await _queryGenius(trimmed, geniusAccessToken.trim());
        addAll(genius);
      } catch (e) {
        debugPrint('LyricSearch: Genius query failed: $e');
      }
    }

    return results;
  }

  Future<List<LyricMatchResult>> _queryLrcLib(String query) async {
    final uri = Uri.https('lrclib.net', '/api/search', <String, String>{
      'q': query,
    });
    final res = await http.get(uri, headers: _lrclibHeaders).timeout(_timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return const [];
    }
    return parseLrcLibResponse(res.body, query: query);
  }

  Future<List<LyricMatchResult>> _queryGenius(
    String query,
    String accessToken,
  ) async {
    final uri = Uri.https('api.genius.com', '/search', <String, String>{
      'q': query,
    });
    final res = await http
        .get(
          uri,
          headers: <String, String>{
            'Authorization': 'Bearer $accessToken',
            'Accept': 'application/json',
          },
        )
        .timeout(_timeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      return const [];
    }
    return parseGeniusResponse(res.body);
  }

  static List<LyricMatchResult> parseLrcLibResponse(
    String body, {
    String query = '',
  }) {
    final decoded = jsonDecode(body);
    if (decoded is! List) return const [];

    final normQuery = _normalize(query);
    final queryWords =
        normQuery.split(' ').where((w) => w.length >= 2).toSet();

    final ranked = <({LyricMatchResult item, double score})>[];
    for (final raw in decoded) {
      if (raw is! Map<String, dynamic>) continue;
      final title = (raw['trackName'] ?? raw['name'] ?? '').toString().trim();
      final artist = (raw['artistName'] ?? '').toString().trim();
      if (title.isEmpty || artist.isEmpty) continue;

      final plainLyrics =
          '${raw['plainLyrics'] ?? ''} ${raw['syncedLyrics'] ?? ''}';
      final normLyrics = _normalize(plainLyrics);
      final normMeta = _normalize('$title $artist');

      var score = 0.0;
      if (normQuery.isNotEmpty && normLyrics.contains(normQuery)) {
        score += 10.0;
      }
      if (normQuery.isNotEmpty && normMeta.contains(normQuery)) {
        score += 4.0;
      }
      for (final word in queryWords) {
        if (normLyrics.contains(word)) score += 1.2;
        if (normMeta.contains(word)) score += 0.8;
      }

      String? matchedLine;
      if (raw['plainLyrics'] is String && queryWords.isNotEmpty) {
        for (final line in (raw['plainLyrics'] as String).split('\n')) {
          final normLine = _normalize(line);
          if (normQuery.isNotEmpty && normLine.contains(normQuery)) {
            matchedLine = line.trim();
            break;
          }
        }
      }

      ranked.add((
        item: LyricMatchResult(
          title: title,
          artist: artist,
          source: 'LRCLIB',
          matchedLine: matchedLine,
        ),
        score: score,
      ));
    }

    ranked.sort((a, b) => b.score.compareTo(a.score));
    return ranked.take(6).map((e) => e.item).toList();
  }

  static List<LyricMatchResult> parseGeniusResponse(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) return const [];
    final response = decoded['response'];
    if (response is! Map<String, dynamic>) return const [];
    final hits = response['hits'];
    if (hits is! List) return const [];

    final out = <LyricMatchResult>[];
    for (final hit in hits) {
      if (hit is! Map<String, dynamic>) continue;
      final result = hit['result'];
      if (result is! Map<String, dynamic>) continue;
      final title = (result['title'] ?? '').toString().trim();
      final primaryArtist = result['primary_artist'];
      final artist = primaryArtist is Map<String, dynamic>
          ? (primaryArtist['name'] ?? '').toString().trim()
          : (result['artist_names'] ?? '').toString().trim();
      if (title.isEmpty || artist.isEmpty) continue;
      out.add(
        LyricMatchResult(
          title: title,
          artist: artist,
          source: 'Genius',
        ),
      );
    }
    return out.take(6).toList();
  }

  static String _normalize(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\s]+'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
}
