import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/song.dart';

class DriveAudioFile {
  const DriveAudioFile({
    required this.id,
    required this.name,
    required this.mimeType,
    this.sizeBytes,
    this.youtubeId,
    required this.displayTitle,
  });

  final String id;
  final String name;
  final String mimeType;
  final int? sizeBytes;
  final String? youtubeId;
  final String displayTitle;

  String streamUrl(String apiKey) => Uri.https(
        'www.googleapis.com',
        '/drive/v3/files/$id',
        <String, String>{
          'alt': 'media',
          'key': apiKey,
        },
      ).toString();

  String get sizeLabel {
    final bytes = sizeBytes;
    if (bytes == null || bytes <= 0) return 'Drive';
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) {
      return '${(mb / 1024).toStringAsFixed(1)} GB';
    }
    return '${mb.round()} MB';
  }
}

class DriveFolderCatalog {
  const DriveFolderCatalog({
    required this.files,
    required this.byYoutubeId,
    required this.byNormalizedTitle,
  });

  static const empty = DriveFolderCatalog(
    files: <DriveAudioFile>[],
    byYoutubeId: <String, DriveAudioFile>{},
    byNormalizedTitle: <String, DriveAudioFile>{},
  );

  final List<DriveAudioFile> files;
  final Map<String, DriveAudioFile> byYoutubeId;
  final Map<String, DriveAudioFile> byNormalizedTitle;

  DriveAudioFile? matchUpload({required String youtubeId, String? title}) {
    final direct = byYoutubeId[youtubeId];
    if (direct != null) return direct;
    if (title != null && title.isNotEmpty) {
      return byNormalizedTitle[GoogleDriveAudioService.normalizeTitle(title)];
    }
    return null;
  }
}

class GoogleDriveAudioService {
  GoogleDriveAudioService._();

  static final GoogleDriveAudioService instance = GoogleDriveAudioService._();

  static const String apiKey = String.fromEnvironment('GOOGLE_DRIVE_API_KEY');
  static const String folderId = String.fromEnvironment(
    'GOOGLE_DRIVE_FOLDER_ID',
    defaultValue: '1Wpp5YehxMHGbD4Qu8WPITnkry2ephQfC',
  );

  static const Duration _timeout = Duration(seconds: 12);
  static const Duration _cacheTtl = Duration(minutes: 5);

  static final RegExp _bracketIdRegex = RegExp(r'\[([A-Za-z0-9_-]{11})\]');
  static final RegExp _prefixIdRegex =
      RegExp(r'^([A-Za-z0-9_-]{11})(?:$|[._\s-])');
  static final RegExp _audioExtRegex = RegExp(
    r'\.(m4a|mp3|opus|ogg|aac|flac|wav|webm|mp4)$',
    caseSensitive: false,
  );

  DriveFolderCatalog? _cachedCatalog;
  DateTime? _cachedAt;
  Future<DriveFolderCatalog>? _inFlight;

  bool get isConfigured => apiKey.isNotEmpty && folderId.isNotEmpty;

  String streamUrlForFileId(String fileId) => Uri.https(
        'www.googleapis.com',
        '/drive/v3/files/$fileId',
        <String, String>{
          'alt': 'media',
          'key': apiKey,
        },
      ).toString();

  Future<DriveFolderCatalog> fetchCatalog({bool forceRefresh = false}) async {
    if (!isConfigured) return DriveFolderCatalog.empty;

    final now = DateTime.now();
    if (!forceRefresh &&
        _cachedCatalog != null &&
        _cachedAt != null &&
        now.difference(_cachedAt!) < _cacheTtl) {
      return _cachedCatalog!;
    }

    if (!forceRefresh && _inFlight != null) {
      return _inFlight!;
    }

    final future = _fetchFromDrive();
    _inFlight = future;
    try {
      final result = await future;
      _cachedCatalog = result;
      _cachedAt = DateTime.now();
      return result;
    } finally {
      if (identical(_inFlight, future)) {
        _inFlight = null;
      }
    }
  }

