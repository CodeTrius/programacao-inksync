import 'package:flutter/foundation.dart';
import 'package:parse_server_sdk_flutter/parse_server_sdk_flutter.dart';

import 'back4app_config.dart';

enum CloudConnectionStatus { checking, connected, disconnected }

class Back4AppService {
  Back4AppService._();

  static final Back4AppService instance = Back4AppService._();

  final ValueNotifier<CloudConnectionStatus> status =
      ValueNotifier<CloudConnectionStatus>(
    CloudConnectionStatus.checking,
  );

  bool _initialized = false;

  Future<void> initialize() async {
    if (!Back4AppConfig.isConfigured) {
      status.value = CloudConnectionStatus.disconnected;
      return;
    }

    try {
      await Parse().initialize(
        Back4AppConfig.applicationId,
        Back4AppConfig.serverUrl,
        clientKey: Back4AppConfig.clientKey,
        autoSendSessionId: true,
        debug: false,
      );
      _initialized = true;
    } catch (_) {
      status.value = CloudConnectionStatus.disconnected;
    }
  }

  Future<bool> checkConnection() async {
    if (!_initialized) {
      status.value = CloudConnectionStatus.disconnected;
      return false;
    }

    status.value = CloudConnectionStatus.checking;
    try {
      final ParseResponse response = await Parse().healthCheck();
      final bool connected = response.success;
      status.value = connected
          ? CloudConnectionStatus.connected
          : CloudConnectionStatus.disconnected;
      return connected;
    } catch (_) {
      status.value = CloudConnectionStatus.disconnected;
      return false;
    }
  }
}
