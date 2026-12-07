import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Cryptographic utilities for Phase 1 password management:
/// - Salted PBKDF2-HMAC-SHA256 password hashing for login verification.
/// - Authenticated AES-256-CBC + HMAC-SHA256 (Encrypt-then-MAC) encryption
///   for authorised Admin password viewing.
/// - SHA-256 token hashing for refresh token storage.
class PasswordSecurityService {
  PasswordSecurityService._();

  static const String hashPrefix = 'pbkdf2_sha256';
  static const int defaultIterations = 50000;
  static const int _saltLength = 16;
  static const int _derivedKeyLength = 32;

  static const String encPrefix = 'enc_v1';

  // Default application secret used when no external secret is injected.
  // In production Cloud Functions, override via environment/Secret Manager.
  static const String _defaultAppSecret =
      'igreen_tech_hrms_phase1_auth_secret_2026';

  static final Random _secureRandom = Random.secure();

  /// Generates a cryptographically random bytes list.
  static Uint8List randomBytes(int length) {
    final out = Uint8List(length);
    for (int i = 0; i < length; i++) {
      out[i] = _secureRandom.nextInt(256);
    }
    return out;
  }

  /// Generates a random URL-safe opaque token (e.g. for refresh tokens / jti).
  static String generateOpaqueToken({int byteLength = 32}) {
    return base64UrlEncode(randomBytes(byteLength)).replaceAll('=', '');
  }

  /// Generates a cryptographically random strong password.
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

  /// Returns true if [value] already looks like a PBKDF2-HMAC-SHA256 hash.
  static bool isHashedPassword(String value) {
    return value.startsWith('$hashPrefix\$');
  }

  /// Returns true if [value] already looks like an encrypted password payload.
  static bool isEncryptedPassword(String value) {
    return value.startsWith('$encPrefix:');
  }

  /// Hashes [password] using PBKDF2-HMAC-SHA256 with a random 16-byte salt.
  /// Format: `pbkdf2_sha256$<iterations>$<salt_b64>$<hash_b64>`
  static String hashPassword(
    String password, {
    int iterations = defaultIterations,
  }) {
    final salt = randomBytes(_saltLength);
    final dk = _pbkdf2HmacSha256(
      utf8.encode(password),
      salt,
      iterations,
      _derivedKeyLength,
    );
    return '$hashPrefix\$$iterations\$${base64Encode(salt)}\$${base64Encode(dk)}';
  }

  /// Verifies [password] against a stored PBKDF2-HMAC-SHA256 [storedHash].
  static bool verifyPassword(String password, String storedHash) {
    if (password.isEmpty || storedHash.isEmpty) return false;
    final parts = storedHash.split('\$');
    if (parts.length != 4 || parts[0] != hashPrefix) return false;

    final iterations = int.tryParse(parts[1]);
    if (iterations == null || iterations <= 0) return false;

    try {
      final salt = base64Decode(parts[2]);
      final expected = base64Decode(parts[3]);
      final actual = _pbkdf2HmacSha256(
        utf8.encode(password),
        salt,
        iterations,
        expected.length,
      );
      return constantTimeEquals(actual, expected);
    } catch (_) {
      return false;
    }
  }

  /// Encrypts [plaintext] using AES-256-CBC + HMAC-SHA256 (Encrypt-then-MAC).
  /// Format: `enc_v1:<iv_b64>:<ciphertext_b64>:<mac_b64>`
  static String encryptPasswordForAdmin(String plaintext, {String? secret}) {
    if (plaintext.isEmpty) return '';
    final keyMaterial = secret ?? _defaultAppSecret;
    final encKey = Uint8List.fromList(
      sha256.convert(utf8.encode('$keyMaterial:enc')).bytes,
    );
    final macKey = sha256.convert(utf8.encode('$keyMaterial:mac')).bytes;

    final iv = randomBytes(16);
    final padded = _pkcs7Pad(utf8.encode(plaintext), 16);
    final ciphertext = _aes256CbcEncrypt(padded, encKey, iv);

    final ivB64 = base64Encode(iv);
    final ctB64 = base64Encode(ciphertext);
    final macInput = utf8.encode('$encPrefix:$ivB64:$ctB64');
    final mac = Hmac(sha256, macKey).convert(macInput).bytes;
    final macB64 = base64Encode(mac);

    return '$encPrefix:$ivB64:$ctB64:$macB64';
  }

