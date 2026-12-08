/**
 * READ-ONLY LOCAL BACKUP SCRIPT FOR PRODUCTION FIRESTORE
 *
 * Exports key HRMS collections (including `employees` and `auth_sessions`)
 * to a timestamped JSON file under `backups/`.
 *
 * Zero writes are performed by this script.
 *
 * Usage:
 *   node scripts/backup_firestore_local.js
 *
 * Optional authentication (if Firestore rules block unauthenticated REST reads):
 *   1. Place a Firebase service account JSON at `scripts/serviceAccountKey.json`
 *      (or set GOOGLE_APPLICATION_CREDENTIALS), OR
 *   2. Set FIRESTORE_AUTH_TOKEN=<bearer_token> in the environment.
 */

const https = require('https');
const fs = require('fs');
const path = require('path');

const PROJECT_ID = 'i-green-tech';
const API_KEY = 'AIzaSyDWFHhjAb_uH-5XMnkF__N29WSkYc71-3M';
const BACKUP_DIR = path.join(__dirname, '..', 'backups');

const COLLECTIONS = [
  'employees',
  'employee_secrets',
  'employee_sequences',
  'auth_sessions',
  'organizations',
  'business_units',
  'departments',
  'designations',
  'organization_bands',
  'leave_requests',
  'leave_balances',
  'leave_types',
  'loss_of_pay_records',
  'attendance_records',
  'attendance_correction_requests',
  'attendance_attempts',
  'site_visit_records',
  'time_clockings',
  'clock_entries',
  'permission_requests',
  'on_duty_assignments',
  'tasks',
  'employee_loans',
  'payrolls',
  'payroll_records',
  'payroll_settings',
  'incentive_requests',
  'incentive_payout_ledgers',
  'project_incentive_records',
  'exit_requests',
  'asset_assignments',
  'asset_return_requests',
  'asset_transfer_requests',
  'notifications',
  'fcm_tokens',
  'registration_links',
  'candidate_responses',
  'correction_requests',
];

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

function getServiceAccountPath() {
  if (process.env.GOOGLE_APPLICATION_CREDENTIALS && fs.existsSync(process.env.GOOGLE_APPLICATION_CREDENTIALS)) {
    return process.env.GOOGLE_APPLICATION_CREDENTIALS;
  }
  const localKey = path.join(__dirname, 'serviceAccountKey.json');
  if (fs.existsSync(localKey)) {
    return localKey;
  }
  return null;
}

async function backupWithAdminSdk(serviceAccountPath) {
  const adminPath = path.join(__dirname, '..', 'functions', 'node_modules', 'firebase-admin');
  if (!fs.existsSync(adminPath)) {
    throw new Error(`firebase-admin not found at ${adminPath}. Run npm install inside functions/ first.`);
  }
  const admin = require(adminPath);
  const serviceAccount = JSON.parse(fs.readFileSync(serviceAccountPath, 'utf8'));

  if (!admin.apps.length) {
    admin.initializeApp({
      credential: admin.credential.cert(serviceAccount),
      projectId: PROJECT_ID,
    });
  }

  const db = admin.firestore();
  const result = {};
  const counts = {};

  for (const col of COLLECTIONS) {
    const snap = await db.collection(col).get();
    result[col] = snap.docs.map((doc) => ({
      docId: doc.id,
      data: doc.data(),
    }));
    counts[col] = snap.size;
    console.log(`  [Admin SDK] ${col}: ${snap.size} docs`);
  }

  return { mode: 'admin_sdk', counts, collections: result };
}

function restGet(pathStr, bearerToken) {
  return new Promise((resolve, reject) => {
    const headers = {};
    if (bearerToken) {
      headers.Authorization = `Bearer ${bearerToken}`;
    }
    const req = https.request(
      {
        hostname: 'firestore.googleapis.com',
        path: pathStr,
        method: 'GET',
        headers,
      },
      (res) => {
        let data = '';
        res.on('data', (chunk) => (data += chunk));
        res.on('end', () => {
          try {
            const parsed = JSON.parse(data);
            resolve({ status: res.statusCode, data: parsed });
          } catch (e) {
            resolve({ status: res.statusCode, raw: data });
          }
        });
      }
    );
    req.on('error', reject);
    req.end();
  });
}

