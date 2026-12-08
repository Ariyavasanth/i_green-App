/**
 * PHASE 2: EMPLOYEE IDENTITY STRUCTURE BACKFILL (DRY-RUN BY DEFAULT)
 *
 * Introduces on existing `employees/` (and mirrors to `employee_secrets/`):
 *   - `employee_uuid`   (immutable RFC 4122 UUID v4, never overwriting existing)
 *   - `employee_code`   (display code e.g. IGT-0001, matching existing employee_id)
 *   - `organization_id` (resolved from `organizations/` if missing)
 *
 * Keeps ALL existing ID fields (`id`, `employee_id`, `employee_uid`, docId)
 * 100% intact so zero existing HRMS modules break.
 *
 * Usage:
 *   node scripts/migrate_phase2_employee_identity.js            # DRY RUN (read-only)
 *   node scripts/migrate_phase2_employee_identity.js --execute  # LIVE BACKFILL
 */

const crypto = require('crypto');
const fs = require('fs');
const path = require('path');

const PROJECT_ID = 'i-green-tech';
const BACKUP_DIR = path.join(__dirname, '..', 'backups');
const IS_EXECUTE = process.argv.includes('--execute');

const UUID_V4_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

function getServiceAccountPath() {
  if (
    process.env.GOOGLE_APPLICATION_CREDENTIALS &&
    fs.existsSync(process.env.GOOGLE_APPLICATION_CREDENTIALS)
  ) {
    return process.env.GOOGLE_APPLICATION_CREDENTIALS;
  }
  const localKey = path.join(__dirname, 'serviceAccountKey.json');
  if (fs.existsSync(localKey)) {
    return localKey;
  }
  return null;
}

function formatTimestamp(date) {
  const pad = (n) => String(n).padStart(2, '0');
  return (
    date.getFullYear() +
    pad(date.getMonth() + 1) +
    pad(date.getDate()) +
    '_' +
    pad(date.getHours()) +
    pad(date.getMinutes()) +
    pad(date.getSeconds())
  );
}

