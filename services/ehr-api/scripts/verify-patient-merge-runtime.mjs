#!/usr/bin/env node
// A merge links two records (0174 and 0175, ID-8a and ID-8b; docs/INTERFACE_CONTRACT.md, ID-8b), end to end over
// HTTP: Identity, EHR, Lab and Pharmacy each booted from its own source (its own main.ts) in its own process, each
// connected as its exact runtime role, the services calling each other over loopback with local-secret workload
// identity, Identity with PATIENT_MERGE_REQUESTS_ENABLED and PATIENT_MERGE_APPROVE_ENABLED on. Only the outbound
// boundaries are local stubs: QoreID (for facility sign-up) and notification-api's OTP and staff-invitation routes,
// on one loopback server; a preload refuses every other non-loopback request. EHR reaches Lab through a loopback
// pass-through that the verifier can make answer 503, as an unreachable Lab does. All values are synthetic. It runs
// only against the owned disposable synthetic rehearsal or, with
// HID_PATIENT_MERGE_RUNTIME_LOCAL_CLUSTER=loopback, a disposable copy of a database on a loopback test cluster.
//
// Why it exists (Ola's condition, finding F11): the database suites prove the gate and the helper through the
// runtime roles in hand-set sessions, and jest proves each read names identity.patient_record_ids( with fake
// clients; this proves what the deployed services answer on a live link, each read as its real runtime role.
//
// The flow: a hospital signs up (P4) and support reviews it (P4b); its administrator (a doctor who may approve)
// invites a receptionist, a pharmacist and two lab scientists. The kept record (the target) is a standard record
// whose patient approves the doctor's access in the app; the source is an unknown record the receptionist makes
// here, which the doctor opens as this facility's own (0131, 0145). On the source the doctor records a penicillin
// allergy, a reading, a diagnosis, an active prescription (sent to the hospital's own pharmacy by itself, 0133),
// a lab request (taken in by the hospital's own Lab) and a signed note on a first visit. The lab scientists,
// without a grant, take the sample, enter a result flagged high, verify and release it. The receptionist searches
// for the target (direct care) and asks to merge; approve is refused while the source is still in care
// (MERGE_SOURCE_IN_CARE naming lab_work and pharmacy_work: F16's rule, an open request in the own Lab's work); the
// pharmacist dispenses, the doctor completes the request and finishes the visit, opens a second visit and asks
// for a test while Lab is unreachable (the request is saved, active, and no Lab has taken it in); approve then
// links the source.
// On the target's chart (MR cases of the design note): the allergy check and a new amoxicillin prescription meet
// the source's penicillin (409 ALLERGY_ACKNOWLEDGEMENT_REQUIRED), the duplicate check finds the source's
// medicine by code, and the chart summary answers mergedRecords and each source row with fromMergedRecord: visits,
// problems, current medicines (with the pharmacy's dispensed progress), allergies, latest vitals (the source's
// newer reading, with its warning), open lab requests and the lab result; the allergy list, the visit list and the
// per-visit reads under a source visit answer the source's rows; the staff chat's sources read (its evidence
// snapshot, no model call) answers the source's medicine, note and released result with fromMergedRecord and the
// kept record's own profile unmarked; under break-glass, the chart summary in emergency mode and the emergency read
// answer the source's allergy, visit and note. Each of these reads, Lab's and Pharmacy's included, writes its own
// audit row under the target with viaMerge and the source's id (F14), and the target's own access log shows
// records_merged_in. The source itself is refused: its chart (403), its staff chat (403), its own-facility opening
// (404), and Lab's released results of its order (F12, 403).
// Q10 A (0175 L9): the hospital's own Lab and pharmacy keep working on their existing items for the merged record. The
// lab scientist still lists the item and corrects the released result, which the second scientist verifies and
// releases; the pharmacist reverses the dispensing (201 each, on the own-work basis; 404 before L9); the target's chart
// then reads the corrected result through the link. Nothing new is made on the merged record: a new lab request or
// prescription naming it, its open request sent to the own Lab and its prescription sent to the own pharmacy answer 403
// CONSENT_REQUIRED, and lab-api's intake of its open request, called as ehr-api calls it, 403
// LAB_WORK_ITEM_ACCESS_DENIED; no item, send, request or prescription is made.
// Q1 from the target's chart: hold, then stop, the source's medicine; mark its allergy and its diagnosis entered
// in error; cancel its open lab request; end its open visit. Each answers 200, the row stays the source's, and
// its audit row (the command's own, under the target) carries viaMerge and the source as recordPatientId. Any
// other edit of a source row answers 404 CLINICAL_RESOURCE_NOT_FOUND (a reading entered in error, 404
// VITAL_NOT_FOUND), a new row on a source visit through the target's chart answers 404, and a write naming the
// source answers 403, as does the hold itself sent naming the source, outside a correction (0175's gate writes a
// live source only while app.merged_record_correction, which ehr-api sets inside the five corrections alone, names
// it), leaving the medicine as it was.
// Undo (the approver, with a reason): the target's reads drop every source row and mergedRecords, no later read is
// a linked one, and the access log shows records_merge_undone; the source is active again with no grant restored
// (its chart answers 403 until the doctor opens it again as this facility's own, and then answers its own rows,
// not linked). Owner SQL is used only for what no route does: the platform administrator's and the patient's
// accounts (as the other runtime verifiers seed them), QoreID switched on, both records' old Health ID details (0062,
// which only the cutover writes), and reading what the database holds.
// The patient's own allergies: until the patient's first save, the kept record's chart, its allergy list, its allergy
// check and its emergency reads answer what its own old Health ID kept, word for word, before the merge, while linked
// and after undo, and never the source's old details. At the end the patient saves for the first time while the doctor
// keeps reading: every answer is the old text or the saved one, never nothing; a later save without allergies then
// answers none, and the old text does not come back.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createServer, request as httpRequest } from 'node:http';
import { createServer as createNetServer } from 'node:net';
import { createRequire } from 'node:module';
import { randomBytes, randomUUID } from 'node:crypto';
import { mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';

const ehrService = resolve(import.meta.dirname, '..');
const services = resolve(ehrService, '..');
const require = createRequire(join(ehrService, 'package.json'));
const { Pool, Client } = require('pg');
const argon2 = require(createRequire(join(services, 'identity-api/package.json')).resolve('argon2'));

const socket = process.env.PGHOST;
const rehearsal = Boolean(socket?.startsWith('/tmp/hid-tuf-migration.')) && process.env.PGDATABASE === 'hid_rehearsal';
const loopback = process.env.HID_PATIENT_MERGE_RUNTIME_LOCAL_CLUSTER === 'loopback'
  && ['127.0.0.1', '::1', 'localhost'].includes(socket ?? '')
  && /^[a-z][a-z0-9_]{0,40}$/.test(process.env.PGDATABASE ?? '');
assert(process.env.NODE_ENV === 'test' && (rehearsal || loopback),
  'Only the owned synthetic rehearsal or an explicitly named loopback test cluster is supported');
assert(process.env.OTP_HMAC_KEY_B64, 'The rehearsal OTP HMAC key is required');
assert(process.env.AUTH_SIGNING_SECRET && process.env.AUTH_LOGIN_PEPPER, 'Synthetic session keys are required');
const port = Number(process.env.PGPORT ?? 5432);
const pgUser = process.env.PGUSER ?? 'postgres';
const isolated = `${rehearsal ? 'hid_rehearsal' : process.env.PGDATABASE}_merge_${randomUUID().replaceAll('-', '').slice(0, 12)}`;
const databaseUrl = role => {
  const options = `options=${encodeURIComponent(`-c role=${role}`)}`;
  return rehearsal
    ? `postgresql://${pgUser}@localhost:${port}/${isolated}?host=${encodeURIComponent(socket)}&${options}`
    : `postgresql://${pgUser}@${socket === '::1' ? '[::1]' : socket}:${port}/${isolated}?${options}`;
};

const appOrigin = 'https://app.healthidentitydirectory.com';
const ehrOrigin = 'https://ehr.healthidentitydirectory.com';
const labOrigin = 'https://lab.healthidentitydirectory.com';
const pharmacyOrigin = 'https://pharmacy.healthidentitydirectory.com';
const adminOrigin = 'https://admin.healthidentitydirectory.com';
const CORS = [appOrigin, ehrOrigin, labOrigin, pharmacyOrigin, adminOrigin, 'https://healthidentitydirectory.com'].join(',');
const secret = label => `synthetic-${label}-${randomBytes(16).toString('hex')}`;
const tokens = { identityEhr: secret('identity-ehr'), identityLab: secret('identity-lab'),
  identityPharmacy: secret('identity-pharmacy'), lab: secret('lab-workload'), pharmacy: secret('pharmacy-workload'),
  ehr: secret('ehr-workload'), notification: secret('notification-workload') };

const freePort = () => new Promise((done, fail) => {
  const server = createNetServer();
  server.once('error', fail);
  server.listen(0, '127.0.0.1', () => { const { port: chosen } = server.address(); server.close(() => done(chosen)); });
});
const steps = [];
const step = name => { steps.push(name); };

// ── Stubs: QoreID and notification-api's routes, on one loopback server ──
const otpCodes = new Map();
const invitationEmails = [];
const companies = new Map();
const stub = createServer((req, res) => {
  let raw = '';
  req.on('data', chunk => { raw += chunk; });
  req.on('end', () => {
    const answer = (status, body) => { res.writeHead(status, { 'content-type': 'application/json' }); res.end(JSON.stringify(body)); };
    try {
      const path = new URL(req.url, 'http://stub').pathname;
      if (path === '/qoreid/token') {
        answer(200, { accessToken: 'synthetic-qoreid-token', expiresIn: 7200, tokenType: 'Bearer' });
        return;
      }
      if (path === '/qoreid/v2/ng/identities/cac-basic') {
        const { regNumber } = JSON.parse(raw);
        const company = companies.get(regNumber);
        assert(company, `Unexpected CAC lookup ${regNumber}`);
        answer(200, { id: 996000 + companies.size, summary: { cac_check: 'verified' },
          status: { state: 'complete', status: 'verified' },
          cac: { rcNumber: regNumber.replace(/^(RC|BN|IT)/, ''), companyName: company.name,
            companyType: 'Private Company Limited by Shares', registrationDate: '01-Jan-21',
            headOfficeAddress: company.address, status: 'Active' } });
        return;
      }
      assert.equal(req.headers['x-hid-internal-caller'], 'identity-api');
      assert.equal(req.headers['x-hid-service-token'], tokens.notification);
      const body = JSON.parse(raw);
      if (path === '/api/v1/notifications/otp') {
        otpCodes.set(String(req.headers['idempotency-key']).replace(/^otp:/, ''), body.code);
        answer(202, { requestId: randomUUID(), outcome: 'accepted', primary: { provider: 'ses', outcome: 'accepted' } });
        return;
      }
      if (path === '/api/v1/notifications/staff-invitation') {
        invitationEmails.push(body);
        answer(202, { requestId: randomUUID(), outcome: 'accepted', primary: { provider: 'ses', outcome: 'accepted' } });
        return;
      }
      answer(404, { code: 'NOT_FOUND' });
    } catch (error) {
      answer(500, { code: 'VERIFIER_STUB_REFUSED', detail: String(error?.message ?? error) });
    }
  });
});

// EHR reaches Lab through this pass-through. While labUnreachable is set it answers 503 to everything, as a Lab that
// cannot be reached does; otherwise it forwards each request to lab-api unchanged.
let labUnreachable = false;
let labUpstreamPort;
const labPassThrough = createServer((req, res) => {
  if (labUnreachable) {
    req.resume();
    res.writeHead(503, { 'content-type': 'application/json' });
    res.end(JSON.stringify({ code: 'SERVICE_UNAVAILABLE', detail: 'Synthetic outage of Lab' }));
    return;
  }
  const upstream = httpRequest({ host: '127.0.0.1', port: labUpstreamPort, method: req.method, path: req.url,
    headers: req.headers }, answer => { res.writeHead(answer.statusCode ?? 502, answer.headers); answer.pipe(res); });
  upstream.on('error', () => { if (!res.headersSent) res.writeHead(502); res.end(); });
  req.pipe(upstream);
});

// Every service process loads this first: QoreID calls go to the loopback
// stub, and any other request off this machine fails.
const preloadSource = `'use strict';
const realFetch = globalThis.fetch;
const stub = process.env.HID_VERIFIER_STUB_URL;
globalThis.fetch = (input, init) => {
  const url = String(input instanceof Request ? input.url : input);
  if (url.startsWith('https://api.qoreid.com/')) return realFetch(stub + '/qoreid' + url.slice('https://api.qoreid.com'.length), init);
  const host = new URL(url).hostname;
  if (!['127.0.0.1', 'localhost', '::1', '[::1]'].includes(host)) {
    return Promise.reject(new Error('runtime verifier: outbound request refused to ' + new URL(url).origin));
  }
  return realFetch(input, init);
};
`;

const children = [];
const childLogs = new Map();
async function boot(name, directory, environment, listenPort) {
  const child = spawn(process.execPath,
    ['-r', join(directory, 'node_modules/ts-node/register/transpile-only'), '-r', environment.HID_VERIFIER_PRELOAD,
      join(directory, 'src/main.ts')],
    { cwd: directory, env: { PATH: process.env.PATH, LANG: 'C.UTF-8', TZ: 'UTC', NODE_ENV: 'test', PORT: String(listenPort),
      TS_NODE_PROJECT: join(directory, 'tsconfig.json'), DATABASE_SSL: 'false', DATABASE_POOL_MAX: '4', ...environment },
    stdio: ['ignore', 'pipe', 'pipe'] });
  children.push(child);
  const log = [];
  childLogs.set(name, log);
  const keep = chunk => { log.push(String(chunk)); if (log.length > 400) log.shift(); };
  child.stdout.on('data', keep); child.stderr.on('data', keep);
  const base = `http://127.0.0.1:${listenPort}`;
  const deadline = Date.now() + 120_000;
  for (;;) {
    if (child.exitCode !== null) throw new Error(`${name} exited during boot: ${log.join('').slice(-3000)}`);
    try {
      const response = await fetch(`${base}/api/v1/health/live`);
      if (response.status === 200) break;
    } catch { /* not listening yet */ }
    if (Date.now() > deadline) throw new Error(`${name} did not start: ${log.join('').slice(-3000)}`);
    await new Promise(done => setTimeout(done, 250));
  }
  return base;
}

// ── HTTP ──
const parseCookies = response => (response.headers.getSetCookie?.() ?? []).map(value => value.split(';')[0]);
async function http(base, method, path, options = {}) {
  const headers = { ...(options.headers ?? {}) };
  if (options.cookie) headers.cookie = options.cookie;
  if (options.origin) headers.origin = options.origin;
  if (options.csrf) headers['x-csrf-token'] = options.csrf;
  if (options.facility) headers['x-facility-id'] = options.facility;
  if (options.purpose) headers['x-purpose-of-use'] = options.purpose;
  if (options.key) headers['idempotency-key'] = options.key;
  if (options.ifMatch !== undefined) headers['if-match'] = `"${options.ifMatch}"`;
  if (options.forwardedFor) headers['x-forwarded-for'] = options.forwardedFor;
  let body;
  if (options.body !== undefined) { headers['content-type'] = 'application/json'; body = JSON.stringify(options.body); }
  const response = await fetch(`${base}/api/v1${path}`, { method, headers, body, redirect: 'manual' });
  const text = await response.text();
  let parsed;
  try { parsed = text ? JSON.parse(text) : undefined; } catch { parsed = text; }
  return { status: response.status, body: parsed, headers: response.headers, cookies: parseCookies(response) };
}
const expectStatus = (response, status, label) => {
  assert.equal(response.status, status, `${label}: ${response.status} ${JSON.stringify(response.body)}`);
  return response.body;
};
const expectProblem = (response, status, code, label) => {
  assert.deepEqual([response.status, response.body?.code], [status, code],
    `${label}: ${response.status} ${JSON.stringify(response.body)}`);
  return response.body;
};

const maintenance = new Pool({ host: socket, port, user: pgUser, database: 'postgres', max: 1 });
await maintenance.query(`create database ${isolated} template ${process.env.PGDATABASE}`);
const owner = new Pool({ host: socket, port, user: pgUser, database: isolated, max: 3 });
const one = async (sql, values = []) => (await owner.query(sql, values)).rows[0];
const all = async (sql, values = []) => (await owner.query(sql, values)).rows;
// 0114: the sign-up fields Health ID collects (fictional values), and the
// synthetic key Identity encrypts the applicant's phone with in this run.
const signupCollectedFields = (label) => ({
  administratorRole: 'owner',
  administratorPhone: '+2348000000201',
  facilityProfile: {
    tradingName: `Verifier ${label} Clinic`, ownership: 'private', careLevel: 'secondary',
    addressLine: '2 Synthetic Link Road, Ikeja', city: 'Lagos', stateCode: 'LA', lga: 'Ikeja',
    gpsLatitude: 6.6018, gpsLongitude: 3.3515, phone: '+2348000000202', email: 'front.desk@verifier.invalid',
    bedCount: 10, operatingHours: 'Mon-Sun 24 hours', emergency24h: true,
    departments: ['general_outpatient', 'laboratory'], servicesOffered: 'Synthetic outpatient and laboratory care',
    smohLicenceNumber: 'LSMOH/VERIFIER/0002', hasRegistryId: false, registryId: null,
    hasNhiaAccreditation: false, nhiaAccreditationNumber: null, medicalDirectorName: 'Dr Verifier Example',
    medicalDirectorMdcn: 'MDCN/00002', expectedStaff: 6, migratingRecords: false, needsInteroperability: false,
  },
});
const collectedFieldsKey = randomBytes(32).toString('base64');
const temporary = await mkdtemp(join(tmpdir(), 'hid-patient-merge-'));
const evidence = { migrations: ['0174', '0175'],
  setting: { PATIENT_MERGE_REQUESTS_ENABLED: 'true', PATIENT_MERGE_APPROVE_ENABLED: 'true' }, steps };
const startedAt = Date.now();
let failure;
try {
  // The database holds 0174 and 0175: approve and undo with the argument lists identity-api calls, the helper the
  // reads name, and the live-link index.
  const database = await one(`select to_regprocedure('identity.approve_patient_merge(uuid,bigint,text,text)')::text as approve,
      to_regprocedure('identity.undo_patient_merge(uuid,bigint,text,text,text)')::text as undo,
      to_regprocedure('identity.patient_record_ids(uuid)')::text as helper,
      to_regclass('identity.patient_merges')::text as merges`);
  assert.deepEqual(database, { approve: 'identity.approve_patient_merge(uuid,bigint,text,text)',
    undo: 'identity.undo_patient_merge(uuid,bigint,text,text,text)', helper: 'identity.patient_record_ids(uuid)',
    merges: 'identity.patient_merges' }, `a database with 0174 and 0175: ${JSON.stringify(database)}`);
  evidence.database = Object.values(database);
  await new Promise(done => stub.listen(0, '127.0.0.1', done));
  const stubUrl = `http://127.0.0.1:${stub.address().port}`;
  await new Promise(done => labPassThrough.listen(0, '127.0.0.1', done));
  const labPassThroughUrl = `http://127.0.0.1:${labPassThrough.address().port}`;
  const preload = join(temporary, 'loopback-only.cjs');
  await writeFile(preload, preloadSource);
  // Fixture: the platform has enabled QoreID CAC verification (an admin action).
  await owner.query("update platform.integration_providers set enabled=true, row_version=row_version+1 where provider='qoreid'");

  // Each runtime URL sets its role; the same URL proves it.
  for (const role of ['hid_identity_api_runtime', 'hid_ehr_api_runtime', 'hid_lab_api_runtime', 'hid_pharmacy_api_runtime']) {
    const client = new Client({ connectionString: databaseUrl(role) });
    await client.connect();
    const current = (await client.query('select current_user as role')).rows[0].role;
    await client.end();
    assert.equal(current, role);
  }
  evidence.runtimeRoles = ['hid_identity_api_runtime', 'hid_ehr_api_runtime', 'hid_lab_api_runtime',
    'hid_pharmacy_api_runtime'];

  const [identityPort, ehrPort, labPort, pharmacyPort] = await Promise.all([1, 2, 3, 4].map(() => freePort()));
  labUpstreamPort = labPort;
  const common = { HID_VERIFIER_PRELOAD: preload, HID_VERIFIER_STUB_URL: stubUrl, CORS_ORIGINS: CORS,
    TRUST_PROXY_CIDRS: '127.0.0.1/32,::1/128' };
  const local = value => `http://127.0.0.1:${value}`;
  const [identity, ehr, lab, pharmacy] = await Promise.all([
    boot('identity-api', join(services, 'identity-api'), { ...common, DATABASE_URL: databaseUrl('hid_identity_api_runtime'),
      AUTH_MODE: 'local', AUTH_SIGNING_SECRET: process.env.AUTH_SIGNING_SECRET, AUTH_LOGIN_PEPPER: process.env.AUTH_LOGIN_PEPPER,
      OTP_HMAC_KEY_B64: process.env.OTP_HMAC_KEY_B64, AUTH_COOKIE_SECURE: 'true', HID_DEPLOYMENT_ENV: 'production',
      NIN_ENCRYPTION_KEY_B64: collectedFieldsKey, NIN_KEY_VERSION: 'verifier-v1',
      NIN_PROVIDER_MODE: 'unavailable', TURNSTILE_MODE: 'disabled', QOREID_ENABLED: 'true',
      QOREID_CLIENT_ID: 'example-qoreid-client', QOREID_CLIENT_SECRET: 'example-qoreid-secret',
      IDENTITY_SERVICE_IDENTITY_MODE: 'local-secret', IDENTITY_EHR_INTERNAL_SERVICE_TOKEN: tokens.identityEhr,
      IDENTITY_LAB_INTERNAL_SERVICE_TOKEN: tokens.identityLab, IDENTITY_PHARMACY_INTERNAL_SERVICE_TOKEN: tokens.identityPharmacy,
      NOTIFICATION_API_URL: stubUrl, NOTIFICATION_SERVICE_IDENTITY_MODE: 'local-secret',
      NOTIFICATION_IDENTITY_INTERNAL_SERVICE_TOKEN: tokens.notification, PATIENT_LIFECYCLE_SWEEP_SECONDS: '0',
      PATIENT_MERGE_REQUESTS_ENABLED: 'true', PATIENT_MERGE_APPROVE_ENABLED: 'true' }, identityPort),
    boot('ehr-api', join(services, 'ehr-api'), { ...common, DATABASE_URL: databaseUrl('hid_ehr_api_runtime'),
      STORAGE_MODE: 'disabled', IDENTITY_API_URL: local(identityPort), IDENTITY_EHR_INTERNAL_SERVICE_TOKEN: tokens.identityEhr,
      LAB_API_URL: labPassThroughUrl, LAB_INTERNAL_SERVICE_TOKEN: tokens.lab, PHARMACY_API_URL: local(pharmacyPort),
      PHARMACY_INTERNAL_SERVICE_TOKEN: tokens.pharmacy, EHR_INTERNAL_SERVICE_TOKEN: tokens.ehr }, ehrPort),
    boot('lab-api', join(services, 'lab-api'), { ...common, DATABASE_URL: databaseUrl('hid_lab_api_runtime'),
      IDENTITY_API_URL: local(identityPort), IDENTITY_LAB_INTERNAL_SERVICE_TOKEN: tokens.identityLab,
      LAB_INTERNAL_SERVICE_TOKEN: tokens.lab }, labPort),
    boot('pharmacy-api', join(services, 'pharmacy-api'), { ...common, DATABASE_URL: databaseUrl('hid_pharmacy_api_runtime'),
      IDENTITY_API_URL: local(identityPort), IDENTITY_PHARMACY_INTERNAL_SERVICE_TOKEN: tokens.identityPharmacy,
      PHARMACY_INTERNAL_SERVICE_TOKEN: tokens.pharmacy }, pharmacyPort),
  ]);
  evidence.bootSeconds = Math.round((Date.now() - startedAt) / 1000);
  step('four services booted from their own code, each as its runtime role; Identity with PATIENT_MERGE_REQUESTS_ENABLED '
    + 'and PATIENT_MERGE_APPROVE_ENABLED on');

  // ── Support, the hospital (P4 sign-up, P4b review) and its staff (P4b) ──
  const password = 'Synthetic-Patient-Merge-Password-2026';
  const passwordHash = await argon2.hash(password, { type: argon2.argon2id });
  const synthetic = label => `merge-${label}-${randomUUID().slice(0, 8)}@example.invalid`;
  const signInStaff = async (email, host, facilityId, name) => {
    const response = await http(identity, 'POST', '/auth/login', { origin: host.origin,
      body: { email, password, turnstileAction: host.action } });
    expectStatus(response, 200, `sign-in ${email}`);
    return { email, name, origin: host.origin, facilityId, accountId: response.body.actor.accountId,
      csrf: response.headers.get('x-csrf-token'), cookie: response.cookies.join('; ') };
  };
  const HOSTS = { ehr: { origin: ehrOrigin, action: 'staff-login' }, lab: { origin: labOrigin, action: 'lab-login' },
    pharmacy: { origin: pharmacyOrigin, action: 'pharmacy-login' }, admin: { origin: adminOrigin, action: 'admin-login' } };
  const supportAccount = randomUUID();
  const supportEmail = synthetic('support');
  await owner.query(`insert into auth.accounts (id, subject, email, display_name, password_hash, password_algorithm, status)
    values ($1, $2, $3, 'Synthetic Support', $4, 'argon2id', 'active')`,
  [supportAccount, `synthetic:platform-admin:${supportAccount}`, supportEmail, passwordHash]);
  await owner.query(`insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason)
    values ($1, $2, 'platform_super_admin', 'platform', 'Synthetic platform administrator for the merge verifier')`,
  [randomUUID(), supportAccount]);
  const support = await signInStaff(supportEmail, HOSTS.admin, undefined, 'Synthetic Support');
  const adminCall = (method, path, body, extra = {}) => http(identity, method, path, { cookie: support.cookie,
    ...(method === 'GET' ? {} : { origin: adminOrigin, csrf: support.csrf }), body, ...extra });
  const setControl = async (controlKey, enabled) => {
    const list = expectStatus(await adminCall('GET', '/admin/controls'), 200, 'controls');
    const control = list.find(item => item.controlKey === controlKey);
    assert(control, `control ${controlKey} missing`);
    if (control.enabled === enabled) return;
    expectStatus(await adminCall('POST', '/admin/controls', { controlKey, enabled,
      reason: `Merge verifier: ${controlKey} ${enabled ? 'on' : 'off'}` }, { ifMatch: control.version }), 201,
    `control ${controlKey}`);
  };
  await setControl('provider_self_service_enabled', true);
  await setControl('staff_invitations_enabled', true);

  const cac = 'RC99300088207';
  companies.set(cac, { name: `Verifier Merge Hospital ${cac} Ltd`, address: '2 Synthetic Link Road, Ikeja, Lagos' });
  const administratorEmail = synthetic('admin');
  const started = await http(identity, 'POST', '/identity/provider-enrollments', { origin: appOrigin,
    forwardedFor: '198.51.190.1', body: { cacRegistrationNumber: cac, administratorEmail, organizationType: 'hospital',
      productCode: 'ehr', administratorName: 'Ngozi Mergelink', turnstileAction: 'provider-enrollment',
      turnstileToken: 'disabled-in-this-run', ...signupCollectedFields('Merge') } });
  expectStatus(started, 200, 'sign-up start');
  const deadline = Date.now() + 15_000;
  while (!otpCodes.has(started.body.challengeId)) {
    assert(Date.now() < deadline, 'no sign-up code');
    await new Promise(done => setTimeout(done, 100));
  }
  const verifiedResponse = await http(identity, 'POST', '/identity/provider-enrollments/verify', { origin: appOrigin,
    body: { challengeId: started.body.challengeId, code: otpCodes.get(started.body.challengeId) } });
  expectStatus(verifiedResponse, 200, 'sign-up verify');
  const enrolmentCookie = verifiedResponse.cookies.find(value => value.startsWith('hid_provider_enrollment='));
  const activated = expectStatus(await http(identity, 'POST', '/identity/provider-enrollments/activate', { origin: appOrigin,
    cookie: enrolmentCookie, body: { password } }), 200, 'sign-up activation');
  const hospital = { facilityId: activated.facilityId, applicationId: (await one(`select application.id as application_id
      from identity.facilities facility join identity.organization_applications application
        on application.organization_id = facility.organization_id where facility.id=$1`, [activated.facilityId])).application_id };
  const listed = expectStatus(await adminCall('GET', '/admin/self-service-facilities?state=all'), 200, 'support list');
  const pending = listed.items.find(entry => entry.applicationId === hospital.applicationId);
  assert(pending, 'the hospital is not in support\'s list');
  expectStatus(await adminCall('POST', `/admin/self-service-facilities/${hospital.applicationId}/review`,
    { note: 'Checked the administrator against the company record and the register', grantedRole: 'doctor',
      verificationMethod: 'regulator_register', administratorLicence: { body: 'MDCN', number: 'MDCN/72071' } },
    { ifMatch: pending.version }), 200, 'review the hospital');
  const doctor = await signInStaff(administratorEmail, HOSTS.ehr, hospital.facilityId, 'Ngozi Mergelink');
  const call = (base, who, method, path, body, extra = {}) => http(base, method, path, { cookie: who.cookie,
    facility: who.facilityId, purpose: 'direct-care', ...(method === 'GET' ? {} : { origin: who.origin, csrf: who.csrf }),
    body, ...extra });
  const freshKey = label => `verifier-${label}-${randomUUID()}`;
  let invitations = 0;
  const invited = async (host, person) => {
    invitations += 1;
    const before = invitationEmails.length;
    const answer = expectStatus(await call(identity, doctor, 'POST', '/identity/staff-invitations',
      { ...person, attested: true, currentPassword: password }, { key: freshKey('invite') }), 201, `invite ${person.email}`);
    assert.equal(answer.deliveryOutcome, 'accepted');
    const sentEmail = invitationEmails[before];
    assert(sentEmail, 'invitation email');
    const openInvitation = forwardedFor => http(identity, 'POST', '/identity/staff-invitations/open', { origin: appOrigin,
      forwardedFor, body: { invitationId: sentEmail.invitationId, token: sentEmail.token, turnstileAction: 'staff-invitation' } });
    expectStatus(await openInvitation(`198.51.191.${invitations}`), 200, 'open invitation');
    const opened = await openInvitation(`198.51.192.${invitations}`);
    expectStatus(await http(identity, 'POST', '/identity/staff-invitations/accept', { origin: appOrigin,
      cookie: opened.cookies.find(value => value.startsWith('hid_staff_invitation=')), body: { password } }), 200,
    'accept invitation');
    return signInStaff(person.email, host, hospital.facilityId, person.name);
  };
  const receptionist = await invited(HOSTS.ehr, { name: 'Tolu Mergedesk', email: synthetic('desk'), role: 'receptionist' });
  const pharmacist = await invited(HOSTS.pharmacy, { name: 'Musa Mergepharm', email: synthetic('pharmacist'),
    role: 'pharmacist', licenceBody: 'PCN', licenceNumber: 'PCN/82071' });
  const scientist = await invited(HOSTS.lab, { name: 'Kemi Mergelab', email: synthetic('lab-1'), role: 'lab',
    licenceBody: 'MLSCN', licenceNumber: 'MLSCN/82072' });
  const secondScientist = await invited(HOSTS.lab, { name: 'Lanre Mergelab', email: synthetic('lab-2'), role: 'lab',
    licenceBody: 'MLSCN', licenceNumber: 'MLSCN/82073' });
  step('a hospital signed up and reviewed; its administrator (a doctor and approver) invited a receptionist, a pharmacist '
    + 'and two lab scientists');

  // ── The kept record: a standard record whose patient approves the doctor in the app ──
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const patientAccount = randomUUID();
  const target = { id: randomUUID(), hid: `HID-${Array.from(randomBytes(10), byte => alphabet[byte % alphabet.length]).join('')}`,
    email: synthetic('patient'), fullName: 'Ada Verifier-Mergekept', sex: 'female', dob: '1984-06-02' };
  await owner.query(`insert into auth.accounts (id, subject, email, display_name, password_hash, password_algorithm, status)
    values ($1, $2, $3, $4, $5, 'argon2id', 'active')`,
  [patientAccount, `synthetic:patient:${patientAccount}`, target.email, target.fullName, passwordHash]);
  await owner.query(`insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, gender, dob,
      status) values ($1, $2, $3, 'Ada', 'Verifier-Mergekept', $4, $5, $6, 'active')`,
  [target.id, patientAccount, target.hid, target.fullName, target.sex, target.dob]);
  const loggedIn = await http(identity, 'POST', '/auth/patient/login', { origin: appOrigin,
    body: { email: target.email, password, turnstileAction: 'patient-login' } });
  expectStatus(loggedIn, 200, 'patient sign-in');
  const patientSession = { cookie: loggedIn.cookies.join('; '), csrf: loggedIn.headers.get('x-csrf-token') };
  const requested = expectStatus(await call(identity, doctor, 'POST', '/identity/access-requests',
    { hid: target.hid, scope: 'write_records', reason: 'Synthetic visit for the merge verifier', durationMinutes: 1440 }),
  201, 'the doctor\'s access request');
  assert.equal(expectStatus(await http(identity, 'POST', `/identity/access-requests/${requested.accessRequestId}/approve`,
    { cookie: patientSession.cookie, origin: appOrigin, csrf: patientSession.csrf }), 200, 'approve the doctor').status,
  'approved');
  step('the kept record\'s patient approved the doctor in the app');

  // Both records' old Health ID details, as the cutover writes them. (No source is expected to have any: it is a desk or
  // unknown record made here. The reads must not depend on that.)
  const oldDetails = { target: 'Groundnuts (lips swell); Septrin', source: 'Shellfish of the other record' };
  const keepOldDetails = async (patientId, allergies) => {
    const run = randomUUID();
    await owner.query(`insert into migration.runs (id, source_system, source_snapshot, mode, status, started_by, completed_at)
      values ($1, 'merge-verifier', $2, 'cutover', 'completed', 'merge-verifier', clock_timestamp())`, [run, `synthetic-${run}`]);
    await owner.query(`insert into ehr.imported_patient_health_profiles (patient_id, source_run_id, clinical_payload,
        source_sha256, source_updated_at) values ($1, $2, $3, repeat('a', 64), '2025-03-02T10:00:00Z')`,
    [patientId, run, JSON.stringify({ allergies, blood_group: 'O+' })]);
  };

  // ── The source: an unknown record made here, opened by the doctor as this facility's own ──
  const operations = { purpose: 'healthcare-operations' };
  const unknown = expectStatus(await call(identity, receptionist, 'POST', '/identity/unknown-patients',
    { gender: 'female', estimatedAgeYears: 40, unknownReason: 'unconscious', purpose: 'healthcare-operations' },
    { ...operations, key: freshKey('unknown') }), 201, 'the receptionist makes an unknown record');
  const source = { id: unknown.patientId };
  // The source's first, so that a read of both records would answer the source's.
  await keepOldDetails(source.id, oldDetails.source);
  await keepOldDetails(target.id, oldDetails.target);
  const opened = expectStatus(await call(identity, doctor, 'POST', '/identity/own-facility-access',
    { patientId: source.id }), 200, 'the doctor opens the unknown record as this facility\'s own');
  assert.deepEqual([opened.authorization?.basis, opened.authorization?.scope], ['own-facility', 'write_records'],
    `own-facility opening: ${JSON.stringify(opened.authorization)}`);
  step('the receptionist made an unknown record here; the doctor opened it as this facility\'s own (write)');

  const chart = patientId => (who, method, path, body, extra) =>
    call(ehr, who, method, `/ehr/patients/${patientId}${path}`, body, extra);
  const onTarget = chart(target.id);
  const onSource = chart(source.id);
  const labCall = (who, method, path, body, extra) => call(lab, who, method, `/lab${path}`, body, extra);
  const pharmacyCall = (who, method, path, body, extra) => call(pharmacy, who, method, `/pharmacy${path}`, body, extra);
  const minutesAgo = minutes => new Date(Date.now() - minutes * 60_000).toISOString();
  const now = () => new Date().toISOString();

  // The kept record's own visit and an older reading.
  const targetVisit = expectStatus(await onTarget(doctor, 'POST', '/encounters', { encounterType: 'ambulatory',
    status: 'in_progress', startedAt: minutesAgo(120), chiefComplaint: 'Synthetic review of blood pressure' },
  { key: freshKey('encounter') }), 201, 'the kept record\'s visit');
  const targetVital = expectStatus(await onTarget(doctor, 'POST', `/encounters/${targetVisit.id}/vitals`,
    { recordedAt: minutesAgo(110), systolicMmhg: 122, diastolicMmhg: 78, pulseBpm: 72 }, { key: freshKey('vital') }), 201,
  'the kept record\'s reading');

  // The source's first visit and its rows.
  const visit1 = expectStatus(await onSource(doctor, 'POST', '/encounters', { encounterType: 'ambulatory',
    status: 'in_progress', startedAt: minutesAgo(90), chiefComplaint: 'Synthetic collapse at the market' },
  { key: freshKey('encounter') }), 201, 'the source\'s first visit');
  const v1 = `/encounters/${visit1.id}`;
  const allergy = expectStatus(await onSource(doctor, 'POST', '/allergies', { substance: 'Penicillin',
    reaction: 'Rash and swelling of the lips', severity: 'severe' }, { key: freshKey('allergy') }), 201,
  'the source\'s penicillin allergy');
  const sourceVital = expectStatus(await onSource(doctor, 'POST', `${v1}/vitals`,
    { recordedAt: minutesAgo(60), systolicMmhg: 190, diastolicMmhg: 112, pulseBpm: 104 }, { key: freshKey('vital') }), 201,
  'the source\'s reading');
  const diagnosis = expectStatus(await onSource(doctor, 'POST', `${v1}/diagnoses`, { codeSystem: 'ICD-11', code: '5A11',
    display: 'Type 2 diabetes mellitus', clinicalStatus: 'active', verificationStatus: 'confirmed' },
  { key: freshKey('diagnosis') }), 201, 'the source\'s diagnosis');
  const medicine = { medicationCodeSystem: 'http://snomed.info/sct', medicationCode: '325072002',
    medicationDisplay: 'Synthetic metformin 500 mg tablet', doseQuantity: 1, doseUnit: 'tablet', routeCode: 'oral',
    frequency: 'twice daily', instructions: 'Synthetic instructions: take with food' };
  const prescription = expectStatus(await onSource(doctor, 'POST', `${v1}/prescriptions`, { ...medicine, status: 'active' },
    { key: freshKey('prescription') }), 201, 'the source\'s active prescription');
  assert.equal(prescription.pharmacyHandoff?.status, 'sent',
    `the source's prescription goes to the hospital's own pharmacy: ${JSON.stringify(prescription.pharmacyHandoff)}`);
  const labTest = { testCodeSystem: 'http://loinc.org', testCode: '4548-4', testDisplay: 'Synthetic HbA1c panel',
    priority: 'routine', specimenTypeCode: 'blood', clinicalInformation: 'Synthetic: thirst for two weeks' };
  const labRequest = expectStatus(await onSource(doctor, 'POST', `${v1}/lab-requests`, { ...labTest, status: 'active' },
    { key: freshKey('lab-request') }), 201, 'the source\'s lab request');
  assert.equal(labRequest.labHandoff?.state, 'accepted', `the hand-off: ${JSON.stringify(labRequest.labHandoff)}`);
  const noteDraft = expectStatus(await onSource(doctor, 'POST', `${v1}/clinical-notes`, { noteType: 'progress',
    title: 'Synthetic consultation note', content: 'Synthetic: found collapsed, glucose high, started metformin.' },
  { key: freshKey('note') }), 201, 'the source\'s note');
  const note = expectStatus(await onSource(doctor, 'PATCH', `${v1}/clinical-notes/${noteDraft.id}`,
    { expectedRowVersion: Number(noteDraft.rowVersion), status: 'signed', changeReason: 'Synthetic: signed after review' }),
  200, 'sign the source\'s note');
  assert.equal(note.status, 'signed');
  step('on the source\'s first visit the doctor recorded a penicillin allergy, a reading, a diagnosis, an active '
    + 'prescription (sent to the own pharmacy by itself), a lab request (taken in by the own Lab) and a signed note');

  // ── The hospital's own Lab, without a grant: the result, flagged high, verified and released ──
  const labList = expectStatus(await labCall(scientist, 'GET', '/work-items'), 200, 'the lab scientist\'s list');
  const labItem = labList.items.find(item => item.sourceEhrOrderId === labRequest.id);
  assert(labItem, `the own Lab's item: ${JSON.stringify(labList.items.map(item => item.sourceEhrOrderId))}`);
  const accession = expectStatus(await labCall(scientist, 'POST', `/work-items/${labItem.id}/accession`,
    { requirements: [{ specimenType: 'blood' }], reason: 'Synthetic own-work accession' }, { key: freshKey('accession') }),
  201, 'accession');
  let specimen = accession.specimens[0];
  specimen = expectStatus(await labCall(scientist, 'POST', `/accessions/${accession.id}/specimens/${specimen.id}/collect`,
    { expectedVersion: specimen.version, collectedAt: now() }, { key: freshKey('collect') }), 201, 'collect');
  specimen = expectStatus(await labCall(scientist, 'POST', `/accessions/${accession.id}/specimens/${specimen.id}/receive`,
    { expectedVersion: specimen.version, receivedAt: now() }, { key: freshKey('receive') }), 201, 'receive');
  let execution = expectStatus(await labCall(scientist, 'POST', `/specimens/${specimen.id}/executions`,
    { expectedSpecimenVersion: specimen.version, startedAt: now(), reason: 'Synthetic own-work run' },
  { key: freshKey('execution') }), 201, 'start the test');
  execution = expectStatus(await labCall(scientist, 'POST', `/executions/${execution.id}/complete`,
    { expectedVersion: execution.version, completedAt: now() }, { key: freshKey('complete') }), 201, 'complete the test');
  const result = expectStatus(await labCall(scientist, 'POST', `/executions/${execution.id}/results`,
    { expectedExecutionVersion: execution.version, resultType: 'numeric', numericValue: 9.4, unit: '%',
      referenceRange: '4.0-5.6', abnormalFlag: 'high' }, { key: freshKey('result') }), 201, 'enter the result');
  expectStatus(await labCall(secondScientist, 'POST', `/results/${result.id}/verify`, { expectedResultVersion: 1,
    occurredAt: now(), reason: 'Verified by a second laboratory member' }, { key: freshKey('verify') }), 201, 'verify');
  expectStatus(await labCall(secondScientist, 'POST', `/results/${result.id}/release`, { expectedResultVersion: 1,
    occurredAt: now(), reason: 'Released to the ordering clinician' }, { key: freshKey('release') }), 201, 'release');
  step('the own Lab, without a grant, took the sample, entered a result flagged high, verified and released it');

  // ── The merge request, and approve refused while the source is in care (Q4, F16) ──
  const search = expectStatus(await call(identity, receptionist, 'POST', '/identity/patient-search',
    { healthId: target.hid }), 200, 'the receptionist searches for the kept record (direct care)');
  assert.equal(search.patients?.length, 1, `the search: ${JSON.stringify(search)}`);
  const asked = expectStatus(await call(identity, receptionist, 'POST', '/identity/patient-merges',
    { sourcePatientId: source.id, targetMatchRef: search.patients[0].matchRef,
      reason: 'Identified by her sister; her own record found by Health ID.', purpose: 'healthcare-operations' },
    { ...operations, key: freshKey('merge') }), 201, 'the receptionist asks to merge');
  assert.deepEqual([asked.status, asked.version, 'targetPatientId' in asked], ['requested', 1, false],
    `the request: ${JSON.stringify(asked)}`);
  const approve = () => call(identity, doctor, 'POST', `/identity/patient-merges/${asked.mergeId}/approve`,
    { expectedVersion: 1, purpose: 'healthcare-operations' }, { ...operations, key: freshKey('approve') });
  const inCare = expectProblem(await approve(), 409, 'MERGE_SOURCE_IN_CARE', 'approve while the source is in care');
  assert.deepEqual(inCare.open, ['lab_work', 'pharmacy_work'], `what is open: ${JSON.stringify(inCare)}`);
  evidence.inCare = { refused: 'MERGE_SOURCE_IN_CARE', open: inCare.open };
  step('the receptionist asked to merge (direct-care search); approve was refused MERGE_SOURCE_IN_CARE naming lab_work '
    + 'and pharmacy_work');

  // The pharmacist dispenses (own work); the doctor completes the request and finishes the visit.
  const rxList = expectStatus(await pharmacyCall(pharmacist, 'GET', '/work-items'), 200, 'the pharmacist\'s list');
  const rxItem = rxList.items.find(item => item.sourceEhrPrescriptionId === prescription.id);
  assert(rxItem, `the own pharmacy's item: ${JSON.stringify(rxList.items.map(item => item.sourceEhrPrescriptionId))}`);
  const dispensing = expectStatus(await pharmacyCall(pharmacist, 'POST', `/work-items/${rxItem.id}/dispensings`,
    { expectedWorkItemVersion: Number(rxItem.version), quantityDispensed: 60, quantityUnit: 'tablet',
      reason: 'Synthetic own-work dispensing' }, { key: freshKey('dispense') }), 201, 'dispense');
  const completedRequest = expectStatus(await onSource(doctor, 'PATCH', `${v1}/lab-requests/${labRequest.id}`,
    { expectedRowVersion: Number(labRequest.rowVersion), status: 'completed', changeReason: 'Synthetic: result reviewed' }),
  200, 'complete the lab request');
  assert.equal(completedRequest.status, 'completed');
  // The result of a completed request has its request's and its visit's id, and no mark of an error.
  const resultRequest = (item) => [item?.labRequestId, item?.encounterId, 'requestInError' in (item ?? {})];
  const reviewed = expectStatus(await onSource(doctor, 'GET', '/chart-summary'), 200, 'the source\'s chart after the review');
  assert.deepEqual(reviewed.sections.recentResults?.items.map(resultRequest), [[labRequest.id, visit1.id, false]],
    `the completed request's result: ${JSON.stringify(reviewed.sections.recentResults)}`);
  const finished = expectStatus(await onSource(doctor, 'PATCH', v1, { expectedRowVersion: Number(visit1.rowVersion),
    status: 'completed', endedAt: now() }), 200, 'finish the source\'s first visit');
  assert.equal(finished.status, 'completed');

  // The source's second visit, still open, and a request no Lab has taken in (Lab unreachable when it was saved).
  const visit2 = expectStatus(await onSource(doctor, 'POST', '/encounters', { encounterType: 'ambulatory',
    status: 'in_progress', startedAt: minutesAgo(20), chiefComplaint: 'Synthetic follow-up' },
  { key: freshKey('encounter') }), 201, 'the source\'s second visit');
  const v2 = `/encounters/${visit2.id}`;
  labUnreachable = true;
  const unconfirmed = await onSource(doctor, 'POST', `${v2}/lab-requests`, { ...labTest, testCode: '2345-7',
    testDisplay: 'Synthetic fasting glucose', status: 'active' }, { key: freshKey('lab-request') });
  labUnreachable = false;
  expectProblem(unconfirmed, 502, 'LAB_HANDOFF_UNCONFIRMED', 'a request saved while Lab is unreachable');
  const v2Requests = expectStatus(await onSource(doctor, 'GET', `${v2}/lab-requests`), 200, 'the second visit\'s requests');
  assert.equal(v2Requests.items.length, 1, `the second visit's requests: ${JSON.stringify(v2Requests)}`);
  const openRequest = v2Requests.items[0];
  assert.equal(openRequest.status, 'active');
  assert.equal((await one(`select count(*)::int as n from lab.work_items where source_ehr_order_id = $1`,
    [openRequest.id])).n, 0, 'no Lab took the second request in');
  step('the pharmacist dispensed; the doctor completed the request and finished the visit, then opened a second visit '
    + 'and asked for a test while Lab was unreachable (saved, active, taken in by no Lab)');

  // Before approve the kept record's chart holds none of the source's rows.
  const summaryOf = async (who, patientId, label) => expectStatus(await call(ehr, who, 'GET',
    `/ehr/patients/${patientId}/chart-summary`), 200, label);
  const before = await summaryOf(doctor, target.id, 'the kept record\'s chart before approve');
  assert.deepEqual([before.mergedRecords, before.sections.recentVisits.items.map(item => item.id),
    before.sections.recentResults?.items.length], [{ included: false, count: 0 }, [targetVisit.id], 0],
  `the kept record's chart before approve: ${JSON.stringify(before)}`);
  const amoxicillin = { medicationDisplay: 'Synthetic amoxicillin 500 mg capsule' };
  assert.deepEqual(expectStatus(await onTarget(doctor, 'POST', '/allergy-check', amoxicillin), 200,
    'the allergy check before approve').matches, [], 'before approve amoxicillin meets no allergy on the kept record');
  // The patient's own allergies, wherever a clinician reads them: the kept record's old Health ID text, whole, and the
  // check's warning for the medicine in it; never the source's.
  const ownAllergies = async (label, expected) => {
    const list = expectStatus(await onTarget(doctor, 'GET', '/allergies'), 200, `the allergy list ${label}`);
    const summary = await summaryOf(doctor, target.id, `the chart ${label}`);
    const check = expectStatus(await onTarget(doctor, 'POST', '/allergy-check',
      { medicationDisplay: 'Synthetic co-trimoxazole 480 mg tablet' }), 200, `the allergy check ${label}`);
    assert.deepEqual([list.patientReported.allergies, summary.sections.allergies.patientReported.allergies,
      check.matches.filter(match => match.source === 'patient_reported').map(match => match.substance)],
    [expected, expected, expected?.includes('Septrin') ? ['Septrin'] : []], `the patient's own allergies ${label}`);
    assert.deepEqual([list.patientReported.fromOldHealthId, summary.sections.allergies.patientReported.fromOldHealthId], [true, true],
      `they are said to come from the old Health ID ${label}`);
    assert(!JSON.stringify([list, summary.sections.allergies, check]).includes(oldDetails.source),
      `the source's old details are never the kept record's ${label}`);
  };
  await ownAllergies('before approve', oldDetails.target);

  // ── Approve ──
  const activeGrantsOn = async patientId => (await one(`select count(*)::int as n from identity.consent_grants
    where patient_id = $1 and revoked_at is null and expires_at > now()`, [patientId])).n;
  const grantsBefore = await activeGrantsOn(source.id);
  assert(grantsBefore >= 1, 'the doctor\'s own-facility grant on the source');
  const approved = expectStatus(await approve(), 200, 'approve (the doctor, a second person)');
  assert.deepEqual([approved.status, approved.version, approved.grantsClosed, approved.requestsClosed,
    'targetPatientId' in approved, approved.replayed], ['merged', 2, grantsBefore, 0, false, false],
  `approve's answer: ${JSON.stringify(approved)}`);
  assert.deepEqual(await one(`select status from identity.patients where id = $1`, [source.id]), { status: 'merged' });
  assert.equal(await activeGrantsOn(source.id), 0, 'every grant on the source ended');
  // 0175's rows: one approve row per record, one close row per grant ended (cause record-merged); the kept record's
  // own access log shows records_merged_in (Q3: the portal shows no linked row, only this entry).
  const approveRows = await all(`select patient_id::text as patient, details->>'record' as record from audit.events
    where action = 'identity.patient-merge.approve' and outcome = 'success' and resource_id = $1 order by sequence_id`,
  [asked.mergeId]);
  assert.deepEqual(approveRows, [{ patient: source.id, record: 'source' }, { patient: target.id, record: 'target' }],
    `approve's audit rows: ${JSON.stringify(approveRows)}`);
  assert.equal((await one(`select count(*)::int as n from audit.events where action = 'identity.consent-grant.close'
    and patient_id = $1 and details->>'cause' = 'record-merged'`, [source.id])).n, approved.grantsClosed,
  'one close row per grant approve ended');
  const accessLog = async () => expectStatus(await http(identity, 'GET', '/identity/me/access-log',
    { cookie: patientSession.cookie }), 200, 'the kept record\'s access log').events.map(event => event.action);
  assert((await accessLog()).includes('records_merged_in'), 'the kept record\'s access log shows records_merged_in');
  evidence.approve = { status: 'merged', grantsClosed: approved.grantsClosed, requestsClosed: approved.requestsClosed,
    sourceStatus: 'merged', activeGrantsOnSource: 0, auditRows: ['source', 'target', 'consent-grant.close x grantsClosed'],
    accessLog: 'records_merged_in' };
  step(`approve linked the source (grantsClosed ${approved.grantsClosed}, requestsClosed 0, the source merged, no grant `
    + 'left on it)');

  // ── The kept record's chart reads the source's rows (MR cases) ──
  const linked = await summaryOf(doctor, target.id, 'the kept record\'s chart while linked');
  assert.deepEqual(linked.mergedRecords, { included: true, count: 1 }, 'MR-CHART-1');
  const section = name => linked.sections[name];
  const fromSource = (items, id) => items.find(item => item.id === id);
  // MR-VIS-1: both source visits, marked; the kept record's own visit, not marked.
  assert.deepEqual([fromSource(section('recentVisits').items, visit1.id)?.fromMergedRecord,
    fromSource(section('recentVisits').items, visit2.id)?.fromMergedRecord,
    fromSource(section('recentVisits').items, targetVisit.id)?.fromMergedRecord], [true, true, false],
  `MR-VIS-1 recentVisits: ${JSON.stringify(section('recentVisits'))}`);
  assert.equal(fromSource(section('problems').items, diagnosis.id)?.fromMergedRecord, true,
    `MR-DX-1 problems: ${JSON.stringify(section('problems'))}`);
  const medication = fromSource(section('medications').items, prescription.id);
  assert.deepEqual([medication?.fromMergedRecord, medication?.ownProgress?.status], [true, 'dispensed'],
    `MR-MED-1 and MR-MED-4 medications: ${JSON.stringify(section('medications'))}`);
  // It was written without a length, so nobody can say whether its time has passed.
  assert.deepEqual([medication.durationValue, medication.durationUnit, medication.refillsAllowed,
    medication.prescribedTimePassed, medication.countedFrom, 'updatedAt' in medication], [null, null, 0, null, null, false],
  `the medicine's length: ${JSON.stringify(medication)}`);
  const chartAllergy = section('allergies').recorded.find(item => item.id === allergy.id);
  assert.deepEqual([chartAllergy?.fromMergedRecord, chartAllergy?.recordedHere], [true, true],
    `MR-ALG allergies: ${JSON.stringify(section('allergies'))}`);
  const bloodPressure = section('latestVitals').measures.bloodPressure;
  assert.deepEqual([bloodPressure?.vitalId, bloodPressure?.fromMergedRecord, bloodPressure?.value],
    [sourceVital.id, true, { systolicMmhg: 190, diastolicMmhg: 112 }],
    `MR-RES-5 latestVitals: ${JSON.stringify(section('latestVitals'))}`);
  // The request no Lab took in says so in the summary: no work here and no route elsewhere. The route is read under the
  // source, the request's own patient, whose id the row does not carry.
  const summaryRow = fromSource(section('openLabRequests').items, openRequest.id);
  assert.deepEqual([summaryRow?.fromMergedRecord, summaryRow?.status, summaryRow?.ownProgress?.status,
    summaryRow?.orderRoute, Object.hasOwn(summaryRow ?? {}, 'requestPatientId')],
  [true, 'active', 'not_received', null, false],
  `MR-RES-3 openLabRequests: ${JSON.stringify(section('openLabRequests'))}`);
  const linkedResults = section('recentResults')?.items ?? [];
  const sourceResult = linkedResults.find(item => item.fromMergedRecord === true);
  assert.deepEqual([linkedResults.length, sourceResult?.fields?.numericValue, sourceResult?.fields?.recordedFlag],
    [1, '9.4', 'high'],
    `MR-RES-1 recentResults: ${JSON.stringify(section('recentResults'))} leftOut ${JSON.stringify(linked.leftOut)}`);
  // The result says which request and visit it answers: the source's own, which the lists above show.
  assert.deepEqual([...resultRequest(sourceResult), 'sourceEhrOrderId' in sourceResult],
    [labRequest.id, visit1.id, false, false], `the result's request: ${JSON.stringify(sourceResult)}`);
  // Older history: nobody here has records of the old system, and the counts say so to a reader who may see them.
  assert.deepEqual(section('importedRecords'), { count: 0, more: false, newestAt: null, paperVisits: [] },
    `importedRecords: ${JSON.stringify(section('importedRecords'))} leftOut ${JSON.stringify(linked.leftOut)}`);
  evidence.chart = { mergedRecords: linked.mergedRecords, fromMergedRecord: ['recentVisits', 'problems', 'medications',
    'allergies', 'latestVitals', 'openLabRequests', 'recentResults'], medicationOwnProgress: 'dispensed' };
  step('MR-CHART-1: the chart summary answers mergedRecords {included, 1} and each source row with fromMergedRecord '
    + '(visits, problems, medicines with the pharmacy\'s dispensed progress, allergies, the newer reading, the open '
    + 'request, the released result); the kept record\'s own rows are not marked');

  // MR-ALG-2: the source's penicillin meets amoxicillin on the kept record.
  const check = expectStatus(await onTarget(doctor, 'POST', '/allergy-check', amoxicillin), 200, 'the allergy check');
  assert.deepEqual(check.matches.map(match => [match.allergyId, match.matchKind, match.className, match.recordedHere]),
    [[allergy.id, 'same_class', 'penicillins', true]],
    `MR-ALG-2 allergy check: ${JSON.stringify(check)}`);
  expectProblem(await onTarget(doctor, 'POST', `/encounters/${targetVisit.id}/prescriptions`,
    { ...amoxicillin, doseQuantity: 1, doseUnit: 'capsule', routeCode: 'oral', frequency: 'three times daily',
      instructions: 'Synthetic instructions', status: 'active' }, { key: freshKey('prescription') }), 409,
  'ALLERGY_ACKNOWLEDGEMENT_REQUIRED', 'MR-ALG-2 amoxicillin on the kept record');
  // MR-MED-2: the duplicate check finds the source's medicine by its code.
  const duplicates = expectStatus(await onTarget(doctor, 'POST', '/duplicate-medicine-check', {
    medicationDisplay: medicine.medicationDisplay, medicationCodeSystem: medicine.medicationCodeSystem,
    medicationCode: medicine.medicationCode }), 200, 'the duplicate check');
  assert.deepEqual([duplicates.checked, duplicates.matches.map(match => [match.prescriptionId, match.matchedBy])],
    [true, [[prescription.id, 'code']]], `MR-MED-2 duplicate check: ${JSON.stringify(duplicates)}`);
  // MR-ALG-1: the allergy list.
  const allergyList = expectStatus(await onTarget(doctor, 'GET', '/allergies'), 200, 'the allergy list');
  const listedAllergy = allergyList.recorded.find(item => item.id === allergy.id);
  assert.deepEqual([listedAllergy?.patientId, listedAllergy?.recordedHere], [source.id, true],
    `MR-ALG-1 allergy list: ${JSON.stringify(allergyList)}`);
  await ownAllergies('while linked', oldDetails.target);
  // MR-RES-5: latest vitals, the source's newer reading with its warning (VIT-1).
  const latest = expectStatus(await onTarget(doctor, 'GET', '/vitals/latest'), 200, 'latest vitals');
  assert.deepEqual([latest.measures.bloodPressure?.vitalId, latest.measures.bloodPressure?.fromMergedRecord],
    [sourceVital.id, true], `MR-RES-5 latest vitals: ${JSON.stringify(latest)}`);
  assert.deepEqual([latest.measures.bloodPressure?.warning?.code, latest.measures.bloodPressure?.warning?.measure],
    ['VITAL_OUTSIDE_USUAL_RANGE', 'systolicMmhg'], `VIT-1 warns on the source's 190/112: ${JSON.stringify(latest)}`);
  // MR-VIS-1, MR-MED-3, MR-DX-2: the visit list and the reads under a source visit, through the kept record's chart.
  const visits = expectStatus(await onTarget(doctor, 'GET', '/encounters'), 200, 'the visit list');
  assert.deepEqual([visit1.id, visit2.id, targetVisit.id].map(id => visits.items.some(item => item.id === id)),
    [true, true, true], `MR-VIS-1 visit list: ${JSON.stringify(visits.items.map(item => item.id))}`);
  const has = async (path, id, label) => {
    const page = expectStatus(await onTarget(doctor, 'GET', path), 200, label);
    assert(page.items.some(item => item.id === id), `${label}: ${JSON.stringify(page)}`);
  };
  expectStatus(await onTarget(doctor, 'GET', v1), 200, 'MR-VIS-1 a source visit');
  await has(`${v1}/prescriptions`, prescription.id, 'MR-MED-3 prescriptions under a source visit');
  expectStatus(await onTarget(doctor, 'GET', `${v1}/prescriptions/${prescription.id}`), 200, 'MR-MED-3 a source prescription');
  await has(`${v1}/diagnoses`, diagnosis.id, 'MR-DX-2 diagnoses under a source visit');
  expectStatus(await onTarget(doctor, 'GET', `${v1}/diagnoses/${diagnosis.id}`), 200, 'MR-DX-2 a source diagnosis');
  await has(`${v1}/vitals`, sourceVital.id, 'MR-RES-5 readings under a source visit');
  expectStatus(await onTarget(doctor, 'GET', `${v1}/vitals/${sourceVital.id}`), 200, 'a source reading');
  await has(`${v1}/clinical-notes`, note.id, 'notes under a source visit');
  expectStatus(await onTarget(doctor, 'GET', `${v1}/clinical-notes/${note.id}`), 200, 'a source note');
  await has(`${v1}/lab-requests`, labRequest.id, 'lab requests under a source visit');
  expectStatus(await onTarget(doctor, 'GET', `${v2}/lab-requests/${openRequest.id}`), 200, 'the open source request');
  // F14: every linked read keeps its own action under the kept record and names the source (viaMerge,
  // sourcePatientIds), Lab's and Pharmacy's reads included; none is written under the source.
  const linkedReadRows = await all(`select action, patient_id::text as patient, details->'sourcePatientIds' as sources
    from audit.events where details->>'viaMerge' = 'true' and details ? 'sourcePatientIds' order by sequence_id`);
  const linkedActions = [...new Set(linkedReadRows.map(row => row.action))].sort();
  for (const action of ['ehr.allergy.check', 'ehr.allergy.list', 'ehr.chart-summary.read', 'ehr.diagnosis.list',
    'ehr.diagnosis.read', 'ehr.encounter.list', 'ehr.encounter.read', 'ehr.lab-request.list', 'ehr.lab-request.read',
    'ehr.note.list', 'ehr.note.read', 'ehr.prescription.duplicate-check', 'ehr.prescription.list',
    'ehr.prescription.read', 'ehr.vital.latest', 'ehr.vital.list', 'ehr.vital.read', 'lab.work-item.progress.read',
    'pharmacy.work-item.progress.read']) {
    assert(linkedActions.includes(action), `no linked ${action} row: ${JSON.stringify(linkedActions)}`);
  }
  assert(linkedReadRows.some(row => row.action.startsWith('lab.') && row.action.includes('released-results')),
    `Lab's released results read names the source: ${JSON.stringify(linkedActions)}`);
  assert(linkedReadRows.every(row => row.patient === target.id && JSON.stringify(row.sources) === JSON.stringify([source.id])),
    `linked reads are under the kept record and name the source: ${JSON.stringify(linkedReadRows)}`);
  evidence.linkedReadAudit = linkedActions;
  step('MR-ALG-1, MR-ALG-2, MR-MED-2, MR-MED-3, MR-DX-2, MR-RES-5, MR-VIS-1: the allergy check and amoxicillin (409) meet '
    + 'the source\'s penicillin, the duplicate check finds its medicine by code, the allergy list, latest vitals (with '
    + 'its warning), the visit list and every read under a source visit answer the source\'s rows');

  // R2-8: the staff chat's evidence read through the live link, with no model call. Only the chat's answer asks the
  // model (and AI_ENABLED is off here); GET .../chat/sources/:kind/:id runs the chat's whole evidence snapshot (the
  // staff evidence query through the chart's record ids, the profile, Lab's released results) and answers the one
  // source asked for. A source's row answers fromMergedRecord, the kept record's own profile does not, and each read
  // writes ehr.staff.chat.evidence.read (and Lab its lab.staff.chat.released-results.read) under the kept record with
  // viaMerge and the source's id. The coverage line (MERGED_DOCUMENTS_NOT_READ) is answered only with the chat's
  // answer, so this read does not reach it.
  const chatMark = (await one('select coalesce(max(sequence_id), 0)::bigint as n from audit.events')).n;
  const chatSource = async (kind, id) => expectStatus(await onTarget(doctor, 'GET', `/chat/sources/${kind}/${id}`), 200,
    `the staff chat's ${kind} source on the kept record`);
  const chatPrescription = await chatSource('prescription', prescription.id);
  const chatNote = await chatSource('note', note.id);
  const chatResult = await chatSource('lab_result', result.id);
  const chatProfile = await chatSource('profile', target.id);
  // One list for both records: each entry says that it is the source's, the list itself is the kept record's.
  const chatAllergies = await chatSource('allergy', target.id);
  assert.deepEqual([chatAllergies.id, 'fromMergedRecord' in chatAllergies, chatAllergies.fields?.total,
    chatAllergies.fields?.allergies?.map(entry => [entry.substance, entry.severity, typeof entry.mergedRecord])],
  [target.id, false, 1, [['Penicillin', 'severe', 'string']]], `the staff chat's allergies: ${JSON.stringify(chatAllergies)}`);
  assert.deepEqual([chatPrescription.kind, chatPrescription.id, chatPrescription.fromMergedRecord,
    chatPrescription.fields?.medication, chatNote.id, chatNote.fromMergedRecord, chatResult.id, chatResult.fromMergedRecord,
    chatResult.fields?.numericValue, chatProfile.id, 'fromMergedRecord' in chatProfile],
  ['prescription', prescription.id, true, medicine.medicationDisplay, note.id, true, result.id, true, '9.4', target.id,
    false], `the staff chat's sources: ${JSON.stringify([chatPrescription, chatNote, chatResult, chatProfile])}`);
  expectProblem(await onSource(doctor, 'GET', `/chat/sources/prescription/${prescription.id}`), 403, 'CHAT_ACCESS_DENIED',
    'the staff chat on the source itself while linked');
  const chatAudit = await all(`select action, patient_id::text as patient, details from audit.events
    where sequence_id > $1 and outcome = 'success'
      and action in ('ehr.staff.chat.evidence.read', 'lab.staff.chat.released-results.read') order by sequence_id`,
  [chatMark]);
  const chatAuditOf = action => chatAudit.filter(row => row.action === action);
  // Five reads, so five rows of each action. The kept record holds no chat evidence of its own yet (its visit is
  // open), so seven of the nine local rows are the source's (its note, first visit, diagnosis, medicine, reading and two
  // requests); the other two are both records' old Health ID details.
  assert.deepEqual([chatAuditOf('ehr.staff.chat.evidence.read').length,
    chatAuditOf('lab.staff.chat.released-results.read').length], [5, 5],
  `the staff chat's audit rows: ${JSON.stringify(chatAudit)}`);
  assert(chatAudit.every(row => row.patient === target.id && row.details?.viaMerge === true
    && JSON.stringify(row.details?.sourcePatientIds) === JSON.stringify([source.id])),
  `the staff chat's reads are under the kept record and name the source: ${JSON.stringify(chatAudit)}`);
  assert(chatAuditOf('ehr.staff.chat.evidence.read').every(row => row.details.recordCount === 9
    && row.details.recordedAllergyCount === 1 && row.details.complete === true), `the staff chat's evidence rows: ${JSON.stringify(chatAudit)}`);
  evidence.staffChat = { read: 'GET /ehr/patients/:target/chat/sources/:kind/:id (no model call)',
    fromMergedRecord: ['prescription', 'note', 'lab_result'], keptRecordProfile: 'not marked', allergies: 'one list',
    sourceChat: '403 CHAT_ACCESS_DENIED', audit: { 'ehr.staff.chat.evidence.read': 'viaMerge, sourcePatientIds [source]',
      'lab.staff.chat.released-results.read': 'viaMerge, sourcePatientIds [source]' },
    coverage: 'not answered by the sources read (MERGED_DOCUMENTS_NOT_READ comes only with the chat\'s answer)' };
  step('R2-8: the staff chat\'s sources read on the kept record (no model call) answers the source\'s medicine, note and '
    + 'released result with fromMergedRecord and the kept record\'s own profile unmarked; each read\'s '
    + 'ehr.staff.chat.evidence.read and lab.staff.chat.released-results.read rows are under the kept record with viaMerge '
    + 'and the source\'s id; the chat on the source itself answers 403');

  // MR-ALG-3 and F10: in emergency mode (the doctor's break-glass on the kept record) the chart summary and the
  // emergency read answer the source's allergy and its completed visit and signed note, marked, never its id.
  const emergency = { purpose: 'emergency' };
  expectStatus(await call(identity, doctor, 'POST', '/identity/break-glass', { hid: target.hid,
    reason: 'Synthetic: collapsed in clinic, cannot give a history', durationMinutes: 30 }, emergency), 201,
  'break-glass on the kept record');
  const emergencySummary = expectStatus(await call(ehr, doctor, 'GET', `/ehr/patients/${target.id}/chart-summary`,
    undefined, emergency), 200, 'the chart summary in emergency mode');
  assert.deepEqual([emergencySummary.purposeOfUse, emergencySummary.mergedRecords,
    emergencySummary.sections.allergies.recorded.find(item => item.id === allergy.id)?.fromMergedRecord,
    fromSource(emergencySummary.sections.recentVisits.items, visit1.id)?.fromMergedRecord],
  ['emergency', { included: true, count: 1 }, true, true],
  `MR-ALG-3 emergency chart summary: ${JSON.stringify(emergencySummary)}`);
  const emergencyRead = expectStatus(await call(ehr, doctor, 'GET', `/ehr/patients/${target.id}/emergency-records`,
    undefined, emergency), 200, 'the emergency read');
  assert.deepEqual([fromSource(emergencyRead.encounters, visit1.id)?.fromMergedRecord,
    fromSource(emergencyRead.notes, note.id)?.fromMergedRecord,
    emergencyRead.allergies.recorded.find(item => item.id === allergy.id)?.fromMergedRecord,
    JSON.stringify(emergencyRead).includes(source.id)], [true, true, true, false],
  `F10 emergency read: ${JSON.stringify(emergencyRead)}`);
  assert.deepEqual([emergencySummary.sections.allergies.patientReported.allergies, emergencyRead.allergies.patientReported.allergies,
    JSON.stringify([emergencySummary, emergencyRead]).includes(oldDetails.source)], [oldDetails.target, oldDetails.target, false],
  'the emergency reads answer the kept record\'s own old allergies, word for word, and never the source\'s');
  const emergencyAudit = await one(`select patient_id::text as patient, details from audit.events
    where action = 'ehr.emergency.records.read' and outcome = 'success' order by sequence_id desc limit 1`);
  assert.deepEqual([emergencyAudit?.patient, emergencyAudit?.details?.viaMerge, emergencyAudit?.details?.sourcePatientIds],
    [target.id, true, [source.id]], `F14 the emergency read's audit row: ${JSON.stringify(emergencyAudit)}`);
  evidence.emergency = { chartSummary: 'mergedRecords and the source allergy and visit, marked',
    emergencyRead: 'the source visit, signed note and allergy, marked; no source id' };
  step('MR-ALG-3 and F10: under break-glass on the kept record, the chart summary in emergency mode and the emergency '
    + 'read answer the source\'s allergy, completed visit and signed note, marked, never its id');

  // ── The source itself is refused ──
  expectProblem(await onSource(doctor, 'GET', '/chart-summary'), 403, 'CONSENT_REQUIRED', 'the source\'s chart while linked');
  expectProblem(await onSource(doctor, 'POST', '/allergies', { substance: 'Latex', severity: 'mild' },
    { key: freshKey('allergy') }), 403, 'CONSENT_REQUIRED', 'a write naming the source');
  expectProblem(await call(identity, doctor, 'POST', '/identity/own-facility-access', { patientId: source.id }), 404,
    'PATIENT_NOT_FOUND', 'the source opened again as this facility\'s own while linked');
  expectProblem(await call(lab, doctor, 'GET', `/lab/ehr-orders/${labRequest.id}/released-results`), 403,
    'LAB_EXECUTION_ACCESS_DENIED', 'F12, Lab\'s released results of a source order');
  evidence.sourceRefused = { chart: '403 CONSENT_REQUIRED', write: '403 CONSENT_REQUIRED',
    ownFacilityOpening: '404 PATIENT_NOT_FOUND', labReleasedResults: '403 LAB_EXECUTION_ACCESS_DENIED' };
  step('the source itself is refused: its chart and a write naming it (403 CONSENT_REQUIRED), its own-facility opening, '
    + 'and Lab\'s released results of its order (403, F12)');

  // ── Q10 A: nothing new on the merged record, as the services behave ──
  // ehr-api refuses every route naming the source that would send new work to the own Lab or pharmacy (403
  // CONSENT_REQUIRED: Identity refuses a merged record), and lab-api's intake of the source's open request (no Lab took
  // it in), called as ehr-api calls it (its internal-caller identity and the doctor's session), is refused too (403
  // LAB_WORK_ITEM_ACCESS_DENIED: Identity again). Nothing is written on the source.
  const madeOnSource = () => one(`select (select count(*)::int from lab.work_items where patient_id = $1) as "labItems",
      (select count(*)::int from pharmacy.work_items where patient_id = $1) as "pharmacyItems",
      (select count(*)::int from pharmacy.own_prescription_sends where patient_id = $1) as "pharmacySends",
      (select count(*)::int from ehr.lab_requests where patient_id = $1) as "labRequests",
      (select count(*)::int from ehr.prescriptions where patient_id = $1) as prescriptions`, [source.id]);
  const madeBefore = await madeOnSource();
  expectProblem(await onSource(doctor, 'POST', `${v2}/lab-requests`, { ...labTest, testCode: '2093-3',
    testDisplay: 'Synthetic cholesterol panel', status: 'active' }, { key: freshKey('lab-request') }), 403,
  'CONSENT_REQUIRED', 'Q10 A: a new lab request naming the source');
  expectProblem(await onSource(doctor, 'POST', `${v2}/lab-requests/${openRequest.id}/lab-work-item`,
    { expectedRowVersion: Number(openRequest.rowVersion) }, { key: freshKey('send-to-lab') }), 403, 'CONSENT_REQUIRED',
  'Q10 A: the source\'s open request sent to the own Lab');
  expectProblem(await onSource(doctor, 'POST', `${v2}/prescriptions`, { ...medicine, medicationCode: '386864001',
    medicationDisplay: 'Synthetic amlodipine 5 mg tablet', status: 'active' }, { key: freshKey('prescription') }), 403,
  'CONSENT_REQUIRED', 'Q10 A: a new prescription naming the source');
  const prescriptionVersion = Number((await one('select row_version from ehr.prescriptions where id = $1',
    [prescription.id])).row_version);
  expectProblem(await onSource(doctor, 'POST', `${v1}/prescriptions/${prescription.id}/own-pharmacy-send`,
    { expectedRowVersion: prescriptionVersion }), 403, 'CONSENT_REQUIRED',
  'Q10 A: the source\'s prescription sent to the own pharmacy');
  const openRow = await one(`select row_version::int as version, created_by::text as "createdBy",
      to_char(created_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"') as "createdAt"
    from ehr.lab_requests where id = $1`, [openRequest.id]);
  expectProblem(await http(lab, 'POST', '/lab/work-items/accept-ehr-order', { cookie: doctor.cookie,
    origin: doctor.origin, csrf: doctor.csrf, facility: doctor.facilityId, purpose: 'direct-care',
    key: `ehr-order:${openRequest.id}:${openRow.version}`,
    headers: { 'x-hid-internal-caller': 'ehr-api', 'x-hid-service-token': tokens.lab },
    body: { sourceEhrOrderId: openRequest.id, sourceEhrOrderVersion: openRow.version, sourceEncounterId: visit2.id,
      patientId: source.id, orderingFacilityId: doctor.facilityId, testCodeSystem: labTest.testCodeSystem,
      testCode: '2345-7', testName: 'Synthetic fasting glucose', priority: labTest.priority,
      clinicalIndication: labTest.clinicalInformation, requestedBy: openRow.createdBy, requestedAt: openRow.createdAt } }),
  403, 'LAB_WORK_ITEM_ACCESS_DENIED', 'Q10 A: lab-api\'s intake of the source\'s open request, as ehr-api calls it');
  assert.deepEqual(await madeOnSource(), madeBefore, `Q10 A: nothing new on the source: ${JSON.stringify(madeBefore)}`);
  evidence.q10New = { newLabRequest: '403 CONSENT_REQUIRED', openRequestSentToLab: '403 CONSENT_REQUIRED',
    newPrescription: '403 CONSENT_REQUIRED', prescriptionSentToPharmacy: '403 CONSENT_REQUIRED',
    labIntake: '403 LAB_WORK_ITEM_ACCESS_DENIED', madeOnSource: madeBefore };
  step('Q10 A: nothing new on the merged record: a new lab request or prescription naming it, its open request sent to '
    + 'the own Lab and its prescription sent to the own pharmacy (403 CONSENT_REQUIRED), and lab-api\'s intake of its open '
    + 'request as ehr-api calls it (403 LAB_WORK_ITEM_ACCESS_DENIED); no item, send, request or prescription made');

  // ── Q10 A: the facility's own lab and pharmacy keep working on their existing items for the merged record ──
  // The owner's decision (#258 7328240646): "after approve, the facility's own lab and pharmacy keep working on their
  // existing items for the merged record; no new items on it." 0175 L9: 0133's own-work tests accept a live merge
  // source, so lab-api's and pharmacy-api's own-work basis holds on the source's items (before L9 each lookup below
  // answered 404: the basis ended with the merge). The lab scientist, without a grant, still lists the item, corrects the
  // released result (a new version), and the second scientist checks and releases the correction; the pharmacist reverses
  // the dispensing. The kept record's chart then reads the corrected result through the link. A new item on the source is
  // refused (the database suite's 5s7: the work items' insert policy is the consent gate's, which a merged record's
  // writes do not pass, and Identity refuses a merged record first).
  const ownLabList = expectStatus(await labCall(scientist, 'GET', '/work-items'), 200,
    'the lab scientist\'s list after approve');
  assert(ownLabList.items.some(item => item.id === labItem.id),
    `the own Lab's item is still listed after approve: ${JSON.stringify(ownLabList.items.map(item => item.id))}`);
  const correctedResult = expectStatus(await labCall(scientist, 'POST',
    `/executions/${execution.id}/results/${result.id}/corrections`, { expectedExecutionVersion: execution.version,
      expectedResultVersion: 1, resultType: 'numeric', numericValue: 8.9, unit: '%', referenceRange: '4.0-5.6',
      abnormalFlag: 'high', reason: 'Synthetic: transcribed wrongly, read again', revisionKind: 'correction' },
    { key: freshKey('correct') }), 201, 'Q10 A: the own Lab corrects the released result on the merged record');
  assert.equal(correctedResult.currentVersion, 2, `the correction is version 2: ${JSON.stringify(correctedResult)}`);
  // Until the correction is released the chart says that the result is being corrected, through the link and without a
  // value of either version, and never lists it as released; the visit's list says it beside the request's progress.
  const orderedOnVisit = async (label) => {
    const list = expectStatus(await onTarget(doctor, 'GET', `${v1}/lab-requests`), 200, label);
    const { status, correctionPending } = list.items.find(item => item.id === labRequest.id)?.ownProgress ?? {};
    return [status, correctionPending];
  };
  const waitingChart = await summaryOf(doctor, target.id, 'the kept record\'s chart while the result is corrected');
  const waitingResults = waitingChart.sections.recentResults;
  assert.deepEqual([waitingResults?.items, waitingResults?.beingCorrected?.more, waitingResults?.complete], [[], false, true],
    `a result being corrected is not among the released ones: ${JSON.stringify(waitingResults)}`);
  assert.deepEqual(waitingResults.beingCorrected.items.map(({ title, recordedAt, collectedAt, ...item }) =>
    [item, title === sourceResult.title, recordedAt === sourceResult.recordedAt, collectedAt === sourceResult.effectiveAt]),
  [[{ id: result.id, releasedInError: false, fromMergedRecord: true, labRequestId: labRequest.id, encounterId: visit1.id },
    true, true, true]],
  `the result being corrected: ${JSON.stringify(waitingResults)} after ${JSON.stringify(sourceResult)}`);
  assert.deepEqual(await orderedOnVisit('the visit\'s requests while the result is corrected'), ['sample_collected', true],
    'the request\'s progress while its result is corrected');
  expectStatus(await labCall(secondScientist, 'POST', `/results/${result.id}/verify`, { expectedResultVersion: 2,
    occurredAt: now(), reason: 'Correction verified by a second laboratory member' }, { key: freshKey('verify') }), 201,
  'Q10 A: the correction verified');
  expectStatus(await labCall(secondScientist, 'POST', `/results/${result.id}/release`, { expectedResultVersion: 2,
    occurredAt: now(), reason: 'Correction released to the ordering clinician' }, { key: freshKey('release') }), 201,
  'Q10 A: the correction released');
  const reversal = expectStatus(await pharmacyCall(pharmacist, 'POST', `/dispensings/${dispensing.id}/reversals`,
    { expectedDispensingVersion: dispensing.version, reason: 'Synthetic: dispensed in error, returned' },
    { key: freshKey('reverse') }), 201, 'Q10 A: the own pharmacy reverses the dispensing on the merged record');
  assert.equal(reversal.dispensingId, dispensing.id, `the reversal: ${JSON.stringify(reversal)}`);
  const ownWorkAudit = await all(`select action, patient_id::text as patient, details->>'basis' as basis from audit.events
    where action in ('lab.result.correct', 'pharmacy.dispensing.reverse') and outcome = 'success'
      and patient_id = $1 order by sequence_id`, [source.id]);
  assert.deepEqual(ownWorkAudit.map(row => [row.action, row.basis]),
    [['lab.result.correct', 'own-work'], ['pharmacy.dispensing.reverse', 'own-work']],
    `Q10 A: the commands' audit rows (under the source, on the own-work basis): ${JSON.stringify(ownWorkAudit)}`);
  const correctedChart = await summaryOf(doctor, target.id, 'the kept record\'s chart after the correction');
  const correctedFromSource = (correctedChart.sections.recentResults?.items ?? []).find(item => item.fromMergedRecord === true);
  assert.deepEqual([correctedFromSource?.fields?.numericValue, correctedFromSource?.fields?.recordedFlag], ['8.9', 'high'],
    `Q10 A: the kept record's chart reads the corrected result through the link: ${JSON.stringify(correctedChart.sections.recentResults)}`);
  assert.deepEqual(correctedChart.sections.recentResults.beingCorrected, { items: [], more: false },
    'once the correction is released, nothing is being corrected');
  assert.deepEqual(await orderedOnVisit('the visit\'s requests after the correction'), ['results_ready', false],
    'the request\'s progress after the correction');
  evidence.q10 = { decision: 'A', labList: 'the item still listed', resultCorrected: '201 (version 2, verified and released)',
    dispensingReversed: '201', basis: 'own-work', keptRecordChart: 'the corrected result, fromMergedRecord',
    whileCorrected: 'recentResults.beingCorrected without a value, ownProgress.correctionPending true' };
  step('Q10 A: after approve the own Lab, without a grant, still lists the merged record\'s item, corrects the released '
    + 'result (201), and the correction is verified and released; the own pharmacy reverses the dispensing (201); both '
    + 'on the own-work basis; the kept record\'s chart says meanwhile that the result is being corrected, without a value, '
    + 'and then reads the corrected result through the link');

  // ── Q1: the named corrections from the kept record's chart, and nothing else ──
  const versionOf = async (table, id) => Number((await one(`select row_version from ehr.${table} where id = $1`, [id])).row_version);
  const notFound = async (response, label) => expectProblem(await response, 404, 'CLINICAL_RESOURCE_NOT_FOUND', label);
  const reason = 'Synthetic correction from the kept record';
  await notFound(onTarget(doctor, 'PATCH', `${v1}/prescriptions/${prescription.id}`, { expectedRowVersion:
    await versionOf('prescriptions', prescription.id), frequency: 'once daily', changeReason: reason }),
  'Q1: a source prescription\'s frequency');
  await notFound(onTarget(doctor, 'PATCH', `${v1}/prescriptions/${prescription.id}`, { expectedRowVersion:
    await versionOf('prescriptions', prescription.id), status: 'completed', changeReason: reason }),
  'Q1: a source prescription completed (not a named change)');
  await notFound(onTarget(doctor, 'PATCH', `${v1}/diagnoses/${diagnosis.id}`, { expectedRowVersion:
    await versionOf('diagnoses', diagnosis.id), notes: 'Synthetic edit', changeReason: reason }),
  'Q1: a source diagnosis\'s notes');
  await notFound(onTarget(doctor, 'PATCH', `${v2}/lab-requests/${openRequest.id}`, { expectedRowVersion:
    await versionOf('lab_requests', openRequest.id), priority: 'urgent', changeReason: reason }),
  'Q1: a source lab request\'s priority');
  await notFound(onTarget(doctor, 'PATCH', v2, { expectedRowVersion: await versionOf('encounters', visit2.id),
    chiefComplaint: 'Synthetic edit', changeReason: reason }), 'Q1: a source visit\'s chief complaint');
  await notFound(onTarget(doctor, 'PATCH', v2, { expectedRowVersion: await versionOf('encounters', visit2.id),
    status: 'on_hold', changeReason: reason }), 'Q1: a source visit put on hold');
  // Nor are a source's lab request and its visits entered in error from here, as the other edits above.
  await notFound(onTarget(doctor, 'PATCH', `${v2}/lab-requests/${openRequest.id}`, { expectedRowVersion:
    await versionOf('lab_requests', openRequest.id), status: 'entered_in_error', changeReason: reason }),
  'Q1: a source lab request entered in error');
  for (const [path, visit] of [[v1, visit1], [v2, visit2]]) {
    await notFound(onTarget(doctor, 'PATCH', path, { expectedRowVersion: await versionOf('encounters', visit.id),
      status: 'entered_in_error', changeReason: reason }), 'Q1: a source visit entered in error');
  }
  // A reading's own lookup answers its own code (vitals are not among Q1's changes).
  expectProblem(await onTarget(doctor, 'PATCH', `${v1}/vitals/${sourceVital.id}`, { expectedRowVersion:
    await versionOf('vitals', sourceVital.id), status: 'entered_in_error', changeReason: reason }), 404, 'VITAL_NOT_FOUND',
  'Q1: a source reading entered in error');
  await notFound(onTarget(doctor, 'POST', `${v2}/prescriptions`, { ...medicine, status: 'draft' },
    { key: freshKey('prescription') }), 'Q1: a new prescription on a source visit');
  // Outside a correction (0175: the gate writes a live source only while the transaction's
  // app.merged_record_correction names it, which ehr-api sets inside the five corrections alone): the very change
  // the first correction below makes, sent naming the source rather than from the kept record's chart, is refused,
  // and the medicine is left as it was.
  const medicineBefore = await one(`select status, row_version::int as version from ehr.prescriptions where id = $1`,
    [prescription.id]);
  expectProblem(await onSource(doctor, 'PATCH', `${v1}/prescriptions/${prescription.id}`, { expectedRowVersion:
    medicineBefore.version, status: 'on_hold', changeReason: reason }), 403, 'CONSENT_REQUIRED',
  'Q1: holding the source\'s medicine on a route naming the source (outside a correction)');
  assert.deepEqual(await one(`select status, row_version::int as version from ehr.prescriptions where id = $1`,
    [prescription.id]), medicineBefore, 'the source\'s medicine is unchanged by a write naming the source');
  assert.equal(medicineBefore.status, 'active', 'the source\'s medicine is still active before the corrections');

  const auditOf = async (action, resourceId) => one(`select patient_id::text as patient, details from audit.events
    where action = $1 and resource_id = $2 and outcome = 'success' order by sequence_id desc limit 1`, [action, resourceId]);
  const corrected = [];
  const correction = async (label, response, action, table, id, expected) => {
    const row = expectStatus(await response, 200, label);
    for (const [field, value] of Object.entries(expected)) assert.equal(row[field], value, `${label}: ${JSON.stringify(row)}`);
    const audit = await auditOf(action, id);
    assert.deepEqual([audit?.patient, audit?.details?.viaMerge, audit?.details?.recordPatientId], [target.id, true, source.id],
      `${label}'s audit row: ${JSON.stringify(audit)}`);
    assert.equal((await one(`select patient_id::text as patient from ehr.${table} where id = $1`, [id])).patient, source.id,
      `${label}: the row stays the source's`);
    corrected.push(label);
    return row;
  };
  const held = await correction('hold the source\'s medicine', onTarget(doctor, 'PATCH', `${v1}/prescriptions/${prescription.id}`,
    { expectedRowVersion: await versionOf('prescriptions', prescription.id), status: 'on_hold', changeReason: reason }),
  'ehr.prescription.update', 'prescriptions', prescription.id, { status: 'on_hold' });
  await notFound(onTarget(doctor, 'PATCH', `${v1}/prescriptions/${prescription.id}`,
    { expectedRowVersion: Number(held.rowVersion), status: 'active', changeReason: reason }),
  'Q1: a held source prescription resumed (not a named change)');
  await correction('stop the source\'s medicine', onTarget(doctor, 'PATCH', `${v1}/prescriptions/${prescription.id}`,
    { expectedRowVersion: Number(held.rowVersion), status: 'cancelled', changeReason: reason }),
  'ehr.prescription.update', 'prescriptions', prescription.id, { status: 'cancelled' });
  await correction('mark the source\'s allergy entered in error', onTarget(doctor, 'POST',
    `/allergies/${allergy.id}/entered-in-error`, { expectedRowVersion: await versionOf('recorded_allergies', allergy.id),
      reason }), 'ehr.allergy.entered-in-error', 'recorded_allergies', allergy.id, { status: 'entered_in_error' });
  await correction('mark the source\'s diagnosis entered in error', onTarget(doctor, 'PATCH',
    `${v1}/diagnoses/${diagnosis.id}`, { expectedRowVersion: await versionOf('diagnoses', diagnosis.id),
      verificationStatus: 'entered_in_error', changeReason: reason }), 'ehr.diagnosis.update', 'diagnoses', diagnosis.id,
  { verificationStatus: 'entered_in_error' });
  await correction('cancel the source\'s open lab request', onTarget(doctor, 'PATCH', `${v2}/lab-requests/${openRequest.id}`,
    { expectedRowVersion: await versionOf('lab_requests', openRequest.id), status: 'cancelled', changeReason: reason }),
  'ehr.lab-request.update', 'lab_requests', openRequest.id, { status: 'cancelled' });
  await correction('end the source\'s open visit', onTarget(doctor, 'PATCH', v2,
    { expectedRowVersion: await versionOf('encounters', visit2.id), status: 'completed', endedAt: now() }),
  'ehr.encounter.update', 'encounters', visit2.id, { status: 'completed' });
  const afterCorrections = await summaryOf(doctor, target.id, 'the kept record\'s chart after the corrections');
  const anyFromSource = (items, id) => (items ?? []).some(item => item.id === id);
  assert.deepEqual([anyFromSource(afterCorrections.sections.medications.items, prescription.id),
    anyFromSource(afterCorrections.sections.allergies.recorded, allergy.id),
    anyFromSource(afterCorrections.sections.problems.items, diagnosis.id),
    anyFromSource(afterCorrections.sections.openLabRequests.items, openRequest.id)], [false, false, false, false],
  'the corrected rows leave the current lists');
  assert.equal(expectStatus(await onTarget(doctor, 'POST', '/allergy-check', amoxicillin), 200,
    'the allergy check after the correction').matches.length, 0, 'an allergy entered in error warns no more');
  evidence.q1 = { corrected, auditDetails: ['viaMerge', 'recordPatientId'],
    refused: { otherEdits: '404 CLINICAL_RESOURCE_NOT_FOUND (11: frequency, completed, resumed, diagnosis notes, request '
      + 'priority and entered in error, chief complaint, visit on hold, both visits entered in error, a new prescription '
      + 'on a source visit)',
    readingEnteredInError: '404 VITAL_NOT_FOUND', writeNamingTheSource: '403 CONSENT_REQUIRED',
    holdNamingTheSource: '403 CONSENT_REQUIRED, the medicine unchanged' } };
  step('Q1: from the kept record\'s chart the doctor held, then stopped, the source\'s medicine, marked its allergy and '
    + 'its diagnosis entered in error, cancelled its open request and ended its open visit (200 each; the row stays the '
    + 'source\'s; its audit row is under the kept record with viaMerge and recordPatientId); every other edit of a source '
    + 'row and a new row on a source visit answered 404; the hold sent naming the source (outside a correction) and a '
    + 'write naming the source answered 403');

  // ── Undo ──
  const undone = expectStatus(await call(identity, doctor, 'POST', `/identity/patient-merges/${asked.mergeId}/undo`,
    { expectedVersion: 2, reason: 'Synthetic: the sister was mistaken; not the same person.',
      purpose: 'healthcare-operations' }, { ...operations, key: freshKey('undo') }), 200, 'undo');
  assert.deepEqual([undone.status, undone.version, undone.grantsClosed, undone.requestsClosed, undone.replayed],
    ['undone', 3, 0, 0, false], `undo's answer: ${JSON.stringify(undone)}`);
  const unlinked = await summaryOf(doctor, target.id, 'the kept record\'s chart after undo');
  assert.deepEqual(unlinked.mergedRecords, { included: false, count: 0 }, 'MR-CHART-1 after undo');
  const marked = Object.entries(unlinked.sections).flatMap(([name, value]) => {
    const items = value?.items ?? value?.recorded ?? Object.values(value?.measures ?? {});
    return Array.isArray(items) ? items.filter(item => item?.fromMergedRecord === true).map(() => name) : [];
  });
  assert.deepEqual(marked, [], `no source row after undo: ${JSON.stringify(unlinked.sections)}`);
  assert.deepEqual([anyFromSource(unlinked.sections.recentVisits.items, visit1.id),
    anyFromSource(unlinked.sections.recentVisits.items, visit2.id),
    unlinked.sections.latestVitals.measures.bloodPressure?.vitalId], [false, false, targetVital.id],
  `after undo: ${JSON.stringify(unlinked.sections)}`);
  assert.deepEqual(unlinked.sections.recentResults?.items, [], 'the source\'s result is gone after undo');
  expectProblem(await onTarget(doctor, 'GET', v1), 404, 'CLINICAL_RESOURCE_NOT_FOUND', 'a source visit after undo');
  const allergiesAfter = expectStatus(await onTarget(doctor, 'GET', '/allergies?includeEnteredInError=true'), 200,
    'the allergy list after undo');
  assert.equal(anyFromSource(allergiesAfter.recorded, allergy.id), false, 'the source\'s allergy is gone after undo');
  await ownAllergies('after undo', oldDetails.target);
  assert.deepEqual(await one(`select status from identity.patients where id = $1`, [source.id]), { status: 'active' });
  assert.equal(await activeGrantsOn(source.id), 0, 'no grant on the source is restored');
  const undoRow = await one(`select max(sequence_id) as sequence from audit.events
    where action = 'identity.patient-merge.undo' and outcome = 'success' and resource_id = $1`, [asked.mergeId]);
  assert.equal((await one(`select count(*)::int as n from audit.events where sequence_id > $1
    and details->>'viaMerge' = 'true'`, [undoRow.sequence])).n, 0, 'no read after undo is a linked read');
  assert((await accessLog()).includes('records_merge_undone'), 'the kept record\'s access log shows records_merge_undone');
  expectProblem(await onSource(doctor, 'GET', '/chart-summary'), 403, 'CONSENT_REQUIRED',
    'the source\'s chart after undo, before a new basis');
  const reopened = expectStatus(await call(identity, doctor, 'POST', '/identity/own-facility-access',
    { patientId: source.id }), 200, 'the doctor opens the source again as this facility\'s own');
  assert.equal(reopened.authorization?.basis, 'own-facility');
  const own = await summaryOf(doctor, source.id, 'the source\'s own chart after undo');
  assert.deepEqual([own.mergedRecords, fromSource(own.sections.recentVisits.items, visit1.id)?.fromMergedRecord],
    [{ included: false, count: 0 }, false], `the source's own chart: ${JSON.stringify(own.mergedRecords)}`);
  evidence.undo = { status: 'undone', grantsClosed: 0, requestsClosed: 0, keptRecordChart: 'no source row',
    linkedReadsAfterUndo: 0, accessLog: 'records_merge_undone',
    sourceStatus: 'active', grantsRestored: 0, sourceChartBeforeNewBasis: 403, afterOwnFacilityOpening: 200 };
  step('undo (the approver, with a reason): the kept record\'s reads drop every source row and mergedRecords; the source '
    + 'is active again with no grant restored (403 until opened again as this facility\'s own, then its own rows)');

  // ── The patient's first save, while the doctor keeps reading ──
  const saveOwn = (allergies, expectedVersion) => http(ehr, 'PUT', '/ehr/me/health-profile', { cookie: patientSession.cookie,
    origin: appOrigin, csrf: patientSession.csrf, body: { bloodGroup: 'O+', genotype: null, allergies, currentMedications: null,
      chronicConditions: null, medicalNotes: null, expectedVersion } });
  const readOwn = async () => expectStatus(await onTarget(doctor, 'GET', '/allergies'), 200,
    'the allergy list during the first save').patientReported.allergies;
  const saved = 'Septrin and groundnuts, checked by the patient';
  const reads = [];
  let saving = true;
  const readers = Array.from({ length: 4 }, async () => {
    while (saving) { const from = performance.now(); const text = await readOwn(); reads.push({ from, to: performance.now(), text }); }
  });
  while (reads.length < 8) await new Promise(done => setTimeout(done, 5));
  const saveFrom = performance.now();
  expectStatus(await saveOwn(saved, 0), 200, 'the patient\'s first save');
  const saveTo = performance.now();
  const readsBefore = reads.length;
  while (reads.length < readsBefore + 8) await new Promise(done => setTimeout(done, 5));
  saving = false;
  await Promise.all(readers);
  assert.deepEqual([...new Set(reads.map(read => read.text))].sort(), [oldDetails.target, saved].sort(),
    `every read around the first save answers the old text or the saved one: ${JSON.stringify(reads)}`);
  const readsDuringSave = reads.filter(read => read.from < saveTo && read.to > saveFrom).length;
  assert(readsDuringSave > 0, 'at least one read was under way while the patient saved');
  assert.equal(await readOwn(), saved);
  expectStatus(await saveOwn(null, 1), 200, 'the patient\'s later save without allergies');
  assert.equal(await readOwn(), null, 'the old text does not come back');
  evidence.patientOwnAllergies = { untilFirstSave: 'old Health ID text', reads: ['list', 'check', 'chart summary',
    'emergency summary', 'emergency read'], states: ['before approve', 'linked', 'undone'], readsAroundFirstSave: reads.length,
  readsDuringFirstSave: readsDuringSave, emptyAnswers: 0, afterFirstSave: 'the saved text only' };
  step(`the patient's own allergies: the old Health ID's until the first save (before, while linked, after undo; never the `
    + `source's); ${reads.length} reads around the first save, ${readsDuringSave} of them while it was under way, none empty; then only what the patient saved`);

  evidence.elapsedSeconds = Math.round((Date.now() - startedAt) / 1000);
  evidence.status = 'passed';
  console.log(JSON.stringify(evidence));
} catch (error) {
  failure = error;
} finally {
  for (const child of children) child.kill('SIGTERM');
  await new Promise(done => setTimeout(done, 300));
  for (const child of children) if (child.exitCode === null) child.kill('SIGKILL');
  stub.close();
  labPassThrough.close();
  // pg-pool's end() resolves before its connections finish closing, so the
  // forced drop below can terminate one of them (57P01) once the checks are
  // over (as identity-api's verify-provider-enrollment-runtime.mjs notes).
  // Only that is expected here; any other pool error still fails the run.
  owner.on('error', (error) => { if (error.code !== '57P01') throw error; });
  await owner.end().catch(() => {});
  if (failure && loopback && process.env.HID_VERIFIER_KEEP_DATABASE === '1') console.error(`kept ${isolated}`);
  else await maintenance.query(`drop database if exists ${isolated} with (force)`).catch(() => {});
  await maintenance.end().catch(() => {});
  await rm(temporary, { recursive: true, force: true });
}
if (failure) {
  for (const [name, log] of childLogs) {
    const lines = log.join('').split('\n');
    const tail = (process.env.HID_VERIFIER_FULL_LOGS ? lines.slice(-80)
      : lines.filter(line => /error|Error|ERROR|warn/.test(line)).slice(-15)).join('\n');
    if (tail) console.error(`--- ${name} ---\n${tail}`);
  }
  console.error(failure);
  process.exit(1);
}
