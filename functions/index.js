const { onDocumentCreated, onDocumentWritten } = require('firebase-functions/v2/firestore');
const { onRequest } = require('firebase-functions/v2/https');
const { onSchedule } = require('firebase-functions/v2/scheduler');
const { defineSecret } = require('firebase-functions/params');
const logger = require('firebase-functions/logger');
const admin = require('firebase-admin');
const authService = require('./auth/auth_service');

const authAppSecret = defineSecret('AUTH_APP_SECRET');
const authJwtSecret = defineSecret('AUTH_JWT_SECRET');

if (!admin.apps.length) {
  admin.initializeApp();
}

const db = admin.firestore();
const messaging = admin.messaging();

const ANDROID_CHANNEL_ID = 'igreen_high_importance_channel';

function normalizeClean(value) {
  return String(value || '')
    .replace(/\n/g, ' ')
    .trim()
    .toLowerCase()
    .replace(/[\s\-_&]+/g, '');
}

function isSuperAdminUser(userType, isSuperAdminFlag, role) {
  if (isSuperAdminFlag === true) return true;
  const t = String(userType || '').trim().toUpperCase();
  const r = String(role || '').trim().toUpperCase();
  return (
    t === 'SUPER_ADMIN' ||
    t === 'SUPER ADMIN' ||
    r === 'SUPER_ADMIN' ||
    r === 'SUPER ADMIN'
  );
}

function parsePermissions(raw) {
  if (Array.isArray(raw)) {
    return raw.map((p) => String(p));
  }
  if (typeof raw === 'string' && raw.trim().length > 0) {
    return raw
      .split(',')
      .map((s) => s.trim())
      .filter(Boolean);
  }
  return [];
}

function hasPermission({ isSuperAdmin, accessPermissions }, requiredPermission) {
  if (isSuperAdmin) return true;
  const req = String(requiredPermission || '').trim();
  if (!req) return true;

  const normClean = normalizeClean(req);
  const aliasGroups = [
    ['myonduty', 'onduty'],
    ['ondutymanagement', 'myondutymanagement'],
    ['leave', 'leaves', 'leavemanagement'],
    ['permission', 'permissions', 'mypermission'],
    ['permissionmanagement', 'permissionmgmt'],
    ['tasksandclockingmanagement', 'tasksclockingmanagement', 'tasksandtimesheets'],
    ['mytasks', 'tasks'],
    ['timeclocking', 'clocking'],
    ['sitevisitattendancemgmt', 'sitevisitattendancemanagement'],
  ];

  return accessPermissions.some((p) => {
    const pClean = normalizeClean(p);
    if (pClean === normClean) return true;
    return aliasGroups.some((group) => group.includes(normClean) && group.includes(pClean));
  });
}

function isSenderMatch(tokenData, senderId) {
  const s = String(senderId || '').trim().toLowerCase();
  if (!s || s === 'system') return false;
  const empId = String(tokenData.employee_id ?? '').trim().toLowerCase();
  const empCode = String(tokenData.employee_code ?? '').trim().toLowerCase();
  const email = String(tokenData.email ?? '').trim().toLowerCase();
  return (empId && empId === s) || (empCode && empCode === s) || (email && email === s);
}

/**
 * Automatically sends FCM push notifications (Android + Web) whenever a new
 * document is created in the Firestore `notifications` collection.
 */
