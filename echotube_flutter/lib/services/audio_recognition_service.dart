import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

enum MicPermissionState {
  granted,
  denied,
}

class AudioMatchResult {
  const AudioMatchResult({
    required this.title,
    required this.artist,
    required this.provider,
    this.album,
  });

  final String title;
  final String artist;
  final String provider;
  final String? album;
}

class AudioRecognitionException implements Exception {
  const AudioRecognitionException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Handles microphone permission, 5–10s snippet recording via `record`,
/// and song/hum identification through ACRCloud or AudD APIs.
class AudioRecognitionService {
  AudioRecognitionService._();

  static final AudioRecognitionService instance = AudioRecognitionService._();

  static const String auddApiKey = String.fromEnvironment(
    'AUDD_API_KEY',
    defaultValue: 'YOUR_AUDD_API_KEY',
  );
  static const String acrHost = String.fromEnvironment('ACRCLOUD_HOST');
  static const String acrAccessKey =
      String.fromEnvironment('ACRCLOUD_ACCESS_KEY');
  static const String acrAccessSecret =
      String.fromEnvironment('ACRCLOUD_ACCESS_SECRET');

  static const Duration _networkTimeout = Duration(seconds: 15);

  bool get hasAcrCloudConfigured =>
      acrHost.trim().isNotEmpty &&
      acrAccessKey.trim().isNotEmpty &&
      acrAccessSecret.trim().isNotEmpty;

  bool get hasAudDConfigured {
    final key = auddApiKey.trim();
    return key.isNotEmpty && key != 'YOUR_AUDD_API_KEY';
  }

  bool get hasAnyProviderConfigured =>
      hasAcrCloudConfigured || hasAudDConfigured;

  Future<MicPermissionState> ensureMicPermission() async {
    final probeRecorder = AudioRecorder();
    try {
      final granted = await probeRecorder.hasPermission();
      return granted ? MicPermissionState.granted : MicPermissionState.denied;
    } finally {
      await probeRecorder.dispose();
    }
  }

  Future<String> createTempSnippetPath() async {
    final tempDir = await getTemporaryDirectory();
    final ts = DateTime.now().millisecondsSinceEpoch;
    return p.join(tempDir.path, 'echotube_hum_$ts.m4a');
  }

  Future<void> startRecording(
    AudioRecorder recorder, {
    required String outputPath,
  }) async {
    final hasPerm = await recorder.hasPermission();
    if (!hasPerm) {
      throw const AudioRecognitionException(
        'Microphone permission is required to listen.',
      );
    }
    await recorder.start(
      const RecordConfig(
        encoder: AudioEncoder.aacLc,
        bitRate: 96000,
        sampleRate: 44100,
        numChannels: 1,
      ),
      path: outputPath,
    );
  }

  Future<AudioMatchResult?> identifyAudioFile(
    String filePath, {
    http.Client? client,
  }) async {
    final file = File(filePath);
    try {
      if (!await file.exists() || await file.length() == 0) {
        throw const AudioRecognitionException(
          'No audio was captured. Hold closer to the music or hum clearly.',
        );
      }

      if (hasAcrCloudConfigured) {
        return await _recognizeWithAcrCloud(file, client: client);
      }

      if (!hasAudDConfigured) {
        throw const AudioRecognitionException(
          'Audio recognition API key not configured yet. Add AUDD_API_KEY or ACRCloud credentials in dart_defines.json.',
        );
      }

      return await _recognizeWithAudD(file, auddApiKey.trim(), client: client);
    } finally {
      if (await file.exists()) {
        try {
          await file.delete();
        } catch (e) {
          debugPrint('AudioRecognition: Failed to delete temp file: $e');
        }
      }
    }
  }

  Future<AudioMatchResult?> _recognizeWithAudD(
    File file,
    String apiToken, {
    http.Client? client,
  }) async {
    final ownClient = client == null;
    final httpClient = client ?? http.Client();
    try {
      final request =
          http.MultipartRequest('POST', Uri.parse('https://api.audd.io/'))
            ..fields['api_token'] = apiToken
            ..fields['return'] = 'spotify,apple_music'
            ..files.add(
              await http.MultipartFile.fromPath('file', file.path),
            );

      final streamed = await httpClient.send(request).timeout(_networkTimeout);
      final response = await http.Response.fromStream(streamed);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw AudioRecognitionException(
          'AudD error (HTTP ${response.statusCode}).',
        );
      }
      return parseAudDResponse(response.body);
    } finally {
      if (ownClient) httpClient.close();
    }
  }

