import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:googleapis_auth/auth_io.dart' as google_auth;
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import 'google_drive_config.dart';

enum GoogleDriveConnectionState {
  unavailable,
  disconnected,
  connecting,
  connected,
  error,
}

class GoogleDriveAuthFailure implements Exception {
  const GoogleDriveAuthFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

class GoogleDriveAuthService extends ChangeNotifier {
  GoogleDriveAuthService._();

  static final GoogleDriveAuthService instance = GoogleDriveAuthService._();

  static const String _windowsCredentialsKey =
      'inksync_google_drive_credentials_v1';
  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage();

  GoogleDriveConnectionState _state = GoogleDriveConnectionState.disconnected;
  Future<void>? _initialization;
  GoogleSignInAccount? _androidAccount;
  google_auth.AccessCredentials? _windowsCredentials;

  GoogleDriveConnectionState get state => _state;
  bool get isConnected => _state == GoogleDriveConnectionState.connected;
  bool get isAvailable =>
      (Platform.isAndroid && GoogleDriveConfig.webClientId.isNotEmpty) ||
      (Platform.isWindows && GoogleDriveConfig.desktopClientId.isNotEmpty);

  Future<void> initialize() => _initialization ??= _initialize();

  Future<void> _initialize() async {
    if (!isAvailable) {
      _setState(GoogleDriveConnectionState.unavailable);
      return;
    }
    if (Platform.isAndroid) {
      await _initializeAndroid();
      return;
    }
    if (Platform.isWindows) {
      await _initializeWindows();
      return;
    }
    _setState(GoogleDriveConnectionState.unavailable);
  }

  Future<void> _initializeAndroid() async {
    try {
      final GoogleSignIn signIn = GoogleSignIn.instance;
      await signIn.initialize(
        serverClientId: GoogleDriveConfig.webClientId,
      );
      final Future<GoogleSignInAccount?>? attempt =
          signIn.attemptLightweightAuthentication();
      _androidAccount = attempt == null ? null : await attempt;
      if (_androidAccount == null) {
        _setState(GoogleDriveConnectionState.disconnected);
        return;
      }
      final GoogleSignInClientAuthorization? authorization =
          await _androidAccount!.authorizationClient.authorizationForScopes(
        GoogleDriveConfig.scopes,
      );
      _setState(
        authorization == null
            ? GoogleDriveConnectionState.disconnected
            : GoogleDriveConnectionState.connected,
      );
    } catch (_) {
      _androidAccount = null;
      _setState(GoogleDriveConnectionState.disconnected);
    }
  }

  Future<void> _initializeWindows() async {
    try {
      final String? source =
          await _secureStorage.read(key: _windowsCredentialsKey);
      if (source == null || source.isEmpty) {
        _setState(GoogleDriveConnectionState.disconnected);
        return;
      }
      final Object? decoded = jsonDecode(source);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Credencial salva inválida.');
      }
      _windowsCredentials = google_auth.AccessCredentials.fromJson(decoded);
      if (_windowsCredentials!.refreshToken == null) {
        throw const FormatException('Credencial sem renovação.');
      }
      _setState(GoogleDriveConnectionState.connected);
    } catch (_) {
      _windowsCredentials = null;
      await _secureStorage.delete(key: _windowsCredentialsKey);
      _setState(GoogleDriveConnectionState.disconnected);
    }
  }

  Future<void> connect() async {
    await initialize();
    if (!isAvailable) {
      throw const GoogleDriveAuthFailure(
        'O Google Drive não está configurado nesta versão do InkSync.',
      );
    }
    _setState(GoogleDriveConnectionState.connecting);
    try {
      if (Platform.isAndroid) {
        await _connectAndroid();
      } else if (Platform.isWindows) {
        await _connectWindows();
      } else {
        throw const GoogleDriveAuthFailure(
          'O Google Drive não está disponível neste sistema.',
        );
      }
      _setState(GoogleDriveConnectionState.connected);
    } on GoogleDriveAuthFailure {
      _setState(GoogleDriveConnectionState.disconnected);
      rethrow;
    } on GoogleSignInException catch (error) {
      _setState(GoogleDriveConnectionState.disconnected);
      if (error.code == GoogleSignInExceptionCode.canceled) {
        throw const GoogleDriveAuthFailure(
          'A conexão com o Google Drive foi cancelada.',
        );
      }
      throw const GoogleDriveAuthFailure(
        'Não foi possível autorizar o Google Drive.',
      );
    } catch (_) {
      _setState(GoogleDriveConnectionState.error);
      throw const GoogleDriveAuthFailure(
        'Não foi possível conectar ao Google Drive.',
      );
    }
  }