exports.sendPushOnNotificationCreated = onDocumentCreated(
  'notifications/{notificationId}',
  async (event) => {
    const snap = event.data;
    if (!snap) return;

    const notif = snap.data() || {};
    const notificationId = event.params.notificationId;
    const title = String(notif.title || 'Igreen Notification').trim();
    const message = String(notif.message || '').trim();
    const type = String(notif.type || 'general').trim();
    const requiredPermission = String(notif.required_permission || '').trim();
    const senderId = notif.sender_id != null ? String(notif.sender_id) : '';
    const route = String(notif.route || '/').trim() || '/';

    // Optional explicit recipient targeting via metadata.target_employee_ids
    const metadata = notif.metadata && typeof notif.metadata === 'object' ? notif.metadata : {};
    const targetEmployeeIds = Array.isArray(metadata.target_employee_ids)
      ? metadata.target_employee_ids.map((id) => String(id).trim().toLowerCase()).filter(Boolean)
      : [];

    const [tokensSnap, employeesSnap] = await Promise.all([
      db.collection('fcm_tokens').get(),
      db.collection('employees').get(),
    ]);

    if (tokensSnap.empty) {
      logger.info('No registered FCM tokens found; skipping push.', { notificationId });
      return;
    }

    // Build lookup maps from live `employees` collection so permission changes apply immediately
    const empByNumericId = new Map();
    const empByCode = new Map();
    const empByEmail = new Map();

    for (const doc of employeesSnap.docs) {
      const data = doc.data() || {};
      const record = {
        isSuperAdmin: isSuperAdminUser(
          data.user_type || data.userType,
          data.is_super_admin,
          data.role
        ),
        accessPermissions: parsePermissions(data.access_permissions || data.accessPermissions),
        status: String(data.status || 'Active').trim().toLowerCase(),
      };
      if (data.id !== undefined && data.id !== null) {
        empByNumericId.set(String(data.id).trim(), record);
      }
      if (data.employee_id) {
        empByCode.set(String(data.employee_id).trim().toLowerCase(), record);
      }
      if (data.email_address) {
        empByEmail.set(String(data.email_address).trim().toLowerCase(), record);
      }
    }

    const tokenEntries = [];
    const seenTokens = new Set();

    for (const doc of tokensSnap.docs) {
      const data = doc.data() || {};
      const token = String(data.token || '').trim();
      if (!token || seenTokens.has(token)) continue;

      // Avoid pushing back to the user who triggered the request
      if (isSenderMatch(data, senderId)) continue;

      // If specific target employees are listed, restrict to them
      if (targetEmployeeIds.length > 0) {
        const empIdStr = String(data.employee_id ?? '').trim().toLowerCase();
        const empCodeStr = String(data.employee_code ?? '').trim().toLowerCase();
        const emailStr = String(data.email ?? '').trim().toLowerCase();
        const matchedTarget =
          (empIdStr && targetEmployeeIds.includes(empIdStr)) ||
          (empCodeStr && targetEmployeeIds.includes(empCodeStr)) ||
          (emailStr && targetEmployeeIds.includes(emailStr));
        if (!matchedTarget) continue;
      }

      // Resolve live employee permissions if available, else fall back to token metadata
      const liveEmployee =
        empByNumericId.get(String(data.employee_id ?? '').trim()) ||
        empByCode.get(String(data.employee_code ?? '').trim().toLowerCase()) ||
        empByEmail.get(String(data.email ?? '').trim().toLowerCase());

      if (liveEmployee && liveEmployee.status === 'inactive') {
        continue;
      }

      const authContext = liveEmployee || {
        isSuperAdmin: isSuperAdminUser(data.user_type, data.is_super_admin, data.role),
        accessPermissions: parsePermissions(data.access_permissions),
      };

      if (!hasPermission(authContext, requiredPermission)) {
        continue;
      }

      seenTokens.add(token);
      tokenEntries.push({ docRef: doc.ref, token });
    }

    if (tokenEntries.length === 0) {
      logger.info('No eligible FCM recipients for notification.', {
        notificationId,
        type,
        requiredPermission,
      });
      return;
    }

    // Send in FCM multicast batches of up to 500 tokens
    const BATCH_SIZE = 500;
    let successCount = 0;
    let failureCount = 0;
    const staleDocRefs = [];

    for (let i = 0; i < tokenEntries.length; i += BATCH_SIZE) {
      const batch = tokenEntries.slice(i, i + BATCH_SIZE);
      const response = await messaging.sendEachForMulticast({
        tokens: batch.map((item) => item.token),
        notification: {
          title,
          body: message,
        },
        data: {
          notification_id: notificationId,
          type,
          route,
          title,
          message,
        },
        android: {
          priority: 'high',
          notification: {
            channelId: ANDROID_CHANNEL_ID,
            icon: 'ic_notification',
            color: '#9CC70A',
            sound: 'default',
            clickAction: 'FLUTTER_NOTIFICATION_CLICK',
          },
        },
        webpush: {
          headers: {
            Urgency: 'high',
          },
          notification: {
            title,
            body: message,
            icon: '/icons/Icon-192.png',
            badge: '/icons/Icon-192.png',
          },
          fcmOptions: {
            link: route.startsWith('/') ? route : `/${route}`,
          },
        },
      });

      successCount += response.successCount;
      failureCount += response.failureCount;

      response.responses.forEach((res, idx) => {
        if (!res.success) {
          const code = res.error?.code || '';
          if (
            code === 'messaging/registration-token-not-registered' ||
            code === 'messaging/invalid-registration-token'
          ) {
            staleDocRefs.push(batch[idx].docRef);
          } else {
            logger.warn('FCM send failed for token', { code, message: res.error?.message });
          }
        }
      });
    }

    // Clean up expired / unregistered tokens
    if (staleDocRefs.length > 0) {
      const deleteBatch = db.batch();
      staleDocRefs.forEach((ref) => deleteBatch.delete(ref));
      await deleteBatch.commit();
      logger.info(`Removed ${staleDocRefs.length} stale FCM token(s).`);
    }

    logger.info('FCM push dispatch completed.', {
      notificationId,
      type,
      targeted: tokenEntries.length,
      successCount,
      failureCount,
    });
  }
);

