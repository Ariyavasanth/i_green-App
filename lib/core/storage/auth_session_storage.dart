import '../../features/authentication/domain/auth_session.dart';

abstract class AuthSessionStorage {
  String? readUserEmail();
  Future<void> writeUserEmail(String? email);

  AuthSession? readAuthSession();
  Future<void> writeAuthSession(AuthSession? session);
  Future<void> clearSession();
}