async function main() {
  console.log('===============================================================');
  console.log('PHASE 2: EMPLOYEE IDENTITY BACKFILL');
  console.log(`MODE: ${IS_EXECUTE ? 'LIVE EXECUTION' : 'DRY RUN (READ-ONLY)'}`);
  console.log('===============================================================\n');

  const serviceAccountPath = getServiceAccountPath();
  if (!serviceAccountPath) {
    throw new Error(
      'Missing service account JSON. Expected scripts/serviceAccountKey.json or GOOGLE_APPLICATION_CREDENTIALS.'
    );
  }

  const admin = require(path.join(
    __dirname,
    '..',
    'functions',
    'node_modules',
    'firebase-admin'
  ));
  const serviceAccount = JSON.parse(fs.readFileSync(serviceAccountPath, 'utf8'));
  if (!admin.apps.length) {
    admin.initializeApp({
      credential: admin.credential.cert(serviceAccount),
      projectId: PROJECT_ID,
    });
  }

  const db = admin.firestore();
  const [empSnap, orgSnap, secretsSnap] = await Promise.all([
    db.collection('employees').get(),
    db.collection('organizations').get(),
    db.collection('employee_secrets').get(),
  ]);

  // Build organization lookup by normalized name and prefix
  const orgIdByName = new Map();
  const orgIdByPrefix = new Map();
  for (const doc of orgSnap.docs) {
    const d = doc.data() || {};
    const name = String(d.name || d.organization_name || '').trim().toLowerCase();
    const prefix = String(d.employee_prefix || '').trim().toUpperCase();
    if (name) orgIdByName.set(name, doc.id);
    if (prefix && !orgIdByPrefix.has(prefix)) orgIdByPrefix.set(prefix, doc.id);
  }

  const secretDocIds = new Set(secretsSnap.docs.map((d) => d.id));
  const updates = [];
  let skippedPending = 0;
  let alreadyComplete = 0;

  for (const doc of empSnap.docs) {
    const docId = doc.id;
    const data = doc.data() || {};

    if (docId.toLowerCase().startsWith('pending_')) {
      skippedPending++;
      console.log(`  [SKIP PENDING] ${docId}`);
      continue;
    }

    const existingUuid = String(data.employee_uuid || '').trim();
    const existingCode = String(data.employee_code || '').trim();
    const existingEmpId = String(data.employee_id || docId).trim();
    const existingOrgId = String(data.organization_id || '').trim();
    const orgName = String(data.organization_name || '').trim().toLowerCase();

    const targetUuid = UUID_V4_REGEX.test(existingUuid)
      ? existingUuid
      : crypto.randomUUID();
    const targetCode = existingCode || existingEmpId || docId;

    let targetOrgId = existingOrgId;
    if (!targetOrgId && orgName && orgIdByName.has(orgName)) {
      targetOrgId = orgIdByName.get(orgName);
    }
    if (!targetOrgId && targetCode.includes('-')) {
      const pfx = targetCode.split('-')[0].toUpperCase();
      if (orgIdByPrefix.has(pfx)) {
        targetOrgId = orgIdByPrefix.get(pfx);
      }
    }

    const patch = {};
    if (existingUuid !== targetUuid) patch.employee_uuid = targetUuid;
    if (existingCode !== targetCode) patch.employee_code = targetCode;
    if (!existingOrgId && targetOrgId) patch.organization_id = targetOrgId;

    if (Object.keys(patch).length === 0) {
      alreadyComplete++;
      console.log(`  [OK] ${docId}: already has Phase 2 fields`);
      continue;
    }

    console.log(
      `  [PLAN] ${docId}: uuid=${targetUuid}, code=${targetCode}, org_id=${targetOrgId || '(unresolved)'}`
    );
    updates.push({
      docId,
      patch,
      mirrorSecret: secretDocIds.has(docId)
        ? {
            employee_uuid: targetUuid,
            employee_code: targetCode,
            ...(targetOrgId ? { organization_id: targetOrgId } : {}),
          }
        : null,
    });
  }

  console.log('\n--- SUMMARY ---');
  console.log(`Total employee docs:    ${empSnap.size}`);
  console.log(`Already Phase 2 ready:  ${alreadyComplete}`);
  console.log(`Planned updates:        ${updates.length}`);
  console.log(`Skipped pending_*:      ${skippedPending}`);

  if (!IS_EXECUTE) {
    console.log('\nDRY RUN COMPLETE. Zero writes were performed.');
    return;
  }

  if (updates.length === 0) {
    console.log('\nNothing to update.');
    return;
  }

  // Take pre-migration safety backup before writing
  if (!fs.existsSync(BACKUP_DIR)) {
    fs.mkdirSync(BACKUP_DIR, { recursive: true });
  }
  const backupPath = path.join(
    BACKUP_DIR,
    `pre_phase2_backup_${formatTimestamp(new Date())}.json`
  );
  fs.writeFileSync(
    backupPath,
    JSON.stringify(
      {
        timestamp: new Date().toISOString(),
        employees: empSnap.docs.map((d) => ({ docId: d.id, data: d.data() })),
      },
      null,
      2
    )
  );
  console.log(`\nSaved pre-Phase 2 snapshot to: ${backupPath}`);

  const batch = db.batch();
  for (const u of updates) {
    batch.set(
      db.collection('employees').doc(u.docId),
      {
        ...u.patch,
        updated_at: admin.firestore.FieldValue.serverTimestamp(),
      },
      { merge: true }
    );
    if (u.mirrorSecret) {
      batch.set(
        db.collection('employee_secrets').doc(u.docId),
        {
          ...u.mirrorSecret,
          updated_at: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );
    }
  }
  await batch.commit();
  console.log(`\nCommitted Phase 2 identity fields to ${updates.length} employee(s).`);
}

main().catch((err) => {
  console.error('\nPhase 2 backfill error:', err.message);
  process.exit(1);
});