// ── Tender Closing Date Reminders (with Pending Document Count) ──────────────

const {
  formatIstDateKey,
  evaluateTenderClosingReminder,
} = require('./tender_reminder_helper');

async function createTenderClosingNotificationIfNeeded(tenderDocId, tenderData, now = new Date()) {
  const reminder = evaluateTenderClosingReminder(tenderData, now);
  if (!reminder) return false;

  const dateKey = formatIstDateKey(now);
  const notifDocId = `tender_closing_${tenderDocId}_${dateKey}`;
  const notifRef = db.collection('notifications').doc(notifDocId);

  try {
    // Atomic create() ensures at most one reminder push per tender per day
    await notifRef.create({
      id: notifDocId,
      title: reminder.title,
      message: reminder.message,
      type: 'tender_closing_reminder',
      required_permission: 'Projects',
      sender_id: 'SYSTEM',
      sender_name: 'Tender Reminder',
      route: '/projects/tenders',
      created_at: now.toISOString(),
      server_timestamp: admin.firestore.FieldValue.serverTimestamp(),
      read_by_employee_ids: [],
      metadata: {
        tender_doc_id: tenderDocId,
        tender_id: reminder.tenderId,
        closing_date: reminder.readableCloseDate,
        days_until_closing: reminder.daysLeft,
        pending_bqr_count: reminder.pendingBqrCount,
        missing_core_documents: reminder.missingCoreDocs,
        pending_document_count: reminder.pendingDocumentCount,
      },
    });
    return true;
  } catch (err) {
    // Already exists for today (code 6 = ALREADY_EXISTS)
    if (err && (err.code === 6 || err.code === 'already-exists')) {
      return false;
    }
    throw err;
  }
}

/**
 * Runs every morning at 09:00 AM IST to send FCM push reminders for all active
 * tenders closing within 5 days, including the pending document count.
 */
exports.sendTenderClosingReminders = onSchedule(
  {
    schedule: '0 9 * * *',
    timeZone: 'Asia/Kolkata',
  },
  async () => {
    const now = new Date();
    const tendersSnap = await db.collection('tenders').get();
    let createdCount = 0;

    for (const doc of tendersSnap.docs) {
      const created = await createTenderClosingNotificationIfNeeded(doc.id, doc.data(), now);
      if (created) createdCount += 1;
    }

    logger.info('Daily tender closing reminder check completed.', {
      scannedTenders: tendersSnap.size,
      remindersTriggered: createdCount,
    });
  }
);

/**
 * Immediately triggers today's closing reminder push if a tender is created or
 * updated with a closing date within 5 days (deduped to once per tender per day).
 */
