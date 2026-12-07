import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../features/authentication/domain/auth_session.dart';
import 'auth_session_storage.dart';

AuthSessionStorage createAuthSessionStorageImpl() =>
    SharedPreferencesAuthSessionStorage();

Future<void> initAuthSessionStorageImpl() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    SharedPreferencesAuthSessionStorage.setPrefs(prefs);
  } catch (_) {}
}

class SharedPreferencesAuthSessionStorage implements AuthSessionStorage {
  static const _emailKey = 'auth_user_email';
  static const _sessionKey = 'auth_jwt_session';
  static SharedPreferences? _prefs;
  static String? _memoryEmailFallback;
  static AuthSession? _memorySessionFallback;

  static void setPrefs(SharedPreferences prefs) {
    _prefs = prefs;
  }

  @override
  String? readUserEmail() {
    return _prefs?.getString(_emailKey) ?? _memoryEmailFallback;
  }

  @override
  Future<void> writeUserEmail(String? email) async {
    _memoryEmailFallback = email;
    try {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      _prefs = prefs;
      if (email == null || email.trim().isEmpty) {
        await prefs.remove(_emailKey);
      } else {
        await prefs.setString(_emailKey, email.trim());
      }
    } catch (_) {}
  }

  @override
  AuthSession? readAuthSession() {
    final raw = _prefs?.getString(_sessionKey);
    if (raw != null && raw.trim().isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          return AuthSession.fromJson(decoded);
        }
        if (decoded is Map) {
          return AuthSession.fromJson(Map<String, dynamic>.from(decoded));
        }
      } catch (_) {}
    }
    return _memorySessionFallback;
  }

  @override
  Future<void> writeAuthSession(AuthSession? session) async {
    _memorySessionFallback = session;
    if (session == null) {
      _memoryEmailFallback = null;
    } else {
      final identifier =
          session.email.isNotEmpty ? session.email : session.employeeId;
      if (identifier.isNotEmpty) {
        _memoryEmailFallback = identifier;
      }
    }
    try {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      _prefs = prefs;
      if (session == null) {
        await prefs.remove(_sessionKey);
        await prefs.remove(_emailKey);
      } else {
        await prefs.setString(_sessionKey, jsonEncode(session.toJson()));
        final identifier =
            session.email.isNotEmpty ? session.email : session.employeeId;
        if (identifier.isNotEmpty) {
          await prefs.setString(_emailKey, identifier);
        }
      }
    } catch (_) {}
  }

  @override
  Future<void> clearSession() async {
    _memorySessionFallback = null;
    _memoryEmailFallback = null;
    try {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      _prefs = prefs;
      await prefs.remove(_sessionKey);
      await prefs.remove(_emailKey);
    } catch (_) {}
  }
}
