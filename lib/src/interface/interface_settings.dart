import 'dart:async';
import 'package:flutter/material.dart';
import '../storage/notebook_storage.dart';

class InterfaceSettings extends ChangeNotifier {
  InterfaceSettings(this.storage);
  static final shared = InterfaceSettings(NotebookStorage());
  final NotebookStorage storage;
  ThemeMode theme = ThemeMode.system;
  bool list = false;
  double cardSize = 280;
  Future<void>? _loading;
  Future<void> _tail = Future.value();
  Future<void> load() => _loading ??= _load();
  Future<void> _load() async {
    try {
      final data = await storage.loadDeviceState('interface');
      theme = ThemeMode.values.firstWhere((v) => v.name == data['theme'],
          orElse: () => ThemeMode.system);
      list = data['list'] == true;
      final value = data['cardSize'];
      cardSize = value is num && value.isFinite
          ? value.toDouble().clamp(220, 380)
          : 280;
      notifyListeners();
    } catch (_) {/* Defaults remain usable without device preferences. */}
  }

  Future<void> update({ThemeMode? theme, bool? list, double? cardSize}) {
    final task = _tail.then((_) async {
      await load();
      final nextTheme = theme ?? this.theme, nextList = list ?? this.list;
      final nextSize = cardSize ?? this.cardSize;
      await storage.saveDeviceState('interface',
          {'theme': nextTheme.name, 'list': nextList, 'cardSize': nextSize});
      this.theme = nextTheme;
      this.list = nextList;
      this.cardSize = nextSize;
      notifyListeners();
    });
    _tail = task.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return task;
  }
}

void updateInterface(BuildContext context, Future<void> update) {
  unawaited(update.catchError((Object _) {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
          content:
              Text('Não foi possível salvar a aparência. Tente novamente.')));
    }
  }));
}

class InterfaceThemeButton extends StatelessWidget {
  const InterfaceThemeButton({super.key});
  @override
  Widget build(BuildContext context) => PopupMenuButton<ThemeMode>(
      tooltip: 'Aparência do aplicativo',
      icon: const Icon(Icons.contrast),
      initialValue: InterfaceSettings.shared.theme,
      onSelected: (v) =>
          updateInterface(context, InterfaceSettings.shared.update(theme: v)),
      itemBuilder: (_) => const [
            PopupMenuItem(
                value: ThemeMode.system, child: Text('Tema automático')),
            PopupMenuItem(value: ThemeMode.light, child: Text('Tema claro')),
            PopupMenuItem(value: ThemeMode.dark, child: Text('Tema escuro')),
          ]);
}

ThemeData inkSyncTheme(Brightness brightness) {
  final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xFF65558F), brightness: brightness);
  return ThemeData(
    useMaterial3: true,
    colorScheme: colors,
    scaffoldBackgroundColor: colors.surfaceContainerLowest,
    appBarTheme: AppBarTheme(
        centerTitle: false,
        backgroundColor: colors.surface,
        scrolledUnderElevation: 0,
        titleTextStyle: TextStyle(
            color: colors.onSurface,
            fontSize: 20,
            fontWeight: FontWeight.w600)),
    cardTheme: CardThemeData(
        elevation: 0,
        color: colors.surface,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: colors.outlineVariant))),
    dividerTheme: DividerThemeData(color: colors.outlineVariant, thickness: 1),
    inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: colors.surfaceContainerLow,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12))),
    tooltipTheme:
        const TooltipThemeData(waitDuration: Duration(milliseconds: 500)),
  );
}