exports.notifyOnTenderClosingSoonWrite = onDocumentWritten(
  'tenders/{tenderDocId}',
  async (event) => {
    const afterSnap = event.data?.after;
    if (!afterSnap || !afterSnap.exists) return;

    const created = await createTenderClosingNotificationIfNeeded(
      event.params.tenderDocId,
      afterSnap.data(),
      new Date()
    );
    if (created) {
      logger.info('Immediate tender closing reminder notification created.', {
        tenderDocId: event.params.tenderDocId,
      });
    }
  }
);

// ── Phase 1: Custom JWT Authentication & Password Management ──────────────────

function setCors(res) {
  res.set('Access-Control-Allow-Origin', '*');
  res.set('Access-Control-Allow-Headers', 'Content-Type, Authorization');
  res.set('Access-Control-Allow-Methods', 'POST, OPTIONS');
}

function extractBearerToken(req) {
  const header = String(req.headers.authorization || '');
  if (!header.toLowerCase().startsWith('bearer ')) return null;
  return header.slice(7).trim();
}

async function findEmployeeByIdentifier(identifier) {
  const clean = String(identifier || '').trim().toLowerCase();
  if (!clean) return null;

  const isAlias = clean === 'admin' || clean === 'super admin' || clean === 'superadmin';
  if (isAlias) {
    const superSnap = await db
      .collection('employees')
      .where('is_super_admin', '==', true)
      .limit(1)
      .get();
    if (!superSnap.empty) {
      return { docId: superSnap.docs[0].id, data: superSnap.docs[0].data() };
    }
  }

  const byDoc = await db.collection('employees').doc(clean.toUpperCase()).get();
  if (byDoc.exists) {
    return { docId: byDoc.id, data: byDoc.data() };
  }

  if (clean.includes('@')) {
    const byEmail = await db
      .collection('employees')
      .where('email_address', '==', clean)
      .limit(1)
      .get();
    if (!byEmail.empty) {
      return { docId: byEmail.docs[0].id, data: byEmail.docs[0].data() };
    }
  }

  const byEmpId = await db
    .collection('employees')
    .where('employee_id', '==', clean.toUpperCase())
    .limit(1)
    .get();
  if (!byEmpId.empty) {
    return { docId: byEmpId.docs[0].id, data: byEmpId.docs[0].data() };
  }

  const byEmpUid = await db
    .collection('employees')
    .where('employee_uid', '==', String(identifier || '').trim())
    .limit(1)
    .get();
  if (!byEmpUid.empty) {
    return { docId: byEmpUid.docs[0].id, data: byEmpUid.docs[0].data() };
  }

  const byEmpUuid = await db
    .collection('employees')
    .where('employee_uuid', '==', String(identifier || '').trim())
    .limit(1)
    .get();
  if (!byEmpUuid.empty) {
    return { docId: byEmpUuid.docs[0].id, data: byEmpUuid.docs[0].data() };
  }

  const byEmpCode = await db
    .collection('employees')
    .where('employee_code', '==', clean.toUpperCase())
    .limit(1)
    .get();
  if (!byEmpCode.empty) {
    return { docId: byEmpCode.docs[0].id, data: byEmpCode.docs[0].data() };
  }

  return null;
}

async function getEmployeeSecretRecord(docId, empData) {
  const secretSnap = await db.collection('employee_secrets').doc(String(docId)).get();
  if (secretSnap.exists) {
    const secretData = secretSnap.data() || {};
    return {
      password_hash: secretData.password_hash || empData.password_hash || '',
      encrypted_password: secretData.encrypted_password || empData.encrypted_password || '',
      temporary_password: empData.temporary_password || '',
    };
  }
  return {
    password_hash: empData.password_hash || '',
    encrypted_password: empData.encrypted_password || '',
    temporary_password: empData.temporary_password || '',
  };
}

function isAdminClaims(claims) {
  if (!claims) return false;
  if (claims.is_super_admin === true) return true;
  const role = String(claims.role || '').trim().toUpperCase();
  return role === 'ADMIN' || role === 'SUPER ADMIN' || role === 'SUPER_ADMIN';
}