  Future<String?> resolveStreamUrlForSong(Song song) async {
    if (!isConfigured) return null;

    if (song.songKey.startsWith('gdrive::')) {
      final fileId = song.songKey.substring('gdrive::'.length).trim();
      if (fileId.isNotEmpty) return streamUrlForFileId(fileId);
    }

    if (song.songKey.startsWith('essential_classics::')) {
      final ytId =
          song.songKey.substring('essential_classics::'.length).trim();
      final catalog = await fetchCatalog();
      final match = catalog.matchUpload(youtubeId: ytId, title: song.title);
      if (match != null) {
        return match.streamUrl(apiKey);
      }
    }

    return null;
  }

  Future<DriveFolderCatalog> _fetchFromDrive() async {
    final files = <DriveAudioFile>[];
    final byYoutubeId = <String, DriveAudioFile>{};
    final byNormalizedTitle = <String, DriveAudioFile>{};
    String? pageToken;

    try {
      do {
        final params = <String, String>{
          'q': "'$folderId' in parents and trashed = false",
          'fields': 'nextPageToken,files(id,name,mimeType,size)',
          'pageSize': '1000',
          'orderBy': 'name',
          'key': apiKey,
          'pageToken': ?pageToken,
        };
        final uri = Uri.https('www.googleapis.com', '/drive/v3/files', params);
        final response = await http.get(uri).timeout(_timeout);
        if (response.statusCode != 200) {
          return _cachedCatalog ?? DriveFolderCatalog.empty;
        }

        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is! Map<String, dynamic>) break;

        final rawFiles = decoded['files'];
        if (rawFiles is List) {
          for (final item in rawFiles) {
            if (item is! Map<String, dynamic>) continue;
            final id = (item['id'] ?? '').toString().trim();
            final name = (item['name'] ?? '').toString().trim();
            final mime = (item['mimeType'] ?? '').toString().trim();
            if (id.isEmpty || name.isEmpty) continue;
            if (!_isSupportedAudioFile(name, mime)) continue;

            final sizeBytes = int.tryParse((item['size'] ?? '').toString());
            final ytId = extractYoutubeId(name);
            final displayTitle = cleanDisplayTitle(name, ytId);

            final entry = DriveAudioFile(
              id: id,
              name: name,
              mimeType: mime,
              sizeBytes: sizeBytes,
              youtubeId: ytId,
              displayTitle: displayTitle,
            );
            files.add(entry);
            if (ytId != null && ytId.isNotEmpty) {
              byYoutubeId.putIfAbsent(ytId, () => entry);
            }
            final normalized = normalizeTitle(displayTitle);
            if (normalized.isNotEmpty) {
              byNormalizedTitle.putIfAbsent(normalized, () => entry);
            }
          }
        }

        final next = decoded['nextPageToken'];
        pageToken = (next is String && next.isNotEmpty) ? next : null;
      } while (pageToken != null);
    } catch (_) {
      return _cachedCatalog ?? DriveFolderCatalog.empty;
    }

    return DriveFolderCatalog(
      files: List<DriveAudioFile>.unmodifiable(files),
      byYoutubeId: Map<String, DriveAudioFile>.unmodifiable(byYoutubeId),
      byNormalizedTitle:
          Map<String, DriveAudioFile>.unmodifiable(byNormalizedTitle),
    );
  }

  static bool _isSupportedAudioFile(String name, String mimeType) {
    final lowerMime = mimeType.toLowerCase();
    if (lowerMime.startsWith('audio/')) return true;
    if (lowerMime == 'application/vnd.google-apps.folder') return false;
    return _audioExtRegex.hasMatch(name);
  }

  static String? extractYoutubeId(String filename) {
    final bracket = _bracketIdRegex.firstMatch(filename);
    if (bracket != null) return bracket.group(1);

    final stem = filename.replaceFirst(_audioExtRegex, '').trim();
    final prefix = _prefixIdRegex.firstMatch(stem);
    if (prefix != null) return prefix.group(1);
    return null;
  }

  static String cleanDisplayTitle(String filename, String? youtubeId) {
    var title = filename.replaceFirst(_audioExtRegex, '').trim();
    if (youtubeId != null && youtubeId.isNotEmpty) {
      title = title
          .replaceAll('[$youtubeId]', '')
          .replaceFirst(RegExp('^${RegExp.escape(youtubeId)}\\s*[-_–]*\\s*'), '')
          .trim();
    }
    title = title.replaceAll(RegExp(r'\s+'), ' ').trim();
    return title.isEmpty ? filename : title;
  }

  static String normalizeTitle(String title) {
    return title
        .split('|')
        .first
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
  }
}
