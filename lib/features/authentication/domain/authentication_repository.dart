import '../../employee/domain/employee.dart';
import '../domain/auth_session.dart';

abstract interface class AuthenticationRepository {
  Future<void> requestOtp(String email);

  Future<bool> verifyOtp({required String email, required String otp});

  Future<AuthSession?> loginWithPassword({
    required String identifier,
    required String password,
    String platform = '',
  });

  Future<AuthSession?> refreshSession({
    required String sessionId,
    required String refreshToken,
  });

  Future<bool> validateSession({
    required String sessionId,
    required String accessToken,
  });

  Future<void> revokeSession({
    required String sessionId,
    String reason = 'revoked',
  });

  Future<void> revokeAllSessionsForEmployee({
    required String employeeId,
    String? exceptSessionId,
    String reason = 'admin_revoked',
  });

  Future<List<AuthSession>> getActiveSessionsForEmployee(String employeeId);

  Future<String?> getDecryptedPasswordForAdmin({
    required Employee targetEmployee,
    required Employee requester,
  });

  Future<bool> setEmployeePassword({
    required String employeeId,
    required String password,
    String? accessToken,
  });

  Future<bool> signInWithGoogle();

  Future<void> signOut({String? sessionId});
}