async function authenticateAccessRequest(req, jwtSecret) {
  const token = extractBearerToken(req);
  const claims = authService.verifyAccessToken(token, jwtSecret);
  if (!claims || !claims.sid) return null;

  const sessionSnap = await db.collection('auth_sessions').doc(String(claims.sid)).get();
  if (!sessionSnap.exists) return null;
  const session = sessionSnap.data() || {};
  if (session.revoked === true) return null;

  const refreshExpiresAt = new Date(session.refresh_token_expires_at || 0);
  if (Number.isNaN(refreshExpiresAt.getTime()) || new Date() >= refreshExpiresAt) {
    return null;
  }
  return claims;
}

async function mintFirebaseCustomToken(
  docId,
  { empId, empUid, empUuid = '', empCode = '', orgId = '', userType, isSuperAdmin, permissions }
) {
  try {
    return await admin.auth().createCustomToken(String(docId), {
      employee_id: empId,
      employee_uid: empUid,
      ...(empUuid ? { employee_uuid: empUuid } : {}),
      ...(empCode ? { employee_code: empCode } : {}),
      ...(orgId ? { organization_id: orgId } : {}),
      user_type: userType,
      is_super_admin: Boolean(isSuperAdmin),
      access_permissions: permissions,
    });
  } catch (err) {
    logger.warn('Failed to mint Firebase Custom Token (non-fatal)', {
      docId,
      error: err?.message || String(err),
    });
    return null;
  }
}

exports.authLogin = onRequest(
  { invoker: 'public', secrets: [authJwtSecret] },
  async (req, res) => {
    setCors(res);
    if (req.method === 'OPTIONS') return res.status(204).send('');
    if (req.method !== 'POST') return res.status(405).json({ error: 'Method not allowed' });

    const { identifier, password, platform = '' } = req.body || {};
    if (!identifier || !password) {
      return res.status(400).json({ error: 'identifier and password are required' });
    }

    const found = await findEmployeeByIdentifier(identifier);
    if (!found) {
      return res.status(401).json({ error: 'Invalid credentials' });
    }
    const { docId, data: emp } = found;

    const status = String(emp.status || '').trim().toLowerCase();
    if (status === 'inactive' || status === 'terminated' || status === 'exited') {
      return res.status(403).json({ error: 'Account is inactive' });
    }

    const secrets = await getEmployeeSecretRecord(docId, emp);
    const valid = secrets.password_hash
      ? authService.verifyPassword(password, secrets.password_hash)
      : Boolean(secrets.temporary_password && secrets.temporary_password === String(password).trim());
    if (!valid) {
      return res.status(401).json({ error: 'Invalid credentials' });
    }

    const now = new Date();
    const sessionId = authService.generateOpaqueToken(16);
    const refreshToken = authService.generateOpaqueToken(32);
    const refreshHash = authService.sha256Hex(refreshToken);
    const accessExpiresAt = new Date(now.getTime() + authService.ACCESS_TOKEN_TTL_MS);
    const refreshExpiresAt = new Date(now.getTime() + authService.REFRESH_TOKEN_TTL_MS);

    const empId = String(emp.employee_id || docId).trim();
    const empUid = String(emp.employee_uid || empId).trim();
    const empUuid = String(emp.employee_uuid || '').trim();
    const empCode = String(emp.employee_code || empId).trim();
    const orgId = String(emp.organization_id || '').trim();
    const email = String(emp.email_address || '').trim();
    const userType = String(emp.user_type || 'EMPLOYEE').trim();
    const isSuperAdmin = isSuperAdminUser(userType, emp.is_super_admin, emp.role);
    const permissions = parsePermissions(emp.access_permissions);

    const accessToken = authService.signAccessToken({
      subject: empId || email,
      email,
      role: userType,
      isSuperAdmin,
      permissions,
      sessionId,
      secret: authJwtSecret.value(),
    });

    await db.collection('auth_sessions').doc(sessionId).set({
      session_id: sessionId,
      employee_doc_id: docId,
      employee_id: empId,
      employee_uid: empUid,
      employee_uuid: empUuid,
      employee_code: empCode,
      organization_id: orgId,
      email,
      user_type: userType,
      refresh_token_hash: refreshHash,
      access_token_expires_at: accessExpiresAt.toISOString(),
      refresh_token_expires_at: refreshExpiresAt.toISOString(),
      revoked: false,
      revoked_at: null,
      revoked_reason: null,
      created_at: now.toISOString(),
      last_refreshed_at: now.toISOString(),
      platform: String(platform || ''),
    });

    const firebaseCustomToken = await mintFirebaseCustomToken(docId, {
      empId,
      empUid,
      empUuid,
      empCode,
      orgId,
      userType,
      isSuperAdmin,
      permissions,
    });

    return res.status(200).json({
      session_id: sessionId,
      employee_id: empId,
      employee_uid: empUid,
      employee_uuid: empUuid,
      employee_code: empCode,
      organization_id: orgId,
      email,
      user_type: userType,
      access_token: accessToken,
      refresh_token: refreshToken,
      access_token_expires_at: accessExpiresAt.toISOString(),
      refresh_token_expires_at: refreshExpiresAt.toISOString(),
      firebase_custom_token: firebaseCustomToken,
    });
  }
);

