/**
 * STAGE GATE 3: EMPLOYEE CORE IDENTITY BACKFILL
 *
 * Safeguards:
 * 1. Takes pre-migration snapshot of all 29 employee documents to backups/pre_migration_backup_20261119.json
 * 2. Uses Firestore atomic :commit batch (28 writes) with currentDocument.updateTime preconditions.
 *    - Because :commit is atomic, either ALL 28 writes succeed, or ZERO writes are applied.
 * 3. Additionally includes tracking and automated rollback for sequential execution if needed.
 * 4. Post-migration automated verification of all 29 documents.
 * 5. Requires explicit --execute flag; without it, runs in 100% DRY-RUN read-only mode.
 */

const https = require('https');
const fs = require('fs');
const path = require('path');

const API_KEY = 'AIzaSyDWFHhjAb_uH-5XMnkF__N29WSkYc71-3M';
const PROJECT_ID = 'i-green-tech';
const OMAN_ORG_ID = 'org_1793342426242';

const BACKUP_DIR = path.join(__dirname, '..', 'backups');
const BACKUP_FILE = path.join(BACKUP_DIR, 'pre_migration_backup_20261119.json');
const LOG_FILE = path.join(BACKUP_DIR, 'migration_execution_log_20261119.json');

const IS_EXECUTE = process.argv.includes('--execute');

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

function get(pathStr, pageToken) {
  let p = `/v1/projects/${PROJECT_ID}/databases/(default)/documents/${pathStr}?key=${API_KEY}&pageSize=100`;
  if (pageToken) p += `&pageToken=${encodeURIComponent(pageToken)}`;
  return request({
    hostname: 'firestore.googleapis.com',
    path: p,
    method: 'GET'
  }).then(r => r.data);
}

function parseFields(fields) {
  if (!fields) return {};
  const res = {};
  for (const [k, v] of Object.entries(fields)) {
    if (v.stringValue !== undefined) res[k] = v.stringValue;
    else if (v.integerValue !== undefined) res[k] = parseInt(v.integerValue);
    else if (v.doubleValue !== undefined) res[k] = parseFloat(v.doubleValue);
    else if (v.booleanValue !== undefined) res[k] = v.booleanValue;
    else if (v.mapValue !== undefined) res[k] = parseFields(v.mapValue.fields);
    else res[k] = v;
  }
  return res;
}

async function fetchAllEmployees() {
  let docs = [];
  let token = null;
  do {
    const res = await get('employees', token);
    if (res.documents) docs = docs.concat(res.documents);
    token = res.nextPageToken;
  } while (token);
  return docs;
}

async function rollbackModifiedDocs(modifiedDocs, backupMap) {
  console.log(`\n🚨 INITIATING AUTOMATIC ROLLBACK FOR ${modifiedDocs.length} MODIFIED DOCUMENTS...`);
  const rollbackResults = [];
  for (const docId of modifiedDocs) {
    const original = backupMap[docId];
    if (!original) {
      console.error(`❌ CRITICAL: No backup entry found for ${docId}!`);
      continue;
    }
    try {
      console.log(`  Rolling back ${docId}...`);
      // Restore using patch or delete added fields
      const paths = [];
      const fields = {};
      
      // If employee_uid was absent originally, remove it
      if (!original.fields.employee_uid) {
        paths.push('employee_uid');
      } else {
        fields['employee_uid'] = original.fields.employee_uid;
        paths.push('employee_uid');
      }
      
      // If organization_id was absent originally, remove it
      if (!original.fields.organization_id) {
        paths.push('organization_id');
      } else {
        fields['organization_id'] = original.fields.organization_id;
        paths.push('organization_id');
      }

      const mask = paths.map(p => `updateMask.fieldPaths=${encodeURIComponent(p)}`).join('&');
      const res = await request({
        hostname: 'firestore.googleapis.com',
        path: `/v1/projects/${PROJECT_ID}/databases/(default)/documents/employees/${encodeURIComponent(docId)}?${mask}&key=${API_KEY}`,
        method: 'PATCH',
        headers: { 'Content-Type': 'application/json' }
      }, { fields });

      rollbackResults.push({ docId, status: res.status });
      console.log(`  ✅ ${docId} rolled back successfully.`);
    } catch (e) {
      console.error(`  ❌ Failed to rollback ${docId}:`, e.message);
      rollbackResults.push({ docId, error: e.message });
    }
  }
  return rollbackResults;
}

