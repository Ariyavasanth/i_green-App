import 'dart:convert';

/// Decoded claims from a JWT access token issued by the backend.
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

/// Client-side JWT payload inspector.
///
/// Signing and signature verification occur exclusively on Firebase Cloud
/// Functions using `AUTH_JWT_SECRET`.
class JwtService {
  JwtService._();

  static const Duration defaultAccessTokenTtl = Duration(minutes: 15);

  static List<int> _decodeBase64Url(String input) {
    final normalized = base64Url.normalize(input);
    return base64Url.decode(normalized);
  }

  /// Decodes JWT claims without verifying signature (for client UI / expiry checks).
  static JwtClaims? decodeUnverified(String token) {
    final parts = token.split('.');
    if (parts.length != 3) return null;
    try {
      final headerJson =
          jsonDecode(utf8.decode(_decodeBase64Url(parts[0])))
              as Map<String, dynamic>;
      if (headerJson['alg'] != 'HS256' || headerJson['typ'] != 'JWT') {
        return null;
      }
      final payloadJson =
          jsonDecode(utf8.decode(_decodeBase64Url(parts[1])))
              as Map<String, dynamic>;
      final claims = JwtClaims.fromJson(payloadJson);
      if (claims.type != 'access' || claims.subject.isEmpty) {
        return null;
      }
      return claims;
    } catch (_) {
      return null;
    }
  }

  /// Returns `true` if [token] is malformed or expired at [now].
  static bool isAccessTokenExpired(String token, {DateTime? now}) {
    final claims = decodeUnverified(token);
    if (claims == null) return true;
    final checkTime = (now ?? DateTime.now()).toUtc();
    return claims.isExpiredAt(checkTime);
  }
}