exports.authRefresh = onRequest(
  { invoker: 'public', secrets: [authJwtSecret] },
  async (req, res) => {
    setCors(res);
    if (req.method === 'OPTIONS') return res.status(204).send('');
    if (req.method !== 'POST') return res.status(405).json({ error: 'Method not allowed' });

    const { session_id: sessionId, refresh_token: refreshToken } = req.body || {};
    if (!sessionId || !refreshToken) {
      return res.status(400).json({ error: 'session_id and refresh_token are required' });
    }

    const ref = db.collection('auth_sessions').doc(String(sessionId));
    const snap = await ref.get();
    if (!snap.exists) {
      return res.status(401).json({ error: 'Session not found' });
    }

    const record = snap.data() || {};
    const now = new Date();
    const refreshExpiresAt = new Date(record.refresh_token_expires_at || 0);
    if (record.revoked === true || Number.isNaN(refreshExpiresAt.getTime()) || now >= refreshExpiresAt) {
      return res.status(401).json({ error: 'Session expired or revoked' });
    }

    const presentedHash = authService.sha256Hex(refreshToken);
    if (presentedHash !== record.refresh_token_hash) {
      await ref.update({
        revoked: true,
        revoked_at: now.toISOString(),
        revoked_reason: 'refresh_token_mismatch',
      });
      return res.status(401).json({ error: 'Invalid refresh token' });
    }

    const found = await findEmployeeByIdentifier(record.employee_id || record.email);
    const emp = found ? found.data : null;
    const docId = found ? found.docId : (record.employee_doc_id || record.employee_id);
    if (emp) {
      const status = String(emp.status || '').trim().toLowerCase();
      if (status === 'inactive' || status === 'terminated' || status === 'exited') {
        await ref.update({
          revoked: true,
          revoked_at: now.toISOString(),
          revoked_reason: 'account_inactive',
        });
        return res.status(403).json({ error: 'Account is inactive' });
      }
    }

    const newRefreshToken = authService.generateOpaqueToken(32);
    const newRefreshHash = authService.sha256Hex(newRefreshToken);
    const accessExpiresAt = new Date(now.getTime() + authService.ACCESS_TOKEN_TTL_MS);

    const userType = String((emp && emp.user_type) || record.user_type || 'EMPLOYEE').trim();
    const isSuperAdmin = emp
      ? isSuperAdminUser(userType, emp.is_super_admin, emp.role)
      : false;
    const permissions = emp ? parsePermissions(emp.access_permissions) : [];

    const accessToken = authService.signAccessToken({
      subject: record.employee_id || record.email,
      email: record.email || '',
      role: userType,
      isSuperAdmin,
      permissions,
      sessionId: String(sessionId),
      secret: authJwtSecret.value(),
    });

    await ref.update({
      refresh_token_hash: newRefreshHash,
      access_token_expires_at: accessExpiresAt.toISOString(),
      last_refreshed_at: now.toISOString(),
    });

    const empUuid = String((emp && emp.employee_uuid) || record.employee_uuid || '').trim();
    const empCode = String((emp && (emp.employee_code || emp.employee_id)) || record.employee_code || record.employee_id || '').trim();
    const orgId = String((emp && emp.organization_id) || record.organization_id || '').trim();

    const firebaseCustomToken = docId
      ? await mintFirebaseCustomToken(docId, {
          empId: record.employee_id || '',
          empUid: record.employee_uid || record.employee_id || '',
          empUuid,
          empCode,
          orgId,
          userType,
          isSuperAdmin,
          permissions,
        })
      : null;

    return res.status(200).json({
      session_id: sessionId,
      employee_id: record.employee_id,
      employee_uid: record.employee_uid,
      employee_uuid: empUuid,
      employee_code: empCode,
      organization_id: orgId,
      email: record.email,
      user_type: userType,
      access_token: accessToken,
      refresh_token: newRefreshToken,
      access_token_expires_at: accessExpiresAt.toISOString(),
      refresh_token_expires_at: refreshExpiresAt.toISOString(),
      firebase_custom_token: firebaseCustomToken,
    });
  }
);

