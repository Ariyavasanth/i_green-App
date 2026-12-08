/**
 * PHASE 6: HISTORICAL MODULE DATA VALIDATION & `employee_uuid` BACKFILL
 *
 * Scans every HRMS module collection migrated in Phase 5 and safely backfills
 * missing canonical UUID fields (`employee_uuid`, `assigned_to_uuid`,
 * `from_employee_uuid`, `to_employee_uuid`, `sender_uuid`, `assigned_employee_uuids`)
 * WITHOUT deleting any existing legacy ID fields (`id`, `employee_id`, `employee_code`).
 *
 * Strict ambiguity guard:
 *   If multiple employees share a numeric `id` (e.g. id=1 across orgs) and the
 *   document does not contain a unique `employee_code` or unambiguous `employee_name`
 *   match, the document is skipped and logged as AMBIGUOUS rather than guessed.
 *
 * Usage:
 *   node scripts/migrate_phase6_module_uuids.js            # DRY RUN (read-only)
 *   node scripts/migrate_phase6_module_uuids.js --execute  # LIVE BACKFILL
 */

const fs = require('fs');
const path = require('path');

const PROJECT_ID = 'i-green-tech';
const BACKUP_DIR = path.join(__dirname, '..', 'backups');
const IS_EXECUTE = process.argv.includes('--execute');

