import 'package:flutter/material.dart';

import 'auth/auth_gate.dart';
import 'interface/interface_settings.dart';

class InkSyncApp extends StatefulWidget {
  const InkSyncApp({super.key});

  @override
  State<InkSyncApp> createState() => _InkSyncAppState();
}

class _InkSyncAppState extends State<InkSyncApp> {
  final storage = InterfaceSettings.shared.storage;
  @override
  void initState() {
    super.initState();
    InterfaceSettings.shared.load();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable: InterfaceSettings.shared,
      child: AuthGate(storage: storage),
      builder: (context, child) => MaterialApp(
            debugShowCheckedModeBanner: false,
            title: 'InkSync',
            theme: inkSyncTheme(Brightness.light),
            darkTheme: inkSyncTheme(Brightness.dark),
            themeMode: InterfaceSettings.shared.theme,
            home: child,
          ));
}
