/**
 * PHASE 3: ORGANISATION-BASED EMPLOYEE SEQUENCE INITIALIZATION (DRY-RUN BY DEFAULT)
 *
 * Initializes `employee_sequences/{prefix}` counter documents from existing
 * `organizations/` and `employees/` records so Firestore transactions allocate
 * unique sequential codes without duplicates.
 *
 * Note: Because multiple organizations can share a prefix (e.g. IGREEN
 * TECHNOLOGIES and IGREENTEC ENGINEERING INDIA P LTD both use `IGT`), each
 * counter is keyed by normalized `prefix` and tracks all `organization_ids`
 * sharing that prefix.
 *
 * Usage:
 *   node scripts/migrate_phase3_employee_sequences.js            # DRY RUN (read-only)
 *   node scripts/migrate_phase3_employee_sequences.js --execute  # LIVE WRITE
 */

const fs = require('fs');
const path = require('path');

const PROJECT_ID = 'i-green-tech';
const IS_EXECUTE = process.argv.includes('--execute');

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

function cleanPrefix(raw) {
  return String(raw || '')
    .trim()
    .replace(/[^A-Za-z0-9]/g, '')
    .toUpperCase();
}

async function main() {
  console.log('===============================================================');
  console.log('PHASE 3: ORGANISATION EMPLOYEE SEQUENCE INITIALIZATION');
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
  const [orgSnap, empSnap, seqSnap] = await Promise.all([
    db.collection('organizations').get(),
    db.collection('employees').get(),
    db.collection('employee_sequences').get(),
  ]);

  const orgIdsByPrefix = new Map();
  for (const doc of orgSnap.docs) {
    const data = doc.data() || {};
    const prefix = cleanPrefix(data.employee_prefix || data.employeePrefix || 'IGT') || 'IGT';
    if (!orgIdsByPrefix.has(prefix)) {
      orgIdsByPrefix.set(prefix, new Set());
    }
    orgIdsByPrefix.get(prefix).add(doc.id);
  }

  const maxNumByPrefix = new Map();
  for (const prefix of orgIdsByPrefix.keys()) {
    maxNumByPrefix.set(prefix, 0);
  }

  for (const doc of empSnap.docs) {
    if (doc.id.toLowerCase().startsWith('pending_')) continue;
    const data = doc.data() || {};
    const email = String(data.email_address || '').trim().toLowerCase();
    const code = String(data.employee_code || data.employee_id || doc.id).trim().toUpperCase();
    if (email === 'rahul.sharma@igreen.com' || code === 'EMP-1001') continue;
    if (code.startsWith('CAN-') || code.startsWith('PENDING_')) continue;

    if (!code.includes('-')) continue;
    const pfx = cleanPrefix(code.split('-')[0]);
    if (!pfx) continue;

    const digits = code.replace(/[^0-9]/g, '');
    const val = parseInt(digits, 10) || 0;
    if (val > 0 && val < 100000) {
      const prev = maxNumByPrefix.get(pfx) || 0;
      if (val > prev) maxNumByPrefix.set(pfx, val);
    }
    if (data.organization_id) {
      if (!orgIdsByPrefix.has(pfx)) orgIdsByPrefix.set(pfx, new Set());
      orgIdsByPrefix.get(pfx).add(String(data.organization_id).trim());
    }
  }

  const existingSeqs = new Map();
  for (const doc of seqSnap.docs) {
    existingSeqs.set(doc.id, doc.data() || {});
  }

  const planned = [];
  for (const [prefix, maxNum] of maxNumByPrefix.entries()) {
    // Only seed prefixes that belong to an organization (or have multiple/active records)
    if (!orgIdsByPrefix.has(prefix) && maxNum === 0) continue;

    const existing = existingSeqs.get(prefix);
    const existingLast = Number(existing?.last_number || 0);
    const targetLast = Math.max(existingLast, maxNum);
    const orgIds = [...(orgIdsByPrefix.get(prefix) || new Set())];

    console.log(
      `  [PLAN] employee_sequences/${prefix}: last_number=${targetLast} (existing=${existingLast}, scanned_max=${maxNum}), orgs=[${orgIds.join(', ')}]`
    );
    planned.push({ prefix, targetLast, orgIds });
  }

  if (!IS_EXECUTE) {
    console.log('\nDRY RUN COMPLETE. Zero writes were performed.');
    return;
  }

  const batch = db.batch();
  for (const item of planned) {
    batch.set(
      db.collection('employee_sequences').doc(item.prefix),
      {
        prefix: item.prefix,
        last_number: item.targetLast,
        ...(item.orgIds.length > 0 ? { organization_ids: item.orgIds } : {}),
        updated_at: admin.firestore.FieldValue.serverTimestamp(),
      },
      { merge: true }
    );
  }
  await batch.commit();
  console.log(`\nCommitted ${planned.length} employee_sequences document(s) successfully.`);
}

main().catch((err) => {
  console.error('\nPhase 3 sequence init error:', err.message);
  process.exit(1);
});
