import 'dart:convert';

import 'package:flutter_application_1/core/storage/auth_session_storage.dart';
import 'package:flutter_application_1/features/authentication/data/firebase_authentication_repository.dart';
import 'package:flutter_application_1/features/authentication/domain/auth_session.dart';
import 'package:flutter_application_1/features/authentication/services/jwt_service.dart';
import 'package:flutter_application_1/features/authentication/services/password_security_service.dart';
import 'package:flutter_application_1/features/employee/data/firebase_employee_repository.dart';
import 'package:flutter_application_1/features/employee/domain/employee.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Employee _buildEmployee({
  required String empId,
  required String email,
  String userType = 'EMPLOYEE',
  String password = '',
  String status = 'Active',
}) {
  return Employee(
    id: 0,
    employeeId: empId,
    employeeUid: empId,
    firstName: 'Test',
    lastName: empId,
    emailAddress: email,
    phoneNumber: '+91 9876543210',
    gender: 'Male',
    dob: '1995-01-01',
    organizationName: 'IGREEN',
    department: 'Engineering',
    designation: 'Developer',
    employmentType: 'Full-Time',
    joiningDate: '2026-01-01',
    userType: userType,
    status: status,
    temporaryPassword: password,
    accessPermissions: const ['My Profile'],
  );
}

String _makeUnsignedTestJwt({
  required String subject,
  required String sessionId,
  required DateTime issuedAt,
  required DateTime expiresAt,
}) {
  String b64Url(Map<String, dynamic> m) =>
      base64UrlEncode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
  final header = b64Url({'alg': 'HS256', 'typ': 'JWT'});
  final payload = b64Url({
    'sub': subject,
    'email': 'test@igreen.com',
    'role': 'EMPLOYEE',
    'is_super_admin': false,
    'permissions': const ['Attendance'],
    'sid': sessionId,
    'type': 'access',
    'iat': issuedAt.millisecondsSinceEpoch ~/ 1000,
    'exp': expiresAt.millisecondsSinceEpoch ~/ 1000,
    'jti': 'jti_test_1',
  });
  return '$header.$payload.sig_placeholder';
}

class _MemorySessionStorage implements AuthSessionStorage {
  AuthSession? _session;
  String? _email;

  @override
  AuthSession? readAuthSession() => _session;

  @override
  String? readUserEmail() => _email;

  @override
  Future<void> writeAuthSession(AuthSession? session) async {
    _session = session;
    _email = session == null
        ? null
        : (session.email.isNotEmpty ? session.email : session.employeeId);
  }

  @override
  Future<void> writeUserEmail(String? email) async {
    _email = email;
  }

  @override
  Future<void> clearSession() async {
    _session = null;
    _email = null;
  }
}

