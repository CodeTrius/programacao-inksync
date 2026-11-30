abstract final class Back4AppConfig {
  static const String applicationId = String.fromEnvironment(
    'INKSYNC_BACK4APP_APPLICATION_ID',
  );
  static const String clientKey = String.fromEnvironment(
    'INKSYNC_BACK4APP_CLIENT_KEY',
  );
  static const String serverUrl = String.fromEnvironment(
    'INKSYNC_BACK4APP_SERVER_URL',
    defaultValue: 'https://parseapi.back4app.com',
  );

  static bool get isConfigured =>
      applicationId.isNotEmpty && clientKey.isNotEmpty;
}
