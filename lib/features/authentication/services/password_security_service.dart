import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Client-side utility helpers for password UI generation and token handling.
///
/// All password hashing, password encryption/decryption, and JWT signing occur
/// exclusively on Firebase Cloud Functions using server-side secrets.
class PasswordSecurityService {
  PasswordSecurityService._();

  static const String hashPrefix = 'pbkdf2_sha256';
  static const String encPrefix = 'enc_v1';

  static final Random _secureRandom = Random.secure();

  /// Generates a cryptographically random byte list.
  static Uint8List randomBytes(int length) {
    final out = Uint8List(length);
    for (int i = 0; i < length; i++) {
      out[i] = _secureRandom.nextInt(256);
    }
    return out;
  }

  /// Generates a random URL-safe opaque token.
  static String generateOpaqueToken({int byteLength = 32}) {
    return base64UrlEncode(randomBytes(byteLength)).replaceAll('=', '');
  }

  /// Generates a cryptographically random strong password for Admin forms.
  static String generateRandomPassword({int length = 10}) {
    const upper = 'ABCDEFGHJKLMNPQRSTUVWXYZ';
    const lower = 'abcdefghjkmnpqrstuvwxyz';
    const digits = '23456789';
    const symbols = '@#\$%!&*';
    const all = '$upper$lower$digits$symbols';

    final chars = <String>[
      upper[_secureRandom.nextInt(upper.length)],
      lower[_secureRandom.nextInt(lower.length)],
      digits[_secureRandom.nextInt(digits.length)],
      symbols[_secureRandom.nextInt(symbols.length)],
    ];
    while (chars.length < length) {
      chars.add(all[_secureRandom.nextInt(all.length)]);
    }
    chars.shuffle(_secureRandom);
    return chars.join();
  }

  /// Computes lowercase hex SHA-256 digest of [input].
  static String sha256Hex(String input) {
    return sha256.convert(utf8.encode(input)).toString();
  }

  /// Constant-time comparison of two byte lists.
  static bool constantTimeEquals(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }

  /// Constant-time comparison of two strings.
  static bool constantTimeStringEquals(String a, String b) {
    return constantTimeEquals(utf8.encode(a), utf8.encode(b));
  }

  /// Returns true if [value] looks like a PBKDF2-HMAC-SHA256 hash.
  static bool isHashedPassword(String value) {
    return value.startsWith('$hashPrefix\$');
  }

  /// Returns true if [value] looks like an encrypted password payload.
  static bool isEncryptedPassword(String value) {
    return value.startsWith('$encPrefix:');
  }
}
