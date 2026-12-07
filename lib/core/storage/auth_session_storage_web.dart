import 'dart:convert';
import 'dart:html' as html;

import '../../features/authentication/domain/auth_session.dart';
import 'auth_session_storage.dart';

AuthSessionStorage createAuthSessionStorageImpl() => _WebAuthSessionStorage();

Future<void> initAuthSessionStorageImpl() async {}

class _WebAuthSessionStorage implements AuthSessionStorage {
  static const _emailKey = 'auth_user_email';
  static const _sessionKey = 'auth_jwt_session';

  @override
  String? readUserEmail() {
    final value = html.window.localStorage[_emailKey];
    if (value == null || value.trim().isEmpty) return null;
    return value.trim();
  }

  @override
  Future<void> writeUserEmail(String? email) async {
    if (email == null || email.trim().isEmpty) {
      html.window.localStorage.remove(_emailKey);
    } else {
      html.window.localStorage[_emailKey] = email.trim();
    }
  }

  @override
  AuthSession? readAuthSession() {
    final raw = html.window.localStorage[_sessionKey];
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return AuthSession.fromJson(decoded);
      }
      if (decoded is Map) {
        return AuthSession.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return null;
  }

  @override
  Future<void> writeAuthSession(AuthSession? session) async {
    if (session == null) {
      html.window.localStorage.remove(_sessionKey);
      html.window.localStorage.remove(_emailKey);
    } else {
      html.window.localStorage[_sessionKey] = jsonEncode(session.toJson());
      final identifier =
          session.email.isNotEmpty ? session.email : session.employeeId;
      if (identifier.isNotEmpty) {
        html.window.localStorage[_emailKey] = identifier;
      }
    }
  }

  @override
  Future<void> clearSession() async {
    html.window.localStorage.remove(_sessionKey);
    html.window.localStorage.remove(_emailKey);
  }
}
