import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:http/http.dart' as http;

import '../../../core/storage/auth_session_storage.dart';
import '../../employee/domain/employee.dart';
import '../domain/auth_session.dart';
import '../domain/authentication_repository.dart';
import '../services/jwt_service.dart';
import '../services/password_security_service.dart';

class FirebaseAuthenticationRepository implements AuthenticationRepository {
  static const String defaultFunctionsBaseUrl =
      'https://us-central1-i-green-tech.cloudfunctions.net';
  static const Duration accessTokenTtl = Duration(minutes: 15);
  static const Duration refreshTokenTtl = Duration(days: 7);
  static const Duration _requestTimeout = Duration(seconds: 15);

  final String _functionsBaseUrl;
  final http.Client? _httpClient;
  final AuthSessionStorage? _sessionStorage;
  final bool _isInMemory;
  final List<Map<String, dynamic>> _memoryEmployees;
  final Map<String, Map<String, dynamic>> _memorySessions = {};
  final Map<String, _InMemorySecretEntry> _memorySecrets = {};
  late final String _inMemoryEphemeralKey;

  FirebaseAuthenticationRepository({
    String functionsBaseUrl = defaultFunctionsBaseUrl,
    http.Client? httpClient,
    AuthSessionStorage? sessionStorage,
    bool isInMemory = false,
    List<Employee>? seedEmployees,
  }) : _functionsBaseUrl = functionsBaseUrl.replaceAll(RegExp(r'/+$'), ''),
       _httpClient = httpClient,
       _sessionStorage = sessionStorage,
       _isInMemory = isInMemory,
       _memoryEmployees = (seedEmployees ?? const [])
           .map((e) => e.toMap())
           .toList() {
    _inMemoryEphemeralKey = PasswordSecurityService.generateOpaqueToken(
      byteLength: 32,
    );
    for (final emp in seedEmployees ?? const <Employee>[]) {
      final key = (emp.employeeId.isNotEmpty ? emp.employeeId : emp.emailAddress)
          .trim()
          .toUpperCase();
      if (key.isEmpty) continue;
      if (emp.temporaryPassword.isNotEmpty) {
        _setInMemorySecret(key, emp.temporaryPassword);
      } else if (emp.passwordHash.isNotEmpty) {
        _memorySecrets[key] = _InMemorySecretEntry(
          hash: emp.passwordHash,
          plainForTest: null,
        );
      }
    }
  }