exports.authValidateSession = onRequest(
  { invoker: 'public', secrets: [authJwtSecret] },
  async (req, res) => {
    setCors(res);
    if (req.method === 'OPTIONS') return res.status(204).send('');
    if (req.method !== 'POST') return res.status(405).json({ error: 'Method not allowed' });

    const claims = await authenticateAccessRequest(req, authJwtSecret.value());
    if (!claims) {
      return res.status(401).json({ valid: false, error: 'Unauthorized' });
    }

    const { session_id: sessionId } = req.body || {};
    if (sessionId && String(sessionId) !== String(claims.sid)) {
      return res.status(401).json({ valid: false, error: 'Session mismatch' });
    }

    return res.status(200).json({
      valid: true,
      session_id: claims.sid,
      subject: claims.sub,
    });
  }
);

exports.authLogout = onRequest(
  { invoker: 'public' },
  async (req, res) => {
  setCors(res);
  if (req.method === 'OPTIONS') return res.status(204).send('');
  if (req.method !== 'POST') return res.status(405).json({ error: 'Method not allowed' });

  const { session_id: sessionId } = req.body || {};
  if (!sessionId) {
    return res.status(400).json({ error: 'session_id is required' });
  }

  await db.collection('auth_sessions').doc(String(sessionId)).set(
    {
      revoked: true,
      revoked_at: new Date().toISOString(),
      revoked_reason: 'user_logout',
    },
    { merge: true }
  );

  return res.status(200).json({ ok: true });
});

exports.authRevokeSession = onRequest(
  { invoker: 'public', secrets: [authJwtSecret] },
  async (req, res) => {
    setCors(res);
    if (req.method === 'OPTIONS') return res.status(204).send('');
    if (req.method !== 'POST') return res.status(405).json({ error: 'Method not allowed' });

    const claims = await authenticateAccessRequest(req, authJwtSecret.value());
    if (!claims) {
      return res.status(401).json({ error: 'Unauthorized' });
    }

    const { session_id: sessionId, employee_id: employeeId, reason = 'admin_revoked' } =
      req.body || {};
    const isAdmin = isAdminClaims(claims);

    if (employeeId) {
      if (!isAdmin && String(employeeId) !== String(claims.sub)) {
        return res.status(403).json({ error: 'Forbidden' });
      }
      const snap = await db
        .collection('auth_sessions')
        .where('employee_id', '==', String(employeeId))
        .where('revoked', '==', false)
        .get();
      const batch = db.batch();
      const nowIso = new Date().toISOString();
      for (const doc of snap.docs) {
        batch.update(doc.ref, {
          revoked: true,
          revoked_at: nowIso,
          revoked_reason: String(reason),
        });
      }
      await batch.commit();
      return res.status(200).json({ ok: true, revoked_count: snap.size });
    }

    if (!sessionId) {
      return res.status(400).json({ error: 'session_id or employee_id is required' });
    }

    const ref = db.collection('auth_sessions').doc(String(sessionId));
    const snap = await ref.get();
    if (!snap.exists) {
      return res.status(404).json({ error: 'Session not found' });
    }
    const rec = snap.data() || {};
    if (!isAdmin && rec.employee_id !== claims.sub) {
      return res.status(403).json({ error: 'Forbidden' });
    }

    await ref.update({
      revoked: true,
      revoked_at: new Date().toISOString(),
      revoked_reason: String(reason),
    });

    return res.status(200).json({ ok: true });
  }
);

