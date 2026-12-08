const crypto = require('crypto');

const HASH_PREFIX = 'pbkdf2_sha256';
const DEFAULT_ITERATIONS = 50000;
const ENC_PREFIX = 'enc_v1';

const ACCESS_TOKEN_TTL_MS = 15 * 60 * 1000;
const REFRESH_TOKEN_TTL_MS = 7 * 24 * 60 * 60 * 1000;

function requireSecret(secret, envName) {
  const resolved = String(secret || process.env[envName] || '').trim();
  if (!resolved) {
    throw new Error(`Missing required server secret: ${envName}`);
  }
  return resolved;
}

function base64UrlEncode(buf) {
  return Buffer.from(buf)
    .toString('base64')
    .replace(/\+/g, '-')
    .replace(/\//g, '_')
    .replace(/=+$/g, '');
}

function base64UrlDecode(str) {
  let b64 = String(str).replace(/-/g, '+').replace(/_/g, '/');
  while (b64.length % 4 !== 0) b64 += '=';
  return Buffer.from(b64, 'base64');
}

function constantTimeEquals(a, b) {
  const bufA = Buffer.isBuffer(a) ? a : Buffer.from(String(a), 'utf8');
  const bufB = Buffer.isBuffer(b) ? b : Buffer.from(String(b), 'utf8');
  if (bufA.length !== bufB.length) return false;
  return crypto.timingSafeEqual(bufA, bufB);
}

function generateOpaqueToken(byteLength = 32) {
  return base64UrlEncode(crypto.randomBytes(byteLength));
}

function sha256Hex(input) {
  return crypto.createHash('sha256').update(String(input), 'utf8').digest('hex');
}

function hashPassword(password, iterations = DEFAULT_ITERATIONS) {
  const salt = crypto.randomBytes(16);
  const dk = crypto.pbkdf2Sync(String(password), salt, iterations, 32, 'sha256');
  return `${HASH_PREFIX}$${iterations}$${salt.toString('base64')}$${dk.toString('base64')}`;
}

function verifyPassword(password, storedHash) {
  if (!password || !storedHash) return false;
  const parts = String(storedHash).split('$');
  if (parts.length !== 4 || parts[0] !== HASH_PREFIX) return false;
  const iterations = parseInt(parts[1], 10);
  if (!Number.isFinite(iterations) || iterations <= 0) return false;

  try {
    const salt = Buffer.from(parts[2], 'base64');
    const expected = Buffer.from(parts[3], 'base64');
    const actual = crypto.pbkdf2Sync(
      String(password),
      salt,
      iterations,
      expected.length,
      'sha256'
    );
    return constantTimeEquals(actual, expected);
  } catch (_) {
    return false;
  }
}

function encryptPasswordForAdmin(plaintext, secret) {
  if (!plaintext) return '';
  const appSecret = requireSecret(secret, 'AUTH_APP_SECRET');
  const encKey = crypto.createHash('sha256').update(`${appSecret}:enc`).digest();
  const macKey = crypto.createHash('sha256').update(`${appSecret}:mac`).digest();
  const iv = crypto.randomBytes(16);
  const cipher = crypto.createCipheriv('aes-256-cbc', encKey, iv);
  const ciphertext = Buffer.concat([
    cipher.update(String(plaintext), 'utf8'),
    cipher.final(),
  ]);
  const ivB64 = iv.toString('base64');
  const ctB64 = ciphertext.toString('base64');
  const mac = crypto
    .createHmac('sha256', macKey)
    .update(`${ENC_PREFIX}:${ivB64}:${ctB64}`)
    .digest('base64');
  return `${ENC_PREFIX}:${ivB64}:${ctB64}:${mac}`;
}

function decryptPasswordForAdmin(encryptedPayload, secret) {
  if (!encryptedPayload) return null;
  const parts = String(encryptedPayload).split(':');
  if (parts.length !== 4 || parts[0] !== ENC_PREFIX) return null;

  try {
    const appSecret = requireSecret(secret, 'AUTH_APP_SECRET');
    const encKey = crypto.createHash('sha256').update(`${appSecret}:enc`).digest();
    const macKey = crypto.createHash('sha256').update(`${appSecret}:mac`).digest();
    const [, ivB64, ctB64, macB64] = parts;
    const expectedMac = crypto
      .createHmac('sha256', macKey)
      .update(`${ENC_PREFIX}:${ivB64}:${ctB64}`)
      .digest();
    const actualMac = Buffer.from(macB64, 'base64');
    if (!constantTimeEquals(expectedMac, actualMac)) return null;

    const iv = Buffer.from(ivB64, 'base64');
    const ciphertext = Buffer.from(ctB64, 'base64');
    const decipher = crypto.createDecipheriv('aes-256-cbc', encKey, iv);
    const plain = Buffer.concat([decipher.update(ciphertext), decipher.final()]);
    return plain.toString('utf8');
  } catch (_) {
    return null;
  }
}

function signAccessToken({
  subject,
  email,
  role,
  isSuperAdmin,
  permissions = [],
  sessionId,
  ttlMs = ACCESS_TOKEN_TTL_MS,
  secret,
}) {
  const jwtSecret = requireSecret(secret, 'AUTH_JWT_SECRET');
  const nowSec = Math.floor(Date.now() / 1000);
  const expSec = Math.floor((Date.now() + ttlMs) / 1000);
  const header = base64UrlEncode(JSON.stringify({ alg: 'HS256', typ: 'JWT' }));
  const payload = base64UrlEncode(
    JSON.stringify({
      sub: subject,
      email,
      role,
      is_super_admin: Boolean(isSuperAdmin),
      permissions,
      sid: sessionId,
      type: 'access',
      iat: nowSec,
      exp: expSec,
      jti: generateOpaqueToken(12),
    })
  );
  const signingInput = `${header}.${payload}`;
  const sig = base64UrlEncode(
    crypto.createHmac('sha256', jwtSecret).update(signingInput).digest()
  );
  return `${signingInput}.${sig}`;
}

function verifyAccessToken(token, secret) {
  if (!token) return null;
  const parts = String(token).split('.');
  if (parts.length !== 3) return null;

  try {
    const jwtSecret = requireSecret(secret, 'AUTH_JWT_SECRET');
    const header = JSON.parse(base64UrlDecode(parts[0]).toString('utf8'));
    if (header.alg !== 'HS256' || header.typ !== 'JWT') return null;

    const signingInput = `${parts[0]}.${parts[1]}`;
    const expectedSig = base64UrlEncode(
      crypto.createHmac('sha256', jwtSecret).update(signingInput).digest()
    );
    if (!constantTimeEquals(expectedSig, parts[2])) return null;

    const claims = JSON.parse(base64UrlDecode(parts[1]).toString('utf8'));
    if (claims.type !== 'access' || !claims.sub) return null;
    if (Math.floor(Date.now() / 1000) >= Number(claims.exp || 0)) return null;
    return claims;
  } catch (_) {
    return null;
  }
}

module.exports = {
  ACCESS_TOKEN_TTL_MS,
  REFRESH_TOKEN_TTL_MS,
  generateOpaqueToken,
  sha256Hex,
  hashPassword,
  verifyPassword,
  encryptPasswordForAdmin,
  decryptPasswordForAdmin,
  signAccessToken,
  verifyAccessToken,
};
