import 'dart:async';

import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';

import 'src/app.dart';
import 'src/cloud/back4app_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  pdfrxFlutterInitialize();
  await Back4AppService.instance.initialize();
  runApp(const InkSyncApp());
  unawaited(Back4AppService.instance.checkConnection());
}
