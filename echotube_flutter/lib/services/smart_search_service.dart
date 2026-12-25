import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/song.dart';
import '../models/song_identity.dart';
import 'jiosaavn_service.dart';
import 'lyric_search_service.dart';
import 'youtube_playlist_service.dart';

class SmartSearchResult {
  const SmartSearchResult({required this.track, required this.sourceLabel});

  final JioSaavnTrack track;
  final String sourceLabel;
}

/// YouTube-style hybrid search engine:
/// 1) Direct JioSaavn search for songs/artists
/// 2) YouTube search fallback for lyrics, movie scenes, or partial phrases,
///    resolving matched tracks back to playable 320 kbps JioSaavn streams.
class SmartSearchService {
  SmartSearchService._();

  static final SmartSearchService instance = SmartSearchService._();

  static const Map<String, String> _ytHeaders = {
    'User-Agent':
        'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36',
    'Accept-Language': 'en-US,en;q=0.9',
  };

  Future<List<SmartSearchResult>> search(
    String query, {
    List<Song> localLibrary = const [],
  }) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final results = <SmartSearchResult>[];
    final seenKeys = <String>{};
    final identities = <SongIdentity>[];

    void addResult(JioSaavnTrack track, String label) {
      final key = Song.computeKey(track.title, track.artist);
      final identity = SongIdentity(track.toSong('Happy'));
      if (!seenKeys.add(key) || identities.any(identity.matches)) return;
      identities.add(identity);
      results.add(SmartSearchResult(track: track, sourceLabel: label));
    }

    // 1) Instant local library matches that already have stream URLs.
    final lowerQ = trimmed.toLowerCase();
    for (final song in localLibrary) {
      if (song.isRemoved) continue;
      final haystack =
          '${song.title} ${song.artist} ${song.mood} ${song.genre} ${song.category}'
              .toLowerCase();
      if (haystack.contains(lowerQ) &&
          song.streamUrl != null &&
          song.streamUrl!.isNotEmpty) {
        addResult(
          JioSaavnTrack(
            id: song.apiId ?? song.songKey,
            title: song.title,
            artist: song.artist,
            imageUrl: song.imageUrl,
            language: song.genre,
            downloadUrls: [(bitrate: 320, url: song.streamUrl!)],
          ),
          'In Your Library',
        );
      }
    }

    // 2) Direct JioSaavn search.
    final direct = await JioSaavnService.instance.searchSongs(
      trimmed,
      limit: 12,
    );
    for (final t in direct) {
      addResult(t, 'Direct Match');
    }

    // 3) Lyric-snippet search (LRCLIB / Genius) + YouTube phrase fallback
    //    when query has >= 2 words or direct JioSaavn matches are sparse.
    final wordCount = trimmed.split(RegExp(r'\s+')).length;
    if (wordCount >= 2 || direct.length < 5) {
      if (wordCount >= 2) {
        try {
          final lyricHits = await LyricSearchService.instance.searchByLyrics(
            trimmed,
          );
          for (final hit in lyricHits.take(4)) {
            final key = Song.computeKey(hit.title, hit.artist);
            if (seenKeys.contains(key)) continue;

            final resolved = await JioSaavnService.instance.resolveTrackForSong(
              Song(
                songKey: key,
                title: hit.title,
                artist: hit.artist,
                mood: '',
                genre: '',
                category: 'Happy',
                createdAt: 0,
              ),
            );
            if (resolved != null) {
              addResult(resolved, 'Matched via Lyrics (${hit.source})');
            }
          }
        } catch (_) {
          // Continue cleanly to YouTube fallback if lyric search is unreachable.
        }
      }

      if (results.length < 8) {
        try {
          final ytCandidates = await _searchYouTubeVideos(trimmed);
          for (final candidate in ytCandidates.take(4)) {
            final key = Song.computeKey(candidate.title, candidate.artist);
            if (seenKeys.contains(key)) continue;

            final resolved = await JioSaavnService.instance.searchSongs(
              '${candidate.title} ${candidate.artist}',
              limit: 2,
            );
            if (resolved.isNotEmpty) {
              addResult(resolved.first, 'Matched via Lyrics / YT');
            }
          }
        } catch (_) {
          // Keep direct + local + lyric results if YouTube search is unreachable.
        }
      }
    }