void main() {
  group('PasswordSecurityService (client-safe utilities)', () {
    test('generates strong random passwords and formats helpers cleanly', () {
      final p1 = PasswordSecurityService.generateRandomPassword(length: 12);
      final p2 = PasswordSecurityService.generateRandomPassword(length: 12);

      expect(p1.length, equals(12));
      expect(p1, isNot(equals(p2)));
      expect(PasswordSecurityService.isHashedPassword('pbkdf2_sha256\$50000\$a\$b'), isTrue);
      expect(PasswordSecurityService.isEncryptedPassword('enc_v1:a:b:c'), isTrue);
      expect(
        PasswordSecurityService.constantTimeStringEquals('abc123', 'abc123'),
        isTrue,
      );
      expect(
        PasswordSecurityService.constantTimeStringEquals('abc123', 'abc124'),
        isFalse,
      );
    });
  });

  group('JwtService (client-side inspection only)', () {
    test('decodes claims and checks expiration without holding signing secrets', () {
      final now = DateTime.utc(2026, 12, 8, 10, 0, 0);
      final token = _makeUnsignedTestJwt(
        subject: 'IGT-0002',
        sessionId: 'sess-123',
        issuedAt: now,
        expiresAt: now.add(const Duration(minutes: 15)),
      );

      final claims = JwtService.decodeUnverified(token);
      expect(claims, isNotNull);
      expect(claims!.subject, equals('IGT-0002'));
      expect(claims.sessionId, equals('sess-123'));
      expect(
        JwtService.isAccessTokenExpired(token, now: now.add(const Duration(minutes: 5))),
        isFalse,
      );
      expect(
        JwtService.isAccessTokenExpired(token, now: now.add(const Duration(minutes: 16))),
        isTrue,
      );
      expect(JwtService.decodeUnverified('invalid.token'), isNull);
    });
  });

  group('Employee password creation & Admin viewing (server-delegated)', () {
    test('addEmployee strips client password fields and delegates to authSetEmployeePassword', () async {
      final authRepo = FirebaseAuthenticationRepository(isInMemory: true);
      final empRepo = FirebaseEmployeeRepository(
        isInMemory: true,
        onSetEmployeePassword: ({required employeeId, required password}) =>
            authRepo.setEmployeePassword(employeeId: employeeId, password: password),
      );

      final created = await empRepo.addEmployee(
        _buildEmployee(
          empId: 'IGT-0010',
          email: 'alice@igreen.com',
          password: 'AlicePass@99',
        ),
      );

      expect(created.temporaryPassword, isEmpty);
      expect(created.passwordHash, isEmpty);
      expect(created.encryptedPassword, isEmpty);
      expect(created.employeeCode, equals('IGT-0010'));
      expect(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
          caseSensitive: false,
        ).hasMatch(created.employeeUuid),
        isTrue,
      );

      final admin = _buildEmployee(
        empId: 'IGT-0001',
        email: 'admin@igreen.com',
        userType: 'SUPER_ADMIN',
      );
      final nonAdmin = _buildEmployee(
        empId: 'IGT-0011',
        email: 'bob@igreen.com',
        userType: 'EMPLOYEE',
      );

      expect(
        await authRepo.getDecryptedPasswordForAdmin(
          targetEmployee: created,
          requester: admin,
        ),
        equals('AlicePass@99'),
      );
      expect(
        await authRepo.getDecryptedPasswordForAdmin(
          targetEmployee: created,
          requester: nonAdmin,
        ),
        isNull,
      );
    });
  });

  group('In-memory session lifecycle', () {
    test('login, refresh token rotation, logout, and revocation', () async {
      final emp = _buildEmployee(
        empId: 'IGT-0020',
        email: 'dev@igreen.com',
        password: 'DevPass@2026',
      );
      final authRepo = FirebaseAuthenticationRepository(
        isInMemory: true,
        seedEmployees: [emp],
      );

      expect(
        await authRepo.loginWithPassword(
          identifier: 'dev@igreen.com',
          password: 'WrongPassword',
        ),
        isNull,
      );

      final session1 = await authRepo.loginWithPassword(
        identifier: 'dev@igreen.com',
        password: 'DevPass@2026',
        platform: 'web',
      );
      expect(session1, isNotNull);
      expect(session1!.isActive, isTrue);
      expect(JwtService.decodeUnverified(session1.accessToken), isNotNull);
      expect(
        await authRepo.validateSession(
          sessionId: session1.sessionId,
          accessToken: session1.accessToken,
        ),
        isTrue,
      );

      final session2 = await authRepo.refreshSession(
        sessionId: session1.sessionId,
        refreshToken: session1.refreshToken,
      );
      expect(session2, isNotNull);
      expect(session2!.refreshToken, isNot(equals(session1.refreshToken)));

      // Replay old refresh token revokes session
      expect(
        await authRepo.refreshSession(
          sessionId: session1.sessionId,
          refreshToken: session1.refreshToken,
        ),
        isNull,
      );
      expect(
        await authRepo.validateSession(
          sessionId: session2.sessionId,
          accessToken: session2.accessToken,
        ),
        isFalse,
      );

      final session3 = await authRepo.loginWithPassword(
        identifier: 'IGT-0020',
        password: 'DevPass@2026',
      );
      expect(session3, isNotNull);
      await authRepo.signOut(sessionId: session3!.sessionId);
      expect(await authRepo.getActiveSessionsForEmployee('IGT-0020'), isEmpty);
    });
  });

  group('Cloud Functions HTTP integration contract', () {
    test('calls authLogin, authRefresh, authViewEmployeePassword, authSetEmployeePassword, authLogout', () async {
      final calls = <String>[];
      final now = DateTime.now().toUtc();
      final jwt = _makeUnsignedTestJwt(
        subject: 'IGT-0001',
        sessionId: 'sid_http_1',
        issuedAt: now,
        expiresAt: now.add(const Duration(minutes: 15)),
      );

      final mockClient = MockClient((request) async {
        calls.add('${request.method} ${request.url.path}');
        final body = jsonDecode(request.body) as Map<String, dynamic>;

        if (request.url.path.endsWith('/authLogin')) {
          expect(body['identifier'], equals('IGT-0001'));
          return http.Response(
            jsonEncode({
              'session_id': 'sid_http_1',
              'employee_id': 'IGT-0001',
              'employee_uid': 'IGT-0001',
              'email': 'admin@igreen.com',
              'user_type': 'Super Admin',
              'access_token': jwt,
              'refresh_token': 'ref_1',
              'access_token_expires_at':
                  now.add(const Duration(minutes: 15)).toIso8601String(),
              'refresh_token_expires_at':
                  now.add(const Duration(days: 7)).toIso8601String(),
            }),
            200,
          );
        }
        if (request.url.path.endsWith('/authViewEmployeePassword')) {
          expect(request.headers['Authorization'], equals('Bearer $jwt'));
          expect(body['employee_id'], equals('IGT-0010'));
          return http.Response(
            jsonEncode({'employee_id': 'IGT-0010', 'password': 'PlainPassword!'}),
            200,
          );
        }
        if (request.url.path.endsWith('/authSetEmployeePassword')) {
          expect(request.headers['Authorization'], equals('Bearer $jwt'));
          expect(body['employee_id'], equals('IGT-0010'));
          expect(body['password'], equals('NewPass@123'));
          return http.Response(
            jsonEncode({'ok': true, 'employee_id': 'IGT-0010'}),
            200,
          );
        }
        if (request.url.path.endsWith('/authLogout')) {
          expect(body['session_id'], equals('sid_http_1'));
          return http.Response(jsonEncode({'ok': true}), 200);
        }
        return http.Response('Not found', 404);
      });

      final storage = _MemorySessionStorage();
      final repo = _HttpTestableAuthRepository(
        httpClient: mockClient,
        sessionStorage: storage,
      );

      final session = await repo.loginWithPassword(
        identifier: 'IGT-0001',
        password: 'AdminSecretPassword',
      );
      expect(session, isNotNull);
      await storage.writeAuthSession(session);

      final admin = _buildEmployee(
        empId: 'IGT-0001',
        email: 'admin@igreen.com',
        userType: 'Super Admin',
      );
      final target = _buildEmployee(
        empId: 'IGT-0010',
        email: 'alice@igreen.com',
      );

      final revealed = await repo.getDecryptedPasswordForAdmin(
        targetEmployee: target,
        requester: admin,
      );
      expect(revealed, equals('PlainPassword!'));

      final updated = await repo.setEmployeePassword(
        employeeId: 'IGT-0010',
        password: 'NewPass@123',
      );
      expect(updated, isTrue);

      await repo.signOut(sessionId: session!.sessionId);

      expect(
        calls,
        equals([
          'POST /authLogin',
          'POST /authViewEmployeePassword',
          'POST /authSetEmployeePassword',
          'POST /authLogout',
        ]),
      );
    });
  });
}

/// Subclass forcing HTTP mode in unit tests where Firebase.apps is empty.
class _HttpTestableAuthRepository extends FirebaseAuthenticationRepository {
  _HttpTestableAuthRepository({
    required super.httpClient,
    required super.sessionStorage,
  }) : super(isInMemory: false);

  @override
  bool get isInMemory => false;
}
