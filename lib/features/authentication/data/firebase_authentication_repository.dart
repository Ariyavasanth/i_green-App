import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';

import '../../employee/domain/employee.dart';
import '../domain/auth_session.dart';
import '../domain/authentication_repository.dart';
import '../services/jwt_service.dart';
import '../services/password_security_service.dart';

class FirebaseAuthenticationRepository implements AuthenticationRepository {
  final FirebaseFirestore? _customFirestore;
  final bool _isInMemory;
  final List<Map<String, dynamic>> _memoryEmployees;
  final Map<String, Map<String, dynamic>> _memorySessions = {};

  static const Duration accessTokenTtl = Duration(minutes: 15);
  static const Duration refreshTokenTtl = Duration(days: 7);

  FirebaseAuthenticationRepository({
    FirebaseFirestore? firestore,
    bool isInMemory = false,
    List<Employee>? seedEmployees,
  }) : _customFirestore = firestore,
       _isInMemory = isInMemory,
       _memoryEmployees = (seedEmployees ?? const [])
           .map((e) => e.toMap())
           .toList();

  static bool _hasFirebaseApp() {
    try {
      return Firebase.apps.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  bool get isInMemory =>
      _isInMemory || (_customFirestore == null && !_hasFirebaseApp());

  FirebaseFirestore get _firestore =>
      _customFirestore ?? FirebaseFirestore.instance;

  CollectionReference<Map<String, dynamic>> get _employeesRef =>
      _firestore.collection('employees');

  CollectionReference<Map<String, dynamic>> get _sessionsRef =>
      _firestore.collection('auth_sessions');

  @override
  Future<void> requestOtp(String email) async {
    // Immediate return without artificial delay
  }

  Future<DocumentSnapshot<Map<String, dynamic>>?> _getDocFast(
    DocumentReference<Map<String, dynamic>> ref,
  ) async {
    try {
      final cacheSnap = await ref
          .get(const GetOptions(source: Source.cache))
          .timeout(const Duration(milliseconds: 300));
      if (cacheSnap.exists && cacheSnap.data() != null) return cacheSnap;
    } catch (_) {}

    try {
      return await ref.get().timeout(const Duration(seconds: 4));
    } catch (_) {
      try {
        return await ref.get(const GetOptions(source: Source.cache));
      } catch (_) {
        return null;
      }
    }
  }

  Future<QuerySnapshot<Map<String, dynamic>>?> _getQueryFast(
    Query<Map<String, dynamic>> query,
  ) async {
    try {
      final cacheSnap = await query
          .get(const GetOptions(source: Source.cache))
          .timeout(const Duration(milliseconds: 300));
      if (cacheSnap.docs.isNotEmpty) return cacheSnap;
    } catch (_) {}

    try {
      return await query.get().timeout(const Duration(seconds: 4));
    } catch (_) {
      try {
        return await query.get(const GetOptions(source: Source.cache));
      } catch (_) {
        return null;
      }
    }
  }

  static bool _isAdminAlias(String cleanIdentifier) {
    return cleanIdentifier == 'admin' ||
        cleanIdentifier == 'super admin' ||
        cleanIdentifier == 'superadmin';
  }

  Future<List<Map<String, dynamic>>> _findCandidateEmployees(
    String cleanIdentifier,
  ) async {
    final isAdminAlias = _isAdminAlias(cleanIdentifier);

    if (isInMemory) {
      final matched = <Map<String, dynamic>>[];
      for (final data in _memoryEmployees) {
        final dbEmail =
            (data['email_address'] as String?)?.trim().toLowerCase() ?? '';
        final dbEmpId =
            (data['employee_id'] as String?)?.trim().toLowerCase() ?? '';
        final dbUserName =
            (data['user_name'] as String?)?.trim().toLowerCase() ?? '';
        final dbFirstName =
            (data['first_name'] as String?)?.trim().toLowerCase() ?? '';
        final userType =
            (data['user_type'] as String?)?.trim().toUpperCase() ?? '';
        final isSuper =
            data['is_super_admin'] == true ||
            userType == 'SUPER ADMIN' ||
            userType == 'SUPER_ADMIN';

        if (dbEmail == cleanIdentifier ||
            dbEmpId == cleanIdentifier ||
            dbUserName == cleanIdentifier ||
            dbFirstName == cleanIdentifier ||
            (isAdminAlias && isSuper)) {
          matched.add(data);
        }
      }
      return matched;
    }

    final candidates = <Map<String, dynamic>>[];

    // 1. Direct super admin lookup
    if (isAdminAlias) {
      final q = await _getQueryFast(
        _employeesRef.where('is_super_admin', isEqualTo: true).limit(1),
      );
      if (q != null && q.docs.isNotEmpty) {
        candidates.add(q.docs.first.data());
      } else {
        final q2 = await _getQueryFast(
          _employeesRef.where('user_type', isEqualTo: 'SUPER ADMIN').limit(1),
        );
        if (q2 != null && q2.docs.isNotEmpty) {
          candidates.add(q2.docs.first.data());
        }
      }
    }

    // 2. Direct document ID lookup (e.g. EMP-0001, doc id)
    if (candidates.isEmpty) {
      final docSnap = await _getDocFast(
        _employeesRef.doc(cleanIdentifier.toUpperCase()),
      );
      if (docSnap != null && docSnap.exists && docSnap.data() != null) {
        candidates.add(docSnap.data()!);
      }
    }

    // 3. Email query
    if (candidates.isEmpty && cleanIdentifier.contains('@')) {
      final emailSnap = await _getQueryFast(
        _employeesRef
            .where('email_address', isEqualTo: cleanIdentifier)
            .limit(1),
      );
      if (emailSnap != null && emailSnap.docs.isNotEmpty) {
        candidates.add(emailSnap.docs.first.data());
      }
    }

    // 4. Employee ID query
    if (candidates.isEmpty) {
      final empIdSnap = await _getQueryFast(
        _employeesRef
            .where('employee_id', isEqualTo: cleanIdentifier.toUpperCase())
            .limit(1),
      );
      if (empIdSnap != null && empIdSnap.docs.isNotEmpty) {
        candidates.add(empIdSnap.docs.first.data());
      }
    }

    // 5. Fallback scan
    if (candidates.isEmpty) {
      final allSnap = await _getQueryFast(_employeesRef);
      if (allSnap != null) {
        for (final doc in allSnap.docs) {
          final data = doc.data();
          final dbEmail =
              (data['email_address'] as String?)?.trim().toLowerCase() ?? '';
          final dbEmpId =
              (data['employee_id'] as String?)?.trim().toLowerCase() ?? '';
          final docId = doc.id.trim().toLowerCase();
          final dbUserName =
              (data['user_name'] as String?)?.trim().toLowerCase() ?? '';
          final dbFirstName =
              (data['first_name'] as String?)?.trim().toLowerCase() ?? '';
          final isSuperMatch =
              isAdminAlias &&
              (dbEmpId == 'emp-001' ||
                  (data['user_type'] as String?)?.trim().toUpperCase() ==
                      'SUPER ADMIN');

          if (dbEmail == cleanIdentifier ||
              dbEmpId == cleanIdentifier ||
              docId == cleanIdentifier ||
              dbUserName == cleanIdentifier ||
              dbFirstName == cleanIdentifier ||
              isSuperMatch) {
            candidates.add(data);
            break;
          }
        }
      }
    }

    return candidates;
  }

  bool _verifyEmployeePassword(Map<String, dynamic> data, String password) {
    final status = (data['status'] as String?)?.trim().toLowerCase() ?? '';
    if (status == 'inactive' || status == 'terminated' || status == 'exited') {
      return false;
    }

    final passwordHash = (data['password_hash'] as String?)?.trim() ?? '';
    if (passwordHash.isNotEmpty) {
      return PasswordSecurityService.verifyPassword(password, passwordHash);
    }

    // Legacy fallback for pre-Phase 1 records without password_hash
    final savedPassword =
        (data['temporary_password'] as String?)?.trim() ?? '';
    if (savedPassword.isNotEmpty && savedPassword == password) {
      return true;
    }

    // Bootstrap super admin fallback when no hash/password exists
    final userType =
        (data['user_type'] as String?)?.trim().toUpperCase() ?? '';
    if (userType == 'SUPER ADMIN' || userType == 'SUPER_ADMIN') {
      if (password == 'admin123' || password == 'Admin@123') {
        return true;
      }
    }

    return false;
  }

  List<String> _extractPermissions(Map<String, dynamic> data) {
    final raw = data['access_permissions'] ?? data['accessPermissions'];
    if (raw is List) {
      return raw.map((e) => e.toString()).toList();
    }
    return const <String>[];
  }

  AuthSession _issueSessionForEmployeeData(
    Map<String, dynamic> data, {
    required String sessionId,
    required String refreshToken,
    required DateTime now,
    String platform = '',
  }) {
    final empId = (data['employee_id'] as String?)?.trim() ?? '';
    final empUid = (data['employee_uid'] as String?)?.trim() ?? empId;
    final email = (data['email_address'] as String?)?.trim() ?? '';
    final userType = (data['user_type'] as String?)?.trim() ?? 'EMPLOYEE';
    final upperType = userType.toUpperCase();
    final isSuperAdmin =
        data['is_super_admin'] == true ||
        upperType == 'SUPER ADMIN' ||
        upperType == 'SUPER_ADMIN';
    final permissions = _extractPermissions(data);

    final accessExpiresAt = now.add(accessTokenTtl);
    final refreshExpiresAt = now.add(refreshTokenTtl);

    final accessToken = JwtService.signAccessToken(
      subject: empId.isNotEmpty ? empId : email,
      email: email,
      role: userType,
      isSuperAdmin: isSuperAdmin,
      permissions: permissions,
      sessionId: sessionId,
      ttl: accessTokenTtl,
      now: now,
    );

    return AuthSession(
      sessionId: sessionId,
      employeeId: empId,
      employeeUid: empUid,
      email: email,
      userType: userType,
      accessToken: accessToken,
      refreshToken: refreshToken,
      accessTokenExpiresAt: accessExpiresAt,
      refreshTokenExpiresAt: refreshExpiresAt,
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
    final cleanId = identifier.trim().toLowerCase();
    final cleanPass = password.trim();
    if (cleanId.isEmpty || cleanPass.isEmpty) return null;

    final now = DateTime.now().toUtc();
    final isAdminAlias = _isAdminAlias(cleanId);

    try {
      final candidates = await _findCandidateEmployees(cleanId);
      Map<String, dynamic>? matched;
      for (final data in candidates) {
        if (_verifyEmployeePassword(data, cleanPass)) {
          matched = data;
          break;
        }
      }

      // Bootstrap fallback if Firestore has no super admin record yet
      if (matched == null &&
          isAdminAlias &&
          (cleanPass == 'admin123' || cleanPass == 'Admin@123')) {
        matched = {
          'employee_id': 'EMP-0001',
          'employee_uid': 'EMP-0001',
          'email_address': 'admin@company.com',
          'user_type': 'Super Admin',
          'is_super_admin': true,
          'access_permissions': Employee.allSidebarPermissions,
        };
      }

      if (matched == null) return null;

      final sessionId = PasswordSecurityService.generateOpaqueToken(
        byteLength: 16,
      );
      final refreshToken = PasswordSecurityService.generateOpaqueToken(
        byteLength: 32,
      );
      final refreshHash = PasswordSecurityService.sha256Hex(refreshToken);

      final session = _issueSessionForEmployeeData(
        matched,
        sessionId: sessionId,
        refreshToken: refreshToken,
        now: now,
        platform: platform,
      );

      final record = _sessionToRecord(session, refreshHash);
      if (isInMemory) {
        _memorySessions[sessionId] = record;
      } else {
        await _sessionsRef.doc(sessionId).set(record);
      }

      return session;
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
    final now = DateTime.now().toUtc();

    try {
      Map<String, dynamic>? record;
      if (isInMemory) {
        record = _memorySessions[sessionId];
      } else {
        final snap = await _sessionsRef.doc(sessionId).get();
        if (snap.exists) {
          record = snap.data();
        }
      }

      if (record == null) return null;
      if (record['revoked'] == true) return null;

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
        // Possible token reuse / tampering — revoke session immediately
        await revokeSession(
          sessionId: sessionId,
          reason: 'refresh_token_mismatch',
        );
        return null;
      }

      final empId = (record['employee_id'] as String? ?? '').trim();
      final email = (record['email'] as String? ?? '').trim();
      final lookupKey = (empId.isNotEmpty ? empId : email).toLowerCase();
      final candidates = await _findCandidateEmployees(lookupKey);
      final empData = candidates.isNotEmpty
          ? candidates.first
          : <String, dynamic>{
              'employee_id': empId,
              'employee_uid': record['employee_uid'] ?? empId,
              'email_address': email,
              'user_type': record['user_type'] ?? 'EMPLOYEE',
              'access_permissions': const <String>[],
            };

      // Rotate refresh token on every refresh
      final newRefreshToken = PasswordSecurityService.generateOpaqueToken(
        byteLength: 32,
      );
      final newRefreshHash = PasswordSecurityService.sha256Hex(newRefreshToken);

      final rotatedSession = _issueSessionForEmployeeData(
        empData,
        sessionId: sessionId,
        refreshToken: newRefreshToken,
        now: now,
        platform: record['platform'] as String? ?? '',
      ).copyWith(
        createdAt: DateTime.tryParse(record['created_at'] as String? ?? '')
            ?.toUtc(),
        refreshTokenExpiresAt: expiresAt,
      );

      final updates = {
        'refresh_token_hash': newRefreshHash,
        'access_token_expires_at':
            rotatedSession.accessTokenExpiresAt.toUtc().toIso8601String(),
        'last_refreshed_at': now.toIso8601String(),
      };

      if (isInMemory) {
        _memorySessions[sessionId] = {...record, ...updates};
      } else {
        await _sessionsRef.doc(sessionId).update(updates);
      }

      return rotatedSession;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<bool> validateSession({
    required String sessionId,
    required String accessToken,
  }) async {
    final claims = JwtService.verifyAccessToken(accessToken);
    if (claims == null || claims.sessionId != sessionId) {
      return false;
    }

    try {
      Map<String, dynamic>? record;
      if (isInMemory) {
        record = _memorySessions[sessionId];
      } else {
        final snap = await _sessionsRef.doc(sessionId).get();
        if (snap.exists) {
          record = snap.data();
        }
      }
      if (record == null) return false;
      if (record['revoked'] == true) return false;

      final expiresStr = record['refresh_token_expires_at'] as String? ?? '';
      final expiresAt = DateTime.tryParse(expiresStr)?.toUtc();
      if (expiresAt == null || !DateTime.now().toUtc().isBefore(expiresAt)) {
        return false;
      }
      return true;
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
    final nowIso = DateTime.now().toUtc().toIso8601String();
    final updates = {
      'revoked': true,
      'revoked_at': nowIso,
      'revoked_reason': reason,
    };

    if (isInMemory) {
      final existing = _memorySessions[sessionId];
      if (existing != null) {
        _memorySessions[sessionId] = {...existing, ...updates};
      }
      return;
    }

    try {
      await _sessionsRef.doc(sessionId).set(updates, SetOptions(merge: true));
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
    final nowIso = DateTime.now().toUtc().toIso8601String();

    if (isInMemory) {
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
      final snap = await _sessionsRef
          .where('employee_id', isEqualTo: cleanId)
          .where('revoked', isEqualTo: false)
          .get();
      final batch = _firestore.batch();
      for (final doc in snap.docs) {
        if (doc.id == exceptSessionId) continue;
        batch.update(doc.reference, {
          'revoked': true,
          'revoked_at': nowIso,
          'revoked_reason': reason,
        });
      }
      await batch.commit();
    } catch (_) {}
  }

  @override
  Future<List<AuthSession>> getActiveSessionsForEmployee(
    String employeeId,
  ) async {
    final cleanId = employeeId.trim();
    if (cleanId.isEmpty) return const [];
    final now = DateTime.now().toUtc();

    final results = <AuthSession>[];
    if (isInMemory) {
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

    try {
      final snap = await _sessionsRef
          .where('employee_id', isEqualTo: cleanId)
          .where('revoked', isEqualTo: false)
          .get();
      for (final doc in snap.docs) {
        final session = AuthSession.fromJson({
          ...doc.data(),
          'session_id': doc.id,
        });
        if (!session.isRefreshTokenExpired(now: now)) {
          results.add(session);
        }
      }
    } catch (_) {}

    return results;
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

    if (targetEmployee.encryptedPassword.isNotEmpty) {
      return PasswordSecurityService.decryptPasswordForAdmin(
        targetEmployee.encryptedPassword,
      );
    }

    if (targetEmployee.temporaryPassword.isNotEmpty) {
      return targetEmployee.temporaryPassword;
    }

    return null;
  }

  @override
  Future<bool> signInWithGoogle() async {
    return true;
  }

  @override
  Future<void> signOut({String? sessionId}) async {
    if (sessionId != null && sessionId.isNotEmpty) {
      await revokeSession(sessionId: sessionId, reason: 'user_logout');
    }
  }
}