  Future<AudioMatchResult?> _recognizeWithAcrCloud(
    File file, {
    http.Client? client,
  }) async {
    final bytes = await file.readAsBytes();
    final timestamp =
        (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    final signature = signAcrCloudRequest(
      httpMethod: 'POST',
      uri: '/v1/identify',
      accessKey: acrAccessKey.trim(),
      accessSecret: acrAccessSecret.trim(),
      dataType: 'audio',
      signatureVersion: '1',
      timestamp: timestamp,
    );

    final ownClient = client == null;
    final httpClient = client ?? http.Client();
    try {
      final endpoint = Uri.https(acrHost.trim(), '/v1/identify');
      final request = http.MultipartRequest('POST', endpoint)
        ..fields['access_key'] = acrAccessKey.trim()
        ..fields['data_type'] = 'audio'
        ..fields['signature_version'] = '1'
        ..fields['signature'] = signature
        ..fields['sample_bytes'] = bytes.length.toString()
        ..fields['timestamp'] = timestamp
        ..files.add(
          http.MultipartFile.fromBytes(
            'sample',
            bytes,
            filename: p.basename(file.path),
          ),
        );

      final streamed = await httpClient.send(request).timeout(_networkTimeout);
      final response = await http.Response.fromStream(streamed);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw AudioRecognitionException(
          'ACRCloud error (HTTP ${response.statusCode}).',
        );
      }
      return parseAcrCloudResponse(response.body);
    } finally {
      if (ownClient) httpClient.close();
    }
  }

  static String signAcrCloudRequest({
    required String httpMethod,
    required String uri,
    required String accessKey,
    required String accessSecret,
    required String dataType,
    required String signatureVersion,
    required String timestamp,
  }) {
    final stringToSign = [
      httpMethod,
      uri,
      accessKey,
      dataType,
      signatureVersion,
      timestamp,
    ].join('\n');
    final hmac = Hmac(sha1, utf8.encode(accessSecret));
    final digest = hmac.convert(utf8.encode(stringToSign));
    return base64Encode(digest.bytes);
  }

  static AudioMatchResult? parseAudDResponse(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) return null;
    if (decoded['status'] == 'error') {
      final err = decoded['error'];
      final msg = err is Map<String, dynamic>
          ? (err['error_message'] ?? 'Recognition failed').toString()
          : 'Recognition failed';
      throw AudioRecognitionException(msg);
    }
    final result = decoded['result'];
    if (result is! Map<String, dynamic>) return null;

    final title = (result['title'] ?? '').toString().trim();
    final artist = (result['artist'] ?? '').toString().trim();
    if (title.isEmpty) return null;

    return AudioMatchResult(
      title: title,
      artist: artist.isEmpty ? 'Unknown artist' : artist,
      album: (result['album'] as String?)?.trim(),
      provider: 'AudD',
    );
  }

  static AudioMatchResult? parseAcrCloudResponse(String body) {
    final decoded = jsonDecode(body);
    if (decoded is! Map<String, dynamic>) return null;

    final status = decoded['status'];
    if (status is Map<String, dynamic>) {
      final code = status['code'];
      if (code == 1001) return null; // No result.
      if (code != 0) {
        final msg = (status['msg'] ?? 'ACRCloud error ($code)').toString();
        throw AudioRecognitionException(msg);
      }
    }

    final metadata = decoded['metadata'];
    if (metadata is! Map<String, dynamic>) return null;

    final lists = [metadata['music'], metadata['humming']];
    for (final rawList in lists) {
      if (rawList is! List || rawList.isEmpty) continue;
      final first = rawList.first;
      if (first is! Map<String, dynamic>) continue;

      final title = (first['title'] ?? '').toString().trim();
      if (title.isEmpty) continue;

      var artist = 'Unknown artist';
      final artists = first['artists'];
      if (artists is List && artists.isNotEmpty) {
        final names = artists
            .whereType<Map<String, dynamic>>()
            .map((a) => (a['name'] ?? '').toString().trim())
            .where((n) => n.isNotEmpty)
            .toList();
        if (names.isNotEmpty) artist = names.join(', ');
      }

      final album = first['album'] is Map<String, dynamic>
          ? (first['album']['name'] as String?)?.trim()
          : null;

      return AudioMatchResult(
        title: title,
        artist: artist,
        album: album,
        provider: 'ACRCloud',
      );
    }
    return null;
  }
}
