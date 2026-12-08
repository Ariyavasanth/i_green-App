/**
 * PHASE 1: EMPLOYEE SECRETS MIGRATION SCRIPT (DRY-RUN BY DEFAULT)
 *
 * Safely migrates employee passwords into the private `employee_secrets`
 * collection without modifying `employees` login fields until Stage B
 * (Flutter Cloud Function integration) is deployed.
 *
 * What it does:
 *  - Employees with `temporary_password` only (e.g. 29 existing docs):
 *      Hashes with PBKDF2-SHA256 (`password_hash`) and encrypts with
 *      NEW_AUTH_APP_SECRET (`encrypted_password`) into `employee_secrets/{docId}`.
 *  - Employees with existing `password_hash` + `encrypted_password` (e.g. IGT-0218):
 *      Decrypts `encrypted_password` using OLD_AUTH_APP_SECRET and re-encrypts
 *      using NEW_AUTH_APP_SECRET into `employee_secrets/{docId}`.
 *  - Skips `pending_*` incomplete docs without a password.
 *
 * Usage (PowerShell):
 *   $env:NEW_AUTH_APP_SECRET = "<your AUTH_APP_SECRET>"
 *   $env:OLD_AUTH_APP_SECRET = "<previous encryption secret if re-encrypting>"
 *   node scripts/migrate_phase1_employee_secrets.js            # DRY RUN (read-only)
 *   node scripts/migrate_phase1_employee_secrets.js --execute  # LIVE WRITE to employee_secrets
 *
 * Only after Stage B (Flutter switched to Cloud Functions) is deployed:
 *   node scripts/migrate_phase1_employee_secrets.js --execute --clean-legacy
 */

const fs = require('fs');
const path = require('path');
const authService = require('../functions/auth/auth_service');

const PROJECT_ID = 'i-green-tech';
const IS_EXECUTE = process.argv.includes('--execute');
const CLEAN_LEGACY = process.argv.includes('--clean-legacy');
const FORCE = process.argv.includes('--force');

const NEW_SECRET = (process.env.NEW_AUTH_APP_SECRET || '').trim();
const OLD_SECRET = (process.env.OLD_AUTH_APP_SECRET || '').trim();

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

