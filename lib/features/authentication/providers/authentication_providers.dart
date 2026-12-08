import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/storage/auth_session_storage.dart';
import '../../../core/storage/auth_session_storage_factory.dart';
import '../data/firebase_authentication_repository.dart';
import '../domain/auth_session.dart';
import '../domain/authentication_repository.dart';

final authSessionStorageProvider = Provider<AuthSessionStorage>(
  (_) => createAuthSessionStorage(),
);

final authenticationRepositoryProvider = Provider<AuthenticationRepository>(
  (ref) => FirebaseAuthenticationRepository(
    sessionStorage: ref.read(authSessionStorageProvider),
  ),
);

final currentUserEmailProvider = StateProvider<String?>((ref) {
  final storage = ref.read(authSessionStorageProvider);
  final session = storage.readAuthSession();
  if (session != null && session.isActive) {
    return session.email.isNotEmpty ? session.email : session.employeeId;
  }
  return storage.readUserEmail();
});

final currentAuthSessionProvider = StateProvider<AuthSession?>((ref) {
  final storage = ref.read(authSessionStorageProvider);
  return storage.readAuthSession();
});

/// Coordinates JWT access token refresh, logout, and session revocation.
class AuthSessionController {
  AuthSessionController(this._ref);

  final Ref _ref;

  /// Ensures the current session has a valid, non-expired JWT access token.
  /// Refreshes via refresh token if expired or within 60s of expiry.
  /// Returns the active [AuthSession], or `null` if invalid/revoked.
  Future<AuthSession?> ensureValidSession() async {
    final storage = _ref.read(authSessionStorageProvider);
    final repo = _ref.read(authenticationRepositoryProvider);
    final current = _ref.read(currentAuthSessionProvider) ??
        storage.readAuthSession();

    if (current == null) return null;
    if (current.revoked || current.isRefreshTokenExpired()) {
      await logout();
      return null;
    }

    if (!current.isAccessTokenExpired(skew: const Duration(seconds: 60))) {
      final stillValid = await repo.validateSession(
        sessionId: current.sessionId,
        accessToken: current.accessToken,
      );
      if (stillValid) return current;
      await logout();
      return null;
    }

    final refreshed = await repo.refreshSession(
      sessionId: current.sessionId,
      refreshToken: current.refreshToken,
    );
    if (refreshed == null) {
      await logout();
      return null;
    }

    await storage.writeAuthSession(refreshed);
    _ref.read(currentAuthSessionProvider.notifier).state = refreshed;
    final identifier =
        refreshed.email.isNotEmpty ? refreshed.email : refreshed.employeeId;
    if (identifier.isNotEmpty) {
      _ref.read(currentUserEmailProvider.notifier).state = identifier;
    }
    return refreshed;
  }

  /// Logs out the current session, revoking it on the backend and clearing storage.
  Future<void> logout() async {
    final storage = _ref.read(authSessionStorageProvider);
    final repo = _ref.read(authenticationRepositoryProvider);
    final current = _ref.read(currentAuthSessionProvider) ??
        storage.readAuthSession();

    await repo.signOut(sessionId: current?.sessionId);
    await storage.clearSession();
    _ref.read(currentAuthSessionProvider.notifier).state = null;
    _ref.read(currentUserEmailProvider.notifier).state = null;
  }
}

final authSessionControllerProvider = Provider<AuthSessionController>(
  (ref) => AuthSessionController(ref),
);
