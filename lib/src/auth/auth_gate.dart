import 'package:flutter/material.dart';
import 'package:parse_server_sdk_flutter/parse_server_sdk_flutter.dart';

import '../library/notebook_library_screen.dart';
import '../storage/notebook_storage.dart';
import 'auth_screen.dart';
import '../workspace/study_access.dart';
import 'back4app_auth_service.dart';

class AuthGate extends StatefulWidget {
  const AuthGate({required this.storage, super.key});

  final NotebookStorage storage;

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  ParseUser? _user;
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _restoreSession();
  }

  Future<void> _restoreSession() async {
    try {
      final ParseUser? user = await Back4AppAuthService.instance.currentUser();
      if (user == null) await StudyAccess.setOwner('');
      if (!mounted) return;
      setState(() {
        _user = user;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  void _authenticated(ParseUser user) {
    setState(() {
      _user = user;
      _error = null;
    });
  }

  Future<void> _logOut() async {
    final ParseUser? user = _user;
    if (user == null) return;
    await Back4AppAuthService.instance.logOut(user);
    await StudyAccess.setOwner('');
    if (!mounted) return;
    setState(() => _user = null);
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const _AuthLoadingView();
    }
    if (_error != null) {
      return _AuthErrorView(onRetry: _restoreSession);
    }
    final ParseUser? user = _user;
    if (user == null) {
      return AuthScreen(onAuthenticated: _authenticated);
    }
    return NotebookLibraryScreen(
      storage: widget.storage,
      user: user,
      userEmail: user.emailAddress ?? user.username ?? 'Conta InkSync',
      onSignOut: _logOut,
    );
  }
}

class _AuthLoadingView extends StatelessWidget {
  const _AuthLoadingView();

  @override
  Widget build(BuildContext context) {
    return const Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.draw_outlined, size: 64),
            SizedBox(height: 16),
            Text('InkSync', style: TextStyle(fontSize: 28)),
            SizedBox(height: 20),
            CircularProgressIndicator(),
          ],
        ),
      ),
    );
  }
}

class _AuthErrorView extends StatelessWidget {
  const _AuthErrorView({required this.onRetry});

  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Icon(Icons.error_outline, size: 56),
            const SizedBox(height: 12),
            const Text('Não foi possível abrir a sessão salva.'),
            const SizedBox(height: 12),
            FilledButton.tonal(
              onPressed: onRetry,
              child: const Text('Tentar novamente'),
            ),
          ],
        ),
      ),
    );
  }
}
