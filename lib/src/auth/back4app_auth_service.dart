import 'package:parse_server_sdk_flutter/parse_server_sdk_flutter.dart';

class AuthFailure implements Exception {
  const AuthFailure(this.message);

  final String message;

  @override
  String toString() => message;
}

class Back4AppAuthService {
  Back4AppAuthService._();

  static final Back4AppAuthService instance = Back4AppAuthService._();

  Future<ParseUser?> currentUser() async {
    final Object? user = await ParseUser.currentUser();
    if (user is! ParseUser) return null;

    final ParseResponse response = await user.getUpdatedUser();
    if (response.success) return user;
    if (response.error?.code == 209) {
      await user.logout();
      return null;
    }
    return user;
  }

  Future<ParseUser> signUp({
    required String email,
    required String password,
  }) async {
    final String normalizedEmail = email.trim().toLowerCase();
    final ParseUser user = ParseUser(
      normalizedEmail,
      password,
      normalizedEmail,
    );
    final ParseResponse response = await user.signUp();
    if (!response.success) {
      throw AuthFailure(_messageFor(response));
    }
    return user;
  }

  Future<ParseUser> logIn({
    required String email,
    required String password,
  }) async {
    final ParseUser user = ParseUser(
      email.trim().toLowerCase(),
      password,
      null,
    );
    final ParseResponse response = await user.login();
    if (!response.success) {
      throw AuthFailure(_messageFor(response));
    }
    return user;
  }

  Future<void> logOut(ParseUser user) async {
    final ParseResponse response = await user.logout();
    if (!response.success) {
      throw AuthFailure(_messageFor(response));
    }
  }

  String _messageFor(ParseResponse response) {
    switch (response.error?.code) {
      case 100:
        return 'Sem conexão com a internet.';
      case 101:
        return 'E-mail ou senha incorretos.';
      case 125:
        return 'Digite um endereço de e-mail válido.';
      case 202:
      case 203:
        return 'Já existe uma conta com este e-mail.';
      default:
        return response.error?.message ??
            'Não foi possível concluir. Tente novamente.';
    }
  }
}