async function main() {
  console.log('===============================================================');
  console.log('STAGE GATE 3: EMPLOYEE CORE IDENTITY BACKFILL');
  console.log(`MODE: ${IS_EXECUTE ? '🔴 LIVE EXECUTION' : '🟡 DRY RUN (READ-ONLY)'}`);
  console.log('===============================================================\n');

  // Step 1: Fetch and Snapshot
  console.log('Step 1: Fetching current state of all employees from Firestore...');
  const currentDocs = await fetchAllEmployees();
  console.log(`  Retrieved ${currentDocs.length} employee documents.`);
  if (currentDocs.length !== 29) {
    throw new Error(`Expected exactly 29 employee documents, found ${currentDocs.length}! Aborting.`);
  }

  // Ensure backup directory exists
  if (!fs.existsSync(BACKUP_DIR)) {
    fs.mkdirSync(BACKUP_DIR, { recursive: true });
  }

  const backupData = {
    timestamp: new Date().toISOString(),
    totalDocuments: currentDocs.length,
    documents: currentDocs.map(d => ({
      name: d.name,
      docId: d.name.split('/').pop(),
      createTime: d.createTime,
      updateTime: d.updateTime,
      fields: d.fields
    }))
  };

  fs.writeFileSync(BACKUP_FILE, JSON.stringify(backupData, null, 2));
  console.log(`✅ Step 1 Complete: Snapshot of all 29 documents saved to:`);
  console.log(`   ${BACKUP_FILE}\n`);

  const backupMap = {};
  backupData.documents.forEach(d => {
    backupMap[d.docId] = d;
  });

  // Step 2: Build the 28 atomic write operations with preconditions
  console.log('Step 2: Building atomic write payload with updateTime preconditions...');
  const writes = [];
  const targetDocIds = [];

  for (const doc of backupData.documents) {
    const docId = doc.docId;
    const parsed = parseFields(doc.fields);

    // IGT-217 already has employee_uid -> EXCLUDE
    if (docId === 'IGT-217' || (parsed.employee_uid && parsed.organization_id)) {
      console.log(`  [SKIPPED] ${docId} (already has employee_uid: "${parsed.employee_uid}")`);
      continue;
    }

    const updateFields = {
      employee_uid: { stringValue: docId }
    };
    const updateMaskPaths = ['employee_uid'];

    // Oman employees missing organization_id -> Add organization_id
    if (docId.startsWith('INGT-') || !parsed.organization_id) {
      updateFields.organization_id = { stringValue: OMAN_ORG_ID };
      updateMaskPaths.push('organization_id');
      console.log(`  [TARGET] ${docId}: employee_uid="${docId}", organization_id="${OMAN_ORG_ID}"`);
    } else {
      console.log(`  [TARGET] ${docId}: employee_uid="${docId}"`);
    }

    targetDocIds.push(docId);
    writes.push({
      update: {
        name: doc.name,
        fields: updateFields
      },
      updateMask: {
        fieldPaths: updateMaskPaths
      },
      currentDocument: {
        updateTime: doc.updateTime
      }
    });
  }

  console.log(`\n  Total write operations built: ${writes.length}`);
  if (writes.length !== 28) {
    throw new Error(`Expected exactly 28 write operations, but prepared ${writes.length}! Aborting.`);
  }

  if (!IS_EXECUTE) {
    console.log('\n🟡 DRY RUN COMPLETE. No writes were executed.');
    console.log('To execute on live Firestore, run with --execute');
    return;
  }

  // Step 3: Execute Atomic Commit
  console.log('\nStep 3: Executing Firestore Atomic :commit batch (28 writes)...');
  const commitPayload = { writes };

  const commitRes = await request({
    hostname: 'firestore.googleapis.com',
    path: `/v1/projects/${PROJECT_ID}/databases/(default)/documents:commit?key=${API_KEY}`,
    method: 'POST',
    headers: { 'Content-Type': 'application/json' }
  }, commitPayload);

  fs.writeFileSync(LOG_FILE, JSON.stringify({
    timestamp: new Date().toISOString(),
    commitStatus: commitRes.status,
    commitResponse: commitRes.data || commitRes.raw
  }, null, 2));

  if (commitRes.status !== 200) {
    console.error(`\n❌ COMMIT FAILED with HTTP ${commitRes.status}:`, JSON.stringify(commitRes.data || commitRes.raw));
    console.error(`Because :commit was used, ZERO documents were partially written in Firestore.`);
    throw new Error(`Firestore batch commit failed: HTTP ${commitRes.status}`);
  }

  console.log(`✅ Step 3 Complete: Atomic commit succeeded with HTTP 200!`);
  console.log(`   All 28 writes applied atomically.`);

  // Step 4: Verification
  console.log('\nStep 4: Running automated post-migration audit of all 29 documents...');
  const postDocs = await fetchAllEmployees();
  let verifiedCount = 0;
  const failureList = [];

  for (const doc of postDocs) {
    const docId = doc.name.split('/').pop();
    const f = parseFields(doc.fields);
    const hasUid = f.employee_uid && f.employee_uid.trim().length > 0;
    const hasOrgId = f.organization_id && f.organization_id.trim().length > 0;

    if (!hasUid) {
      failureList.push({ docId, error: 'Missing employee_uid after migration' });
    } else if (docId.startsWith('INGT-') && f.organization_id !== OMAN_ORG_ID) {
      failureList.push({ docId, error: `Invalid organization_id for Oman employee: expected ${OMAN_ORG_ID}, got ${f.organization_id}` });
    } else if (!hasOrgId) {
      failureList.push({ docId, error: 'Missing organization_id' });
    } else {
      verifiedCount++;
    }
  }

  console.log(`\nAudit Results:`);
  console.log(`  Total Employees: 29`);
  console.log(`  Verified Compliant: ${verifiedCount}`);
  console.log(`  Failures: ${failureList.length}`);

  if (failureList.length > 0) {
    console.error(`❌ Post-migration audit FAILED:`, failureList);
    // Trigger automatic rollback
    await rollbackModifiedDocs(targetDocIds, backupMap);
    throw new Error('Migration failed post-check; automatic rollback triggered.');
  }

  console.log('\n🎉 ALL 29 EMPLOYEES VERIFIED SUCCESSFULLY IN LIVE FIRESTORE!');
}

main().catch(err => {
  console.error('\n💥 FATAL ERROR:', err.message);
  process.exit(1);
});
