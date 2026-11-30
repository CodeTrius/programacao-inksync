import 'package:googleapis/drive/v3.dart' as drive;

abstract final class GoogleDriveConfig {
  static const List<String> scopes = <String>[
    drive.DriveApi.driveAppdataScope,
  ];

  static const String webClientId = String.fromEnvironment(
    'INKSYNC_GOOGLE_WEB_CLIENT_ID',
  );
  static const String desktopClientId = String.fromEnvironment(
    'INKSYNC_GOOGLE_DESKTOP_CLIENT_ID',
  );
}