exports.authViewEmployeePassword = onRequest(
  { invoker: 'public', secrets: [authAppSecret, authJwtSecret] },
  async (req, res) => {
    setCors(res);
    if (req.method === 'OPTIONS') return res.status(204).send('');
    if (req.method !== 'POST') return res.status(405).json({ error: 'Method not allowed' });

    const claims = await authenticateAccessRequest(req, authJwtSecret.value());
    if (!claims) {
      return res.status(401).json({ error: 'Unauthorized' });
    }

    if (!isAdminClaims(claims)) {
      return res.status(403).json({ error: 'Forbidden: Admin access required' });
    }

    const { employee_id: employeeId } = req.body || {};
    if (!employeeId) {
      return res.status(400).json({ error: 'employee_id is required' });
    }

    const found = await findEmployeeByIdentifier(employeeId);
    if (!found) {
      return res.status(404).json({ error: 'Employee not found' });
    }
    const { docId, data: emp } = found;
    const secrets = await getEmployeeSecretRecord(docId, emp);

    const password = secrets.encrypted_password
      ? authService.decryptPasswordForAdmin(secrets.encrypted_password, authAppSecret.value())
      : secrets.temporary_password || null;

    return res.status(200).json({
      employee_id: emp.employee_id || docId,
      password,
    });
  }
);

exports.authSetEmployeePassword = onRequest(
  { invoker: 'public', secrets: [authAppSecret, authJwtSecret] },
  async (req, res) => {
    setCors(res);
    if (req.method === 'OPTIONS') return res.status(204).send('');
    if (req.method !== 'POST') return res.status(405).json({ error: 'Method not allowed' });

    const claims = await authenticateAccessRequest(req, authJwtSecret.value());
    if (!claims) {
      return res.status(401).json({ error: 'Unauthorized' });
    }

    const canManageEmployees =
      isAdminClaims(claims) ||
      hasPermission(
        {
          isSuperAdmin: claims.is_super_admin === true,
          accessPermissions: parsePermissions(claims.permissions),
        },
        'Employee Management'
      );
    if (!canManageEmployees) {
      return res.status(403).json({ error: 'Forbidden: Admin or Employee Management access required' });
    }

    const { employee_id: employeeId, password } = req.body || {};
    const cleanPassword = String(password || '').trim();
    if (!employeeId || cleanPassword.length < 6) {
      return res.status(400).json({ error: 'employee_id and password (min 6 chars) are required' });
    }

    const found = await findEmployeeByIdentifier(employeeId);
    if (!found) {
      return res.status(404).json({ error: 'Employee not found' });
    }
    const { docId, data: emp } = found;

    const passwordHash = authService.hashPassword(cleanPassword);
    const encryptedPassword = authService.encryptPasswordForAdmin(
      cleanPassword,
      authAppSecret.value()
    );

    const empId = String(emp.employee_id || docId).trim();
    const empUid = String(emp.employee_uid || empId).trim();
    const empUuid = String(emp.employee_uuid || '').trim();
    const empCode = String(emp.employee_code || empId).trim();
    const orgId = String(emp.organization_id || '').trim();

    await db.collection('employee_secrets').doc(docId).set(
      {
        employee_doc_id: docId,
        employee_id: empId,
        employee_uid: empUid,
        ...(empUuid ? { employee_uuid: empUuid } : {}),
        ...(empCode ? { employee_code: empCode } : {}),
        ...(orgId ? { organization_id: orgId } : {}),
        password_hash: passwordHash,
        encrypted_password: encryptedPassword,
        updated_at: admin.firestore.FieldValue.serverTimestamp(),
        updated_by: String(claims.sub || ''),
      },
      { merge: true }
    );

    await db.collection('employees').doc(docId).set(
      {
        temporary_password: '',
        updated_at: admin.firestore.FieldValue.serverTimestamp(),
      },
      { merge: true }
    );

    return res.status(200).json({ ok: true, employee_id: empId });
  }
);