const UUID_V4_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[1-5][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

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

function normalizeName(name) {
  return String(name || '')
    .trim()
    .toLowerCase()
    .replace(/\s+/g, ' ');
}

function normalizeCode(code) {
  return String(code || '').trim().toUpperCase();
}

function buildEmployeeResolver(empDocs) {
  const byUuid = new Map();
  const byCode = new Map();
  const byNumericId = new Map();
  const byName = new Map();
  const byTokenKey = new Map();

  function tokenKeyOf(name) {
    const tokens = normalizeName(name).split(' ').filter(Boolean).sort();
    return tokens.join(' ');
  }

  function significantTokens(name) {
    return normalizeName(name)
      .split(' ')
      .filter((t) => t.length >= 4);
  }

  for (const doc of empDocs) {
    const d = doc.data() || {};
    const uuid = String(d.employee_uuid || '').trim();
    if (!UUID_V4_REGEX.test(uuid)) continue;

    const code = normalizeCode(d.employee_code || d.employee_id || doc.id);
    const numId = Number(d.id || 0);
    const fullName = normalizeName(
      d.full_name || `${d.first_name || ''} ${d.last_name || ''}`
    );
    const tKey = tokenKeyOf(fullName);

    const emp = {
      docId: doc.id,
      uuid,
      code,
      numId,
      fullName,
      sigTokens: significantTokens(fullName),
    };
    byUuid.set(uuid, emp);

    if (code) {
      byCode.set(code, emp);
    }
    if (doc.id && !byCode.has(normalizeCode(doc.id))) {
      byCode.set(normalizeCode(doc.id), emp);
    }
    if (Number.isFinite(numId) && numId > 0) {
      const k = String(numId);
      if (!byNumericId.has(k)) byNumericId.set(k, []);
      byNumericId.get(k).push(emp);
    }
    if (fullName) {
      if (!byName.has(fullName)) byName.set(fullName, []);
      byName.get(fullName).push(emp);
    }
    if (tKey) {
      if (!byTokenKey.has(tKey)) byTokenKey.set(tKey, []);
      byTokenKey.get(tKey).push(emp);
    }
  }

  function extractDocIdCodeHint(docId) {
    const s = normalizeCode(docId);
    const m = s.match(/^([A-Z]{2,}-\d+)(?:[_-]|$)/);
    return m ? m[1] : '';
  }

  function resolve({ rawUuid, rawCode, rawId, rawName, docIdHint }) {
    const u = String(rawUuid || '').trim();
    if (u && byUuid.has(u)) {
      return { status: 'already', uuid: u, emp: byUuid.get(u) };
    }

    const nName = normalizeName(rawName);
    const rawIdStr = String(rawId || '').trim();

    // 1. Exact explicit code check (rawCode, non-numeric rawId, or docId prefix)
    const candidates = [
      normalizeCode(rawCode),
      rawIdStr.match(/[A-Za-z]/) ? normalizeCode(rawIdStr) : '',
      extractDocIdCodeHint(docIdHint),
    ].filter(Boolean);

    for (const c of candidates) {
      if (byCode.has(c)) {
        return { status: 'resolved', uuid: byCode.get(c).uuid, via: `code:${c}` };
      }
    }

    // 1b. Safe legacy EMP-<num> alias when <num> maps uniquely to 1 current employee
    for (const c of candidates) {
      const m = c.match(/^EMP-0*(\d+)$/);
      if (m) {
        const aliasNum = m[1];
        const numMatches = byNumericId.get(aliasNum) || [];
        if (numMatches.length === 1) {
          const emp = numMatches[0];
          if (!nName || !emp.fullName || emp.fullName === nName) {
            return {
              status: 'resolved',
              uuid: emp.uuid,
              via: `legacy_emp_alias:${c}->${emp.code}`,
            };
          }
        }
      }
    }

    // 2. Exact unique full name or reversed-token full name (e.g. "anitha s" == "s anitha")
    if (nName) {
      const nameMatches = byName.get(nName) || [];
      if (nameMatches.length === 1) {
        return { status: 'resolved', uuid: nameMatches[0].uuid, via: 'unique_name' };
      }
      if (nameMatches.length > 1) {
        return { status: 'ambiguous', reason: `duplicate name="${nName}"` };
      }
      const tk = tokenKeyOf(nName);
      const tkMatches = tk ? (byTokenKey.get(tk) || []) : [];
      if (tkMatches.length === 1) {
        return { status: 'resolved', uuid: tkMatches[0].uuid, via: 'token_name' };
      }
    }

    // 3. Numeric ID check (with strict disambiguation if duplicate numeric IDs exist)
    const numId = /^\d+$/.test(rawIdStr) ? rawIdStr : '';
    if (numId && byNumericId.has(numId)) {
      const matches = byNumericId.get(numId);
      if (matches.length === 1) {
        const emp = matches[0];
        if (!nName || !emp.fullName || emp.fullName === nName || emp.fullName.includes(nName) || nName.includes(emp.fullName)) {
          return { status: 'resolved', uuid: emp.uuid, via: `unique_id:${numId}` };
        }
        return {
          status: 'ambiguous',
          reason: `id=${numId} belongs to "${emp.fullName}" but doc has name "${nName}"`,
        };
      }

      // Multiple employees share numId (e.g. id=1 across orgs) -> disambiguate via name or significant token
      if (nName) {
        const nameMatches = matches.filter(
          (m) =>
            m.fullName === nName ||
            (m.fullName && (m.fullName.includes(nName) || nName.includes(m.fullName)))
        );
        if (nameMatches.length === 1) {
          return {
            status: 'resolved',
            uuid: nameMatches[0].uuid,
            via: `id(${numId})+name`,
          };
        }
        const docSig = significantTokens(nName);
        if (docSig.length > 0) {
          const sigMatches = matches.filter((m) =>
            docSig.some((tok) => m.sigTokens.includes(tok))
          );
          if (sigMatches.length === 1) {
            return {
              status: 'resolved',
              uuid: sigMatches[0].uuid,
              via: `id(${numId})+surname_token`,
            };
          }
        }
      }

      return {
        status: 'ambiguous',
        reason: `duplicate id=${numId} (${matches.map((m) => m.code).join(', ')}) with name="${nName}"`,
      };
    }

    return {
      status: 'unresolved',
      reason: `uuid="${u}", code="${normalizeCode(rawCode)}", id="${rawIdStr}", name="${nName}"`,
    };
  }

  return { resolve, employeeCount: byUuid.size };
}

async function main() {
  console.log('===============================================================');
  console.log('PHASE 6: HISTORICAL MODULE DATA `employee_uuid` BACKFILL');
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

  const existingCollections = (await db.listCollections()).map((c) => c.id);
  console.log(`Live Firestore top-level collections (${existingCollections.length}): ${existingCollections.join(', ')}\n`);

  const empSnap = await db.collection('employees').get();
  const resolver = buildEmployeeResolver(empSnap.docs);
  console.log(`Loaded ${resolver.employeeCount} employee profiles with valid employee_uuid.\n`);

  const plannedWrites = [];
  const summary = [];
  const unresolvedReport = [];

  // Standard single-employee collections
  const singleEmpSpecs = [
    { col: 'attendance_records', uuidField: 'employee_uuid', codeFields: ['employee_code'], idField: 'employee_id', nameField: 'employee_name', useDocIdHint: true },
    { col: 'attendance_correction_requests', uuidField: 'employee_uuid', codeFields: ['employee_code'], idField: 'employee_id', nameField: 'employee_name', useDocIdHint: true },
    { col: 'attendance_attempts', uuidField: 'employee_uuid', codeFields: ['employee_code'], idField: 'employee_id', nameField: 'employee_name' },
    { col: 'site_visit_records', uuidField: 'employee_uuid', codeFields: ['employee_code'], idField: 'employee_id', nameField: 'employee_name' },
    { col: 'leave_requests', uuidField: 'employee_uuid', codeFields: ['employee_custom_id', 'employee_code'], idField: 'employee_id', nameField: 'employee_name' },
    { col: 'leave_balances', uuidField: 'employee_uuid', codeFields: ['employee_code'], idField: 'employee_id', nameField: 'employee_name', useDocIdHint: true },
    { col: 'loss_of_pay_records', uuidField: 'employee_uuid', codeFields: ['employee_code'], idField: 'employee_id', nameField: 'employee_name' },
    { col: 'permission_requests', uuidField: 'employee_uuid', codeFields: ['employee_code'], idField: 'employee_id', nameField: 'employee_name' },
    { col: 'on_duty_assignments', uuidField: 'employee_uuid', codeFields: ['employee_code'], idField: 'employee_id', nameField: 'employee_name' },
    { col: 'payrolls', uuidField: 'employee_uuid', codeFields: ['employee_code'], idField: 'employee_id', nameField: 'employee_name', useDocIdHint: true },
    { col: 'employee_loans', uuidField: 'employee_uuid', codeFields: ['employee_custom_id', 'employee_code'], idField: 'employee_id', nameField: 'employee_name' },
    { col: 'incentive_requests', uuidField: 'employee_uuid', codeFields: ['employee_code'], idField: 'employee_id', nameField: 'employee_name' },
    { col: 'incentive_payout_ledgers', uuidField: 'employee_uuid', codeFields: ['employee_code'], idField: 'employee_id', nameField: 'employee_name' },
    { col: 'tasks', uuidField: 'assigned_to_uuid', codeFields: [], idField: 'assigned_to', nameField: '' },
    { col: 'time_clockings', uuidField: 'employee_uuid', codeFields: ['employee_code'], idField: 'employee_id', nameField: 'employee_name' },
    { col: 'notifications', uuidField: 'sender_uuid', codeFields: [], idField: 'sender_id', nameField: 'sender_name', skipIfEmptyInputs: true },
    { col: 'fcm_tokens', uuidField: 'employee_uuid', codeFields: ['employee_code'], idField: 'employee_id', nameField: 'employee_name' },
    { col: 'exit_requests', uuidField: 'employee_uuid', codeFields: ['employee_code'], idField: 'employee_id', nameField: 'employee_name' },
    { col: 'asset_assignments', uuidField: 'employee_uuid', codeFields: ['employee_code'], idField: 'employee_id', nameField: 'employee_name' },
    { col: 'asset_return_requests', uuidField: 'employee_uuid', codeFields: ['employee_code'], idField: 'employee_id', nameField: 'employee_name' },
  ];

  for (const spec of singleEmpSpecs) {
    if (!existingCollections.includes(spec.col)) continue;
    const snap = await db.collection(spec.col).get();
    let already = 0;
    let toUpdate = 0;
    let skipped = 0;

    for (const doc of snap.docs) {
      const d = doc.data() || {};
      const existingUuid = String(d[spec.uuidField] || '').trim();
      if (UUID_V4_REGEX.test(existingUuid)) {
        already++;
        continue;
      }

      let rawCode = '';
      for (const cf of spec.codeFields) {
        if (d[cf]) {
          rawCode = String(d[cf]);
          break;
        }
      }
      const rawId = d[spec.idField];
      const rawName = spec.nameField ? d[spec.nameField] : '';

      if (spec.skipIfEmptyInputs && !rawCode && !rawId && !rawName) {
        skipped++;
        continue;
      }

      const res = resolver.resolve({
        rawUuid: existingUuid,
        rawCode,
        rawId,
        rawName,
        docIdHint: spec.useDocIdHint ? doc.id : '',
      });

      if (res.status === 'already') {
        already++;
      } else if (res.status === 'resolved') {
        toUpdate++;
        const patch = { [spec.uuidField]: res.uuid };
        if (spec.col === 'employee_loans' && Array.isArray(d.pause_requests) && d.pause_requests.length > 0) {
          let pauseChanged = false;
          const nextPauses = d.pause_requests.map((pr) => {
            if (pr && !pr.employee_uuid) {
              pauseChanged = true;
              return { ...pr, employee_uuid: res.uuid };
            }
            return pr;
          });
          if (pauseChanged) patch.pause_requests = nextPauses;
        }
        plannedWrites.push({
          col: spec.col,
          docId: doc.id,
          ref: doc.ref,
          patch,
          via: res.via,
        });
      } else {
        skipped++;
        unresolvedReport.push({
          col: spec.col,
          docId: doc.id,
          status: res.status,
          reason: res.reason,
        });
      }
    }

    summary.push({
      col: spec.col,
      total: snap.size,
      already,
      toUpdate,
      skipped,
    });
  }

  // Asset Transfer Requests (from_employee_uuid + to_employee_uuid)
  if (existingCollections.includes('asset_transfer_requests')) {
    const snap = await db.collection('asset_transfer_requests').get();
    let already = 0;
    let toUpdate = 0;
    let skipped = 0;

    for (const doc of snap.docs) {
      const d = doc.data() || {};
      const patch = {};
      if (!UUID_V4_REGEX.test(String(d.from_employee_uuid || '').trim())) {
        const res = resolver.resolve({
          rawCode: d.from_employee_code,
          rawId: d.from_employee_id,
          rawName: d.from_employee_name,
        });
        if (res.status === 'resolved') patch.from_employee_uuid = res.uuid;
      }
      if (!UUID_V4_REGEX.test(String(d.to_employee_uuid || '').trim())) {
        const res = resolver.resolve({
          rawCode: d.to_employee_code,
          rawId: d.to_employee_id,
          rawName: d.to_employee_name,
        });
        if (res.status === 'resolved') patch.to_employee_uuid = res.uuid;
      }

      if (Object.keys(patch).length > 0) {
        toUpdate++;
        plannedWrites.push({
          col: 'asset_transfer_requests',
          docId: doc.id,
          ref: doc.ref,
          patch,
          via: 'transfer_from_to',
        });
      } else if (
        UUID_V4_REGEX.test(String(d.from_employee_uuid || '').trim()) &&
        UUID_V4_REGEX.test(String(d.to_employee_uuid || '').trim())
      ) {
        already++;
      } else {
        skipped++;
      }
    }
    summary.push({
      col: 'asset_transfer_requests',
      total: snap.size,
      already,
      toUpdate,
      skipped,
    });
  }

  // Project Incentive Records (assigned_employee_uuids)
  if (existingCollections.includes('project_incentive_records')) {
    const snap = await db.collection('project_incentive_records').get();
    let already = 0;
    let toUpdate = 0;
    let skipped = 0;

    for (const doc of snap.docs) {
      const d = doc.data() || {};
      const existing = Array.isArray(d.assigned_employee_uuids)
        ? d.assigned_employee_uuids.filter((u) => UUID_V4_REGEX.test(String(u || '')))
        : [];
      const ids = Array.isArray(d.assigned_employee_ids) ? d.assigned_employee_ids : [];
      const names = Array.isArray(d.assigned_employee_names) ? d.assigned_employee_names : [];

      if (existing.length > 0 && existing.length >= ids.length) {
        already++;
        continue;
      }
      if (ids.length === 0 && names.length === 0) {
        skipped++;
        continue;
      }

      const resolvedUuids = new Set(existing);
      for (let i = 0; i < Math.max(ids.length, names.length); i++) {
        const res = resolver.resolve({
          rawId: ids[i],
          rawName: names[i],
        });
        if (res.status === 'resolved') {
          resolvedUuids.add(res.uuid);
        }
      }

      if (resolvedUuids.size > existing.length) {
        toUpdate++;
        plannedWrites.push({
          col: 'project_incentive_records',
          docId: doc.id,
          ref: doc.ref,
          patch: { assigned_employee_uuids: Array.from(resolvedUuids) },
          via: 'assigned_employees',
        });
      } else {
        skipped++;
      }
    }
    summary.push({
      col: 'project_incentive_records',
      total: snap.size,
      already,
      toUpdate,
      skipped,
    });
  }

  console.log('COLLECTION SUMMARY:');
  for (const row of summary) {
    console.log(
      `  - ${row.col.padEnd(32)} total=${String(row.total).padStart(4)}  already=${String(row.already).padStart(4)}  backfill=${String(row.toUpdate).padStart(4)}  skipped=${String(row.skipped).padStart(4)}`
    );
  }

  if (unresolvedReport.length > 0) {
    console.log(`\nSKIPPED / AMBIGUOUS / UNRESOLVED (${unresolvedReport.length} doc(s)):`);
    for (const item of unresolvedReport.slice(0, 40)) {
      console.log(`  [${item.status.toUpperCase()}] ${item.col}/${item.docId}: ${item.reason}`);
    }
    if (unresolvedReport.length > 40) {
      console.log(`  ... and ${unresolvedReport.length - 40} more (see report JSON on --execute or check logs).`);
    }
  }

  console.log(`\nTotal planned updates: ${plannedWrites.length}`);

  if (!IS_EXECUTE) {
    console.log('\nDRY RUN COMPLETE. Zero writes were performed.');
    console.log('Review the output above, then run with --execute to backfill production.');
    return;
  }

  if (!fs.existsSync(BACKUP_DIR)) {
    fs.mkdirSync(BACKUP_DIR, { recursive: true });
  }
  const reportFile = path.join(
    BACKUP_DIR,
    `phase6_backfill_report_${formatTimestamp(new Date())}.json`
  );
  fs.writeFileSync(
    reportFile,
    JSON.stringify(
      {
        executed_at: new Date().toISOString(),
        summary,
        unresolved: unresolvedReport,
        updates_applied: plannedWrites.map((w) => ({
          col: w.col,
          docId: w.docId,
          patch: w.patch,
          via: w.via,
        })),
      },
      null,
      2
    ),
    'utf8'
  );
  console.log(`Saved audit report: ${reportFile}`);

  async function commitChunk(chunk) {
    if (chunk.length === 0) return 0;
    try {
      const batch = db.batch();
      for (const w of chunk) {
        batch.set(w.ref, w.patch, { merge: true });
      }
      await batch.commit();
      return chunk.length;
    } catch (err) {
      const msg = String(err && (err.message || err));
      if (chunk.length > 1 && (msg.includes('too big') || msg.includes('INVALID_ARGUMENT'))) {
        const mid = Math.ceil(chunk.length / 2);
        const left = await commitChunk(chunk.slice(0, mid));
        const right = await commitChunk(chunk.slice(mid));
        return left + right;
      }
      throw err;
    }
  }

  const CHUNK_SIZE = 25;
  let committed = 0;
  for (let i = 0; i < plannedWrites.length; i += CHUNK_SIZE) {
    const chunk = plannedWrites.slice(i, i + CHUNK_SIZE);
    committed += await commitChunk(chunk);
    if (committed % 250 === 0 || i + CHUNK_SIZE >= plannedWrites.length) {
      console.log(`  Committed ${committed}/${plannedWrites.length} updates...`);
    }
  }

  console.log(`\nCommitted ${committed} document update(s) successfully.`);
}

main()
  .then(() => process.exit(0))
  .catch((err) => {
    console.error('\nERROR:', err.message || err);
    process.exit(1);
  });