    return results;
  }

  /// Resolves an identified Track + Artist (from Audio/Hum recognition or Lyrics)
  /// directly through the JioSaavn search & playback pipeline.
  Future<List<SmartSearchResult>> searchByIdentifiedTrack({
    required String title,
    required String artist,
    List<Song> localLibrary = const [],
    String sourceLabel = 'Matched via Audio',
  }) async {
    final query = '$title $artist'.trim();
    if (query.isEmpty) return const [];

    final results = <SmartSearchResult>[];
    final identities = <SongIdentity>[];

    void addResult(JioSaavnTrack track, String label) {
      final identity = SongIdentity(track.toSong('Happy'));
      if (identities.any(identity.matches)) return;
      identities.add(identity);
      results.add(SmartSearchResult(track: track, sourceLabel: label));
    }

    final lowerTitle = title.trim().toLowerCase();
    for (final song in localLibrary) {
      if (song.isRemoved) continue;
      if (song.title.toLowerCase().contains(lowerTitle) &&
          song.streamUrl != null &&
          song.streamUrl!.isNotEmpty) {
        addResult(
          JioSaavnTrack(
            id: song.apiId ?? song.songKey,
            title: song.title,
            artist: song.artist,
            imageUrl: song.imageUrl,
            language: song.genre,
            downloadUrls: [(bitrate: 320, url: song.streamUrl!)],
          ),
          '$sourceLabel • In Library',
        );
      }
    }

    final direct = await JioSaavnService.instance.searchSongs(query, limit: 8);
    for (final track in direct) {
      addResult(track, sourceLabel);
    }
    if (results.isEmpty && title.trim().isNotEmpty) {
      final byTitle = await JioSaavnService.instance.searchSongs(
        title.trim(),
        limit: 5,
      );
      for (final track in byTitle) {
        addResult(track, sourceLabel);
      }
    }
    return results;
  }

  Future<List<({String title, String artist})>> _searchYouTubeVideos(
    String query,
  ) async {
    final searchQ =
        query.toLowerCase().contains('song') ||
            query.toLowerCase().contains('lyrics')
        ? query
        : '$query song';
    final uri = Uri.parse(
      'https://www.youtube.com/results?search_query=${Uri.encodeQueryComponent(searchQ)}&sp=EgIQAQ%253D%253D&hl=en',
    );
    final res = await http
        .get(uri, headers: _ytHeaders)
        .timeout(const Duration(seconds: 10));
    if (res.statusCode < 200 || res.statusCode >= 300) return const [];
    return parseYouTubeSearchResults(res.body);
  }

  static List<({String title, String artist})> parseYouTubeSearchResults(
    String html,
  ) {
    const markers = ['var ytInitialData = ', 'window["ytInitialData"] = '];
    String? jsonText;
    for (final marker in markers) {
      final startIdx = html.indexOf(marker);
      if (startIdx < 0) continue;
      final jsonStart = html.indexOf('{', startIdx + marker.length);
      if (jsonStart < 0) continue;
      var depth = 0;
      var inString = false;
      var escaped = false;
      for (var i = jsonStart; i < html.length; i++) {
        final ch = html.codeUnitAt(i);
        if (inString) {
          if (escaped) {
            escaped = false;
          } else if (ch == 92) {
            escaped = true;
          } else if (ch == 34) {
            inString = false;
          }
          continue;
        }
        if (ch == 34) {
          inString = true;
        } else if (ch == 123) {
          depth += 1;
        } else if (ch == 125) {
          depth -= 1;
          if (depth == 0) {
            jsonText = html.substring(jsonStart, i + 1);
            break;
          }
        }
      }
      if (jsonText != null) break;
    }

    if (jsonText == null) return const [];
    final decoded = jsonDecode(jsonText);
    final renderers = <Map<String, dynamic>>[];
    _collectVideoRenderers(decoded, renderers);

    final out = <({String title, String artist})>[];
    final seen = <String>{};
    for (final r in renderers) {
      final rawTitle = _readRuns(r['title']);
      if (rawTitle.isEmpty) continue;
      final rawChannel = _readRuns(r['ownerText'] ?? r['longBylineText']);
      final cleaned = YouTubePlaylistService.cleanTitleAndArtist(
        rawTitle,
        rawChannel,
      );
      final key = Song.computeKey(cleaned.title, cleaned.artist);
      if (seen.add(key)) {
        out.add(cleaned);
      }
    }
    return out;
  }

  static void _collectVideoRenderers(
    dynamic node,
    List<Map<String, dynamic>> out,
  ) {
    if (out.length >= 10) return;
    if (node is Map) {
      if (node.containsKey('videoRenderer') && node['videoRenderer'] is Map) {
        out.add(Map<String, dynamic>.from(node['videoRenderer'] as Map));
        return;
      }
      for (final value in node.values) {
        _collectVideoRenderers(value, out);
      }
    } else if (node is List) {
      for (final item in node) {
        _collectVideoRenderers(item, out);
      }
    }
  }

  static String _readRuns(dynamic obj) {
    if (obj is Map) {
      if (obj['simpleText'] != null) return obj['simpleText'].toString().trim();
      final runs = obj['runs'];
      if (runs is List) {
        return runs
            .whereType<Map>()
            .map((r) => r['text']?.toString() ?? '')
            .join()
            .trim();
      }
    }
    return '';
  }
}