  /// Decrypts an [encryptedPayload] produced by [encryptPasswordForAdmin].
  /// Returns `null` if the payload is invalid or fails MAC verification.
  static String? decryptPasswordForAdmin(
    String encryptedPayload, {
    String? secret,
  }) {
    if (encryptedPayload.isEmpty) return null;
    final parts = encryptedPayload.split(':');
    if (parts.length != 4 || parts[0] != encPrefix) return null;

    try {
      final keyMaterial = secret ?? _defaultAppSecret;
      final encKey = Uint8List.fromList(
        sha256.convert(utf8.encode('$keyMaterial:enc')).bytes,
      );
      final macKey = sha256.convert(utf8.encode('$keyMaterial:mac')).bytes;

      final ivB64 = parts[1];
      final ctB64 = parts[2];
      final macB64 = parts[3];

      final macInput = utf8.encode('$encPrefix:$ivB64:$ctB64');
      final expectedMac = Hmac(sha256, macKey).convert(macInput).bytes;
      final actualMac = base64Decode(macB64);

      if (!constantTimeEquals(expectedMac, actualMac)) {
        return null;
      }

      final iv = base64Decode(ivB64);
      final ciphertext = base64Decode(ctB64);
      if (iv.length != 16 || ciphertext.isEmpty || ciphertext.length % 16 != 0) {
        return null;
      }

      final padded = _aes256CbcDecrypt(ciphertext, encKey, iv);
      final unpadded = _pkcs7Unpad(padded, 16);
      if (unpadded == null) return null;
      return utf8.decode(unpadded);
    } catch (_) {
      return null;
    }
  }

  // ── PBKDF2-HMAC-SHA256 ─────────────────────────────────────────────────────

  static Uint8List _pbkdf2HmacSha256(
    List<int> password,
    List<int> salt,
    int iterations,
    int keyLength,
  ) {
    const hashLen = 32;
    final blockCount = (keyLength + hashLen - 1) ~/ hashLen;
    final output = Uint8List(blockCount * hashLen);
    final hmac = Hmac(sha256, password);

    for (int block = 1; block <= blockCount; block++) {
      final blockBytes = Uint8List(salt.length + 4);
      blockBytes.setAll(0, salt);
      blockBytes[salt.length] = (block >> 24) & 0xff;
      blockBytes[salt.length + 1] = (block >> 16) & 0xff;
      blockBytes[salt.length + 2] = (block >> 8) & 0xff;
      blockBytes[salt.length + 3] = block & 0xff;

      var u = Uint8List.fromList(hmac.convert(blockBytes).bytes);
      final t = Uint8List.fromList(u);

      for (int i = 1; i < iterations; i++) {
        u = Uint8List.fromList(hmac.convert(u).bytes);
        for (int j = 0; j < hashLen; j++) {
          t[j] ^= u[j];
        }
      }

      output.setAll((block - 1) * hashLen, t);
    }

    return Uint8List.sublistView(output, 0, keyLength);
  }

  // ── PKCS7 Padding ──────────────────────────────────────────────────────────

  static Uint8List _pkcs7Pad(List<int> data, int blockSize) {
    final padLen = blockSize - (data.length % blockSize);
    final out = Uint8List(data.length + padLen);
    out.setAll(0, data);
    for (int i = data.length; i < out.length; i++) {
      out[i] = padLen;
    }
    return out;
  }

  static Uint8List? _pkcs7Unpad(Uint8List data, int blockSize) {
    if (data.isEmpty || data.length % blockSize != 0) return null;
    final padLen = data.last;
    if (padLen < 1 || padLen > blockSize) return null;
    for (int i = data.length - padLen; i < data.length; i++) {
      if (data[i] != padLen) return null;
    }
    return Uint8List.sublistView(data, 0, data.length - padLen);
  }

  // ── AES-256-CBC (FIPS 197) ─────────────────────────────────────────────────

  static Uint8List _aes256CbcEncrypt(
    Uint8List plaintext,
    Uint8List key,
    Uint8List iv,
  ) {
    final roundKeys = _aes256KeyExpansion(key);
    final out = Uint8List(plaintext.length);
    var prev = Uint8List.fromList(iv);

    for (int offset = 0; offset < plaintext.length; offset += 16) {
      final block = Uint8List(16);
      for (int i = 0; i < 16; i++) {
        block[i] = plaintext[offset + i] ^ prev[i];
      }
      final encrypted = _aesEncryptBlock(block, roundKeys);
      out.setAll(offset, encrypted);
      prev = encrypted;
    }
    return out;
  }

