import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'password_security_service.dart';

/// Decoded and verified claims from an HS256 JWT access token.
class JwtClaims {
  const JwtClaims({
    required this.subject,
    required this.email,
    required this.role,
    required this.isSuperAdmin,
    required this.permissions,
    required this.sessionId,
    required this.type,
    required this.issuedAt,
    required this.expiresAt,
    required this.jti,
  });

  final String subject;
  final String email;
  final String role;
  final bool isSuperAdmin;
  final List<String> permissions;
  final String sessionId;
  final String type;
  final DateTime issuedAt;
  final DateTime expiresAt;
  final String jti;

  bool isExpiredAt(DateTime now) => !now.isBefore(expiresAt);

  factory JwtClaims.fromJson(Map<String, dynamic> map) {
    final iatSec = (map['iat'] as num?)?.toInt() ?? 0;
    final expSec = (map['exp'] as num?)?.toInt() ?? 0;
    final rawPerms = map['permissions'];
    final perms = rawPerms is List
        ? rawPerms.map((e) => e.toString()).toList()
        : const <String>[];

    return JwtClaims(
      subject: map['sub'] as String? ?? '',
      email: map['email'] as String? ?? '',
      role: map['role'] as String? ?? '',
      isSuperAdmin: map['is_super_admin'] as bool? ?? false,
      permissions: perms,
      sessionId: map['sid'] as String? ?? '',
      type: map['type'] as String? ?? '',
      issuedAt: DateTime.fromMillisecondsSinceEpoch(iatSec * 1000, isUtc: true),
      expiresAt: DateTime.fromMillisecondsSinceEpoch(expSec * 1000, isUtc: true),
      jti: map['jti'] as String? ?? '',
    );
  }
}

/// RFC 7519 HS256 JWT signer & verifier for access tokens.
class JwtService {
  JwtService._();

  static const Duration defaultAccessTokenTtl = Duration(minutes: 15);
  static const String _defaultJwtSecret =
      'igreen_tech_hrms_jwt_hs256_secret_2026';

  static String _base64UrlNoPad(List<int> bytes) {
    return base64UrlEncode(bytes).replaceAll('=', '');
  }

  static List<int> _decodeBase64Url(String input) {
    final normalized = base64Url.normalize(input);
    return base64Url.decode(normalized);
  }

  /// Signs a new HS256 JWT access token.
  static String signAccessToken({
    required String subject,
    required String email,
    required String role,
    required bool isSuperAdmin,
    required List<String> permissions,
    required String sessionId,
    Duration ttl = defaultAccessTokenTtl,
    DateTime? now,
    String? secret,
  }) {
    final issuedAt = (now ?? DateTime.now()).toUtc();
    final expiresAt = issuedAt.add(ttl);
    final header = <String, dynamic>{'alg': 'HS256', 'typ': 'JWT'};
    final payload = <String, dynamic>{
      'sub': subject,
      'email': email,
      'role': role,
      'is_super_admin': isSuperAdmin,
      'permissions': permissions,
      'sid': sessionId,
      'type': 'access',
      'iat': issuedAt.millisecondsSinceEpoch ~/ 1000,
      'exp': expiresAt.millisecondsSinceEpoch ~/ 1000,
      'jti': PasswordSecurityService.generateOpaqueToken(byteLength: 12),
    };

    final encodedHeader = _base64UrlNoPad(utf8.encode(jsonEncode(header)));
    final encodedPayload = _base64UrlNoPad(utf8.encode(jsonEncode(payload)));
    final signingInput = '$encodedHeader.$encodedPayload';

    final key = utf8.encode(secret ?? _defaultJwtSecret);
    final sigBytes = Hmac(sha256, key).convert(utf8.encode(signingInput)).bytes;
    final encodedSig = _base64UrlNoPad(sigBytes);

    return '$signingInput.$encodedSig';
  }

  /// Verifies [token] signature, algorithm, token type, and expiration.
  /// Returns `null` if invalid or expired.
  static JwtClaims? verifyAccessToken(
    String token, {
    String? secret,
    DateTime? now,
  }) {
    final parts = token.split('.');
    if (parts.length != 3) return null;

    try {
      final headerJson =
          jsonDecode(utf8.decode(_decodeBase64Url(parts[0])))
              as Map<String, dynamic>;
      if (headerJson['alg'] != 'HS256' || headerJson['typ'] != 'JWT') {
        return null;
      }

      final signingInput = '${parts[0]}.${parts[1]}';
      final key = utf8.encode(secret ?? _defaultJwtSecret);
      final expectedSig =
          Hmac(sha256, key).convert(utf8.encode(signingInput)).bytes;
      final actualSig = _decodeBase64Url(parts[2]);

      if (!PasswordSecurityService.constantTimeEquals(expectedSig, actualSig)) {
        return null;
      }

      final payloadJson =
          jsonDecode(utf8.decode(_decodeBase64Url(parts[1])))
              as Map<String, dynamic>;
      final claims = JwtClaims.fromJson(payloadJson);
      if (claims.type != 'access' || claims.subject.isEmpty) {
        return null;
      }

      final checkTime = (now ?? DateTime.now()).toUtc();
      if (claims.isExpiredAt(checkTime)) {
        return null;
      }

      return claims;
    } catch (_) {
      return null;
    }
  }

  /// Decodes JWT claims without verifying signature or expiry.
  static JwtClaims? decodeUnverified(String token) {
    final parts = token.split('.');
    if (parts.length != 3) return null;
    try {
      final payloadJson =
          jsonDecode(utf8.decode(_decodeBase64Url(parts[1])))
              as Map<String, dynamic>;
      return JwtClaims.fromJson(payloadJson);
    } catch (_) {
      return null;
    }
  }
}
