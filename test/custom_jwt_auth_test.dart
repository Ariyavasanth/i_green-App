import 'package:flutter_application_1/features/authentication/data/firebase_authentication_repository.dart';
import 'package:flutter_application_1/features/authentication/services/jwt_service.dart';
import 'package:flutter_application_1/features/authentication/services/password_security_service.dart';
import 'package:flutter_application_1/features/employee/data/firebase_employee_repository.dart';
import 'package:flutter_application_1/features/employee/domain/employee.dart';
import 'package:flutter_test/flutter_test.dart';

Employee _buildEmployee({
  required String empId,
  required String email,
  String userType = 'EMPLOYEE',
  String password = '',
  String passwordHash = '',
  String encryptedPassword = '',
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
    passwordHash: passwordHash,
    encryptedPassword: encryptedPassword,
    accessPermissions: const ['My Profile'],
  );
}

void main() {
  group('PasswordSecurityService', () {
    test('hashes password with PBKDF2-HMAC-SHA256 and verifies correctly', () {
      final hash1 = PasswordSecurityService.hashPassword(
        'StrongPass@123',
        iterations: 1000,
      );
      final hash2 = PasswordSecurityService.hashPassword(
        'StrongPass@123',
        iterations: 1000,
      );

      expect(PasswordSecurityService.isHashedPassword(hash1), isTrue);
      expect(hash1, isNot(equals(hash2))); // unique random salt
      expect(
        PasswordSecurityService.verifyPassword('StrongPass@123', hash1),
        isTrue,
      );
      expect(
        PasswordSecurityService.verifyPassword('WrongPass@123', hash1),
        isFalse,
      );
    });

    test('encrypts and decrypts password for Admin and rejects tampered MAC', () {
      const plain = 'EmpSecret#2026';
      final encrypted = PasswordSecurityService.encryptPasswordForAdmin(plain);

      expect(PasswordSecurityService.isEncryptedPassword(encrypted), isTrue);
      expect(encrypted, isNot(contains(plain)));
      expect(
        PasswordSecurityService.decryptPasswordForAdmin(encrypted),
        equals(plain),
      );

      // Tamper with ciphertext/mac
      final tampered = '${encrypted.substring(0, encrypted.length - 2)}AA';
      expect(
        PasswordSecurityService.decryptPasswordForAdmin(tampered),
        isNull,
      );
    });
  });

  group('JwtService', () {
    test('signs and verifies HS256 JWT access token and rejects expired/tampered', () {
      final now = DateTime.utc(2026, 12, 7, 10, 0, 0);
      final token = JwtService.signAccessToken(
        subject: 'EMP-0002',
        email: 'jane@igreen.com',
        role: 'EMPLOYEE',
        isSuperAdmin: false,
        permissions: const ['Attendance', 'Leave'],
        sessionId: 'sess-123',
        ttl: const Duration(minutes: 15),
        now: now,
      );

      final claims = JwtService.verifyAccessToken(
        token,
        now: now.add(const Duration(minutes: 5)),
      );
      expect(claims, isNotNull);
      expect(claims!.subject, equals('EMP-0002'));
      expect(claims.email, equals('jane@igreen.com'));
      expect(claims.sessionId, equals('sess-123'));
      expect(claims.permissions, equals(const ['Attendance', 'Leave']));

      // Expired
      final expiredClaims = JwtService.verifyAccessToken(
        token,
        now: now.add(const Duration(minutes: 16)),
      );
      expect(expiredClaims, isNull);

      // Tampered
      final parts = token.split('.');
      final tamperedToken = '${parts[0]}.${parts[1]}.invalid_signature';
      expect(JwtService.verifyAccessToken(tamperedToken, now: now), isNull);
    });
  });

  group('Employee password creation & Admin viewing', () {
    test('addEmployee hashes and encrypts password and clears plaintext', () async {
      final empRepo = FirebaseEmployeeRepository(isInMemory: true);
      final created = await empRepo.addEmployee(
        _buildEmployee(
          empId: 'EMP-0010',
          email: 'alice@igreen.com',
          password: 'AlicePass@99',
        ),
      );

      expect(created.temporaryPassword, isEmpty);
      expect(
        PasswordSecurityService.isHashedPassword(created.passwordHash),
        isTrue,
      );
      expect(
        PasswordSecurityService.verifyPassword('AlicePass@99', created.passwordHash),
        isTrue,
      );
      expect(
        PasswordSecurityService.isEncryptedPassword(created.encryptedPassword),
        isTrue,
      );

      final admin = _buildEmployee(
        empId: 'EMP-0001',
        email: 'admin@igreen.com',
        userType: 'SUPER_ADMIN',
      );
      final nonAdmin = _buildEmployee(
        empId: 'EMP-0011',
        email: 'bob@igreen.com',
        userType: 'EMPLOYEE',
      );

      final authRepo = FirebaseAuthenticationRepository(
        isInMemory: true,
        seedEmployees: [created, admin, nonAdmin],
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

  group('JWT Auth, Refresh Sessions, Logout & Revocation', () {
    test('login, refresh token rotation, logout, and revocation', () async {
      final empRepo = FirebaseEmployeeRepository(isInMemory: true);
      final emp = await empRepo.addEmployee(
        _buildEmployee(
          empId: 'EMP-0020',
          email: 'dev@igreen.com',
          password: 'DevPass@2026',
        ),
      );

      final authRepo = FirebaseAuthenticationRepository(
        isInMemory: true,
        seedEmployees: [emp],
      );

      // Invalid password fails
      final badLogin = await authRepo.loginWithPassword(
        identifier: 'dev@igreen.com',
        password: 'WrongPassword',
      );
      expect(badLogin, isNull);

      // Valid login issues JWT + refresh session
      final session1 = await authRepo.loginWithPassword(
        identifier: 'dev@igreen.com',
        password: 'DevPass@2026',
        platform: 'web',
      );
      expect(session1, isNotNull);
      expect(session1!.isActive, isTrue);
      expect(JwtService.verifyAccessToken(session1.accessToken), isNotNull);
      expect(
        await authRepo.validateSession(
          sessionId: session1.sessionId,
          accessToken: session1.accessToken,
        ),
        isTrue,
      );

      // Refresh rotates refresh token and issues new JWT
      final session2 = await authRepo.refreshSession(
        sessionId: session1.sessionId,
        refreshToken: session1.refreshToken,
      );
      expect(session2, isNotNull);
      expect(session2!.sessionId, equals(session1.sessionId));
      expect(session2.refreshToken, isNot(equals(session1.refreshToken)));

      // Reusing old refresh token revokes the session
      final replayAttempt = await authRepo.refreshSession(
        sessionId: session1.sessionId,
        refreshToken: session1.refreshToken,
      );
      expect(replayAttempt, isNull);
      expect(
        await authRepo.validateSession(
          sessionId: session2.sessionId,
          accessToken: session2.accessToken,
        ),
        isFalse,
      );

      // New login + logout revokes session
      final session3 = await authRepo.loginWithPassword(
        identifier: 'EMP-0020',
        password: 'DevPass@2026',
      );
      expect(session3, isNotNull);
      expect(await authRepo.getActiveSessionsForEmployee('EMP-0020'), hasLength(1));

      await authRepo.signOut(sessionId: session3!.sessionId);
      expect(await authRepo.getActiveSessionsForEmployee('EMP-0020'), isEmpty);
      expect(
        await authRepo.validateSession(
          sessionId: session3.sessionId,
          accessToken: session3.accessToken,
        ),
        isFalse,
      );
    });

    test('revokeAllSessionsForEmployee revokes all active sessions', () async {
      final empRepo = FirebaseEmployeeRepository(isInMemory: true);
      final emp = await empRepo.addEmployee(
        _buildEmployee(
          empId: 'EMP-0030',
          email: 'multi@igreen.com',
          password: 'MultiPass@1',
        ),
      );
      final authRepo = FirebaseAuthenticationRepository(
        isInMemory: true,
        seedEmployees: [emp],
      );

      final s1 = await authRepo.loginWithPassword(
        identifier: 'multi@igreen.com',
        password: 'MultiPass@1',
      );
      final s2 = await authRepo.loginWithPassword(
        identifier: 'multi@igreen.com',
        password: 'MultiPass@1',
      );
      expect(s1, isNotNull);
      expect(s2, isNotNull);
      expect(await authRepo.getActiveSessionsForEmployee('EMP-0030'), hasLength(2));

      await authRepo.revokeAllSessionsForEmployee(employeeId: 'EMP-0030');
      expect(await authRepo.getActiveSessionsForEmployee('EMP-0030'), isEmpty);
    });
  });
}