  static Uint8List _aes256CbcDecrypt(
    List<int> ciphertext,
    Uint8List key,
    List<int> iv,
  ) {
    final roundKeys = _aes256KeyExpansion(key);
    final out = Uint8List(ciphertext.length);
    var prev = Uint8List.fromList(iv);

    for (int offset = 0; offset < ciphertext.length; offset += 16) {
      final block = Uint8List.fromList(ciphertext.sublist(offset, offset + 16));
      final decrypted = _aesDecryptBlock(block, roundKeys);
      for (int i = 0; i < 16; i++) {
        out[offset + i] = decrypted[i] ^ prev[i];
      }
      prev = block;
    }
    return out;
  }

  static const List<int> _sbox = [
    0x63, 0x7c, 0x77, 0x7b, 0xf2, 0x6b, 0x6f, 0xc5, 0x30, 0x01, 0x67, 0x2b, 0xfe, 0xd7, 0xab, 0x76,
    0xca, 0x82, 0xc9, 0x7d, 0xfa, 0x59, 0x47, 0xf0, 0xad, 0xd4, 0xa2, 0xaf, 0x9c, 0xa4, 0x72, 0xc0,
    0xb7, 0xfd, 0x93, 0x26, 0x36, 0x3f, 0xf7, 0xcc, 0x34, 0xa5, 0xe5, 0xf1, 0x71, 0xd8, 0x31, 0x15,
    0x04, 0xc7, 0x23, 0xc3, 0x18, 0x96, 0x05, 0x9a, 0x07, 0x12, 0x80, 0xe2, 0xeb, 0x27, 0xb2, 0x75,
    0x09, 0x83, 0x2c, 0x1a, 0x1b, 0x6e, 0x5a, 0xa0, 0x52, 0x3b, 0xd6, 0xb3, 0x29, 0xe3, 0x2f, 0x84,
    0x53, 0xd1, 0x00, 0xed, 0x20, 0xfc, 0xb1, 0x5b, 0x6a, 0xcb, 0xbe, 0x39, 0x4a, 0x4c, 0x58, 0xcf,
    0xd0, 0xef, 0xaa, 0xfb, 0x43, 0x4d, 0x33, 0x85, 0x45, 0xf9, 0x02, 0x7f, 0x50, 0x3c, 0x9f, 0xa8,
    0x51, 0xa3, 0x40, 0x8f, 0x92, 0x9d, 0x38, 0xf5, 0xbc, 0xb6, 0xda, 0x21, 0x10, 0xff, 0xf3, 0xd2,
    0xcd, 0x0c, 0x13, 0xec, 0x5f, 0x97, 0x44, 0x17, 0xc4, 0xa7, 0x7e, 0x3d, 0x64, 0x5d, 0x19, 0x73,
    0x60, 0x81, 0x4f, 0xdc, 0x22, 0x2a, 0x90, 0x88, 0x46, 0xee, 0xb8, 0x14, 0xde, 0x5e, 0x0b, 0xdb,
    0xe0, 0x32, 0x3a, 0x0a, 0x49, 0x06, 0x24, 0x5c, 0xc2, 0xd3, 0xac, 0x62, 0x91, 0x95, 0xe4, 0x79,
    0xe7, 0xc8, 0x37, 0x6d, 0x8d, 0xd5, 0x4e, 0xa9, 0x6c, 0x56, 0xf4, 0xea, 0x65, 0x7a, 0xae, 0x08,
    0xba, 0x78, 0x25, 0x2e, 0x1c, 0xa6, 0xb4, 0xc6, 0xe8, 0xdd, 0x74, 0x1f, 0x4b, 0xbd, 0x8b, 0x8a,
    0x70, 0x3e, 0xb5, 0x66, 0x48, 0x03, 0xf6, 0x0e, 0x61, 0x35, 0x57, 0xb9, 0x86, 0xc1, 0x1d, 0x9e,
    0xe1, 0xf8, 0x98, 0x11, 0x69, 0xd9, 0x8e, 0x94, 0x9b, 0x1e, 0x87, 0xe9, 0xce, 0x55, 0x28, 0xdf,
    0x8c, 0xa1, 0x89, 0x0d, 0xbf, 0xe6, 0x42, 0x68, 0x41, 0x99, 0x2d, 0x0f, 0xb0, 0x54, 0xbb, 0x16,
  ];