  Future<void> _connectAndroid() async {
    final GoogleSignInAccount account =
        await GoogleSignIn.instance.authenticate(
      scopeHint: GoogleDriveConfig.scopes,
    );
    await account.authorizationClient.authorizeScopes(
      GoogleDriveConfig.scopes,
    );
    _androidAccount = account;
  }

  Future<void> _connectWindows() async {
    final http.Client baseClient = http.Client();
    try {
      final google_auth.AccessCredentials credentials =
          await google_auth.obtainAccessCredentialsViaUserConsent(
        _desktopClientId,
        GoogleDriveConfig.scopes,
        baseClient,
        _openConsentPage,
        customPostAuthPage: _authorizationCompletePage,
      );
      if (credentials.refreshToken == null) {
        throw const GoogleDriveAuthFailure(
          'O Google não forneceu uma autorização permanente.',
        );
      }
      _windowsCredentials = credentials;
      await _saveWindowsCredentials(credentials);
    } finally {
      baseClient.close();
    }
  }

  void _openConsentPage(String address) {
    unawaited(
      launchUrl(
        Uri.parse(address),
        mode: LaunchMode.externalApplication,
      ),
    );
  }

  Future<http.Client?> authorizedClient() async {
    await initialize();
    if (!isConnected) return null;
    if (Platform.isAndroid) {
      final GoogleSignInAccount? account = _androidAccount;
      if (account == null) return null;
      return _GoogleAuthorizationClient(account);
    }
    if (Platform.isWindows) {
      final google_auth.AccessCredentials? credentials = _windowsCredentials;
      if (credentials == null || credentials.refreshToken == null) return null;
      final google_auth.AutoRefreshingAuthClient client =
          google_auth.autoRefreshingClient(
        _desktopClientId,
        credentials,
        http.Client(),
      );
      client.credentialUpdates.listen((google_auth.AccessCredentials updated) {
        _windowsCredentials = updated;
        unawaited(_saveWindowsCredentials(updated));
      });
      return client;
    }
    return null;
  }

  Future<void> disconnect() async {
    await initialize();
    try {
      if (Platform.isAndroid && isAvailable) {
        await GoogleSignIn.instance.disconnect();
        _androidAccount = null;
      }
      if (Platform.isWindows) {
        _windowsCredentials = null;
        await _secureStorage.delete(key: _windowsCredentialsKey);
      }
    } finally {
      _setState(
        isAvailable
            ? GoogleDriveConnectionState.disconnected
            : GoogleDriveConnectionState.unavailable,
      );
    }
  }

  Future<void> markAuthorizationInvalid() async {
    if (Platform.isWindows) {
      _windowsCredentials = null;
      await _secureStorage.delete(key: _windowsCredentialsKey);
    }
    _setState(GoogleDriveConnectionState.disconnected);
  }

  google_auth.ClientId get _desktopClientId =>
      google_auth.ClientId(GoogleDriveConfig.desktopClientId);

  Future<void> _saveWindowsCredentials(
    google_auth.AccessCredentials credentials,
  ) {
    return _secureStorage.write(
      key: _windowsCredentialsKey,
      value: jsonEncode(credentials.toJson()),
    );
  }

  void _setState(GoogleDriveConnectionState next) {
    if (_state == next) return;
    _state = next;
    notifyListeners();
  }

  static const String _authorizationCompletePage = '''
<!doctype html>
<html lang="pt-BR">
  <head><meta charset="utf-8"><title>InkSync conectado</title></head>
  <body style="font-family: sans-serif; padding: 32px">
    <h2>Google Drive conectado ao InkSync</h2>
    <p>Você já pode fechar esta janela e voltar ao aplicativo.</p>
  </body>
</html>
''';
}

class _GoogleAuthorizationClient extends http.BaseClient {
  _GoogleAuthorizationClient(this.account);

  final GoogleSignInAccount account;
  final http.Client _baseClient = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final Map<String, String>? headers =
        await account.authorizationClient.authorizationHeaders(
      GoogleDriveConfig.scopes,
    );
    if (headers == null) {
      throw const GoogleDriveAuthFailure(
        'A autorização do Google Drive expirou.',
      );
    }
    request.headers.addAll(headers);
    return _baseClient.send(request);
  }

  @override
  void close() {
    _baseClient.close();
    super.close();
  }
}
