# echotube_flutter

A new Flutter project.

## Android release builds with Google Drive audio

From this directory, build the APK using the existing local configuration:

```powershell
flutter build apk --release --dart-define-from-file=dart_defines.json
```

The ignored `dart_defines.json` contains the Drive folder ID and API key.
Use `dart_defines.example.json` when setting up a new checkout. A build
without this configuration cannot list or stream the connected Drive recordings.

## Peaceful Music batch import

From the repository root:

```powershell
python sync_peaceful_drive_budget.py --status
python sync_peaceful_drive_budget.py --source-dir "C:\Music\Authorized recordings"
```

The importer matches video IDs or unique catalog titles, compresses new
recordings to 32 kbps Opus, and uploads through the existing rclone remote.
It checks the 13 GB folder cap and account free space before every upload.
It preserves original source files and existing Drive recordings.
The Classical EQ preset is available in Peaceful Music and Now Playing.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.