  static const List<int> _invSbox = [
    0x52, 0x09, 0x6a, 0xd5, 0x30, 0x36, 0xa5, 0x38, 0xbf, 0x40, 0xa3, 0x9e, 0x81, 0xf3, 0xd7, 0xfb,
    0x7c, 0xe3, 0x39, 0x82, 0x9b, 0x2f, 0xff, 0x87, 0x34, 0x8e, 0x43, 0x44, 0xc4, 0xde, 0xe9, 0xcb,
    0x54, 0x7b, 0x94, 0x32, 0xa6, 0xc2, 0x23, 0x3d, 0xee, 0x4c, 0x95, 0x0b, 0x42, 0xfa, 0xc3, 0x4e,
    0x08, 0x2e, 0xa1, 0x66, 0x28, 0xd9, 0x24, 0xb2, 0x76, 0x5b, 0xa2, 0x49, 0x6d, 0x8b, 0xd1, 0x25,
    0x72, 0xf8, 0xf6, 0x64, 0x86, 0x68, 0x98, 0x16, 0xd4, 0xa4, 0x5c, 0xcc, 0x5d, 0x65, 0xb6, 0x92,
    0x6c, 0x70, 0x48, 0x50, 0xfd, 0xed, 0xb9, 0xda, 0x5e, 0x15, 0x46, 0x57, 0xa7, 0x8d, 0x9d, 0x84,
    0x90, 0xd8, 0xab, 0x00, 0x8c, 0xbc, 0xd3, 0x0a, 0xf7, 0xe4, 0x58, 0x05, 0xb8, 0xb3, 0x45, 0x06,
    0xd0, 0x2c, 0x1e, 0x8f, 0xca, 0x3f, 0x0f, 0x02, 0xc1, 0xaf, 0xbd, 0x03, 0x01, 0x13, 0x8a, 0x6b,
    0x3a, 0x91, 0x11, 0x41, 0x4f, 0x67, 0xdc, 0xea, 0x97, 0xf2, 0xcf, 0xce, 0xf0, 0xb4, 0xe6, 0x73,
    0x96, 0xac, 0x74, 0x22, 0xe7, 0xad, 0x35, 0x85, 0xe2, 0xf9, 0x37, 0xe8, 0x1c, 0x75, 0xdf, 0x6e,
    0x47, 0xf1, 0x1a, 0x71, 0x1d, 0x29, 0xc5, 0x89, 0x6f, 0xb7, 0x62, 0x0e, 0xaa, 0x18, 0xbe, 0x1b,
    0xfc, 0x56, 0x3e, 0x4b, 0xc6, 0xd2, 0x79, 0x20, 0x9a, 0xdb, 0xc0, 0xfe, 0x78, 0xcd, 0x5a, 0xf4,
    0x1f, 0xdd, 0xa8, 0x33, 0x88, 0x07, 0xc7, 0x31, 0xb1, 0x12, 0x10, 0x59, 0x27, 0x80, 0xec, 0x5f,
    0x60, 0x51, 0x7f, 0xa9, 0x19, 0xb5, 0x4a, 0x0d, 0x2d, 0xe5, 0x7a, 0x9f, 0x93, 0xc9, 0x9c, 0xef,
    0xa0, 0xe0, 0x3b, 0x4d, 0xae, 0x2a, 0xf5, 0xb0, 0xc8, 0xeb, 0xbb, 0x3c, 0x83, 0x53, 0x99, 0x61,
    0x17, 0x2b, 0x04, 0x7e, 0xba, 0x77, 0xd6, 0x26, 0xe1, 0x69, 0x14, 0x63, 0x55, 0x21, 0x0c, 0x7d,
  ];

  static const List<int> _rcon = [
    0x00, 0x01, 0x02, 0x04, 0x08, 0x10, 0x20, 0x40, 0x80, 0x1b, 0x36,
  ];

  static Uint8List _aes256KeyExpansion(Uint8List key) {
    // 14 rounds -> 15 round keys of 16 bytes = 240 bytes
    final w = Uint8List(240);
    w.setAll(0, key);
    int bytesGenerated = 32;
    int rconIter = 1;
    final temp = Uint8List(4);

    while (bytesGenerated < 240) {
      for (int i = 0; i < 4; i++) {
        temp[i] = w[bytesGenerated - 4 + i];
      }
      if (bytesGenerated % 32 == 0) {
        final t = temp[0];
        temp[0] = _sbox[temp[1]] ^ _rcon[rconIter++];
        temp[1] = _sbox[temp[2]];
        temp[2] = _sbox[temp[3]];
        temp[3] = _sbox[t];
      } else if (bytesGenerated % 32 == 16) {
        for (int i = 0; i < 4; i++) {
          temp[i] = _sbox[temp[i]];
        }
      }
      for (int i = 0; i < 4; i++) {
        w[bytesGenerated] = w[bytesGenerated - 32] ^ temp[i];
        bytesGenerated++;
      }
    }
    return w;
  }