async function main() {
  console.log('===============================================================');
  console.log('PHASE 1: EMPLOYEE SECRETS MIGRATION');
  console.log(`MODE: ${IS_EXECUTE ? 'LIVE EXECUTION' : 'DRY RUN (READ-ONLY)'}`);
  console.log(`CLEAN LEGACY FIELDS ON employees/: ${CLEAN_LEGACY ? 'YES' : 'NO (safe transition)'}`);
  console.log('===============================================================\n');

  if (IS_EXECUTE && !NEW_SECRET) {
    throw new Error('NEW_AUTH_APP_SECRET environment variable is required for --execute.');
  }

  const serviceAccountPath = getServiceAccountPath();
  if (!serviceAccountPath) {
    throw new Error(
      'Missing service account JSON. Download it to scripts/serviceAccountKey.json or set GOOGLE_APPLICATION_CREDENTIALS.'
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
  const [empSnap, secretsSnap] = await Promise.all([
    db.collection('employees').get(),
    db.collection('employee_secrets').get(),
  ]);

  const existingSecrets = new Map();
  for (const doc of secretsSnap.docs) {
    existingSecrets.set(doc.id, doc.data() || {});
  }

  let migratedFromTemp = 0;
  let reEncrypted = 0;
  let skippedExisting = 0;
  let cleanLegacyOnly = 0;
  let skippedNoPassword = 0;
  let failedDecrypt = 0;

  const operations = [];

  for (const doc of empSnap.docs) {
    const docId = doc.id;
    const data = doc.data() || {};
    const empId = String(data.employee_id || docId).trim();
    const empUid = String(data.employee_uid || empId).trim();
    const existingSecretDoc = existingSecrets.get(docId);

    const tempPass = String(data.temporary_password || '').trim();
    const oldHash = String(data.password_hash || '').trim();
    const oldEnc = String(data.encrypted_password || '').trim();
    const hasLegacyFieldsOnEmployee =
      Object.prototype.hasOwnProperty.call(data, 'temporary_password') ||
      Object.prototype.hasOwnProperty.call(data, 'password_hash') ||
      Object.prototype.hasOwnProperty.call(data, 'encrypted_password');

    if (existingSecretDoc && existingSecretDoc.password_hash && existingSecretDoc.encrypted_password && !FORCE) {
      skippedExisting++;
      if (CLEAN_LEGACY && hasLegacyFieldsOnEmployee) {
        cleanLegacyOnly++;
        console.log(`  [PLAN CLEAN LEGACY] ${docId}: already in employee_secrets, will remove legacy password fields from employees/`);
        operations.push({
          docId,
          secretPayload: null,
          cleanLegacy: true,
        });
      } else {
        console.log(`  [SKIP] ${docId}: already present in employee_secrets`);
      }
      continue;
    }

    if (oldHash && oldEnc) {
      if (!OLD_SECRET) {
        failedDecrypt++;
        console.warn(
          `  [WARN] ${docId}: has existing encrypted_password; set OLD_AUTH_APP_SECRET to re-encrypt.`
        );
        continue;
      }
      const plain = authService.decryptPasswordForAdmin(oldEnc, OLD_SECRET);
      if (!plain) {
        failedDecrypt++;
        console.warn(`  [WARN] ${docId}: failed to decrypt existing encrypted_password with OLD_AUTH_APP_SECRET.`);
        continue;
      }
      const newEnc = NEW_SECRET
        ? authService.encryptPasswordForAdmin(plain, NEW_SECRET)
        : '<would re-encrypt with NEW_AUTH_APP_SECRET>';
      reEncrypted++;
      console.log(`  [PLAN RE-ENCRYPT] ${docId}: copy password_hash & re-encrypt encrypted_password`);
      operations.push({
        docId,
        secretPayload: {
          employee_doc_id: docId,
          employee_id: empId,
          employee_uid: empUid,
          password_hash: oldHash,
          encrypted_password: newEnc,
        },
      });
      continue;
    }

    if (tempPass) {
      const passwordHash = IS_EXECUTE
        ? authService.hashPassword(tempPass)
        : '<would hash temporary_password>';
      const encryptedPassword =
        IS_EXECUTE && NEW_SECRET
          ? authService.encryptPasswordForAdmin(tempPass, NEW_SECRET)
          : '<would encrypt temporary_password>';
      migratedFromTemp++;
      console.log(`  [PLAN HASH+ENCRYPT] ${docId}: from temporary_password`);
      operations.push({
        docId,
        secretPayload: {
          employee_doc_id: docId,
          employee_id: empId,
          employee_uid: empUid,
          password_hash: passwordHash,
          encrypted_password: encryptedPassword,
        },
      });
      continue;
    }

    skippedNoPassword++;
    console.log(`  [SKIP NO PASSWORD] ${docId} (status=${data.status || 'unset'})`);
  }

  console.log('\n--- SUMMARY ---');
  console.log(`Total employee docs:          ${empSnap.size}`);
  console.log(`Already in employee_secrets:  ${skippedExisting}`);
  console.log(`From temporary_password:      ${migratedFromTemp}`);
  console.log(`Re-encrypted existing:        ${reEncrypted}`);
  console.log(`Legacy cleanup only:          ${cleanLegacyOnly}`);
  console.log(`Skipped (no password):        ${skippedNoPassword}`);
  console.log(`Needs OLD_AUTH_APP_SECRET:    ${failedDecrypt}`);

  if (!IS_EXECUTE) {
    console.log('\nDRY RUN COMPLETE. Zero writes were performed.');
    return;
  }

  const batch = db.batch();
  let secretWrites = 0;
  let legacyCleanups = 0;

  for (const op of operations) {
    if (op.secretPayload) {
      const secretRef = db.collection('employee_secrets').doc(op.docId);
      batch.set(
        secretRef,
        {
          ...op.secretPayload,
          migrated_at: admin.firestore.FieldValue.serverTimestamp(),
        },
        { merge: true }
      );
      secretWrites++;
    }

    if (CLEAN_LEGACY) {
      const empRef = db.collection('employees').doc(op.docId);
      batch.update(empRef, {
        temporary_password: admin.firestore.FieldValue.delete(),
        password_hash: admin.firestore.FieldValue.delete(),
        encrypted_password: admin.firestore.FieldValue.delete(),
        updated_at: admin.firestore.FieldValue.serverTimestamp(),
      });
      legacyCleanups++;
    }
  }

  await batch.commit();
  console.log(
    `\nCommitted ${secretWrites} employee_secrets write(s) and ${legacyCleanups} legacy cleanup(s) successfully.`
  );
}

main().catch((err) => {
  console.error('\nMigration error:', err.message);
  process.exit(1);
});
