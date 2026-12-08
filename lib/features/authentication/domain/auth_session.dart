/// Represents an authenticated JWT + Refresh Token session.
class AuthSession {
  const AuthSession({
    required this.sessionId,
    required this.employeeId,
    required this.employeeUid,
    this.employeeUuid = '',
    this.employeeCode = '',
    this.organizationId = '',
    required this.email,
    required this.userType,
    required this.accessToken,
    required this.refreshToken,
    required this.accessTokenExpiresAt,
    required this.refreshTokenExpiresAt,
    this.revoked = false,
    this.revokedAt,
    this.revokedReason,
    this.createdAt,
    this.lastRefreshedAt,
    this.platform = '',
  });

  final String sessionId;
  final String employeeId;
  final String employeeUid;
  final String employeeUuid;
  final String employeeCode;
  final String organizationId;
  final String email;
  final String userType;
  final String accessToken;
  final String refreshToken;
  final DateTime accessTokenExpiresAt;
  final DateTime refreshTokenExpiresAt;
  final bool revoked;
  final DateTime? revokedAt;
  final String? revokedReason;
  final DateTime? createdAt;
  final DateTime? lastRefreshedAt;
  final String platform;

  bool isAccessTokenExpired({DateTime? now, Duration skew = Duration.zero}) {
    final check = (now ?? DateTime.now()).toUtc().add(skew);
    return !check.isBefore(accessTokenExpiresAt.toUtc());
  }

  bool isRefreshTokenExpired({DateTime? now}) {
    final check = (now ?? DateTime.now()).toUtc();
    return !check.isBefore(refreshTokenExpiresAt.toUtc());
  }

  bool get isActive => !revoked && !isRefreshTokenExpired();

  AuthSession copyWith({
    String? sessionId,
    String? employeeId,
    String? employeeUid,
    String? employeeUuid,
    String? employeeCode,
    String? organizationId,
    String? email,
    String? userType,
    String? accessToken,
    String? refreshToken,
    DateTime? accessTokenExpiresAt,
    DateTime? refreshTokenExpiresAt,
    bool? revoked,
    DateTime? revokedAt,
    String? revokedReason,
    DateTime? createdAt,
    DateTime? lastRefreshedAt,
    String? platform,
  }) {
    return AuthSession(
      sessionId: sessionId ?? this.sessionId,
      employeeId: employeeId ?? this.employeeId,
      employeeUid: employeeUid ?? this.employeeUid,
      employeeUuid: employeeUuid ?? this.employeeUuid,
      employeeCode: employeeCode ?? this.employeeCode,
      organizationId: organizationId ?? this.organizationId,
      email: email ?? this.email,
      userType: userType ?? this.userType,
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
      accessTokenExpiresAt: accessTokenExpiresAt ?? this.accessTokenExpiresAt,
      refreshTokenExpiresAt:
          refreshTokenExpiresAt ?? this.refreshTokenExpiresAt,
      revoked: revoked ?? this.revoked,
      revokedAt: revokedAt ?? this.revokedAt,
      revokedReason: revokedReason ?? this.revokedReason,
      createdAt: createdAt ?? this.createdAt,
      lastRefreshedAt: lastRefreshedAt ?? this.lastRefreshedAt,
      platform: platform ?? this.platform,
    );
  }

  Map<String, dynamic> toJson() => {
        'session_id': sessionId,
        'employee_id': employeeId,
        'employee_uid': employeeUid,
        if (employeeUuid.isNotEmpty) 'employee_uuid': employeeUuid,
        if (employeeCode.isNotEmpty) 'employee_code': employeeCode,
        if (organizationId.isNotEmpty) 'organization_id': organizationId,
        'email': email,
        'user_type': userType,
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'access_token_expires_at': accessTokenExpiresAt.toUtc().toIso8601String(),
        'refresh_token_expires_at':
            refreshTokenExpiresAt.toUtc().toIso8601String(),
        'revoked': revoked,
        'revoked_at': revokedAt?.toUtc().toIso8601String(),
        'revoked_reason': revokedReason,
        'created_at': createdAt?.toUtc().toIso8601String(),
        'last_refreshed_at': lastRefreshedAt?.toUtc().toIso8601String(),
        'platform': platform,
      };

  factory AuthSession.fromJson(Map<String, dynamic> map) {
    DateTime parseDate(dynamic v, DateTime fallback) {
      if (v is String && v.isNotEmpty) {
        return DateTime.tryParse(v)?.toUtc() ?? fallback;
      }
      return fallback;
    }

    DateTime? parseNullableDate(dynamic v) {
      if (v is String && v.isNotEmpty) {
        return DateTime.tryParse(v)?.toUtc();
      }
      return null;
    }

    final now = DateTime.now().toUtc();
    return AuthSession(
      sessionId: map['session_id'] as String? ?? '',
      employeeId: map['employee_id'] as String? ?? '',
      employeeUid: map['employee_uid'] as String? ?? '',
      employeeUuid: map['employee_uuid'] as String? ?? '',
      employeeCode:
          map['employee_code'] as String? ?? (map['employee_id'] as String? ?? ''),
      organizationId: map['organization_id'] as String? ?? '',
      email: map['email'] as String? ?? '',
      userType: map['user_type'] as String? ?? '',
      accessToken: map['access_token'] as String? ?? '',
      refreshToken: map['refresh_token'] as String? ?? '',
      accessTokenExpiresAt: parseDate(map['access_token_expires_at'], now),
      refreshTokenExpiresAt: parseDate(map['refresh_token_expires_at'], now),
      revoked: map['revoked'] as bool? ?? false,
      revokedAt: parseNullableDate(map['revoked_at']),
      revokedReason: map['revoked_reason'] as String?,
      createdAt: parseNullableDate(map['created_at']),
      lastRefreshedAt: parseNullableDate(map['last_refreshed_at']),
      platform: map['platform'] as String? ?? '',
    );
  }
}