  static bool _hasFirebaseApp() {
    try {
      return Firebase.apps.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  bool get isInMemory => _isInMemory || !_hasFirebaseApp();

  void _setInMemorySecret(String key, String password) {
    final salt = PasswordSecurityService.generateOpaqueToken(byteLength: 16);
    final digest = PasswordSecurityService.sha256Hex('$salt:$password');
    _memorySecrets[key] = _InMemorySecretEntry(
      hash: 'mem_sha256\$$salt\$$digest',
      plainForTest: password,
    );
  }

  bool _verifyInMemorySecret(String key, String password) {
    final entry = _memorySecrets[key];
    if (entry == null) return false;
    if (entry.hash.startsWith('mem_sha256\$')) {
      final parts = entry.hash.split('\$');
      if (parts.length != 3) return false;
      final expected = PasswordSecurityService.sha256Hex('${parts[1]}:$password');
      return PasswordSecurityService.constantTimeStringEquals(expected, parts[2]);
    }
    return false;
  }

  Future<({int statusCode, Map<String, dynamic> body})> _postJson(
    String endpointName,
    Map<String, dynamic> payload, {
    String? bearerToken,
  }) async {
    final client = _httpClient ?? http.Client();
    final uri = Uri.parse('$_functionsBaseUrl/$endpointName');
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (bearerToken != null && bearerToken.isNotEmpty)
        'Authorization': 'Bearer $bearerToken',
    };

    try {
      final response = await client
          .post(uri, headers: headers, body: jsonEncode(payload))
          .timeout(_requestTimeout);
      Map<String, dynamic> decoded = const {};
      if (response.body.trim().isNotEmpty) {
        final raw = jsonDecode(response.body);
        if (raw is Map<String, dynamic>) {
          decoded = raw;
        } else if (raw is Map) {
          decoded = Map<String, dynamic>.from(raw);
        }
      }
      return (statusCode: response.statusCode, body: decoded);
    } finally {
      if (_httpClient == null) {
        client.close();
      }
    }
  }

  Future<String?> _resolveAccessToken([String? explicitToken]) async {
    if (explicitToken != null && explicitToken.trim().isNotEmpty) {
      return explicitToken.trim();
    }
    final stored = _sessionStorage?.readAuthSession();
    if (stored == null || stored.revoked || stored.isRefreshTokenExpired()) {
      return null;
    }
    if (!stored.isAccessTokenExpired(skew: const Duration(seconds: 30))) {
      return stored.accessToken;
    }
    final refreshed = await refreshSession(
      sessionId: stored.sessionId,
      refreshToken: stored.refreshToken,
    );
    if (refreshed != null) {
      await _sessionStorage?.writeAuthSession(refreshed);
      return refreshed.accessToken;
    }
    return null;
  }

  @override
  Future<void> requestOtp(String email) async {
    // Password authentication is used instead of OTP.
  }

  static bool _isAdminAlias(String cleanIdentifier) {
    return cleanIdentifier == 'admin' ||
        cleanIdentifier == 'super admin' ||
        cleanIdentifier == 'superadmin';
  }

  List<String> _extractPermissions(Map<String, dynamic> data) {
    final raw = data['access_permissions'] ?? data['accessPermissions'];
    if (raw is List) {
      return raw.map((e) => e.toString()).toList();
    }
    return const <String>[];
  }

  String _signInMemoryTestJwt({
    required String subject,
    required String email,
    required String role,
    required bool isSuperAdmin,
    required List<String> permissions,
    required String sessionId,
    required DateTime now,
  }) {
    String b64Url(List<int> bytes) =>
        base64UrlEncode(bytes).replaceAll('=', '');
    final header = b64Url(utf8.encode(jsonEncode({'alg': 'HS256', 'typ': 'JWT'})));
    final payload = b64Url(
      utf8.encode(
        jsonEncode({
          'sub': subject,
          'email': email,
          'role': role,
          'is_super_admin': isSuperAdmin,
          'permissions': permissions,
          'sid': sessionId,
          'type': 'access',
          'iat': now.millisecondsSinceEpoch ~/ 1000,
          'exp': now.add(accessTokenTtl).millisecondsSinceEpoch ~/ 1000,
          'jti': PasswordSecurityService.generateOpaqueToken(byteLength: 12),
        }),
      ),
    );
    final input = '$header.$payload';
    final sig = b64Url(
      Hmac(sha256, utf8.encode(_inMemoryEphemeralKey))
          .convert(utf8.encode(input))
          .bytes,
    );
    return '$input.$sig';
  }

  AuthSession _issueInMemorySession(
    Map<String, dynamic> data, {
    required String sessionId,
    required String refreshToken,
    required DateTime now,
    String platform = '',
  }) {
    final empId = (data['employee_id'] as String?)?.trim() ?? '';
    final empUid = (data['employee_uid'] as String?)?.trim() ?? empId;
    final empUuid = (data['employee_uuid'] as String?)?.trim() ?? '';
    final empCode = (data['employee_code'] as String?)?.trim() ?? empId;
    final orgId = (data['organization_id'] as String?)?.trim() ?? '';
    final email = (data['email_address'] as String?)?.trim() ?? '';
    final userType = (data['user_type'] as String?)?.trim() ?? 'EMPLOYEE';
    final upperType = userType.toUpperCase();
    final isSuperAdmin =
        data['is_super_admin'] == true ||
        upperType == 'SUPER ADMIN' ||
        upperType == 'SUPER_ADMIN';
    final permissions = _extractPermissions(data);

    final accessToken = _signInMemoryTestJwt(
      subject: empId.isNotEmpty ? empId : email,
      email: email,
      role: userType,
      isSuperAdmin: isSuperAdmin,
      permissions: permissions,
      sessionId: sessionId,
      now: now,
    );

    return AuthSession(
      sessionId: sessionId,
      employeeId: empId,
      employeeUid: empUid,
      employeeUuid: empUuid,
      employeeCode: empCode,
      organizationId: orgId,
      email: email,
      userType: userType,
      accessToken: accessToken,
      refreshToken: refreshToken,
      accessTokenExpiresAt: now.add(accessTokenTtl),
      refreshTokenExpiresAt: now.add(refreshTokenTtl),
      revoked: false,
      createdAt: now,
      lastRefreshedAt: now,
      platform: platform,
    );
  }

  Map<String, dynamic> _sessionToRecord(
    AuthSession session,
    String refreshTokenHash,
  ) {
    return {
      'session_id': session.sessionId,
      'employee_id': session.employeeId,
      'employee_uid': session.employeeUid,
      'email': session.email,
      'user_type': session.userType,
      'refresh_token_hash': refreshTokenHash,
      'access_token_expires_at':
          session.accessTokenExpiresAt.toUtc().toIso8601String(),
      'refresh_token_expires_at':
          session.refreshTokenExpiresAt.toUtc().toIso8601String(),
      'revoked': session.revoked,
      'revoked_at': session.revokedAt?.toUtc().toIso8601String(),
      'revoked_reason': session.revokedReason,
      'created_at': session.createdAt?.toUtc().toIso8601String(),
      'last_refreshed_at': session.lastRefreshedAt?.toUtc().toIso8601String(),
      'platform': session.platform,
    };
  }

  @override
  Future<AuthSession?> loginWithPassword({
    required String identifier,
    required String password,
    String platform = '',
  }) async {
    final cleanId = identifier.trim();
    final cleanPass = password.trim();
    if (cleanId.isEmpty || cleanPass.isEmpty) return null;

    if (isInMemory) {
      final lowerId = cleanId.toLowerCase();
      final isAdminAlias = _isAdminAlias(lowerId);
      Map<String, dynamic>? matched;

      for (final data in _memoryEmployees) {
        final status = (data['status'] as String?)?.trim().toLowerCase() ?? '';
        if (status == 'inactive' || status == 'terminated' || status == 'exited') {
          continue;
        }
        final dbEmail =
            (data['email_address'] as String?)?.trim().toLowerCase() ?? '';
        final dbEmpId =
            (data['employee_id'] as String?)?.trim().toLowerCase() ?? '';
        final userType =
            (data['user_type'] as String?)?.trim().toUpperCase() ?? '';
        final isSuper =
            data['is_super_admin'] == true ||
            userType == 'SUPER ADMIN' ||
            userType == 'SUPER_ADMIN';

        if (dbEmail == lowerId ||
            dbEmpId == lowerId ||
            (isAdminAlias && isSuper)) {
          final key = dbEmpId.isNotEmpty
              ? dbEmpId.toUpperCase()
              : dbEmail.toUpperCase();
          if (_verifyInMemorySecret(key, cleanPass)) {
            matched = data;
            break;
          }
        }
      }
      if (matched == null) return null;

      final now = DateTime.now().toUtc();
      final sessionId = PasswordSecurityService.generateOpaqueToken(
        byteLength: 16,
      );
      final refreshToken = PasswordSecurityService.generateOpaqueToken(
        byteLength: 32,
      );
      final refreshHash = PasswordSecurityService.sha256Hex(refreshToken);
      final session = _issueInMemorySession(
        matched,
        sessionId: sessionId,
        refreshToken: refreshToken,
        now: now,
        platform: platform,
      );
      _memorySessions[sessionId] = _sessionToRecord(session, refreshHash);
      return session;
    }

    try {
      final res = await _postJson('authLogin', {
        'identifier': cleanId,
        'password': cleanPass,
        'platform': platform,
      });
      if (res.statusCode != 200 || res.body['access_token'] == null) {
        return null;
      }
      return AuthSession.fromJson({
        ...res.body,
        'platform': platform,
        'revoked': false,
      });
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> verifyOtp({required String email, required String otp}) async {
    final session = await loginWithPassword(identifier: email, password: otp);
    return session != null;
  }

  @override
  Future<AuthSession?> refreshSession({
    required String sessionId,
    required String refreshToken,
  }) async {
    if (sessionId.isEmpty || refreshToken.isEmpty) return null;

    if (isInMemory) {
      final now = DateTime.now().toUtc();
      final record = _memorySessions[sessionId];
      if (record == null || record['revoked'] == true) return null;

      final expiresStr = record['refresh_token_expires_at'] as String? ?? '';
      final expiresAt = DateTime.tryParse(expiresStr)?.toUtc();
      if (expiresAt == null || !now.isBefore(expiresAt)) {
        await revokeSession(sessionId: sessionId, reason: 'expired');
        return null;
      }

      final storedHash = record['refresh_token_hash'] as String? ?? '';
      final presentedHash = PasswordSecurityService.sha256Hex(refreshToken);
      if (!PasswordSecurityService.constantTimeStringEquals(
        storedHash,
        presentedHash,
      )) {
        await revokeSession(
          sessionId: sessionId,
          reason: 'refresh_token_mismatch',
        );
        return null;
      }

      final empId = (record['employee_id'] as String? ?? '').trim();
      final email = (record['email'] as String? ?? '').trim();
      final empData = _memoryEmployees.where((e) {
        return ((e['employee_id'] as String? ?? '').trim().toLowerCase() ==
                empId.toLowerCase()) ||
            ((e['email_address'] as String? ?? '').trim().toLowerCase() ==
                email.toLowerCase());
      }).firstOrNull ?? {
        'employee_id': empId,
        'employee_uid': record['employee_uid'] ?? empId,
        'email_address': email,
        'user_type': record['user_type'] ?? 'EMPLOYEE',
      };

      final newRefreshToken = PasswordSecurityService.generateOpaqueToken(
        byteLength: 32,
      );
      final newRefreshHash = PasswordSecurityService.sha256Hex(newRefreshToken);
      final rotatedSession = _issueInMemorySession(
        empData,
        sessionId: sessionId,
        refreshToken: newRefreshToken,
        now: now,
        platform: record['platform'] as String? ?? '',
      ).copyWith(
        createdAt:
            DateTime.tryParse(record['created_at'] as String? ?? '')?.toUtc(),
        refreshTokenExpiresAt: expiresAt,
      );
      _memorySessions[sessionId] = {
        ...record,
        'refresh_token_hash': newRefreshHash,
        'access_token_expires_at':
            rotatedSession.accessTokenExpiresAt.toUtc().toIso8601String(),
        'last_refreshed_at': now.toIso8601String(),
      };
      return rotatedSession;
    }

    try {
      final res = await _postJson('authRefresh', {
        'session_id': sessionId,
        'refresh_token': refreshToken,
      });
      if (res.statusCode != 200 || res.body['access_token'] == null) {
        return null;
      }
      return AuthSession.fromJson({
        ...res.body,
        'revoked': false,
      });
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> validateSession({
    required String sessionId,
    required String accessToken,
  }) async {
    if (sessionId.isEmpty || accessToken.isEmpty) return false;
    final claims = JwtService.decodeUnverified(accessToken);
    if (claims == null ||
        claims.sessionId != sessionId ||
        claims.isExpiredAt(DateTime.now().toUtc())) {
      return false;
    }

    if (isInMemory) {
      final record = _memorySessions[sessionId];
      if (record == null || record['revoked'] == true) return false;
      final expiresStr = record['refresh_token_expires_at'] as String? ?? '';
      final expiresAt = DateTime.tryParse(expiresStr)?.toUtc();
      return expiresAt != null && DateTime.now().toUtc().isBefore(expiresAt);
    }

    try {
      final res = await _postJson(
        'authValidateSession',
        {'session_id': sessionId},
        bearerToken: accessToken,
      );
      return res.statusCode == 200 && res.body['valid'] == true;
    } catch (_) {
      return false;
    }
  }

  @override
  Future<void> revokeSession({
    required String sessionId,
    String reason = 'revoked',
  }) async {
    if (sessionId.isEmpty) return;

    if (isInMemory) {
      final existing = _memorySessions[sessionId];
      if (existing != null) {
        _memorySessions[sessionId] = {
          ...existing,
          'revoked': true,
          'revoked_at': DateTime.now().toUtc().toIso8601String(),
          'revoked_reason': reason,
        };
      }
      return;
    }

    try {
      final token = await _resolveAccessToken();
      if (token != null) {
        final res = await _postJson(
          'authRevokeSession',
          {'session_id': sessionId, 'reason': reason},
          bearerToken: token,
        );
        if (res.statusCode == 200) return;
      }
      await _postJson('authLogout', {'session_id': sessionId});
    } catch (_) {}
  }

  @override
  Future<void> revokeAllSessionsForEmployee({
    required String employeeId,
    String? exceptSessionId,
    String reason = 'admin_revoked',
  }) async {
    final cleanId = employeeId.trim();
    if (cleanId.isEmpty) return;

    if (isInMemory) {
      final nowIso = DateTime.now().toUtc().toIso8601String();
      for (final entry in _memorySessions.entries) {
        if (entry.key == exceptSessionId) continue;
        final recEmpId = (entry.value['employee_id'] as String? ?? '').trim();
        if (recEmpId.toLowerCase() == cleanId.toLowerCase() &&
            entry.value['revoked'] != true) {
          _memorySessions[entry.key] = {
            ...entry.value,
            'revoked': true,
            'revoked_at': nowIso,
            'revoked_reason': reason,
          };
        }
      }
      return;
    }

    try {
      final token = await _resolveAccessToken();
      if (token == null) return;
      await _postJson(
        'authRevokeSession',
        {'employee_id': cleanId, 'reason': reason},
        bearerToken: token,
      );
    } catch (_) {}
  }

  @override
  Future<List<AuthSession>> getActiveSessionsForEmployee(
    String employeeId,
  ) async {
    final cleanId = employeeId.trim();
    if (cleanId.isEmpty) return const [];
    final now = DateTime.now().toUtc();

    if (isInMemory) {
      final results = <AuthSession>[];
      for (final rec in _memorySessions.values) {
        final recEmpId = (rec['employee_id'] as String? ?? '').trim();
        if (recEmpId.toLowerCase() == cleanId.toLowerCase() &&
            rec['revoked'] != true) {
          final session = AuthSession.fromJson(rec);
          if (!session.isRefreshTokenExpired(now: now)) {
            results.add(session);
          }
        }
      }
      return results;
    }

    final current = _sessionStorage?.readAuthSession();
    if (current != null &&
        current.isActive &&
        current.employeeId.toLowerCase() == cleanId.toLowerCase()) {
      return [current];
    }
    return const [];
  }

  @override
  Future<String?> getDecryptedPasswordForAdmin({
    required Employee targetEmployee,
    required Employee requester,
  }) async {
    final requesterType = requester.userType.trim().toUpperCase();
    final isAuthorisedAdmin =
        requester.isSuperAdmin ||
        requesterType == 'ADMIN' ||
        requesterType == 'SUPER ADMIN' ||
        requesterType == 'SUPER_ADMIN';
    if (!isAuthorisedAdmin) {
      return null;
    }

    final targetId = targetEmployee.employeeId.trim().isNotEmpty
        ? targetEmployee.employeeId.trim()
        : targetEmployee.employeeUid.trim();
    if (targetId.isEmpty) return null;

    if (isInMemory) {
      return _memorySecrets[targetId.toUpperCase()]?.plainForTest;
    }

    try {
      final token = await _resolveAccessToken();
      if (token == null) return null;
      final res = await _postJson(
        'authViewEmployeePassword',
        {'employee_id': targetId},
        bearerToken: token,
      );
      if (res.statusCode != 200) return null;
      return res.body['password'] as String?;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> setEmployeePassword({
    required String employeeId,
    required String password,
    String? accessToken,
  }) async {
    final cleanId = employeeId.trim();
    final cleanPass = password.trim();
    if (cleanId.isEmpty) {
      throw ArgumentError('Employee ID is required.');
    }
    if (cleanPass.length < 6) {
      throw ArgumentError('Password must be at least 6 characters.');
    }

    if (isInMemory) {
      _setInMemorySecret(cleanId.toUpperCase(), cleanPass);
      return true;
    }

    final token = await _resolveAccessToken(accessToken);
    if (token == null) {
      throw StateError('No active Admin JWT session. Please log out and log in again.');
    }
    final res = await _postJson(
      'authSetEmployeePassword',
      {'employee_id': cleanId, 'password': cleanPass},
      bearerToken: token,
    );
    if (res.statusCode == 200 && res.body['ok'] == true) {
      return true;
    }
    final serverMsg = res.body['error']?.toString();
    throw StateError(
      serverMsg != null && serverMsg.isNotEmpty
          ? serverMsg
          : 'Server returned HTTP ${res.statusCode}',
    );
  }

  @override
  Future<bool> signInWithGoogle() async {
    return true;
  }

  @override
  Future<void> signOut({String? sessionId}) async {
    if (sessionId == null || sessionId.isEmpty) return;

    if (isInMemory) {
      await revokeSession(sessionId: sessionId, reason: 'user_logout');
      return;
    }

    try {
      await _postJson('authLogout', {'session_id': sessionId});
    } catch (_) {}
  }
}

class _InMemorySecretEntry {
  const _InMemorySecretEntry({
    required this.hash,
    required this.plainForTest,
  });

  final String hash;
  final String? plainForTest;
}