async function fetchCollectionRest(collectionName, bearerToken) {
  const docs = [];
  let pageToken = null;

  do {
    let url = `/v1/projects/${PROJECT_ID}/databases/(default)/documents/${encodeURIComponent(
      collectionName
    )}?pageSize=200`;
    if (!bearerToken) {
      url += `&key=${API_KEY}`;
    }
    if (pageToken) {
      url += `&pageToken=${encodeURIComponent(pageToken)}`;
    }

    const res = await restGet(url, bearerToken);
    if (res.status !== 200 || (res.data && res.data.error)) {
      const msg = res.data?.error?.message || res.raw || `HTTP ${res.status}`;
      throw new Error(`Failed reading "${collectionName}": ${msg}`);
    }
    if (Array.isArray(res.data.documents)) {
      for (const doc of res.data.documents) {
        docs.push({
          name: doc.name,
          docId: doc.name.split('/').pop(),
          createTime: doc.createTime,
          updateTime: doc.updateTime,
          fields: doc.fields || {},
        });
      }
    }
    pageToken = res.data.nextPageToken || null;
  } while (pageToken);

  return docs;
}

async function backupWithRest(bearerToken) {
  const result = {};
  const counts = {};
  const errors = {};

  for (const col of COLLECTIONS) {
    try {
      const docs = await fetchCollectionRest(col, bearerToken);
      result[col] = docs;
      counts[col] = docs.length;
      console.log(`  [REST] ${col}: ${docs.length} docs`);
    } catch (err) {
      errors[col] = err.message;
      console.warn(`  [REST SKIPPED] ${col}: ${err.message}`);
    }
  }

  return {
    mode: bearerToken ? 'rest_bearer' : 'rest_api_key',
    counts,
    errors,
    collections: result,
  };
}

async function main() {
  console.log('===============================================================');
  console.log('READ-ONLY PRODUCTION FIRESTORE BACKUP');
  console.log(`Project: ${PROJECT_ID}`);
  console.log('===============================================================\n');

  if (!fs.existsSync(BACKUP_DIR)) {
    fs.mkdirSync(BACKUP_DIR, { recursive: true });
  }

  const serviceAccountPath = getServiceAccountPath();
  const bearerToken = (process.env.FIRESTORE_AUTH_TOKEN || '').trim() || null;

  let payload;
  if (serviceAccountPath) {
    console.log(`Using Service Account: ${serviceAccountPath}\n`);
    payload = await backupWithAdminSdk(serviceAccountPath);
  } else {
    console.log(
      bearerToken
        ? 'Using FIRESTORE_AUTH_TOKEN via REST API...\n'
        : 'No serviceAccountKey.json found; trying Firestore REST API...\n'
    );
    payload = await backupWithRest(bearerToken);
  }

  const now = new Date();
  const outFile = path.join(BACKUP_DIR, `firestore_backup_${formatTimestamp(now)}.json`);
  const output = {
    timestamp: now.toISOString(),
    projectId: PROJECT_ID,
    ...payload,
  };

  fs.writeFileSync(outFile, JSON.stringify(output, null, 2));

  console.log('\n===============================================================');
  console.log(`Backup written to: ${outFile}`);
  if (payload.errors && Object.keys(payload.errors).length > 0) {
    console.log('\nSome collections could not be read via unauthenticated REST:');
    console.log('Download a Firebase Service Account key to scripts/serviceAccountKey.json');
    console.log('(Firebase Console -> Project Settings -> Service accounts -> Generate new private key)');
    console.log('and re-run: node scripts/backup_firestore_local.js');
  }
  console.log('===============================================================');
}

main().catch((err) => {
  console.error('\nBackup failed:', err.message);
  process.exit(1);
});