  static int _gmul(int a, int b) {
    int p = 0;
    for (int i = 0; i < 8; i++) {
      if ((b & 1) != 0) p ^= a;
      final hi = a & 0x80;
      a = (a << 1) & 0xff;
      if (hi != 0) a ^= 0x1b;
      b >>= 1;
    }
    return p;
  }

  static void _addRoundKey(Uint8List state, Uint8List roundKeys, int offset) {
    for (int i = 0; i < 16; i++) {
      state[i] ^= roundKeys[offset + i];
    }
  }

  static void _subBytes(Uint8List state) {
    for (int i = 0; i < 16; i++) {
      state[i] = _sbox[state[i]];
    }
  }

  static void _invSubBytes(Uint8List state) {
    for (int i = 0; i < 16; i++) {
      state[i] = _invSbox[state[i]];
    }
  }

  static void _shiftRows(Uint8List s) {
    // Row 1
    final t1 = s[1];
    s[1] = s[5];
    s[5] = s[9];
    s[9] = s[13];
    s[13] = t1;
    // Row 2
    final t2 = s[2];
    final t6 = s[6];
    s[2] = s[10];
    s[6] = s[14];
    s[10] = t2;
    s[14] = t6;
    // Row 3
    final t3 = s[15];
    s[15] = s[11];
    s[11] = s[7];
    s[7] = s[3];
    s[3] = t3;
  }

  static void _invShiftRows(Uint8List s) {
    // Row 1
    final t1 = s[13];
    s[13] = s[9];
    s[9] = s[5];
    s[5] = s[1];
    s[1] = t1;
    // Row 2
    final t2 = s[2];
    final t6 = s[6];
    s[2] = s[10];
    s[6] = s[14];
    s[10] = t2;
    s[14] = t6;
    // Row 3
    final t3 = s[3];
    s[3] = s[7];
    s[7] = s[11];
    s[11] = s[15];
    s[15] = t3;
  }

  static void _mixColumns(Uint8List s) {
    for (int c = 0; c < 4; c++) {
      final i = c * 4;
      final a0 = s[i], a1 = s[i + 1], a2 = s[i + 2], a3 = s[i + 3];
      s[i] = _gmul(a0, 2) ^ _gmul(a1, 3) ^ a2 ^ a3;
      s[i + 1] = a0 ^ _gmul(a1, 2) ^ _gmul(a2, 3) ^ a3;
      s[i + 2] = a0 ^ a1 ^ _gmul(a2, 2) ^ _gmul(a3, 3);
      s[i + 3] = _gmul(a0, 3) ^ a1 ^ a2 ^ _gmul(a3, 2);
    }
  }

  static void _invMixColumns(Uint8List s) {
    for (int c = 0; c < 4; c++) {
      final i = c * 4;
      final a0 = s[i], a1 = s[i + 1], a2 = s[i + 2], a3 = s[i + 3];
      s[i] = _gmul(a0, 14) ^ _gmul(a1, 11) ^ _gmul(a2, 13) ^ _gmul(a3, 9);
      s[i + 1] = _gmul(a0, 9) ^ _gmul(a1, 14) ^ _gmul(a2, 11) ^ _gmul(a3, 13);
      s[i + 2] = _gmul(a0, 13) ^ _gmul(a1, 9) ^ _gmul(a2, 14) ^ _gmul(a3, 11);
      s[i + 3] = _gmul(a0, 11) ^ _gmul(a1, 13) ^ _gmul(a2, 9) ^ _gmul(a3, 14);
    }
  }

  static Uint8List _aesEncryptBlock(Uint8List input, Uint8List roundKeys) {
    final s = Uint8List.fromList(input);
    _addRoundKey(s, roundKeys, 0);
    for (int round = 1; round < 14; round++) {
      _subBytes(s);
      _shiftRows(s);
      _mixColumns(s);
      _addRoundKey(s, roundKeys, round * 16);
    }
    _subBytes(s);
    _shiftRows(s);
    _addRoundKey(s, roundKeys, 14 * 16);
    return s;
  }

  static Uint8List _aesDecryptBlock(Uint8List input, Uint8List roundKeys) {
    final s = Uint8List.fromList(input);
    _addRoundKey(s, roundKeys, 14 * 16);
    for (int round = 13; round >= 1; round--) {
      _invShiftRows(s);
      _invSubBytes(s);
      _addRoundKey(s, roundKeys, round * 16);
      _invMixColumns(s);
    }
    _invShiftRows(s);
    _invSubBytes(s);
    _addRoundKey(s, roundKeys, 0);
    return s;
  }
}
