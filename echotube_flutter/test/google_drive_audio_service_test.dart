import 'package:echotube_flutter/services/google_drive_audio_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('extracts YouTube video IDs from Drive filenames', () {
    expect(
      GoogleDriveAudioService.extractYoutubeId(
        '[dN5BcxeO_nE] Classical Music that Feels like Morning Sun.m4a',
      ),
      'dN5BcxeO_nE',
    );
    expect(
      GoogleDriveAudioService.extractYoutubeId('qImXAhdpTfM.m4a'),
      'qImXAhdpTfM',
    );
    expect(
      GoogleDriveAudioService.extractYoutubeId('31JAZshTDH8 - Slow Morning.mp3'),
      '31JAZshTDH8',
    );
    expect(
      GoogleDriveAudioService.extractYoutubeId('Rainy Nocturne Mix.m4a'),
      isNull,
    );
  });

  test('cleans display title and strips YouTube ID tags', () {
    expect(
      GoogleDriveAudioService.cleanDisplayTitle(
        '[dN5BcxeO_nE] Classical Morning Sun.m4a',
        'dN5BcxeO_nE',
      ),
      'Classical Morning Sun',
    );
    expect(
      GoogleDriveAudioService.cleanDisplayTitle(
        'qImXAhdpTfM - Nutcracker Suite.m4a',
        'qImXAhdpTfM',
      ),
      'Nutcracker Suite',
    );
  });

  test('matches Drive catalog entries by YouTube ID or normalized title', () {
    const fileWithId = DriveAudioFile(
      id: 'drive_1',
      name: '[dN5BcxeO_nE] Classical Morning Sun.m4a',
      mimeType: 'audio/mp4',
      sizeBytes: 144724000,
      youtubeId: 'dN5BcxeO_nE',
      displayTitle: 'Classical Morning Sun',
    );
    const fileWithoutId = DriveAudioFile(
      id: 'drive_2',
      name: 'Slow Morning Coffee.m4a',
      mimeType: 'audio/mp4',
      sizeBytes: 98000000,
      youtubeId: null,
      displayTitle: 'Slow Morning Coffee',
    );
    final catalog = DriveFolderCatalog(
      files: const [fileWithId, fileWithoutId],
      byYoutubeId: const {'dN5BcxeO_nE': fileWithId},
      byNormalizedTitle: {
        GoogleDriveAudioService.normalizeTitle('Classical Morning Sun'):
            fileWithId,
        GoogleDriveAudioService.normalizeTitle('Slow Morning Coffee'):
            fileWithoutId,
      },
    );

    expect(
      catalog.matchUpload(youtubeId: 'dN5BcxeO_nE')?.id,
      'drive_1',
    );
    expect(
      catalog.matchUpload(
        youtubeId: '31JAZshTDH8',
        title: 'Slow Morning Coffee | Peaceful Classical Music',
      )?.id,
      'drive_2',
    );
    expect(fileWithId.sizeLabel, '138 MB');
    expect(
      fileWithId.streamUrl('TEST_KEY'),
      'https://www.googleapis.com/drive/v3/files/drive_1?alt=media&key=TEST_KEY',
    );
  });
}
