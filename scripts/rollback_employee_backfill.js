/**
 * STANDALONE ROLLBACK SCRIPT FOR STAGE GATE 3
 * Restores the 28 employee documents to their exact state prior to migration.
 */

const https = require('https');
const fs = require('fs');
const path = require('path');

const API_KEY = 'AIzaSyDWFHhjAb_uH-5XMnkF__N29WSkYc71-3M';
const PROJECT_ID = 'i-green-tech';

const BACKUP_FILE = path.join(__dirname, '..', 'backups', 'pre_migration_backup_20261119.json');

function request(options, body) {
  return new Promise((resolve, reject) => {
    const req = https.request(options, res => {
      let data = '';
      res.on('data', chunk => data += chunk);
      res.on('end', () => {
        try {
          const parsed = JSON.parse(data);
          resolve({ status: res.statusCode, data: parsed });
        } catch (e) {
          resolve({ status: res.statusCode, raw: data });
        }
      });
    });
    req.on('error', reject);
    if (body) {
      req.write(typeof body === 'string' ? body : JSON.stringify(body));
    }
    req.end();
  });
}

async function rollback() {
  console.log('===============================================================');
  console.log('STANDALONE ROLLBACK: EMPLOYEE CORE IDENTITY');
  console.log('===============================================================\n');

  if (!fs.existsSync(BACKUP_FILE)) {
    throw new Error(`Backup file not found at: ${BACKUP_FILE}`);
  }

  const backupData = JSON.parse(fs.readFileSync(BACKUP_FILE, 'utf8'));
  console.log(`Loaded backup from: ${backupData.timestamp} (${backupData.totalDocuments} documents)`);

  const writes = [];
  for (const doc of backupData.documents) {
    const docId = doc.docId;
    // IGT-217 had employee_uid originally, so skip
    if (docId === 'IGT-217') continue;

    // Build write to remove or restore fields
    const updateFields = {};
    const fieldPaths = [];

    // If employee_uid was NOT in original backup, we delete it via empty mask or restoring original fields
    if (doc.fields.employee_uid) {
      updateFields.employee_uid = doc.fields.employee_uid;
      fieldPaths.push('employee_uid');
    } else {
      fieldPaths.push('employee_uid');
      // in Firestore REST API, setting field in updateMask but omitting from fields deletes the field!
    }

    if (docId.startsWith('INGT-')) {
      if (doc.fields.organization_id) {
        updateFields.organization_id = doc.fields.organization_id;
        fieldPaths.push('organization_id');
      } else {
        fieldPaths.push('organization_id');
      }
    }

    writes.push({
      update: {
        name: doc.name,
        fields: updateFields
      },
      updateMask: {
        fieldPaths
      }
    });
  }

  console.log(`Executing atomic rollback of ${writes.length} documents...`);
  const res = await request({
    hostname: 'firestore.googleapis.com',
    path: `/v1/projects/${PROJECT_ID}/databases/(default)/documents:commit?key=${API_KEY}`,
    method: 'POST',
    headers: { 'Content-Type': 'application/json' }
  }, { writes });

  if (res.status === 200) {
    console.log('✅ Rollback successfully committed via atomic batch!');
  } else {
    console.error(`❌ Rollback commit failed with HTTP ${res.status}:`, res.data || res.raw);
  }
}

rollback().catch(err => {
  console.error('Rollback error:', err);
  process.exit(1);
});
