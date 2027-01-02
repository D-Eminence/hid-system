#!/usr/bin/env node
// Cross-facility lab requests and prescriptions (P4c, SPEC-FINAL §15) end to
// end, over HTTP, with Identity, EHR, Lab and Pharmacy each booted from its
// own source (its own main.ts: global pipes, filters, guards and controllers
// as deployed) in its own process, each connected as its exact runtime role
// (hid_identity_api_runtime, hid_ehr_api_runtime, hid_lab_api_runtime,
// hid_pharmacy_api_runtime), the services calling each other over loopback
// with local-secret workload identity. Only the outbound boundaries are local
// stubs: the QoreID HTTP API (redirected to a loopback stub by a preload that
// also refuses every other non-loopback request) and notification-api's OTP
// and staff-invitation routes. All values are synthetic. It runs only against
// the owned disposable synthetic rehearsal or, with
// HID_ORDER_ROUTES_RUNTIME_LOCAL_CLUSTER=loopback, a disposable copy of a
// database on a loopback test cluster.
//
// Fixtures come through the real flows: facilities sign up through P4's
// public routes and are reviewed by support through P4b's console route; the
// second laboratory member, a second doctor and the hospital's own Lab and
// Pharmacy staff are invited through P4b's staff invitations; the patient
// approves each clinician's access request in the app. Owner SQL is used only
// for what no route does: the platform administrator's and the two patients'
// accounts (as the other runtime verifiers seed them), QoreID switched on, a
// newer attestation text (the DPO's next wording, to prove the current one is
// required), reading what the database holds, ageing routes past their
// windows (the services' clock cannot be moved), one row the laboratory
// could not write itself (its own same-facility work item for the same
// patient, to prove a route never opens another row of that patient), and,
// for the wrong-patient report (item 3), a laboratory role that may receive
// lab requests but not mark results entered in error (no standard role is
// one: the lab role holds both permissions). Item 4 (0089)'s contract fields
// are checked on the answers the run already reads: receives and routesHere
// on the Lab and Pharmacy work lists and Incoming, support's Find's
// accessEndsAt and closable, the facility summary's destination, and a
// laboratory unlisted after orders were sent to it. The late correction (D17,
// 0090) is run at the wrong-patient laboratory and the pharmacy: an order
// support closed, item 3's lapsed order and a lapsed completed one, an order
// past its 180 days, a closed prescription; the lookup by reference, the
// refusals, the limits (5 a member, 20 a facility in 24 hours), the readers'
// new fields, support's required review actions, and the capability, which
// no committed correction leaves behind and no runtime can read, write or use.
// Owner SQL there only ages routes, adds a role that reads the Lab work list
// without receiving lab requests, and reads what the database holds.
// "We can't complete this order" (D18, 0091) is run at a laboratory signed up
// for it and at the pharmacy: an order ended with nothing recorded (the
// laboratory stops reading it at once), with a sample and an unverified
// result (7 more days of reading), refused while a checked result waits and
// until a possibly critical value is said to be told, a prescription; every
// refusal over HTTP; what the clinic, the patient, the laboratory and support
// read afterwards; support's per-facility counts; D17's late correction after
// the ending, while the laboratory still reads it and after its reads ended;
// the limits (20 a member, 50 a facility in 24 hours). Owner SQL there only
// ages routes, writes and then removes synthetic endings for the limits, and
// reads what the database holds.
// ORD-3 (step 10b): the doctor, signed in with the cookie, reads through ehr-api where each order is in the
// hospital's own pharmacy and laboratory (dispensed with its time, results ready) under the doctor's own grant
// only; routed orders stay not received; one sent elsewhere reads sent_elsewhere; a doctor without a grant is
// refused by all three services, audited.
// ORD-3 for several patients in one call (decision 4, step 10c): as ehr-api with the doctor's cookie, the patient and a
// second patient without a grant in one call to each service: the first answered exactly as the one-patient route
// answers it, the second denied with no items, each audited by itself with "via": "batch"; bad bodies and an
// emergency purpose 400 with nothing read or checked; an unknown form under progress/, asked with no cookie and no
// service token (only x-hid-internal-caller), 404 NOT_FOUND where a guard would answer 401, so before any guard,
// with no audit row (what ehr-api reads as an image without the batch form).
// 0133 D14 (owner's Q121 A, step 10): a prescription the hospital's own pharmacy holds is sent to the outside
// pharmacy before it is dispensed: the hospital's list no longer shows it, its item reads withdrawnReason
// sent_elsewhere and cannot be dispensed (409), the outside pharmacy accepts and dispenses it, and the database
// holds two items and one dispensing; another, sent and then declined, keeps resendAllowed and never comes back
// to the hospital's pharmacy ("Send to pharmacy" answers routed); after the hospital's own dispensing, a send
// answers ORDER_ROUTE_ORDER_IN_WORK and releases nothing.
// ORD-4 (owner's Q125 B, step 10): the outside pharmacy's item for that prescription, made by its route's Accept,
// reads pharmacyStep accepted with pharmacistAcceptance acceptedWith order_route, by the member who accepted the
// route and at the item's own time; the pharmacist's Accept on it answers that acceptance (200 alreadyAccepted),
// audited with the route's basis; once dispensed it reads dispensed with the same acceptance, and no
// pharmacy.work_item_acceptances row is ever written for it.
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createServer } from 'node:http';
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
const loopback = process.env.HID_ORDER_ROUTES_RUNTIME_LOCAL_CLUSTER === 'loopback'
  && ['127.0.0.1', '::1', 'localhost'].includes(socket ?? '')
  && /^[a-z][a-z0-9_]{0,40}$/.test(process.env.PGDATABASE ?? '');
assert(process.env.NODE_ENV === 'test' && (rehearsal || loopback),
  'Only the owned synthetic rehearsal or an explicitly named loopback test cluster is supported');
assert(process.env.OTP_HMAC_KEY_B64, 'The rehearsal OTP HMAC key is required');
assert(process.env.AUTH_SIGNING_SECRET && process.env.AUTH_LOGIN_PEPPER, 'Synthetic session keys are required');
const port = Number(process.env.PGPORT ?? 5432);
const pgUser = process.env.PGUSER ?? 'postgres';
const isolated = `${rehearsal ? 'hid_rehearsal' : process.env.PGDATABASE}_routes_${randomUUID().replaceAll('-', '').slice(0, 12)}`;
const databaseUrl = role => {
  const options = `options=${encodeURIComponent(`-c role=${role}`)}`;
  return rehearsal
    ? `postgresql://${pgUser}@localhost:${port}/${isolated}?host=${encodeURIComponent(socket)}&${options}`
    : `postgresql://${pgUser}@${socket === '::1' ? '[::1]' : socket}:${port}/${isolated}?${options}`;
};

// Production hosts: the portal (app.*) runs sign-up, invitations and the
// patient's app; staff sign in on their product's host; support on admin.*.
const appOrigin = 'https://app.healthidentitydirectory.com';
const ehrOrigin = 'https://ehr.healthidentitydirectory.com';
const labOrigin = 'https://lab.healthidentitydirectory.com';
const pharmacyOrigin = 'https://pharmacy.healthidentitydirectory.com';
const adminOrigin = 'https://admin.healthidentitydirectory.com';
const CORS = [appOrigin, ehrOrigin, labOrigin, pharmacyOrigin, adminOrigin, 'https://healthidentitydirectory.com'].join(',');
const tokens = {
  identityEhr: `synthetic-identity-ehr-${randomBytes(16).toString('hex')}`,
  identityLab: `synthetic-identity-lab-${randomBytes(16).toString('hex')}`,
  identityPharmacy: `synthetic-identity-pharmacy-${randomBytes(16).toString('hex')}`,
  lab: `synthetic-lab-workload-${randomBytes(16).toString('hex')}`,
  pharmacy: `synthetic-pharmacy-workload-${randomBytes(16).toString('hex')}`,
  ehr: `synthetic-ehr-workload-${randomBytes(16).toString('hex')}`,
  notification: `synthetic-notification-workload-${randomBytes(16).toString('hex')}`,
};

const freePort = () => new Promise((done, fail) => {
  const server = createNetServer();
  server.once('error', fail);
  server.listen(0, '127.0.0.1', () => { const { port: chosen } = server.address(); server.close(() => done(chosen)); });
});
const steps = [];
const step = (name, value = true) => { steps.push(name); return value; };

// ── Stubs: QoreID and notification-api's routes, on one loopback server ──
const otpCodes = new Map();
const invitationEmails = [];
const qoreidLookups = [];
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
        assert.equal(req.headers.authorization, 'Bearer synthetic-qoreid-token');
        const { regNumber } = JSON.parse(raw);
        qoreidLookups.push(regNumber);
        const company = companies.get(regNumber);
        assert(company, `Unexpected CAC lookup ${regNumber}`);
        answer(200, { id: 980000 + qoreidLookups.length, summary: { cac_check: 'verified' },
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
        const challengeId = String(req.headers['idempotency-key']).replace(/^otp:/, '');
        otpCodes.set(challengeId, body.code);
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
const expectProblem = (response, status, code, label = code) => {
  assert.equal(response.status, status, `${label}: ${response.status} ${JSON.stringify(response.body)}`);
  if (code) assert.equal(response.body?.code, code, `${label}: ${JSON.stringify(response.body)}`);
  return response.body;
};

const answerOf = response => `${response.status} ${response.body?.code ?? ''}`.trim();
const maintenance = new Pool({ host: socket, port, user: pgUser, database: 'postgres', max: 1 });
await maintenance.query(`create database ${isolated} template ${process.env.PGDATABASE}`);
const owner = new Pool({ host: socket, port, user: pgUser, database: isolated, max: 3 });
const one = async (sql, values = []) => (await owner.query(sql, values)).rows[0];
// 0114: the sign-up fields Health ID collects (fictional values), and the
// synthetic key Identity encrypts the applicant's phone with in this run.
const signupCollectedFields = (label) => ({
  administratorRole: 'owner',
  administratorPhone: '+2348000000101',
  facilityProfile: {
    tradingName: `Verifier ${label} Clinic`, ownership: 'private', careLevel: 'secondary',
    addressLine: '1 Synthetic Site Road, Ikeja', city: 'Lagos', stateCode: 'LA', lga: 'Ikeja',
    gpsLatitude: 6.6018, gpsLongitude: 3.3515, phone: '+2348000000102', email: 'front.desk@verifier.invalid',
    bedCount: 10, operatingHours: 'Mon-Sun 24 hours', emergency24h: true,
    departments: ['general_outpatient', 'laboratory'], servicesOffered: 'Synthetic outpatient and laboratory care',
    smohLicenceNumber: 'LSMOH/VERIFIER/0001', hasRegistryId: false, registryId: null,
    hasNhiaAccreditation: false, nhiaAccreditationNumber: null, medicalDirectorName: 'Dr Verifier Example',
    medicalDirectorMdcn: 'MDCN/00001', expectedStaff: 5, migratingRecords: false, needsInteroperability: false,
  },
});
const collectedFieldsKey = randomBytes(32).toString('base64');
const all = async (sql, values = []) => (await owner.query(sql, values)).rows;
const temporary = await mkdtemp(join(tmpdir(), 'hid-order-routes-'));
const evidence = { steps };
const startedAt = Date.now();
let failure;
try {
  await new Promise(done => stub.listen(0, '127.0.0.1', done));
  const stubUrl = `http://127.0.0.1:${stub.address().port}`;
  const preload = join(temporary, 'loopback-only.cjs');
  await writeFile(preload, preloadSource);
  // Fixture: the platform has enabled QoreID CAC verification (an admin action).
  await owner.query("update platform.integration_providers set enabled=true, row_version=row_version+1 where provider='qoreid'");

  // Each runtime URL sets its role; the same URL proves it.
  const runtimeRoles = {};
  for (const role of ['hid_identity_api_runtime', 'hid_ehr_api_runtime', 'hid_lab_api_runtime', 'hid_pharmacy_api_runtime']) {
    const client = new Client({ connectionString: databaseUrl(role) });
    await client.connect();
    runtimeRoles[role] = (await client.query('select current_user as role')).rows[0].role;
    await client.end();
    assert.equal(runtimeRoles[role], role);
  }
  evidence.runtimeRoles = runtimeRoles;

  const [identityPort, ehrPort, labPort, pharmacyPort] = [await freePort(), await freePort(), await freePort(), await freePort()];
  const common = { HID_VERIFIER_PRELOAD: preload, HID_VERIFIER_STUB_URL: stubUrl, CORS_ORIGINS: CORS,
    TRUST_PROXY_CIDRS: '127.0.0.1/32,::1/128' };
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
      NOTIFICATION_IDENTITY_INTERNAL_SERVICE_TOKEN: tokens.notification, PATIENT_LIFECYCLE_SWEEP_SECONDS: '0' }, identityPort),
    boot('ehr-api', join(services, 'ehr-api'), { ...common, DATABASE_URL: databaseUrl('hid_ehr_api_runtime'),
      STORAGE_MODE: 'disabled', IDENTITY_API_URL: `http://127.0.0.1:${identityPort}`,
      IDENTITY_EHR_INTERNAL_SERVICE_TOKEN: tokens.identityEhr, LAB_API_URL: `http://127.0.0.1:${labPort}`,
      LAB_INTERNAL_SERVICE_TOKEN: tokens.lab, PHARMACY_API_URL: `http://127.0.0.1:${pharmacyPort}`,
      PHARMACY_INTERNAL_SERVICE_TOKEN: tokens.pharmacy, EHR_INTERNAL_SERVICE_TOKEN: tokens.ehr }, ehrPort),
    boot('lab-api', join(services, 'lab-api'), { ...common, DATABASE_URL: databaseUrl('hid_lab_api_runtime'),
      IDENTITY_API_URL: `http://127.0.0.1:${identityPort}`, IDENTITY_LAB_INTERNAL_SERVICE_TOKEN: tokens.identityLab,
      LAB_INTERNAL_SERVICE_TOKEN: tokens.lab }, labPort),
    boot('pharmacy-api', join(services, 'pharmacy-api'), { ...common, DATABASE_URL: databaseUrl('hid_pharmacy_api_runtime'),
      IDENTITY_API_URL: `http://127.0.0.1:${identityPort}`, IDENTITY_PHARMACY_INTERNAL_SERVICE_TOKEN: tokens.identityPharmacy,
      PHARMACY_INTERNAL_SERVICE_TOKEN: tokens.pharmacy }, pharmacyPort),
  ]);
  step('four services booted from their own code');

  // ── Support and the controls ──
  const password = 'Synthetic-Order-Route-Password-2026';
  const passwordHash = await argon2.hash(password, { type: argon2.argon2id });
  const synthetic = label => `routes-${label}-${randomUUID().slice(0, 8)}@example.invalid`;
  const signInStaff = async (email, host, facilityId, extra = {}) => {
    const response = await http(identity, 'POST', '/auth/login', { origin: host.origin,
      body: { email, password, turnstileAction: host.action } });
    expectStatus(response, 200, `sign-in ${email}`);
    return { email, origin: host.origin, facilityId, accountId: response.body.actor.accountId,
      csrf: response.headers.get('x-csrf-token'), cookie: response.cookies.join('; '), ...extra };
  };
  const HOSTS = { ehr: { origin: ehrOrigin, action: 'staff-login' }, lab: { origin: labOrigin, action: 'lab-login' },
    pharmacy: { origin: pharmacyOrigin, action: 'pharmacy-login' }, admin: { origin: adminOrigin, action: 'admin-login' } };
  const accountId = randomUUID();
  const supportEmail = synthetic('support');
  await owner.query(`insert into auth.accounts (id, subject, email, display_name, password_hash, password_algorithm, status)
    values ($1, $2, $3, 'Synthetic Support', $4, 'argon2id', 'active')`,
  [accountId, `synthetic:platform-admin:${accountId}`, supportEmail, passwordHash]);
  await owner.query(`insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason)
    values ($1, $2, 'platform_super_admin', 'platform', 'Synthetic platform administrator for the order-route verifier')`,
  [randomUUID(), accountId]);
  const support = await signInStaff(supportEmail, HOSTS.admin, undefined);
  const adminCall = (method, path, body, extra = {}) => http(identity, method, path, { cookie: support.cookie,
    ...(method === 'GET' ? {} : { origin: adminOrigin, csrf: support.csrf }), body, ...extra });
  const setControl = async (controlKey, enabled) => {
    const list = expectStatus(await adminCall('GET', '/admin/controls'), 200, 'controls');
    const control = list.find(item => item.controlKey === controlKey);
    assert(control, `control ${controlKey} missing`);
    if (control.enabled === enabled) return control;
    const changed = await adminCall('POST', '/admin/controls', { controlKey, enabled,
      reason: `Order-route verifier: ${controlKey} ${enabled ? 'on' : 'off'}` }, { ifMatch: control.version });
    return expectStatus(changed, 201, `control ${controlKey}`);
  };
  const controlsAtStart = Object.fromEntries((expectStatus(await adminCall('GET', '/admin/controls'), 200, 'controls'))
    .map(control => [control.controlKey, control.enabled]));
  evidence.controlsAtStart = controlsAtStart;
  assert.equal(controlsAtStart.cross_facility_orders_enabled, false, 'Orders between facilities must ship off');
  assert.equal(controlsAtStart.cross_facility_route_access_enabled, true, 'Route access must ship on');
  await setControl('provider_self_service_enabled', true);
  await setControl('staff_invitations_enabled', true);

  // ── Facilities through P4's sign-up and P4b's review ──
  let signUps = 0;
  const signUp = async ({ label, organizationType, productCode, administratorName }) => {
    signUps += 1;
    const cac = `RC99000${String(66000 + signUps)}`;
    const name = `Verifier ${label} ${cac} Ltd`;
    companies.set(cac, { name, address: `${signUps} Synthetic Registry Road, Ikeja, Lagos` });
    const email = synthetic(`admin-${signUps}`);
    const network = `198.51.140.${signUps}`;
    const started = await http(identity, 'POST', '/identity/provider-enrollments', { origin: appOrigin, forwardedFor: network,
      body: { cacRegistrationNumber: cac, administratorEmail: email, organizationType, productCode, administratorName,
        turnstileAction: 'provider-enrollment', turnstileToken: 'disabled-in-this-run',
        ...signupCollectedFields(label) } });
    expectStatus(started, 200, `sign-up start ${label}`);
    const deadline = Date.now() + 15_000;
    while (!otpCodes.has(started.body.challengeId)) {
      assert(Date.now() < deadline, `no code for ${label}`);
      await new Promise(done => setTimeout(done, 100));
    }
    const verified = await http(identity, 'POST', '/identity/provider-enrollments/verify', { origin: appOrigin,
      body: { challengeId: started.body.challengeId, code: otpCodes.get(started.body.challengeId) } });
    expectStatus(verified, 200, `sign-up verify ${label}`);
    const activated = await http(identity, 'POST', '/identity/provider-enrollments/activate', { origin: appOrigin,
      cookie: verified.cookies.find(value => value.startsWith('hid_provider_enrollment=')), body: { password } });
    expectStatus(activated, 200, `sign-up activation ${label}`);
    // 0114: the profile sent with the confirmed code is the facility's now.
    const profile = await one(`select trading_name, submitter_role, submitter_phone_ciphertext is not null as phone_kept
      from identity.facility_profiles where facility_id=$1`, [activated.body.facilityId]);
    assert.deepEqual(profile, { trading_name: `Verifier ${label} Clinic`, submitter_role: 'owner', phone_kept: true },
      `facility profile ${label}`);
    const facility = await one(`select facility.name, application.id as application_id
      from identity.facilities facility join identity.organization_applications application
        on application.organization_id = facility.organization_id where facility.id=$1`, [activated.body.facilityId]);
    return { label, email, organizationType, productCode, cac, name: facility.name, address: companies.get(cac).address,
      administratorName, organizationId: activated.body.organizationId, facilityId: activated.body.facilityId,
      accountId: activated.body.accountId, applicationId: facility.application_id };
  };
  const review = async (target, grantedRole, licence, verificationMethod = 'regulator_register') => {
    const listed = expectStatus(await adminCall('GET', '/admin/self-service-facilities?state=all'), 200, 'support list');
    const item = listed.items.find(entry => entry.applicationId === target.applicationId);
    assert(item, `${target.label} is not in support's list`);
    const reviewed = await adminCall('POST', `/admin/self-service-facilities/${target.applicationId}/review`,
      { note: 'Checked the administrator against the company record and the register', grantedRole, verificationMethod,
        ...(licence ? { administratorLicence: licence } : {}) }, { ifMatch: item.version });
    return expectStatus(reviewed, 200, `review ${target.label}`);
  };
  const hospital = await signUp({ label: 'Hospital', organizationType: 'hospital', productCode: 'ehr',
    administratorName: 'Adaeze Okafor' });
  const laboratory = await signUp({ label: 'Laboratory', organizationType: 'laboratory', productCode: 'laboratory',
    administratorName: 'Bello Musa' });
  const pharmacyFacility = await signUp({ label: 'Pharmacy', organizationType: 'pharmacy', productCode: 'pharmacy',
    administratorName: 'Chioma Eze' });
  const otherLab = await signUp({ label: 'Laboratory', organizationType: 'laboratory', productCode: 'laboratory',
    administratorName: 'Dauda Yusuf' });
  const pendingLab = await signUp({ label: 'Laboratory', organizationType: 'laboratory', productCode: 'laboratory',
    administratorName: 'Efe Ojo' });
  const thirdHospital = await signUp({ label: 'Clinic', organizationType: 'hospital', productCode: 'ehr',
    administratorName: 'Funke Ade' });
  await review(hospital, 'doctor', { body: 'MDCN', number: 'MDCN/70011' });
  await review(laboratory, 'lab', { body: 'MLSCN', number: 'MLSCN/70022' });
  await review(pharmacyFacility, 'pharmacist', { body: 'PCN', number: 'PCN/70033' });
  await review(otherLab, 'lab', { body: 'MLSCN', number: 'MLSCN/70044' }, 'other');
  await review(thirdHospital, 'doctor', { body: 'MDCN', number: 'MDCN/70055' });
  step('facilities signed up (P4) and reviewed by support (P4b); one laboratory left pending');

  const doctor = await signInStaff(hospital.email, HOSTS.ehr, hospital.facilityId, { name: hospital.administratorName });
  const labAdmin = await signInStaff(laboratory.email, HOSTS.lab, laboratory.facilityId);
  const pharmacist = await signInStaff(pharmacyFacility.email, HOSTS.pharmacy, pharmacyFacility.facilityId);
  const otherLabAdmin = await signInStaff(otherLab.email, HOSTS.lab, otherLab.facilityId);
  const pendingLabAdmin = await signInStaff(pendingLab.email, HOSTS.lab, pendingLab.facilityId);
  const thirdDoctor = await signInStaff(thirdHospital.email, HOSTS.ehr, thirdHospital.facilityId);
  const call = (base, who, method, path, body, extra = {}) => http(base, method, path, { cookie: who.cookie,
    facility: who.facilityId, purpose: 'direct-care', ...(method === 'GET' ? {} : { origin: who.origin, csrf: who.csrf }),
    body, ...extra });
  const freshKey = label => `verifier-${label}-${randomUUID()}`;

  // ── The patient: an app account, and the doctor's write access approved in the app ──
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const healthIdOf = () => `HID-${Array.from(randomBytes(10), byte => alphabet[byte % alphabet.length]).join('')}`;
  const patientEmail = synthetic('patient');
  const patientAccount = randomUUID();
  const patient = { id: randomUUID(), hid: healthIdOf(), fullName: 'Ngozi Verifier-Patient', dob: '1987-03-14',
    sex: 'female' };
  await owner.query(`insert into auth.accounts (id, subject, email, display_name, password_hash, password_algorithm, status)
    values ($1, $2, $3, $4, $5, 'argon2id', 'active')`,
  [patientAccount, `synthetic:patient:${patientAccount}`, patientEmail, patient.fullName, passwordHash]);
  await owner.query(`insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, gender, dob,
      status) values ($1, $2, $3, 'Ngozi', 'Verifier-Patient', $4, $5, $6, 'active')`,
  [patient.id, patientAccount, patient.hid, patient.fullName, patient.sex, patient.dob]);
  // A second patient with an app account, never part of these orders.
  const otherPatient = { id: randomUUID(), hid: healthIdOf(), account: randomUUID(), email: synthetic('patient-q') };
  await owner.query(`insert into auth.accounts (id, subject, email, display_name, password_hash, password_algorithm, status)
    values ($1, $2, $3, 'Other Verifier-Patient', $4, 'argon2id', 'active')`,
  [otherPatient.account, `synthetic:patient:${otherPatient.account}`, otherPatient.email, passwordHash]);
  await owner.query(`insert into identity.patients (id, account_id, hid_code, first_name, last_name, full_name, gender, dob,
      status) values ($1, $2, $3, 'Other', 'Verifier-Patient', 'Other Verifier-Patient', 'male', '1979-11-02', 'active')`,
  [otherPatient.id, otherPatient.account, otherPatient.hid]);
  const patientLogin = expectStatus(await http(identity, 'POST', '/auth/patient/login', { origin: appOrigin,
    body: { email: patientEmail, password, turnstileAction: 'patient-login' } }), 200, 'patient sign-in');
  const loggedIn = await http(identity, 'POST', '/auth/patient/login', { origin: appOrigin,
    body: { email: patientEmail, password, turnstileAction: 'patient-login' } });
  const patientSession = { cookie: loggedIn.cookies.join('; '), csrf: loggedIn.headers.get('x-csrf-token'), origin: appOrigin };
  assert(patientLogin && patientSession.csrf, 'patient session');
  // As the patient app calls: the session cookie, CSRF and Origin on writes, no facility and no purpose header.
  const patientCall = (base, method, path, body) => http(base, method, path, { cookie: patientSession.cookie,
    ...(method === 'GET' ? {} : { origin: appOrigin, csrf: patientSession.csrf }), body });
  const approvedAccess = async (who, scope) => {
    const requested = expectStatus(await call(identity, who, 'POST', '/identity/access-requests',
      { hid: patient.hid, scope, reason: 'Synthetic consultation for the order-route verifier', durationMinutes: 1440 }),
    201, `access request ${scope}`);
    const requestId = requested.accessRequestId;
    assert(requestId, `access request answer: ${JSON.stringify(requested)}`);
    const pending = expectStatus(await patientCall(identity, 'GET', '/identity/me/access-requests'), 200, 'my access requests');
    assert(pending.some(item => item.accessRequestId === requestId && item.status === 'pending'), 'the request in the app');
    const approved = expectStatus(await patientCall(identity, 'POST', `/identity/access-requests/${requestId}/approve`), 200,
      `approve ${scope}`);
    assert.equal(approved.status, 'approved');
    return requestId;
  };
  // The approval's guards, as main's (REC-NOTIFY): refused for 24 hours after an OTP account recovery,
  // and from a session family first issued more than 10 minutes ago. Owner SQL seeds a consumed
  // recovery challenge, then ages the patient's session families; the request stays pending each time.
  const guarded = expectStatus(await call(identity, doctor, 'POST', '/identity/access-requests',
    { hid: patient.hid, scope: 'read_records', reason: 'Synthetic consultation for the approval guards', durationMinutes: 60 }),
  201, 'access request for the guards').accessRequestId;
  const recovery = randomUUID();
  await owner.query(`insert into auth.otp_challenges (id, account_id, recipient_hmac, purpose, channel, verifier_hmac,
      verifier_key_version, expires_at, max_attempts, created_at, verified_at, completion_token_hmac, completion_expires_at,
      consumed_at)
    values ($1, $2, repeat('a', 64), 'PASSWORD_RESET', 'email', repeat('b', 64), 'verifier-v1',
      clock_timestamp() + interval '5 minutes', 5, clock_timestamp() - interval '6 minutes', clock_timestamp() - interval '5 minutes',
      repeat('c', 64), clock_timestamp() + interval '5 minutes', clock_timestamp() - interval '5 minutes')`, [recovery, patientAccount]);
  const held = expectProblem(await patientCall(identity, 'POST', `/identity/access-requests/${guarded}/approve`), 403,
    'PATIENT_RECENT_RECOVERY_HOLD');
  await owner.query('delete from auth.otp_challenges where id = $1', [recovery]);
  await owner.query(`update auth.sessions set issued_at = issued_at - interval '11 minutes'
    where account_id = $1 and revoked_at is null`, [patientAccount]);
  const stale = expectProblem(await patientCall(identity, 'POST', `/identity/access-requests/${guarded}/approve`), 403,
    'PATIENT_RECENT_AUTH_REQUIRED');
  assert.equal(stale.detail ?? stale.message ?? stale.title, 'For your security, sign out, sign in again, and approve within 10 minutes.',
    JSON.stringify(stale));
  await owner.query(`update auth.sessions set issued_at = issued_at + interval '11 minutes'
    where account_id = $1 and revoked_at is null`, [patientAccount]);
  assert.equal((await one('select status from identity.access_requests where id = $1', [guarded])).status, 'pending');
  const deniedGuarded = expectStatus(await patientCall(identity, 'POST', `/identity/access-requests/${guarded}/deny`,
    { reason: 'Not needed for the verifier' }), 200, 'deny is not held');
  assert.equal(deniedGuarded.status, 'denied');
  evidence.approvalGuards = { afterRecovery: { status: 403, code: held.code }, staleSession: { status: 403, code: stale.code },
    requestStayedPending: true, denyUnguarded: 200 };
  await approvedAccess(doctor, 'write_records');
  step('the patient approved the doctor\'s write access in the app, after the recovery hold and fresh sign-in checks');

  // ── The doctor's records at the hospital ──
  const ehrCall = (who, method, path, body, extra) => call(ehr, who, method, `/ehr/patients/${patient.id}${path}`, body, extra);
  const encounter = expectStatus(await ehrCall(doctor, 'POST', '/encounters', { encounterType: 'ambulatory',
    status: 'in_progress', startedAt: new Date().toISOString(), chiefComplaint: 'Synthetic chief complaint' },
  { key: freshKey('encounter') }), 201, 'encounter');
  const enc = `/encounters/${encounter.id}`;
  const labTest = { testCodeSystem: 'http://loinc.org', testCode: '4548-4', testDisplay: 'Synthetic HbA1c panel' };
  const clinicalNote = 'Synthetic clinical note: thirst and tiredness for two weeks';
  const newLabRequest = async (status = 'draft', extra = {}) => expectStatus(await ehrCall(doctor, 'POST', `${enc}/lab-requests`,
    { ...labTest, priority: 'routine', status, specimenTypeCode: 'blood', clinicalInformation: clinicalNote, ...extra },
    { key: freshKey('lab-request') }), 201, 'lab request');
  const medicine = { medicationCodeSystem: 'http://snomed.info/sct', medicationCode: '325072002',
    medicationDisplay: 'Synthetic metformin 500 mg tablet', doseQuantity: 1, doseUnit: 'tablet', routeCode: 'oral',
    frequency: 'twice daily', instructions: 'Synthetic instructions: take with food' };
  const newPrescription = async (status = 'draft', extra = {}) => expectStatus(await ehrCall(doctor, 'POST', `${enc}/prescriptions`,
    { ...medicine, status, startsOn: '2026-10-25', endsOn: '2026-11-24', ...extra }, { key: freshKey('prescription') }), 201,
  'prescription');
  /** One that stays among the chart summary's current medicines, whatever day this runs on. */
  const openEnded = { endsOn: undefined };
  const lr1 = await newLabRequest();
  assert.equal(lr1.status, 'draft');

  // ── 1. Closed: orders between facilities ship off ──
  const labAttestation = { kind: 'lab_request' };
  const routesPath = (kind, orderId) => `${enc}/${kind === 'lab_request' ? 'lab-requests' : 'prescriptions'}/${orderId}/order-routes`;
  const send = (who, kind, order, receivingFacilityId, version, extra = {}) => ehrCall(who, 'POST', routesPath(kind, order.id),
    { expectedRowVersion: Number(order.rowVersion), receivingFacilityId, patientAgreed: true, attestationTextVersion: version,
      ...(extra.body ?? {}) }, { key: extra.key ?? freshKey('send'), ...(extra.purpose ? { purpose: extra.purpose } : {}) });
  const closed = {};
  closed.directory = expectProblem(await call(identity, doctor, 'GET', '/identity/order-destinations?kind=laboratory&query=Verifier'),
    423, 'CROSS_FACILITY_ORDERS_UNAVAILABLE').code;
  closed.attestation = expectProblem(await call(ehr, doctor, 'GET', '/ehr/order-route-attestation?kind=lab_request'), 423,
    'CROSS_FACILITY_ORDERS_UNAVAILABLE').code;
  closed.send = expectProblem(await send(doctor, 'lab_request', lr1, laboratory.facilityId, 'order-route-lab-attestation-v1'),
    423, 'CROSS_FACILITY_ORDERS_UNAVAILABLE').code;
  closed.accept = expectProblem(await call(lab, labAdmin, 'POST', `/lab/order-routes/${randomUUID()}/accept`,
    { expectedVersion: 1, patientIdentifier: { kind: 'health_id', value: patient.hid } }, { key: freshKey('accept') }),
  423, 'CROSS_FACILITY_ORDERS_UNAVAILABLE').code;
  const closedIncoming = expectStatus(await call(lab, labAdmin, 'GET', '/lab/order-routes?view=incoming'), 200, 'closed incoming');
  // Item 4 (0089): the reviewed, listed laboratory receives whatever the switch says; nothing waits or is held there yet.
  assert.deepEqual(closedIncoming, { items: [], receives: true, routesHere: { waiting: false, held: false },
    crossFacilityOrders: false, crossFacilityWork: true });
  closed.incoming = closedIncoming;
  const closedWorkList = expectStatus(await call(lab, labAdmin, 'GET', '/lab/work-items'), 200, 'closed work list');
  assert.deepEqual([closedWorkList.receives, closedWorkList.routesHere, closedWorkList.crossFacilityOrders],
    [true, { waiting: false, held: false }, false]);
  const closedList = expectStatus(await ehrCall(doctor, 'GET', `${enc}/lab-requests`), 200, 'closed list');
  assert.equal(closedList.crossFacilityOrders, false);
  closed.labRequestList = { crossFacilityOrders: false, orderRoute: closedList.items[0].orderRoute };
  const closedAvailability = expectStatus(await http(identity, 'GET', '/identity/provider-enrollments/availability'), 200,
    'availability');
  assert.deepEqual(closedAvailability, { open: true, crossFacilityOrders: false });
  closed.availability = closedAvailability;
  evidence.closed = closed;
  step('closed: directory, attestation, send and accept 423; Incoming empty with crossFacilityOrders false');

  // ── 2. Support opens orders between facilities ──
  await setControl('cross_facility_orders_enabled', true);
  assert.deepEqual(expectStatus(await http(identity, 'GET', '/identity/provider-enrollments/availability'), 200, 'availability'),
    { open: true, crossFacilityOrders: true });
  step('opened by support through POST /admin/controls');

  // ── 3. Directory ──
  const search = (who, kind, query) => call(identity, who, 'GET',
    `/identity/order-destinations?kind=${kind}&query=${encodeURIComponent(query)}`);
  const found = expectStatus(await search(doctor, 'laboratory', 'Verifier Laboratory'), 200, 'directory').items;
  assert.deepEqual(found.map(item => item.facilityId), [laboratory.facilityId],
    'Only the reviewed, listed laboratory may be found (not the pending one, nor the one checked as Other)');
  assert.deepEqual(Object.keys(found[0]).sort(), ['facilityId', 'facilityName', 'newOnHealthId', 'organizationName',
    'registeredAddress']);
  assert.equal(found[0].registeredAddress, laboratory.address);
  assert.equal(found[0].newOnHealthId, true);
  assert.deepEqual(expectStatus(await search(doctor, 'laboratory', 'Verifier Hospital'), 200, 'hospital search').items, []);
  assert.deepEqual(expectStatus(await search(doctor, 'pharmacy', 'Verifier Pharmacy'), 200, 'pharmacy search').items
    .map(item => item.facilityId), [pharmacyFacility.facilityId]);
  expectProblem(await search(doctor, 'laboratory', 'Ve'), 400, 'ORDER_DESTINATION_QUERY_INVALID');
  expectProblem(await search(labAdmin, 'laboratory', 'Verifier'), 403, 'PERMISSION_DENIED');
  // Support lists the laboratory checked as Other, then unlists it again.
  const listOther = listed => adminCall('POST', `/admin/facilities/${otherLab.facilityId}/order-destination`,
    { listed, reason: listed ? 'Checked the laboratory by phone with its registered contact' : 'Listing withdrawn for the verifier' });
  const summaryOther = expectStatus(await adminCall('GET', `/admin/facilities/${otherLab.facilityId}/order-route-summary`), 200,
    'summary');
  assert.deepEqual(summaryOther.listed, { value: false, byDefault: true, reason: null, setAt: null });
  // Item 4 (0089): what the facility is as a destination, beside the listing (D6), with no verification method (D7).
  assert.deepEqual(summaryOther.destination, { receivingTypes: ['laboratory'], review: 'reviewed' });
  // D18 (0091): support's counts of the orders it couldn't complete, merged in after C20's keys, and the served signal.
  assert.deepEqual(Object.keys(summaryOther).sort(), ['cannotComplete', 'counterparts', 'destination', 'facilityId', 'listed',
    'notCompleted', 'receivedAcceptedLifetime', 'receivedPatientsLifetime']);
  assert.deepEqual([summaryOther.notCompleted, summaryOther.cannotComplete], [{ last30Days: 0, soonAfterAcceptance: 0,
    afterSevenDays: 0, laterReportedWrongPatient: 0, byReason: {} }, true]);
  const destinationOf = async target => expectStatus(await adminCall('GET',
    `/admin/facilities/${target.facilityId}/order-route-summary`), 200, `summary ${target.label}`).destination;
  const destinations = { laboratory: await destinationOf(laboratory), pharmacy: await destinationOf(pharmacyFacility),
    hospital: await destinationOf(hospital), pendingLaboratory: await destinationOf(pendingLab), checkedAsOther: summaryOther.destination };
  assert.deepEqual(destinations, { laboratory: { receivingTypes: ['laboratory'], review: 'reviewed' },
    pharmacy: { receivingTypes: ['pharmacy'], review: 'reviewed' }, hospital: { receivingTypes: [], review: 'reviewed' },
    pendingLaboratory: { receivingTypes: ['laboratory'], review: 'pending' },
    checkedAsOther: { receivingTypes: ['laboratory'], review: 'reviewed' } });
  // Whether the laboratory checked as Other receives (B1): not until support lists it, and not after it unlists it,
  // on its work list and Incoming alike, whatever the switches say; nothing waits or is held there.
  const receivingAtOther = async label => {
    const workList = expectStatus(await call(lab, otherLabAdmin, 'GET', '/lab/work-items'), 200, `other work list ${label}`);
    const incomingList = expectStatus(await call(lab, otherLabAdmin, 'GET', '/lab/order-routes?view=incoming'), 200,
      `other incoming ${label}`);
    assert.deepEqual(workList.routesHere, { waiting: false, held: false }, label);
    assert.deepEqual(incomingList.routesHere, { waiting: false, held: false }, label);
    assert.equal(workList.receives, incomingList.receives, label);
    return workList.receives;
  };
  const otherReceives = { unlistedByDefault: await receivingAtOther('before listing') };
  // The pending laboratory's administrator may not read the work list or Incoming yet (the guard refuses the
  // missing permission), so neither says anything.
  const pendingWorkList = expectProblem(await call(lab, pendingLabAdmin, 'GET', '/lab/work-items'), 403, 'PERMISSION_DENIED',
    'pending laboratory work list');
  const pendingIncoming = expectProblem(await call(lab, pendingLabAdmin, 'GET', '/lab/order-routes?view=incoming'), 403,
    'PERMISSION_DENIED');
  for (const refusal of [pendingWorkList, pendingIncoming]) {
    assert(!('receives' in refusal) && !('routesHere' in refusal), JSON.stringify(refusal));
  }
  assert.equal(expectStatus(await listOther(true), 200, 'list other').listed, true);
  otherReceives.listedBySupport = await receivingAtOther('listed');
  assert.deepEqual(expectStatus(await search(doctor, 'laboratory', 'Verifier Laboratory'), 200, 'directory').items
    .map(item => item.facilityId).sort(), [laboratory.facilityId, otherLab.facilityId].sort());
  expectProblem(await listOther(true), 409, 'ORDER_ROUTE_DESTINATION_UNCHANGED');
  assert.equal(expectStatus(await listOther(false), 200, 'unlist other').listed, false);
  otherReceives.unlistedBySupport = await receivingAtOther('unlisted');
  assert.deepEqual(otherReceives, { unlistedByDefault: false, listedBySupport: true, unlistedBySupport: false });
  const summaryOtherAfter = expectStatus(await adminCall('GET', `/admin/facilities/${otherLab.facilityId}/order-route-summary`),
    200, 'summary after');
  assert.deepEqual([summaryOtherAfter.listed.value, summaryOtherAfter.listed.byDefault, summaryOtherAfter.destination],
    [false, false, { receivingTypes: ['laboratory'], review: 'reviewed' }]);
  assert.deepEqual(expectStatus(await search(doctor, 'laboratory', 'Verifier Laboratory'), 200, 'directory').items
    .map(item => item.facilityId), [laboratory.facilityId]);
  expectProblem(await adminCall('POST', `/admin/facilities/${hospital.facilityId}/order-destination`,
    { listed: true, reason: 'A hospital is not a destination' }), 404, 'ADMIN_FACILITY_NOT_FOUND');
  evidence.directory = { found: 'reviewed listed laboratory only', notFound: ['pending laboratory', 'laboratory checked as Other',
    'hospital'], registeredAddress: true, newOnHealthId: true, supportListed: 'found', supportUnlisted: 'gone',
    unchanged: 409, hospital: 404, queryTooShort: 400, labMember: 403 };
  evidence.contractFields = { destinations, receivesAtLaboratoryCheckedAsOther: otherReceives,
    pendingLaboratory: { workList: `403 ${pendingWorkList.code}`, incoming: `403 ${pendingIncoming.code}`, fields: 'none' },
    closedIncoming: { receives: true, routesHere: { waiting: false, held: false }, crossFacilityOrders: false } };
  step('directory: only reviewed, listed laboratories and pharmacies; support lists and unlists');

  // Synthetic values that must never reach a receiver before acceptance, a third facility or an audit row.
  const clinicalOnly = [clinicalNote, medicine.instructions];
  const identityValues = [patient.fullName, patient.hid, patient.id, patient.dob];
  const assertNone = (value, forbidden, label) => {
    const text = JSON.stringify(value);
    for (const item of forbidden) assert(!text.includes(item), `${label} carries ${item}`);
  };
  // A Health ID in the URL of a lookup GET (CODEX §26) is refused before the service does anything: 400
  // HEALTH_ID_NOT_ACCEPTED_IN_URL naming the POST, the value never repeated, nothing listed, and no service (nor
  // Identity, which the guard would ask) wrote a row for the request.
  const refusedInUrl = async (send, searchPath, label) => {
    const correlationId = `verifier-hid-in-url-${randomUUID()}`;
    const response = await send({ headers: { 'x-correlation-id': correlationId } });
    const problem = expectProblem(response, 400, 'HEALTH_ID_NOT_ACCEPTED_IN_URL', label);
    assert.equal(problem.correlationId, correlationId, label);
    assert(problem.detail.includes(`POST /api/v1/${searchPath}`), `${label}: ${problem.detail}`);
    assert(!('items' in problem), `${label} listed`);
    assertNone([problem, [...response.headers]], [patient.hid, patient.hid.toLowerCase(), patient.hid.slice(4)], label);
    assert.deepEqual(await one(`select (select count(*)::int from audit.events where correlation_id = $1) as audit,
      (select count(*)::int from auth.session_events where correlation_id = $1) as sessions`, [correlationId]),
    { audit: 0, sessions: 0 }, `${label} wrote rows`);
    return 'HEALTH_ID_NOT_ACCEPTED_IN_URL';
  };

  // ── 4. Send, with the clinician's attestation ──
  const attestation = expectStatus(await call(ehr, doctor, 'GET', '/ehr/order-route-attestation?kind=lab_request'), 200,
    'attestation text');
  assert.deepEqual(Object.keys(attestation).sort(), ['kind', 'text', 'version']);
  assert.equal(attestation.version, 'order-route-lab-attestation-v1');
  for (const slot of ['{patient}', '{orderingFacility}', '{receivingFacility}']) assert(attestation.text.includes(slot));
  assert.equal(await one(`select count(*)::int n from audit.events where action='ehr.order-route.attestation-text.read'
    and facility_id=$1 and patient_id is null`, [hospital.facilityId]).then(row => row.n), 1);
  // The DPO's new wording: the clinician must confirm the current text.
  await owner.query(`insert into ehr.order_route_attestation_texts (version, kind, text) select
      'order-route-lab-attestation-v2', 'lab_request', text || ' (verifier wording v2)'
    from ehr.order_route_attestation_texts where version='order-route-lab-attestation-v1'`);
  const sendProblems = {};
  sendProblems.outdated = expectProblem(await send(doctor, 'lab_request', lr1, laboratory.facilityId,
    'order-route-lab-attestation-v1'), 409, 'ORDER_ROUTE_ATTESTATION_OUTDATED').code;
  const labVersion = expectStatus(await call(ehr, doctor, 'GET', '/ehr/order-route-attestation?kind=lab_request'), 200,
    'attestation text').version;
  assert.equal(labVersion, 'order-route-lab-attestation-v2');
  sendProblems.otherKindText = expectProblem(await send(doctor, 'lab_request', lr1, laboratory.facilityId,
    'order-route-prescription-attestation-v1'), 400, 'ORDER_ROUTE_INVALID').code;
  sendProblems.notAgreed = expectProblem(await send(doctor, 'lab_request', lr1, laboratory.facilityId, labVersion,
    { body: { patientAgreed: false } }), 400, 'VALIDATION_FAILED').code;
  sendProblems.emergency = expectProblem(await send(doctor, 'lab_request', lr1, laboratory.facilityId, labVersion,
    { purpose: 'emergency' }), 403, 'PERMISSION_DENIED').code;
  for (const [label, target] of [['pendingLaboratory', pendingLab], ['laboratoryCheckedAsOther', otherLab],
    ['ownFacility', hospital], ['pharmacyForALabRequest', pharmacyFacility]]) {
    sendProblems[label] = expectProblem(await send(doctor, 'lab_request', lr1, target.facilityId, labVersion), 409,
      'ORDER_ROUTE_DESTINATION_INELIGIBLE', label).code;
  }
  assert.equal((await one('select count(*)::int n from ehr.order_routes')).n, 0, 'A refused send wrote a route');
  const sendKey = freshKey('send-lr1');
  const sent = expectStatus(await send(doctor, 'lab_request', lr1, laboratory.facilityId, labVersion, { key: sendKey }), 201,
    'send lab request');
  const route1 = sent.route;
  assert.equal(route1.effectiveState, 'sent');
  assert.deepEqual(route1.receivingFacility, { id: laboratory.facilityId, name: laboratory.name, available: true });
  assert.equal(Date.parse(route1.respondBy) - Date.parse(route1.createdAt), 7 * 24 * 3600 * 1000);
  assert.deepEqual(sent.order, { id: lr1.id, status: 'active', rowVersion: 2 });
  assert.equal(sent.replayed, false);
  assert.match(route1.reference, /^[0-9A-F]{8}$/);
  const replay = expectStatus(await send(doctor, 'lab_request', lr1, laboratory.facilityId, labVersion, { key: sendKey }), 201,
    'replay');
  assert.deepEqual([replay.route.id, replay.replayed], [route1.id, true]);
  sendProblems.keyReused = expectProblem(await send(doctor, 'lab_request', { ...lr1, rowVersion: 2 },
    pharmacyFacility.facilityId, labVersion, { key: sendKey }), 409, 'IDEMPOTENCY_KEY_REUSED').code;
  sendProblems.again = expectProblem(await send(doctor, 'lab_request', { ...lr1, rowVersion: 2 }, laboratory.facilityId,
    labVersion), 409, 'ORDER_ROUTE_ALREADY_SENT').code;
  sendProblems.thisFacilitysLab = expectProblem(await ehrCall(doctor, 'POST', `${enc}/lab-requests/${lr1.id}/lab-work-item`,
    { expectedRowVersion: 2 }, { key: freshKey('send-to-lab') }), 409, 'LAB_REQUEST_ROUTED').code;
  const stored = await one(`select state, patient_agreement, attestation_text_version, attested_by_name,
      attested_receiving_facility_name, orderer_licence_body, orderer_licence_number, clinical_information,
      respond_by - created_at as respond_window from ehr.order_routes where id=$1`, [route1.id]);
  assert.deepEqual({ ...stored, respond_window: undefined }, { state: 'sent', patient_agreement: 'clinician_attested',
    attestation_text_version: labVersion, attested_by_name: hospital.administratorName,
    attested_receiving_facility_name: laboratory.name, orderer_licence_body: 'MDCN', orderer_licence_number: 'MDCN/70011',
    clinical_information: clinicalNote, respond_window: undefined });
  // The send and its replay, each audited at A with the patient and the attestation.
  const sendAudit = await all(`select facility_id, patient_id, details from audit.events where action='ehr.order-route.send'
    and resource_id=$1 order by sequence_id`, [route1.id]);
  assert.deepEqual(sendAudit.map(row => [row.facility_id, row.patient_id, row.details.replayed]),
    [[hospital.facilityId, patient.id, false], [hospital.facilityId, patient.id, true]]);
  assert.deepEqual({ ...sendAudit[0].details, routeId: undefined }, { kind: 'lab_request', receivingFacilityId: laboratory.facilityId,
    attestationTextVersion: labVersion, patientAgreement: 'clinician_attested', replayed: false, routeId: undefined });
  const receivedAudit = await all(`select actor_type, facility_id, patient_id from audit.events
    where action='ehr.order-route.received' and resource_id=$1`, [route1.id]);
  assert.deepEqual(receivedAudit, [{ actor_type: 'system', facility_id: laboratory.facilityId, patient_id: null }]);
  const listed = expectStatus(await ehrCall(doctor, 'GET', `${enc}/lab-requests`), 200, 'lab requests');
  assert.equal(listed.crossFacilityOrders, true);
  // Item 3: this backend serves the wrong-patient report, so the website may ask the clinician to have an order ended
  // at the receiver before changing it (an earlier backend sends no such field).
  assert.equal(listed.wrongPatientReports, true);
  // D17: and the late correction (0090).
  assert.equal(listed.lateCorrection, true);
  assert.equal(listed.items.find(item => item.id === lr1.id).orderRoute.effectiveState, 'sent');
  evidence.send = { attestation: { read: 200, audited: 'no patient', outdated: 'ORDER_ROUTE_ATTESTATION_OUTDATED' },
    refusals: sendProblems, sent: { status: 201, state: 'sent', respondByDays: 7, draftActivated: true, replay: 'same route' },
    stored: { patientAgreement: 'clinician_attested', attestedBy: 'the sending doctor', receivingFacilityName: true },
    audit: { send: 'A, with the patient and the attestation', received: 'B, system, no patient' } };
  step('send: attestation required and current; ineligible destinations refused; sent at once');

  // What B sees at once: a preview, without the patient or the clinical information.
  const incoming = expectStatus(await call(lab, labAdmin, 'GET', '/lab/order-routes?view=incoming'), 200, 'incoming');
  assert.deepEqual([incoming.crossFacilityOrders, incoming.crossFacilityWork, incoming.items.length], [true, true, 1]);
  // Item 4: the laboratory receives, and an order waits there.
  assert.deepEqual([incoming.receives, incoming.routesHere], [true, { waiting: true, held: false }]);
  const preview = incoming.items[0];
  assert.deepEqual(Object.keys(preview).sort(), ['acceptLocked', 'attemptsLeft', 'effectiveState', 'id', 'orderer',
    'orderingFacilityName', 'priority', 'reference', 'respondBy', 'sentAt', 'specimenTypeCode', 'test', 'version']);
  assert.deepEqual([preview.id, preview.effectiveState, preview.orderingFacilityName, preview.attemptsLeft, preview.acceptLocked],
    [route1.id, 'sent', hospital.name, 5, false]);
  assert.deepEqual(preview.orderer, { name: hospital.administratorName, licenceBody: 'MDCN' });
  assert.deepEqual(preview.test, { codeSystem: labTest.testCodeSystem, code: labTest.testCode, name: labTest.testDisplay });
  assertNone(incoming, [...identityValues, ...clinicalOnly, 'MDCN/70011', lr1.id, encounter.id], 'Incoming');
  const previewDetail = expectStatus(await call(lab, labAdmin, 'GET', `/lab/order-routes/${route1.id}`), 200, 'route preview');
  assertNone(previewDetail, [...identityValues, ...clinicalOnly, 'MDCN/70011', lr1.id, encounter.id], 'route preview');
  assert.equal(previewDetail.patient, undefined);
  expectProblem(await call(lab, otherLabAdmin, 'GET', `/lab/order-routes/${route1.id}`), 404, 'ORDER_ROUTE_NOT_FOUND');
  expectProblem(await call(lab, pendingLabAdmin, 'GET', '/lab/order-routes?view=incoming'), 403, 'PERMISSION_DENIED');
  assert.deepEqual(expectStatus(await call(lab, otherLabAdmin, 'GET', '/lab/order-routes?view=incoming'), 200, 'other').items, []);
  evidence.preview = { keys: Object.keys(preview).sort(), patient: 'absent', clinicalInformation: 'absent',
    licenceNumber: 'absent', sourceIds: 'absent', otherLaboratory: 404, pendingLaboratory: 403 };
  step('B sees the preview at once, without the patient or the clinical information');

  // ── 5. The patient: the inbox (through Identity's runtime) and the sent-orders list ──
  const inbox = expectStatus(await patientCall(identity, 'GET', '/identity/me/notifications'), 200, 'inbox');
  const sentNotice = inbox.find(item => item.notificationCode === 'ORDER_ROUTE_SENT' && item.resourceId === route1.id);
  assert(sentNotice, `inbox: ${JSON.stringify(inbox)}`);
  assert.deepEqual([sentNotice.resourceType, sentNotice.metadata], ['order-route', { routeId: route1.id, kind: 'lab_request',
    orderingFacilityName: hospital.name, receivingFacilityName: laboratory.name }]);
  const read = expectStatus(await patientCall(identity, 'POST', `/identity/me/notifications/${sentNotice.id}/read`), 200, 'read');
  assert(read.readAt, 'read');
  const myRoutes = expectStatus(await patientCall(ehr, 'GET', '/ehr/me/order-routes'), 200, 'my routes');
  const myRoute = myRoutes.items.find(item => item.id === route1.id);
  assert(myRoute, JSON.stringify(myRoutes));
  const v2Text = (await one(`select text from ehr.order_route_attestation_texts where version=$1`, [labVersion])).text;
  assert.deepEqual([myRoute.effectiveState, myRoute.attestationTextVersion, myRoute.attestationText, myRoute.attestedByName,
    myRoute.orderingFacilityName, myRoute.receivingFacilityName, myRoute.receivingRegisteredAddress, myRoute.actions],
  ['sent', labVersion, v2Text, hospital.administratorName, hospital.name, laboratory.name, laboratory.address, ['withdraw']]);
  assert.deepEqual(myRoute.content, { testCodeSystem: labTest.testCodeSystem, testCode: labTest.testCode,
    testDisplay: labTest.testDisplay, priority: 'routine', specimenTypeCode: 'blood', clinicalInformation: clinicalNote,
    requestedAt: myRoute.content.requestedAt, ordererName: hospital.administratorName, ordererLicenceBody: 'MDCN',
    ordererLicenceNumber: 'MDCN/70011' });
  for (const action of ['approve', 'decline', 'accept']) {
    expectProblem(await patientCall(ehr, 'POST', `/ehr/me/order-routes/${route1.id}/${action}`, { expectedVersion: 1 }), 404);
  }
  evidence.patient = { inbox: { code: 'ORDER_ROUTE_SENT', names: 'ordering and receiving facility', markRead: 200,
    runtime: 'hid_identity_api_runtime' }, sentOrders: { attestationText: 'stored version', attestedBy: true,
    content: 'every field sent', actions: ['withdraw'] }, otherPatientActions: 404 };
  step('the patient is told in the inbox and sees the sent order with the attestation');

  // ── 6. Receive: identification at the counter ──
  const accept = (who, base, routeId, version, identifier, extra = {}) => call(base, who, 'POST',
    `/${base === lab ? 'lab' : 'pharmacy'}/order-routes/${routeId}/accept`,
    { expectedVersion: version, patientIdentifier: identifier, ...(extra.body ?? {}) }, { key: extra.key ?? freshKey('accept') });
  // A date of birth alone names no order (the counter may have picked another patient's row): it keeps the
  // order's 5 tries. With the order's reference it names this order and counts; another order's reference is
  // refused and counts nothing.
  const unnamed = expectProblem(await accept(labAdmin, lab, route1.id, 1, { kind: 'date_of_birth', value: '1990-01-01' }),
    409, 'ORDER_ROUTE_PATIENT_MISMATCH');
  assert.equal(unnamed.attemptsLeft, 5);
  expectProblem(await accept(labAdmin, lab, route1.id, 1, { kind: 'date_of_birth', value: '1990-01-01' },
    { body: { reference: 'FFFFFFFF' === route1.reference ? 'EEEEEEEE' : 'FFFFFFFF' } }), 409, 'ORDER_ROUTE_REFERENCE_MISMATCH');
  const mismatch = expectProblem(await accept(labAdmin, lab, route1.id, 1, { kind: 'date_of_birth', value: '1990-01-01' },
    { body: { reference: route1.reference.toLowerCase() } }), 409, 'ORDER_ROUTE_PATIENT_MISMATCH');
  assert.equal(mismatch.attemptsLeft, 4);
  assert.deepEqual(await all(`select outcome, identifies_route from ehr.order_route_accept_attempts where route_id = $1
    order by attempted_at`, [route1.id]), [{ outcome: 'mismatch', identifies_route: false },
    { outcome: 'mismatch', identifies_route: true }]);
  // Find by Health ID with the Health ID in the body (CODEX §26); a healthId in the GET's URL is refused.
  const byHealthId = expectStatus(await call(lab, labAdmin, 'POST', '/lab/order-routes/search',
    { view: 'incoming', healthId: patient.hid.toLowerCase() }), 200, 'by Health ID');
  assert.deepEqual(byHealthId.items.map(item => [item.id, item.attemptsLeft]), [[route1.id, 4]]);
  assert.deepEqual(expectStatus(await call(lab, labAdmin, 'POST', '/lab/order-routes/search',
    { view: 'incoming', healthId: healthIdOf() }), 200, 'other Health ID').items, []);
  expectProblem(await call(lab, labAdmin, 'POST', '/lab/order-routes/search', { view: 'incoming' }), 400, 'VALIDATION_FAILED');
  const labUrlRefusal = await refusedInUrl(extra => call(lab, labAdmin, 'GET',
    `/lab/order-routes?view=incoming&healthId=${patient.hid.toLowerCase()}`, undefined, extra), 'lab/order-routes/search',
  'Lab GET with a Health ID');
  await refusedInUrl(extra => call(lab, labAdmin, 'GET', '/lab/order-routes?healthId=', undefined, extra),
    'lab/order-routes/search', 'Lab GET with an empty healthId');
  expectProblem(await accept(labAdmin, lab, route1.id, 1, { kind: 'date_of_birth', value: '1987-02-30' }), 400,
    'ORDER_ROUTE_INVALID');
  const acceptKey = freshKey('accept-lr1');
  const accepted = expectStatus(await accept(labAdmin, lab, route1.id, 1,
    { kind: 'health_id', value: `  ${patient.hid.toLowerCase()} ` }, { key: acceptKey }), 201, 'accept');
  assert.deepEqual(accepted.patient, { fullName: patient.fullName, sex: patient.sex, dateOfBirth: patient.dob,
    healthIdLast4: patient.hid.slice(-4) });
  assert.deepEqual([accepted.route.effectiveState, accepted.clinicalInformation, accepted.orderer, accepted.replayed],
    ['accepted', clinicalNote, { licenceBody: 'MDCN', licenceNumber: 'MDCN/70011' }, false]);
  assertNone(accepted, [patient.hid, patient.id, lr1.id, encounter.id], 'acceptance');
  const acceptedAgain = expectStatus(await accept(labAdmin, lab, route1.id, 1,
    { kind: 'health_id', value: `  ${patient.hid.toLowerCase()} ` }, { key: acceptKey }), 201, 'accept replay');
  assert.deepEqual([acceptedAgain.workItemId, acceptedAgain.replayed], [accepted.workItemId, true]);
  expectProblem(await accept(labAdmin, lab, route1.id, 2, { kind: 'health_id', value: patient.hid }), 409,
    'ORDER_ROUTE_NOT_PENDING');
  const fullDetail = expectStatus(await call(lab, labAdmin, 'GET', `/lab/order-routes/${route1.id}`), 200, 'route detail');
  assert.deepEqual([fullDetail.clinicalInformation, fullDetail.patient?.healthIdLast4, fullDetail.workItemId],
    [clinicalNote, patient.hid.slice(-4), accepted.workItemId]);
  assert.deepEqual(await all(`select facility_id, patient_id from audit.events where action='ehr.order-route.accepted'
    and resource_id=$1`, [route1.id]), [{ facility_id: hospital.facilityId, patient_id: patient.id }]);
  assert.deepEqual(await all(`select outcome, patient_id from audit.events where action='lab.order-route.accept'
    and resource_id=$1 order by occurred_at, sequence_id`, [route1.id]),
  [{ outcome: 'denied', patient_id: null }, { outcome: 'denied', patient_id: null },
    { outcome: 'success', patient_id: patient.id }, { outcome: 'success', patient_id: patient.id }]);
  evidence.receive = { wrongDateOfBirthAlone: { status: 409, attemptsLeft: 5 },
    wrongDateOfBirthWithReference: { status: 409, attemptsLeft: 4 }, otherReference: 'ORDER_ROUTE_REFERENCE_MISMATCH',
    findByHealthId: 'POST search (body)', healthIdInGetUrl: labUrlRefusal,
    invalidDate: 400, accepted: { status: 201, patient: 'name, sex, date of birth, Health ID last 4',
      clinicalInformation: 'after acceptance', licenceNumber: 'after acceptance' }, replay: 'same work item',
    acceptedAgain: 'ORDER_ROUTE_NOT_PENDING', audit: { mismatch: 'denied, no patient', accepted: 'with the patient' } };
  step('accept: the right Health ID or date of birth, a work item bound to the route');

  // ── A second laboratory member, invited through P4b; no consent grant for the patient ──
  let invitations = 0;
  const invited = async (admin, host, facilityId, person) => {
    invitations += 1;
    const before = invitationEmails.length;
    const answer = expectStatus(await call(identity, admin, 'POST', '/identity/staff-invitations',
      { ...person, attested: true, currentPassword: password }, { key: freshKey('invite') }), 201, `invite ${person.email}`);
    assert.equal(answer.deliveryOutcome, 'accepted');
    const sentEmail = invitationEmails[before];
    assert(sentEmail, 'invitation email');
    const opened = expectStatus(await http(identity, 'POST', '/identity/staff-invitations/open', { origin: appOrigin,
      forwardedFor: `198.51.150.${invitations}`, body: { invitationId: sentEmail.invitationId, token: sentEmail.token,
        turnstileAction: 'staff-invitation' } }), 200, 'open invitation');
    assert.equal(opened.accountCase, 'new');
    const response = await http(identity, 'POST', '/identity/staff-invitations/open', { origin: appOrigin,
      forwardedFor: `198.51.151.${invitations}`, body: { invitationId: sentEmail.invitationId, token: sentEmail.token,
        turnstileAction: 'staff-invitation' } });
    const invitationCookie = response.cookies.find(value => value.startsWith('hid_staff_invitation='));
    expectStatus(await http(identity, 'POST', '/identity/staff-invitations/accept', { origin: appOrigin, cookie: invitationCookie,
      body: { password } }), 200, 'accept invitation');
    return signInStaff(person.email, host, facilityId, { name: person.name });
  };
  const labMember = await invited(labAdmin, HOSTS.lab, laboratory.facilityId, { name: 'Gbenga Labmember',
    email: synthetic('lab-member'), role: 'lab', licenceBody: 'MLSCN', licenceNumber: 'MLSCN/80011' });
  assert.equal((await one(`select count(*)::int n from identity.consent_grants grant_row
    join identity.staff_facility_memberships membership on membership.id = grant_row.membership_id
    where membership.account_id=$1`, [labMember.accountId])).n, 0, 'the invited member holds no consent grant');

  // ── 6b. Work at B under the route alone ──
  const labCall = (who, method, path, body, extra) => call(lab, who, method, `/lab${path}`, body, extra);
  const now = () => new Date().toISOString();
  const workList = expectStatus(await labCall(labMember, 'GET', '/work-items'), 200, 'work list');
  assert.deepEqual([workList.crossFacilityOrders, workList.crossFacilityWork], [true, true]);
  // Item 4: the accepted order is held here; none waits.
  assert.deepEqual([workList.receives, workList.routesHere], [true, { waiting: false, held: true }]);
  evidence.contractFields.atTheLaboratory = { incomingAfterSend: incoming.routesHere, workListAfterAcceptance: workList.routesHere };
  const routedItem = workList.items.find(item => item.id === accepted.workItemId);
  assert(routedItem, `work list: ${JSON.stringify(workList)}`);
  assert.equal('sourceEhrOrderId' in routedItem, false, 'a routed row must not carry the other facility\'s order id');
  // Item 3: the card carries the route's version as a number (the wrong-patient report's expectedVersion) and
  // endedKind, null while the route is live.
  assert.deepEqual(routedItem.orderRoute, { id: route1.id, reference: route1.reference, effectiveState: 'accepted',
    access: 'work', version: accepted.route.version, endedKind: null, orderingFacilityName: hospital.name,
    ordererName: hospital.administratorName, ordererLicence: { body: 'MDCN', number: 'MDCN/70011' } });
  assert.equal(typeof routedItem.orderRoute.version, 'number');
  assert.deepEqual(routedItem.patient, { fullName: patient.fullName, sex: patient.sex, dateOfBirth: patient.dob,
    healthIdLast4: patient.hid.slice(-4) });
  assertNone(routedItem, [patient.hid, lr1.id, encounter.id], 'routed work row');
  // The list showed the patient's identity, so it names the patient in the audit (ids only, basis order-route).
  const listRows = await all(`select patient_id, actor_account_id, resource_type, details from audit.events
    where action = 'lab.work-item.list' and facility_id = $1 and actor_account_id = $2`,
  [laboratory.facilityId, labMember.accountId]);
  assert.deepEqual(listRows.map(row => [row.patient_id, row.resource_type, row.details.basis, row.details.orderRouteIds]),
    [[patient.id, 'lab-work-item', 'order-route', [route1.id]]], JSON.stringify(listRows));
  assertNone(listRows, [patient.fullName, patient.dob, patient.hid], 'work-list audit');
  evidence.workListAudit = { rowsNamingThePatient: listRows.length, basis: 'order-route', idsOnly: true };
  expectStatus(await labCall(labMember, 'GET', `/work-items/${accepted.workItemId}`), 200, 'routed item');
  const accession = expectStatus(await labCall(labMember, 'POST', `/work-items/${accepted.workItemId}/accession`,
    { requirements: [{ specimenType: 'blood' }], reason: 'Synthetic accession of an order from another facility' },
  { key: freshKey('accession') }), 201, 'accession');
  let specimen = accession.specimens[0];
  specimen = expectStatus(await labCall(labMember, 'POST', `/accessions/${accession.id}/specimens/${specimen.id}/collect`,
    { expectedVersion: specimen.version, collectedAt: now() }, { key: freshKey('collect') }), 201, 'collect');
  specimen = expectStatus(await labCall(labMember, 'POST', `/accessions/${accession.id}/specimens/${specimen.id}/receive`,
    { expectedVersion: specimen.version, receivedAt: now() }, { key: freshKey('receive') }), 201, 'receive');
  let execution = expectStatus(await labCall(labMember, 'POST', `/specimens/${specimen.id}/executions`,
    { expectedSpecimenVersion: specimen.version, startedAt: now(), reason: 'Synthetic run of a routed order' },
  { key: freshKey('execution') }), 201, 'execution');
  execution = expectStatus(await labCall(labMember, 'POST', `/executions/${execution.id}/complete`,
    { expectedVersion: execution.version, completedAt: now() }, { key: freshKey('complete') }), 201, 'complete');
  const entered = expectStatus(await labCall(labMember, 'POST', `/executions/${execution.id}/results`,
    { expectedExecutionVersion: execution.version, resultType: 'numeric', numericValue: 6.8, unit: '%',
      referenceRange: '4.0-5.6', abnormalFlag: 'high' }, { key: freshKey('result') }), 201, 'result');
  const resultId = entered.id ?? entered.result?.id;
  assert(resultId, `result answer: ${JSON.stringify(entered)}`);
  expectStatus(await labCall(labAdmin, 'POST', `/results/${resultId}/verify`, { expectedResultVersion: 1, occurredAt: now(),
    reason: 'Verified by a second laboratory member' }, { key: freshKey('verify') }), 201, 'verify');
  expectStatus(await labCall(labAdmin, 'POST', `/results/${resultId}/release`, { expectedResultVersion: 1, occurredAt: now(),
    reason: 'Released to the ordering facility' }, { key: freshKey('release') }), 201, 'release');
  // Each row's route: orderRouteId on a command's row, orderRouteIds on the work list's row naming the patient.
  const basisRows = await all(`select action, details->>'basis' as basis,
      coalesce(details->>'orderRouteId', case when jsonb_array_length(details->'orderRouteIds') = 1
        then details->'orderRouteIds'->>0 end) as route_id
    from audit.events where actor_account_id=$1 and facility_id=$2 and action like 'lab.%' and action not like 'lab.order-route.%'
    order by sequence_id`, [labMember.accountId, laboratory.facilityId]);
  assert(basisRows.length >= 5 && basisRows.every(row => row.basis === 'order-route' && row.route_id === route1.id),
    `basis rows: ${JSON.stringify(basisRows)}`);
  evidence.work = { member: 'invited lab, no consent grant', workList: { card: 'route, access work, orderer licence',
    patient: 'name, sex, date of birth, Health ID last 4', sourceEhrOrderId: 'absent' },
  chain: ['accession', 'collect', 'receive', 'execution', 'complete', 'result', 'verify (administrator)', 'release (administrator)'],
  auditBasis: `order-route on ${basisRows.length} rows` };
  step('B works the order under the route alone, by a member without a consent grant');

  // ── 6c. Never beyond the order: the route opens only its own work item. Since 0133 (ORD-2) B's lab staff work on
  // B's own work items (no route) of the same patient without a grant, on the own-work basis: every row they write or
  // read of that item's chain is recorded with basis own-work, never with the route's basis or id ──
  const ownItem = randomUUID();
  await owner.query('set session_replication_role = replica');
  try {
    await owner.query(`insert into lab.work_items (id, patient_id, facility_id, ordering_facility_id, source_ehr_order_id,
        source_ehr_order_version, source_encounter_id, status, priority, test_code_system, test_code, test_name,
        clinical_indication, requested_by, requested_at, accepted_by, accepted_by_membership_id, idempotency_key,
        request_sha256, correlation_id)
      select $1, item.patient_id, item.facility_id, item.facility_id, gen_random_uuid(), 1, gen_random_uuid(), 'accepted',
        'routine', 'http://loinc.org', '2345-7', 'Synthetic own glucose test', null, item.accepted_by, clock_timestamp(),
        item.accepted_by, item.accepted_by_membership_id, $3, repeat('a', 64), item.correlation_id
        from lab.work_items item where item.id=$2`, [ownItem, accepted.workItemId, `verifier-own-${ownItem}`]);
  } finally {
    await owner.query('set session_replication_role = origin');
  }
  const ownWorkFrom = (await one('select coalesce(max(sequence_id), 0)::text as at from audit.events')).at;
  const ownList = expectStatus(await labCall(labMember, 'GET', '/work-items'), 200, 'work list');
  const ownListed = ownList.items.find(item => item.id === ownItem);
  assert(ownListed, 'B\'s own row of the same patient is not listed to its lab member (0133 own work)');
  assert.equal(ownListed.orderRoute, undefined, 'the route card on an own row');
  const answer = response => `${response.status} ${response.body?.code ?? ''}`.trim();
  const ownRead = expectStatus(await labCall(labMember, 'GET', `/work-items/${ownItem}`), 200, 'own item read (own work)');
  const ownAccession = expectStatus(await labCall(labMember, 'POST', `/work-items/${ownItem}/accession`,
    { requirements: [{ specimenType: 'blood' }], reason: 'Synthetic own accession at B' }, { key: freshKey('accession') }),
  201, 'own accession (own work)');
  const ownSpecimen = ownAccession.specimens[0];
  const ownChain = {
    workItem: answer({ status: 200, body: ownRead }), accession: '201',
    accessionRead: answer(await labCall(labMember, 'GET', `/accessions/${ownAccession.id}`)),
    specimens: answer(await labCall(labMember, 'GET', `/accessions/${ownAccession.id}/specimens`)),
    collect: answer(await labCall(labMember, 'POST', `/accessions/${ownAccession.id}/specimens/${ownSpecimen.id}/collect`,
      { expectedVersion: ownSpecimen.version, collectedAt: now() }, { key: freshKey('collect') })),
    executions: answer(await labCall(labMember, 'GET', `/specimens/${ownSpecimen.id}/executions`)),
  };
  assert.deepEqual(ownChain, { workItem: '200', accession: '201', accessionRead: '200', specimens: '200', collect: '201',
    executions: '200' }, 'B\'s lab member works its own row on the own-work basis');
  assert.equal((await one('select status from lab.specimens where id=$1', [ownSpecimen.id])).status, 'collected');
  // Every row naming the own item's chain: basis own-work and the patient, never the route's basis or id.
  const ownRows = await all(`select action, patient_id, details->>'basis' as basis, details ? 'orderRouteId' as route_id,
      details ? 'orderRouteIds' as route_ids
    from audit.events where sequence_id > $1::bigint and actor_account_id = $2 and facility_id = $3 and action like 'lab.%'
      and (resource_id in ($4, $5, $6) or details->'workItemIds' ? $4::text)
    order by sequence_id`, [ownWorkFrom, labMember.accountId, laboratory.facilityId, ownItem, ownAccession.id, ownSpecimen.id]);
  assert(ownRows.length >= 6 && ownRows.every(row => row.basis === 'own-work' && row.patient_id === patient.id
    && !row.route_id && !row.route_ids), `own-work rows: ${JSON.stringify(ownRows)}`);
  const beyond = { ...ownChain, auditBasis: `own-work on ${ownRows.length} rows, never the route's` };
  // The administrator (no receive permission, so no own work) gains the patient's consent at B (9b relies on it).
  await approvedAccess(labAdmin, 'write_records');
  // The laboratory reads nothing of the ordering facility's record.
  const labReadsEhr = await call(ehr, labAdmin, 'GET', `/ehr/patients/${patient.id}${enc}/lab-requests/${lr1.id}`);
  assert([403, 404].includes(labReadsEhr.status), `B read A's lab request: ${labReadsEhr.status}`);
  evidence.beyondTheOrder = { ...beyond, listedToMember: 'own work (0133)', ehrRecordOfA: labReadsEhr.status };
  step('the route opens only its own item: B\'s own row of the patient is B\'s own work (0133, never on the route\'s '
    + 'basis); the ordering facility\'s record stays closed');

  // ── 7. The result comes back to the ordering record ──
  const routeViews = expectStatus(await ehrCall(doctor, 'GET', routesPath('lab_request', lr1.id)), 200, 'order routes');
  const view = routeViews.items[0];
  assert.equal(view.effectiveState, 'completed');
  assert.deepEqual(view.results.map(item => [item.kind, Number(item.numericValue), item.unit, item.abnormalFlag,
    item.referenceRange, item.test.code]), [['released', 6.8, '%', 'high', '4.0-5.6', labTest.testCode]]);
  assert.deepEqual(view.attestation, { textVersion: labVersion, attestedByName: hospital.administratorName,
    attestedAt: route1.createdAt, receivingFacilityName: laboratory.name });
  assert.deepEqual(view.events.map(event => event.type), ['created', 'accepted', 'completed']);
  assertNone(view, [labMember.name, 'Gbenga', labMember.accountId], 'the ordering view');
  const windows = await one(`select (writes_end_at = access_ends_at) as same, access_ends_at = least(completed_at + interval '14 days',
      accepted_at + interval '45 days') as shortened from ehr.order_routes where id=$1`, [route1.id]);
  assert.deepEqual(windows, { same: true, shortened: true });
  const returnedAudit = await all(`select facility_id, patient_id from audit.events where action='ehr.order-route.result-returned'
    and resource_id=$1`, [route1.id]);
  assert.deepEqual(returnedAudit, [{ facility_id: hospital.facilityId, patient_id: patient.id }]);
  const releasedHere = await call(lab, doctor, 'GET', `/lab/ehr-orders/${lr1.id}/released-results`);
  assert.equal(releasedHere.status, 404, `released results at A: ${releasedHere.status}`);
  const thirdView = await call(ehr, thirdDoctor, 'GET', `/ehr/patients/${patient.id}${routesPath('lab_request', lr1.id)}`);
  assert([403, 404].includes(thirdView.status), `third facility: ${thirdView.status}`);
  const labViewsRoutes = await call(ehr, labAdmin, 'GET', `/ehr/patients/${patient.id}${routesPath('lab_request', lr1.id)}`);
  assert([403, 404].includes(labViewsRoutes.status), `B reads A's routes: ${labViewsRoutes.status}`);
  evidence.returned = { ordering: { state: 'completed', results: 1, attestation: true, events: ['created', 'accepted', 'completed'] },
    windows: 'least(completed + 14 days, accepted + 45 days)', auditAtA: 'result-returned with the patient',
    sameFacilityReleasedResults: 404, thirdFacility: thirdView.status, receiverReadsOrderingRoutes: labViewsRoutes.status };
  step('the result comes back to the ordering record; no one else reads it');

  // ── 8. Prescriptions ──
  const prescriptionVersion = expectStatus(await call(ehr, doctor, 'GET', '/ehr/order-route-attestation?kind=prescription'), 200,
    'prescription attestation').version;
  assert.equal(prescriptionVersion, 'order-route-prescription-attestation-v1');
  const pharmacyCall = (who, method, path, body, extra) => call(pharmacy, who, method, `/pharmacy${path}`, body, extra);
  const sendPrescription = async rx => expectStatus(await send(doctor, 'prescription', rx, pharmacyFacility.facilityId,
    prescriptionVersion), 201, 'send prescription').route;
  const acceptPrescription = (routeId, version, identifier) => accept(pharmacist, pharmacy, routeId, version, identifier,
    { body: { reason: 'Synthetic acceptance with the patient at the counter' } });
  const rx1 = await newPrescription('active', openEnded);
  const rxRoute1 = await sendPrescription(rx1);
  const rxIncoming = expectStatus(await pharmacyCall(pharmacist, 'GET', '/order-routes?view=incoming'), 200, 'pharmacy incoming');
  const pharmacyUrlRefusal = await refusedInUrl(extra => pharmacyCall(pharmacist, 'GET',
    `/order-routes?view=incoming&healthId=${patient.hid}`, undefined, extra), 'pharmacy/order-routes/search',
  'Pharmacy GET with a Health ID');
  assert.deepEqual([rxIncoming.receives, rxIncoming.routesHere], [true, { waiting: true, held: false }]);
  const rxPreview = rxIncoming.items.find(item => item.id === rxRoute1.id);
  assert.deepEqual(rxPreview.medication, { codeSystem: medicine.medicationCodeSystem, code: medicine.medicationCode,
    display: medicine.medicationDisplay });
  assertNone(rxIncoming, [...identityValues, medicine.instructions, 'MDCN/70011', rx1.id, encounter.id], 'pharmacy Incoming');
  expectProblem(await accept(pharmacist, pharmacy, rxRoute1.id, 1, { kind: 'date_of_birth', value: patient.dob }), 400,
    'VALIDATION_FAILED', 'a pharmacy acceptance without its reason');
  const rxAccepted = expectStatus(await acceptPrescription(rxRoute1.id, 1, { kind: 'date_of_birth', value: patient.dob }), 201,
    'pharmacy accept');
  assert.deepEqual([rxAccepted.instructions, rxAccepted.patient.healthIdLast4], [medicine.instructions, patient.hid.slice(-4)]);
  const rxWorkList = expectStatus(await pharmacyCall(pharmacist, 'GET', '/work-items'), 200, 'pharmacy work list');
  assert.deepEqual([rxWorkList.receives, rxWorkList.routesHere], [true, { waiting: false, held: true }]);
  evidence.contractFields.atThePharmacy = { incomingAfterSend: rxIncoming.routesHere, workListAfterAcceptance: rxWorkList.routesHere };
  const rxItem = expectStatus(await pharmacyCall(pharmacist, 'GET', `/work-items/${rxAccepted.workItemId}`), 200, 'rx item');
  assert.equal(rxItem.orderRoute.access, 'work');
  assert.equal('sourceEhrPrescriptionId' in rxItem || 'sourceEncounterId' in rxItem, false);
  // The doctor changes the prescription after acceptance: the route is cancelled, dispensing refused, reads kept 7 days.
  const rxNow = expectStatus(await ehrCall(doctor, 'GET', `${enc}/prescriptions/${rx1.id}`), 200, 'rx read');
  assert.equal(rxNow.orderRoute.effectiveState, 'accepted');
  expectStatus(await ehrCall(doctor, 'PATCH', `${enc}/prescriptions/${rx1.id}`, { expectedRowVersion: Number(rxNow.rowVersion),
    changeReason: 'Synthetic change of frequency', frequency: 'once daily' }), 200, 'rx change');
  const rxAfterChange = expectStatus(await ehrCall(doctor, 'GET', routesPath('prescription', rx1.id)), 200, 'rx routes').items[0];
  assert.deepEqual([rxAfterChange.effectiveState, rxAfterChange.endedKind], ['cancelled', 'order_changed']);
  const rxRefused = await pharmacyCall(pharmacist, 'POST', `/work-items/${rxAccepted.workItemId}/dispensings`,
    { expectedWorkItemVersion: Number(rxItem.version), quantityDispensed: 60, quantityUnit: 'tablet',
      reason: 'Synthetic dispensing at the counter' }, { key: freshKey('dispense') });
  assert.equal(rxRefused.status, 409, `dispensing a cancelled route: ${JSON.stringify(rxRefused.body)}`);
  assert(['ORDER_ROUTE_CLOSED', 'PHARMACY_PRESCRIPTION_NOT_DISPENSABLE'].includes(rxRefused.body.code), rxRefused.body.code);
  const rxCancelledRead = expectStatus(await pharmacyCall(pharmacist, 'GET', `/work-items/${rxAccepted.workItemId}`), 200,
    'cancelled read');
  assert.deepEqual([rxCancelledRead.orderRoute.effectiveState, rxCancelledRead.orderRoute.access], ['cancelled', 'read']);
  const cancelledWindow = await one(`select writes_end_at <= clock_timestamp() as writes_closed,
      access_ends_at between clock_timestamp() + interval '6 days 23 hours' and clock_timestamp() + interval '7 days' as reads_7_days
    from ehr.order_routes where id=$1`, [rxRoute1.id]);
  assert.deepEqual(cancelledWindow, { writes_closed: true, reads_7_days: true });
  // A second prescription: accepted, dispensed and reversed; both come back.
  const rx2 = await newPrescription('active', openEnded);
  const rxRoute2 = await sendPrescription(rx2);
  const rx2Accepted = expectStatus(await acceptPrescription(rxRoute2.id, 1, { kind: 'health_id', value: patient.hid }), 201,
    'accept rx2');
  const rx2Item = expectStatus(await pharmacyCall(pharmacist, 'GET', `/work-items/${rx2Accepted.workItemId}`), 200, 'rx2 item');
  const dispensed = expectStatus(await pharmacyCall(pharmacist, 'POST', `/work-items/${rx2Accepted.workItemId}/dispensings`,
    { expectedWorkItemVersion: Number(rx2Item.version), quantityDispensed: 60, quantityUnit: 'tablet',
      reason: 'Synthetic dispensing at the counter' }, { key: freshKey('dispense') }), 201, 'dispense');
  // The chart summary's medicines carry the same routes: rx1's was cancelled, rx2's completed. Only rx2's seven days are
  // counted, from its dispensing there, and only until that dispensing is reversed; rx1 may never have been dispensed.
  // (The length is written into the rows, because the prescription form's length is off here and it cannot be changed
  // afterwards.)
  await owner.query(`begin; set local session_replication_role = replica;
    update ehr.prescriptions set duration_value = 7, duration_unit = 'day' where id in ('${rx1.id}', '${rx2.id}'); commit;`);
  // The last word of each: true when no dispensing there stands any more (routeDispensingReversed), else no key (null, for
  // what nobody can tell, is below).
  const chartMedicines = async (expected, own = 'not_received') => {
    const { sections, leftOut } = expectStatus(await call(ehr, doctor, 'GET', `/ehr/patients/${patient.id}/chart-summary`), 200,
      'the chart summary after the outside pharmacy');
    const { items } = sections.medications;
    assert(!leftOut.some(part => part.section.startsWith('medications')), `left out: ${JSON.stringify(leftOut)}`);
    for (const [rx, state, passed, countedFrom, reversedThere] of expected) {
      const listed = expectStatus(await ehrCall(doctor, 'GET', `${enc}/prescriptions/${rx.id}`), 200, `the ${state} prescription`);
      const medicineItem = items.find(item => item.id === rx.id);
      assert.equal(medicineItem?.orderRoute?.effectiveState, state, `the ${state} medicine: ${JSON.stringify(medicineItem)}`);
      assert.deepEqual(medicineItem.orderRoute, listed.orderRoute, 'the route of the prescriptions list');
      assert.deepEqual([medicineItem.ownProgress.status, medicineItem.prescribedTimePassed, medicineItem.countedFrom],
        [own, passed, countedFrom], `the ${state} medicine: ${JSON.stringify(medicineItem)}`);
      assert.deepEqual(['routeDispensingReversed' in medicineItem, medicineItem.routeDispensingReversed],
        [reversedThere === true, reversedThere], `the ${state} medicine: ${JSON.stringify(medicineItem)}`);
    }
  };
  await chartMedicines([[rx1, 'cancelled', null, null], [rx2, 'completed', false, 'dispensed']]);
  const reversed = expectStatus(await pharmacyCall(pharmacist, 'POST', `/dispensings/${dispensed.id}/reversals`,
    { expectedDispensingVersion: Number(dispensed.version), reason: 'Synthetic reversal: wrong strength handed over' },
  { key: freshKey('reverse') }), 201, 'reverse');
  assert(reversed);
  const rx2View = expectStatus(await ehrCall(doctor, 'GET', routesPath('prescription', rx2.id)), 200, 'rx2 routes').items[0];
  assert.equal(rx2View.effectiveState, 'completed');
  assert.deepEqual(rx2View.dispensings.map(item => [item.kind, Number(item.quantityDispensed), item.quantityUnit,
    item.medication.display]), [['dispensed', 60, 'tablet', medicine.medicationDisplay],
    ['reversed', 60, 'tablet', medicine.medicationDisplay]]);
  // The route stays completed, and the patient no longer has the medicine: nothing is counted from it, and the summary
  // says so, whether or not the length can be counted. (Written into the row, and put back.)
  await chartMedicines([[rx1, 'cancelled', null, null], [rx2, 'completed', null, null, true]]);
  const rowOfRx2 = columns => owner.query(`begin; set local session_replication_role = replica;
    update ehr.prescriptions set ${columns} where id = '${rx2.id}'; commit;`);
  for (const columns of [`ends_on = '2099-01-01'`, 'ends_on = null, refills_allowed = 2', `refills_allowed = 0, status = 'on_hold'`,
    `status = 'active', duration_value = null, duration_unit = null`]) {
    await rowOfRx2(columns);
    await chartMedicines([[rx2, 'completed', null, null, true]]);
  }
  await rowOfRx2(`duration_value = 7, duration_unit = 'day'`);
  // More dispensings by the same route (reports as 0086 writes them: pharmacy-api records only one for a route today).
  // One that stands is enough, before or after the reversed one, and the length is counted from it.
  const report = (n, kind, minutesLater) => owner.query(`begin; set local session_replication_role = replica;
    insert into pharmacy.order_route_dispensing_reports (route_id, work_item_id, dispensing_id, reversal_id, kind,
        medication_display, quantity_dispensed, quantity_unit, occurred_at, performing_facility_id)
      select route_id, work_item_id, md5('synthetic dispensing ${n}')::uuid, ${kind === 'reversed' ? 'gen_random_uuid()' : 'null'},
        '${kind}', medication_display, quantity_dispensed, quantity_unit, occurred_at + interval '${minutesLater} minutes',
        performing_facility_id
        from pharmacy.order_route_dispensing_reports where dispensing_id = '${dispensed.id}' and kind = 'dispensed'; commit;`);
  await report(2, 'dispensed', 1);
  await chartMedicines([[rx2, 'completed', false, 'dispensed']]);
  await report(2, 'reversed', 2);
  await chartMedicines([[rx2, 'completed', null, null, true]]);
  await report(3, 'dispensed', -5);
  await chartMedicines([[rx2, 'completed', false, 'dispensed']]);
  await rowOfRx2('duration_value = null, duration_unit = null');
  await chartMedicines([[rx2, 'completed', null, null]]);
  await owner.query(`begin; set local session_replication_role = replica; delete from pharmacy.order_route_dispensing_reports
    where dispensing_id in (md5('synthetic dispensing 2')::uuid, md5('synthetic dispensing 3')::uuid); commit;`);
  await chartMedicines([[rx2, 'completed', null, null, true]]);
  // What came back cannot be read (the table is held): null, no other part of the chart is lost, and it ends in time. The
  // cancelled one has no key even then.
  const holder = await owner.connect();
  let heldChartMs;
  try {
    await holder.query('begin; lock table pharmacy.order_route_dispensing_reports in access exclusive mode');
    const started = performance.now();
    const held = expectStatus(await call(ehr, doctor, 'GET', `/ehr/patients/${patient.id}/chart-summary`), 200,
      'the chart summary while the reports are held');
    heldChartMs = Math.round(performance.now() - started);
    const heldItem = held.sections.medications.items.find(item => item.id === rx2.id);
    assert.deepEqual([heldItem.orderRoute.effectiveState, heldItem.prescribedTimePassed, heldItem.routeDispensingReversed],
      ['completed', null, null], `rx2 while the reports are held: ${JSON.stringify(heldItem)}`);
    const heldCancelled = held.sections.medications.items.find(item => item.id === rx1.id);
    assert(heldCancelled && !('routeDispensingReversed' in heldCancelled), `rx1 then: ${JSON.stringify(heldCancelled)}`);
    assert.deepEqual(held.leftOut, [], 'nothing is left out for it');
    assert(heldChartMs >= 2_000 && heldChartMs < 6_000, `the chart took ${heldChartMs} ms`);
  } finally {
    await holder.query('rollback');
    holder.release();
  }
  await rowOfRx2(`duration_value = 7, duration_unit = 'day'`);
  await chartMedicines([[rx2, 'completed', null, null, true]]);
  evidence.chartSummaryReversed = { kinds: ['counted length', 'end date', 'refills', 'on hold', 'no length'],
    dispensedAgain: 'no key, counted from the new one', oneOfTwoReversed: 'no key', reportsHeld: `null after ${heldChartMs} ms` };
  // Same-facility pull of a routed prescription is refused (the pharmacist role holds the permission).
  evidence.prescriptions = { preview: 'medicine, no patient or instructions', healthIdInGetUrl: pharmacyUrlRefusal,
    acceptNeedsReason: 400,
    accepted: 'date of birth; instructions after acceptance', changedAfterAcceptance: 'cancelled (order_changed)',
    dispensingAfterCancel: `409 ${rxRefused.body.code}`, readsKept: '7 days, access read', dispensedAndReversed: 'both reports',
    completed: true };
  const bothKinds = expectStatus(await patientCall(ehr, 'GET', '/ehr/me/order-routes'), 200, 'my routes').items;
  assert.deepEqual([...new Set(bothKinds.map(item => item.kind))].sort(), ['lab_request', 'prescription']);
  const rxMine = bothKinds.find(item => item.id === rxRoute2.id);
  assert.deepEqual([rxMine.receivingFacilityName, rxMine.attestationTextVersion, rxMine.content.medicationDisplay,
    rxMine.content.instructions], [pharmacyFacility.name, prescriptionVersion, medicine.medicationDisplay, medicine.instructions]);
  const sentNotices = expectStatus(await patientCall(identity, 'GET', '/identity/me/notifications?limit=100'), 200, 'inbox')
    .filter(item => item.notificationCode === 'ORDER_ROUTE_SENT').map(item => item.metadata.kind);
  assert(sentNotices.includes('lab_request') && sentNotices.includes('prescription'), 'the inbox lacks a kind');
  evidence.prescriptions.patientSeesBoth = { list: ['lab_request', 'prescription'], inbox: 'ORDER_ROUTE_SENT for each' };
  step('prescriptions: accepted, changed (cancelled, not dispensable), dispensed and reversed back to the ordering record');

  // ── 9. Decline, withdraw (a doctor with no consent), the patient's Stop, expiry, the lock ──
  const lr2 = await newLabRequest();
  const route2 = expectStatus(await send(doctor, 'lab_request', lr2, laboratory.facilityId, labVersion), 201, 'send lr2').route;
  expectStatus(await labCall(labAdmin, 'POST', `/order-routes/${route2.id}/decline`,
    { expectedVersion: 1, reason: 'test_not_offered' }), 200, 'decline');
  const declinedView = expectStatus(await ehrCall(doctor, 'GET', routesPath('lab_request', lr2.id)), 200, 'declined').items[0];
  assert.deepEqual([declinedView.effectiveState, declinedView.declineReason, declinedView.resendAllowed],
    ['declined', 'test_not_offered', true]);
  const route2b = expectStatus(await send(doctor, 'lab_request', { ...lr2, rowVersion: 2 }, laboratory.facilityId, labVersion),
    201, 'resend after decline').route;
  // A second doctor at the hospital, invited through P4b, holds no consent grant for the patient.
  const secondDoctor = await invited(doctor, HOSTS.ehr, hospital.facilityId, { name: 'Ibrahim Second', email: synthetic('doctor-2'),
    role: 'doctor', licenceBody: 'MDCN', licenceNumber: 'MDCN/80022' });
  const lr3 = await newLabRequest();
  const route3 = expectStatus(await send(doctor, 'lab_request', lr3, laboratory.facilityId, labVersion), 201, 'send lr3').route;
  expectProblem(await call(ehr, secondDoctor, 'GET', `/ehr/patients/${patient.id}${routesPath('lab_request', lr3.id)}`), 403,
    'CONSENT_REQUIRED');
  const otherPatientPath = `/ehr/patients/${otherPatient.id}${routesPath('lab_request', lr3.id)}/${route3.id}/withdraw`;
  expectProblem(await call(ehr, secondDoctor, 'POST', otherPatientPath, { expectedVersion: 1, reason: 'sent_in_error' }), 404,
    'ORDER_ROUTE_NOT_FOUND');
  assert.equal((await one('select state from ehr.order_routes where id=$1', [route3.id])).state, 'sent',
    'a withdrawal naming another patient changed the route');
  const withdrawn = expectStatus(await call(ehr, secondDoctor, 'POST',
    `/ehr/patients/${patient.id}${routesPath('lab_request', lr3.id)}/${route3.id}/withdraw`,
    { expectedVersion: 1, reason: 'sent_in_error' }), 200, 'withdraw');
  assert.deepEqual([withdrawn.route.effectiveState, withdrawn.route.endedKind], ['withdrawn', 'orderer']);
  assert.deepEqual(await all(`select patient_id from audit.events where action='ehr.order-route.withdraw' and resource_id=$1`,
    [route3.id]), [{ patient_id: patient.id }]);
  // The patient stops one before acceptance.
  const lr4 = await newLabRequest();
  const route4 = expectStatus(await send(doctor, 'lab_request', lr4, laboratory.facilityId, labVersion), 201, 'send lr4').route;
  const otherLogin = await http(identity, 'POST', '/auth/patient/login', { origin: appOrigin,
    body: { email: otherPatient.email, password, turnstileAction: 'patient-login' } });
  expectStatus(otherLogin, 200, 'other patient sign-in');
  expectProblem(await http(ehr, 'POST', `/ehr/me/order-routes/${route4.id}/withdraw`, { cookie: otherLogin.cookies.join('; '),
    origin: appOrigin, csrf: otherLogin.headers.get('x-csrf-token'), body: { expectedVersion: 1 } }), 404,
  'ORDER_ROUTE_NOT_FOUND', 'another patient\'s Stop');
  assert.deepEqual(expectStatus(await http(ehr, 'GET', '/ehr/me/order-routes', { cookie: otherLogin.cookies.join('; ') }), 200,
    'other patient list').items, [], 'another patient sees these orders');
  const stopped = expectStatus(await patientCall(ehr, 'POST', `/ehr/me/order-routes/${route4.id}/withdraw`, { expectedVersion: 1 }),
    200, 'Stop');
  assert.deepEqual([stopped.route.effectiveState, stopped.route.actions], ['withdrawn', []]);
  expectProblem(await patientCall(ehr, 'POST', `/ehr/me/order-routes/${route4.id}/withdraw`, { expectedVersion: 2 }), 409,
    'ORDER_ROUTE_NOT_PENDING');
  expectProblem(await accept(labAdmin, lab, route4.id, 2, { kind: 'health_id', value: patient.hid }), 409, 'ORDER_ROUTE_NOT_PENDING');
  expectProblem(await patientCall(ehr, 'POST', `/ehr/me/order-routes/${route1.id}/withdraw`, { expectedVersion: 3 }), 409,
    'ORDER_ROUTE_NOT_PENDING');
  assert.equal(expectStatus(await ehrCall(doctor, 'GET', routesPath('lab_request', lr4.id)), 200, 'stopped').items[0].endedKind,
    'patient');
  // Expiry: owner SQL moves a sent route 8 days back (the services' clock cannot be moved).
  const lr5 = await newLabRequest();
  const route5 = expectStatus(await send(doctor, 'lab_request', lr5, laboratory.facilityId, labVersion), 201, 'send lr5').route;
  const age = async (sql, values) => {
    await owner.query('set session_replication_role = replica');
    try { await owner.query(sql, values); } finally { await owner.query('set session_replication_role = origin'); }
  };
  await age(`update ehr.order_routes set created_at = created_at - interval '8 days', respond_by = respond_by - interval '8 days'
    where id=$1`, [route5.id]);
  assert(!expectStatus(await labCall(labAdmin, 'GET', '/order-routes?view=incoming'), 200, 'incoming').items
    .some(item => item.id === route5.id), 'an expired route is still in Incoming');
  expectProblem(await accept(labAdmin, lab, route5.id, 1, { kind: 'health_id', value: patient.hid }), 409, 'ORDER_ROUTE_EXPIRED');
  const myExpired = expectStatus(await patientCall(ehr, 'GET', '/ehr/me/order-routes'), 200, 'my routes').items
    .find(item => item.id === route5.id);
  assert.deepEqual([myExpired.effectiveState, myExpired.actions], ['expired', []]);
  const expiredView = expectStatus(await ehrCall(doctor, 'GET', routesPath('lab_request', lr5.id)), 200, 'expired').items[0];
  assert.deepEqual([expiredView.effectiveState, expiredView.resendAllowed], ['expired', true]);
  // Five wrong tries that name the order (a date of birth with its reference) lock that order there.
  const lr6 = await newLabRequest();
  const route6 = expectStatus(await send(doctor, 'lab_request', lr6, laboratory.facilityId, labVersion), 201, 'send lr6').route;
  const countdown = [];
  for (let attempt = 1; attempt <= 5; attempt += 1) {
    const wrong = await accept(labAdmin, lab, route6.id, 1, { kind: 'date_of_birth', value: `1991-01-0${attempt}` },
      { body: { reference: route6.reference } });
    assert.equal(wrong.status, 409);
    countdown.push(`${wrong.body.code}:${wrong.body.attemptsLeft}`);
  }
  assert.deepEqual(countdown, ['ORDER_ROUTE_PATIENT_MISMATCH:4', 'ORDER_ROUTE_PATIENT_MISMATCH:3', 'ORDER_ROUTE_PATIENT_MISMATCH:2',
    'ORDER_ROUTE_PATIENT_MISMATCH:1', 'ORDER_ROUTE_ACCEPT_LOCKED:0']);
  expectProblem(await accept(labAdmin, lab, route6.id, 2, { kind: 'health_id', value: patient.hid }), 409,
    'ORDER_ROUTE_ACCEPT_LOCKED');
  const lockedView = expectStatus(await ehrCall(doctor, 'GET', routesPath('lab_request', lr6.id)), 200, 'locked').items[0];
  assert.deepEqual([lockedView.effectiveState, lockedView.acceptLocked], ['sent', true]);
  assert.deepEqual(await all(`select facility_id, patient_id from audit.events where action='ehr.order-route.accept-locked'
    and resource_id=$1`, [route6.id]), [{ facility_id: hospital.facilityId, patient_id: patient.id }]);
  // The patient's deny directive is checked again at acceptance (SPEC-FINAL P15.1): one naming the laboratory,
  // written after the send (owner SQL; no route writes directives), refuses the acceptance and writes nothing;
  // a superseding inactive version ends it (directives are append-only).
  const lrDeny = await newLabRequest();
  const routeDeny = expectStatus(await send(doctor, 'lab_request', lrDeny, laboratory.facilityId, labVersion), 201, 'send lrDeny').route;
  const directive = randomUUID();
  // One statement each (the directive's current-version key is checked at the statement's end).
  await owner.query(`with directive as (insert into identity.consent_directives (id, patient_id, current_version)
      values ($2, $3, 1) returning id)
    insert into identity.consent_directive_versions (id, directive_id, patient_id, version_no, status,
      provision_type, grantee_type, grantee_id, starts_at, source_reference, reason, content_sha256)
    select $1, directive.id, $3, 1, 'active', 'deny', 'facility', $4, clock_timestamp() - interval '1 minute',
      'order-route-verifier', 'The patient asked not to use this laboratory', repeat('5', 64) from directive`,
  [randomUUID(), directive, patient.id, laboratory.facilityId]);
  expectProblem(await accept(labAdmin, lab, routeDeny.id, 1, { kind: 'health_id', value: patient.hid }), 409,
    'ORDER_ROUTE_PATIENT_DENIED');
  assert.deepEqual(await one(`select route.state, route.row_version::int as version,
      (select count(*)::int from ehr.order_route_accept_attempts attempt where attempt.route_id = route.id) as attempts
    from ehr.order_routes route where route.id = $1`, [routeDeny.id]), { state: 'sent', version: 1, attempts: 0 });
  await owner.query(`with superseding as (insert into identity.consent_directive_versions (id, directive_id, patient_id,
      version_no, status, provision_type, grantee_type, grantee_id, starts_at, source_reference, reason, content_sha256,
      supersedes_version)
    values ($1, $2, $3, 2, 'inactive', 'deny', 'facility', $4, clock_timestamp() - interval '1 minute', 'order-route-verifier',
      'The patient lifted the refusal', repeat('6', 64), 1) returning directive_id)
    update identity.consent_directives set current_version = 2 where id = (select directive_id from superseding)`,
  [randomUUID(), directive, patient.id, laboratory.facilityId]);
  expectStatus(await ehrCall(doctor, 'POST', `${routesPath('lab_request', lrDeny.id)}/${routeDeny.id}/withdraw`,
    { expectedVersion: 1, reason: 'sent_in_error' }), 200, 'withdraw the refused route');
  // An order marked entered in error (it may be another patient's): the patient keeps the route as the record of
  // what went where, without its content, the attestation text or the attesting clinician.
  const lrError = await newLabRequest();
  const routeError = expectStatus(await send(doctor, 'lab_request', lrError, laboratory.facilityId, labVersion), 201,
    'send lrError').route;
  const lrErrorNow = await one('select row_version::int as version from ehr.lab_requests where id = $1', [lrError.id]);
  expectStatus(await ehrCall(doctor, 'PATCH', `${enc}/lab-requests/${lrError.id}`, { expectedRowVersion: lrErrorNow.version,
    changeReason: 'Written in the wrong patient\'s chart', status: 'entered_in_error' }), 200, 'entered in error');
  const myError = expectStatus(await patientCall(ehr, 'GET', '/ehr/me/order-routes'), 200, 'my routes').items
    .find(item => item.id === routeError.id);
  assert.deepEqual([myError.effectiveState, myError.endedKind, myError.enteredInError, myError.attestationText,
    myError.attestedByName, myError.actions], ['withdrawn', 'entered_in_error', true, null, null, []], JSON.stringify(myError));
  assert(Object.values(myError.content).every(value => value === null), JSON.stringify(myError.content));
  assertNone(myError, [clinicalNote, hospital.administratorName, 'MDCN/70011'], 'entered-in-error route');
  assert(expectStatus(await patientCall(ehr, 'GET', '/ehr/me/order-routes'), 200, 'my routes').items
    .filter(item => item.id !== routeError.id).every(item => item.enteredInError === false), 'only that route is redacted');
  evidence.directiveAtAcceptance = { refused: 'ORDER_ROUTE_PATIENT_DENIED', written: 'nothing' };
  evidence.enteredInError = { patientSees: 'reference, state and facilities only', enteredInError: true };
  const codes = expectStatus(await patientCall(identity, 'GET', '/identity/me/notifications?limit=100'), 200, 'inbox')
    .map(item => item.notificationCode);
  for (const code of ['ORDER_ROUTE_SENT', 'ORDER_ROUTE_ACCEPTED', 'ORDER_ROUTE_DECLINED', 'ORDER_ROUTE_WITHDRAWN',
    'ORDER_ROUTE_ACCEPT_LOCKED', 'ORDER_ROUTE_CANCELLED']) assert(codes.includes(code), `inbox lacks ${code}`);
  evidence.lifecycle = { declined: { reason: 'test_not_offered', resendAllowed: true, resent: 'sent' },
    withdrawByDoctorWithoutConsent: { routesRead: 'CONSENT_REQUIRED', withdraw: 200, endedKind: 'orderer',
      anotherPatientInPath: '404, nothing changed', auditPatient: 'the route\'s' },
    patientStop: { anotherPatient: 404, anotherPatientsList: 'empty', status: 200, again: 'ORDER_ROUTE_NOT_PENDING', acceptAfter: 'ORDER_ROUTE_NOT_PENDING',
      afterAcceptance: 'ORDER_ROUTE_NOT_PENDING' },
    expiry: { incoming: 'gone', accept: 'ORDER_ROUTE_EXPIRED', patient: 'expired, no Stop', resendAllowed: true },
    lock: { countdown, afterLock: 'ORDER_ROUTE_ACCEPT_LOCKED', orderingView: 'acceptLocked', auditAtA: true },
    inbox: ['SENT', 'ACCEPTED', 'DECLINED', 'WITHDRAWN', 'ACCEPT_LOCKED', 'CANCELLED'] };
  step('decline, withdraw without consent, the patient\'s Stop, expiry, the five-try lock, a directive at acceptance and an order entered in error');

  // ── 9b. Windows close access ──
  await age(`update ehr.order_routes set writes_end_at = clock_timestamp() - interval '1 minute',
      access_ends_at = clock_timestamp() - interval '1 minute' where id=$1`, [route1.id]);
  const afterWindow = expectStatus(await labCall(labMember, 'GET', '/work-items'), 200, 'work list after the window');
  assert(!afterWindow.items.some(item => item.id === accepted.workItemId), 'the routed item is still listed after its window');
  const afterWindowRead = await labCall(labMember, 'GET', `/work-items/${accepted.workItemId}`);
  assert([403, 404].includes(afterWindowRead.status), `read after the window: ${afterWindowRead.status}`);
  const afterWindowAccession = await labCall(labMember, 'GET', `/accessions/${accession.id}`);
  assert([403, 404].includes(afterWindowAccession.status), `accession after the window: ${afterWindowAccession.status}`);
  // The administrator, who now holds the patient's consent at B, still reads it on that basis; the card says the route is over.
  const adminAfter = expectStatus(await labCall(labAdmin, 'GET', '/work-items'), 200, 'administrator list').items
    .find(item => item.id === accepted.workItemId);
  assert.deepEqual([adminAfter.orderRoute.access, adminAfter.patient], ['none', undefined]);
  await age(`update ehr.order_routes set writes_end_at = least(writes_end_at, clock_timestamp() - interval '1 minute'),
      access_ends_at = least(writes_end_at, clock_timestamp() - interval '1 minute') where id=$1`, [rxRoute1.id]);
  const rxAfterWindow = await pharmacyCall(pharmacist, 'GET', `/work-items/${rxAccepted.workItemId}`);
  assert([403, 404].includes(rxAfterWindow.status), `cancelled route read after its 7 days: ${rxAfterWindow.status}`);
  evidence.windows = { completedRouteAfterWindow: { list: 'gone', item: afterWindowRead.status,
    accession: afterWindowAccession.status, consentHolder: 'reads on consent; card access none, no patient' },
  cancelledRouteAfterReads: rxAfterWindow.status };
  step('windows close access: after them only the patient\'s consent opens anything');

  // ── 10. The hospital's own Lab and Pharmacy: the same-facility paths ──
  const hospitalLab1 = await invited(doctor, HOSTS.lab, hospital.facilityId, { name: 'Kemi Hospitallab',
    email: synthetic('hospital-lab-1'), role: 'lab', licenceBody: 'MLSCN', licenceNumber: 'MLSCN/80033' });
  const hospitalLab2 = await invited(doctor, HOSTS.lab, hospital.facilityId, { name: 'Lanre Hospitallab',
    email: synthetic('hospital-lab-2'), role: 'lab', licenceBody: 'MLSCN', licenceNumber: 'MLSCN/80044' });
  const hospitalPharmacist = await invited(doctor, HOSTS.pharmacy, hospital.facilityId, { name: 'Musa Hospitalpharm',
    email: synthetic('hospital-pharmacist'), role: 'pharmacist', licenceBody: 'PCN', licenceNumber: 'PCN/80055' });
  for (const member of [hospitalLab1, hospitalLab2, hospitalPharmacist]) await approvedAccess(member, 'write_records');
  const lr7 = await newLabRequest('active');
  const handedOff = { labWorkItem: Boolean(lr7.labWorkItem), labHandoff: lr7.labHandoff };
  const ownLabList = expectStatus(await labCall(hospitalLab1, 'GET', '/work-items'), 200, 'hospital lab list');
  // Item 4: a hospital's own laboratory staff are told the hospital receives no lab requests from other facilities.
  assert.deepEqual([ownLabList.receives, ownLabList.routesHere], [false, { waiting: false, held: false }]);
  const ownLabItem = ownLabList.items.find(item => item.sourceEhrOrderId === lr7.id);
  assert(ownLabItem, `hand-off: ${JSON.stringify({ handedOff, items: ownLabList.items })}`);
  assert.equal(ownLabItem.orderRoute, undefined);
  assert.equal(ownLabItem.patient, undefined);
  let ownAcc = expectStatus(await labCall(hospitalLab1, 'POST', `/work-items/${ownLabItem.id}/accession`,
    { requirements: [{ specimenType: 'blood' }], reason: 'Synthetic same-facility accession' }, { key: freshKey('accession') }),
  201, 'same-facility accession');
  let ownSpec = ownAcc.specimens[0];
  ownSpec = expectStatus(await labCall(hospitalLab1, 'POST', `/accessions/${ownAcc.id}/specimens/${ownSpec.id}/collect`,
    { expectedVersion: ownSpec.version, collectedAt: now() }, { key: freshKey('collect') }), 201, 'collect');
  ownSpec = expectStatus(await labCall(hospitalLab1, 'POST', `/accessions/${ownAcc.id}/specimens/${ownSpec.id}/receive`,
    { expectedVersion: ownSpec.version, receivedAt: now() }, { key: freshKey('receive') }), 201, 'receive');
  let ownRun = expectStatus(await labCall(hospitalLab1, 'POST', `/specimens/${ownSpec.id}/executions`,
    { expectedSpecimenVersion: ownSpec.version, startedAt: now(), reason: 'Synthetic same-facility run' },
  { key: freshKey('execution') }), 201, 'execution');
  ownRun = expectStatus(await labCall(hospitalLab1, 'POST', `/executions/${ownRun.id}/complete`,
    { expectedVersion: ownRun.version, completedAt: now() }, { key: freshKey('complete') }), 201, 'complete');
  const ownResult = expectStatus(await labCall(hospitalLab1, 'POST', `/executions/${ownRun.id}/results`,
    { expectedExecutionVersion: ownRun.version, resultType: 'numeric', numericValue: 5.1, unit: '%', referenceRange: '4.0-5.6',
      abnormalFlag: 'normal' }, { key: freshKey('result') }), 201, 'result');
  expectStatus(await labCall(hospitalLab2, 'POST', `/results/${ownResult.id}/verify`, { expectedResultVersion: 1, occurredAt: now(),
    reason: 'Verified by a second laboratory member' }, { key: freshKey('verify') }), 201, 'verify');
  expectStatus(await labCall(hospitalLab2, 'POST', `/results/${ownResult.id}/release`, { expectedResultVersion: 1, occurredAt: now(),
    reason: 'Released to the ordering clinician' }, { key: freshKey('release') }), 201, 'release');
  const ownReleased = expectStatus(await call(lab, doctor, 'GET', `/lab/ehr-orders/${lr7.id}/released-results`), 200,
    'released results');
  assert.equal(JSON.stringify(ownReleased).includes('5.1'), true, `released results: ${JSON.stringify(ownReleased)}`);
  // Same-facility rows never carry a route basis. These members hold the patient's write grant, so since 0133 their
  // command rows stay consent rows (no basis) and their list rows say 'consent', never 'own-work' (ORD-2).
  const ownBasis = await all(`select count(*)::int n,
      count(*) filter (where details->>'basis' is distinct from 'consent' and details ? 'basis')::int other_basis,
      count(*) filter (where action <> 'lab.work-item.list' and details ? 'basis')::int command_basis
    from audit.events where facility_id=$1 and actor_account_id = any($2::uuid[]) and action like 'lab.%'`,
  [hospital.facilityId, [hospitalLab1.accountId, hospitalLab2.accountId]]);
  assert(ownBasis[0].n >= 5 && ownBasis[0].other_basis === 0 && ownBasis[0].command_basis === 0,
    `same-facility audit rows carry a route or own-work basis: ${JSON.stringify(ownBasis)}`);
  const lr7Row = expectStatus(await ehrCall(doctor, 'GET', `${enc}/lab-requests/${lr7.id}`), 200, 'lr7');
  assert.equal(lr7Row.orderRoute, null);
  // 0133: the hospital has a pharmacist now, so the doctor's active prescription goes to its own pharmacy by itself;
  // it is then in Pharmacy, so a pull cannot take it, and once the pharmacy has dispensed it neither can a route to
  // another facility's pharmacy (ORDER_ROUTE_ORDER_IN_WORK). Before the dispensing it can still go elsewhere (D14,
  // owner's Q121 A: rx9 and rx10 below).
  const rx7 = await newPrescription('active');
  assert.deepEqual(rx7.pharmacyHandoff, { status: 'sent', message: 'Sent to this hospital\'s pharmacy.' },
    `rx7's automatic send: ${JSON.stringify(rx7.pharmacyHandoff)}`);
  const pulled = expectProblem(await call(ehr, hospitalPharmacist, 'POST',
    `/ehr/patients/${patient.id}${enc}/prescriptions/${rx7.id}/pharmacy-work-item`,
    { expectedRowVersion: Number(rx7.rowVersion), reason: 'Synthetic same-facility hand-off' }, { key: freshKey('pull') }), 409,
  'IDEMPOTENCY_CONFLICT');
  const ownRxList = expectStatus(await pharmacyCall(hospitalPharmacist, 'GET', '/work-items'), 200, 'hospital pharmacy list');
  assert.deepEqual([ownRxList.receives, ownRxList.routesHere], [false, { waiting: false, held: false }]);
  evidence.contractFields.hospitalsOwnStaff = { lab: { receives: false }, pharmacy: { receives: false } };
  const ownRxItem = ownRxList.items.find(item => item.sourceEhrPrescriptionId === rx7.id);
  assert(ownRxItem, `the automatic send: ${JSON.stringify(rx7.pharmacyHandoff)}`);
  assert.equal(ownRxItem.orderRoute, undefined);
  expectStatus(await pharmacyCall(hospitalPharmacist, 'POST', `/work-items/${ownRxItem.id}/dispensings`,
    { expectedWorkItemVersion: Number(ownRxItem.version), quantityDispensed: 30, quantityUnit: 'tablet',
      reason: 'Synthetic same-facility dispensing' }, { key: freshKey('dispense') }), 201, 'same-facility dispensing');
  // After the hospital's own dispensing the prescription can no longer be sent elsewhere, and nothing is released.
  const rx7Routed = expectProblem(await send(doctor, 'prescription', rx7, pharmacyFacility.facilityId, prescriptionVersion), 409,
    'ORDER_ROUTE_ORDER_IN_WORK');
  assert.deepEqual(await all(`select order_route_id, dispensed_at is not null as dispensed, released_at
      from pharmacy.prescription_item_claims where prescription_id = $1`, [rx7.id]),
  [{ order_route_id: null, dispensed: true, released_at: null }], 'rx7\'s claim after the refused send');
  assert.equal((await one('select count(*)::int as n from ehr.order_routes where source_prescription_id = $1', [rx7.id])).n, 0,
    'a refused send writes no route');

  // 0133 D14 (owner's Q121 A): rx9 is in the hospital's pharmacy, undispensed. The doctor sends it to the outside
  // pharmacy (201); the send withdraws the hospital's item in the same transaction ("sent elsewhere").
  const SENT_TO_OWN = { status: 'sent', message: 'Sent to this hospital\'s pharmacy.' };
  const rx9 = await newPrescription('active', openEnded);
  assert.deepEqual(rx9.pharmacyHandoff, SENT_TO_OWN, `rx9's automatic send: ${JSON.stringify(rx9.pharmacyHandoff)}`);
  const rx9Own = expectStatus(await pharmacyCall(hospitalPharmacist, 'GET', '/work-items'), 200, 'hospital list with rx9')
    .items.find(item => item.sourceEhrPrescriptionId === rx9.id);
  assert(rx9Own && rx9Own.dispensing === null && rx9Own.withdrawn === undefined, `rx9's own item: ${JSON.stringify(rx9Own)}`);
  const rx9Route = await sendPrescription(rx9);
  assert.equal(rx9Route.effectiveState, 'sent');
  const afterSendElsewhere = expectStatus(await pharmacyCall(hospitalPharmacist, 'GET', '/work-items'), 200,
    'hospital list after the send elsewhere');
  assert(!afterSendElsewhere.items.some(item => item.id === rx9Own.id || item.sourceEhrPrescriptionId === rx9.id),
    `an item sent elsewhere is still on the hospital's list: ${JSON.stringify(afterSendElsewhere.items.map(item => item.id))}`);
  const rx9OwnRead = expectStatus(await pharmacyCall(hospitalPharmacist, 'GET', `/work-items/${rx9Own.id}`), 200,
    'the hospital\'s rx9 item by id');
  assert.deepEqual([rx9OwnRead.withdrawn, rx9OwnRead.withdrawnReason], [true, 'sent_elsewhere'], JSON.stringify(rx9OwnRead));
  const rx9OwnDispense = expectProblem(await pharmacyCall(hospitalPharmacist, 'POST', `/work-items/${rx9Own.id}/dispensings`,
    { expectedWorkItemVersion: Number(rx9Own.version), quantityDispensed: 30, quantityUnit: 'tablet',
      reason: 'Synthetic dispensing after the send elsewhere' }, { key: freshKey('dispense') }), 409,
  'PHARMACY_PRESCRIPTION_NOT_DISPENSABLE');
  assert.deepEqual([rx9OwnDispense.withdrawnReason, rx9OwnDispense.detail], ['sent_elsewhere',
    'This prescription was sent to another pharmacy, so it can no longer be dispensed here'], JSON.stringify(rx9OwnDispense));
  // While the route is in force, "Send to pharmacy" answers as before.
  const rx9Now = expectStatus(await ehrCall(doctor, 'GET', `${enc}/prescriptions/${rx9.id}`), 200, 'rx9');
  expectProblem(await ehrCall(doctor, 'POST', `${enc}/prescriptions/${rx9.id}/own-pharmacy-send`,
    { expectedRowVersion: Number(rx9Now.rowVersion) }), 409, 'PRESCRIPTION_ROUTED');
  const rx9Accepted = expectStatus(await acceptPrescription(rx9Route.id, 1, { kind: 'date_of_birth', value: patient.dob }), 201,
    'the outside pharmacy accepts rx9');
  const rx9Item = expectStatus(await pharmacyCall(pharmacist, 'GET', `/work-items/${rx9Accepted.workItemId}`), 200,
    'rx9 at the outside pharmacy');
  // ORD-4: an item made by its route's Accept is accepted from that moment. pharmacy-api reads the acceptance from
  // the work item itself (the accepted_by_membership_id and accepted_at the route's Accept wrote, 0086), not from
  // pharmacy.work_item_acceptances, so the member is the one who accepted the route and the time is the item's own
  // acceptedAt. Accept on it answers that acceptance (200 alreadyAccepted) and writes only its audit row, with the
  // route's basis: this is the one place the accept route's key lookup on the forced-RLS acceptances table and its
  // route authorization run in a route session.
  const outsideMembership = (await one(`select id::text as id from identity.staff_facility_memberships
    where account_id = $1 and facility_id = $2`, [pharmacist.accountId, pharmacyFacility.facilityId])).id;
  const rx9Acceptor = await one(`select route.accepted_by_membership_id::text as route_membership,
      item.accepted_by_membership_id::text as item_membership, item.accepted_at as item_accepted_at
    from ehr.order_routes route join pharmacy.work_items item on item.id = route.pharmacy_work_item_id
    where route.id = $1`, [rx9Route.id]);
  assert.deepEqual([rx9Acceptor?.route_membership, rx9Acceptor?.item_membership], [outsideMembership, outsideMembership],
    `the member who accepted rx9's route, on the route and on its item: ${JSON.stringify(rx9Acceptor)}`);
  const rx9Acceptance = { acceptedAt: rx9Acceptor.item_accepted_at.toISOString(), acceptedByMembershipId: outsideMembership,
    acceptedWith: 'order_route' };
  assert.deepEqual([rx9Item.acceptedAt, rx9Item.pharmacyStep, rx9Item.pharmacistAcceptance],
    [rx9Acceptance.acceptedAt, 'accepted', rx9Acceptance], `rx9's route-backed item's step: ${JSON.stringify(rx9Item)}`);
  const rx9Accept = expectStatus(await pharmacyCall(pharmacist, 'POST', `/work-items/${rx9Item.id}/accept`,
    { expectedWorkItemVersion: Number(rx9Item.version) }, { key: freshKey('pharmacist-accept') }), 200,
  'Accept on rx9\'s route-backed item');
  assert.deepEqual(rx9Accept, { workItemId: rx9Item.id, pharmacyStep: 'accepted', pharmacistAcceptance: rx9Acceptance,
    alreadyAccepted: true }, `Accept on rx9's route-backed item: ${JSON.stringify(rx9Accept)}`);
  const rx9AcceptAudit = (await all(`select patient_id::text as patient_id, details from audit.events
    where action = 'pharmacy.work-item.pharmacist-accept' and resource_id = $1 and actor_account_id = $2
    order by sequence_id`, [rx9Item.id, pharmacist.accountId]))
    .map(row => [row.patient_id, row.details.outcome, row.details.acceptedWith, row.details.basis, row.details.orderRouteId]);
  assert.deepEqual(rx9AcceptAudit, [[patient.id, 'already_accepted', 'order_route', 'order-route', rx9Route.id]],
    `the Accept on rx9's route-backed item is audited with the patient and the route's basis: ${
      JSON.stringify(rx9AcceptAudit)}`);
  expectStatus(await pharmacyCall(pharmacist, 'POST', `/work-items/${rx9Accepted.workItemId}/dispensings`,
    { expectedWorkItemVersion: Number(rx9Item.version), quantityDispensed: 60, quantityUnit: 'tablet',
      reason: 'Synthetic dispensing at the outside pharmacy' }, { key: freshKey('dispense') }), 201,
  'the outside pharmacy dispenses rx9');
  // Dispensed, with the route's acceptance kept; no acceptance row for it, from the Accept or from the dispensing.
  // The hospital's own rx7 item, sent by itself and dispensed above, holds the row its dispensing recorded, which
  // shows that this read sees the table's rows (row-level security is forced on it).
  const rx9Dispensed = expectStatus(await pharmacyCall(pharmacist, 'GET', `/work-items/${rx9Item.id}`), 200,
    'rx9 at the outside pharmacy after its dispensing');
  assert.deepEqual([rx9Dispensed.pharmacyStep, rx9Dispensed.pharmacistAcceptance], ['dispensed', rx9Acceptance],
    `rx9's route-backed item after its dispensing: ${JSON.stringify(rx9Dispensed)}`);
  const acceptanceRows = await all(`select item.source_ehr_prescription_id::text as rx, item.order_route_id is not null
      as routed, acceptance.accepted_with from pharmacy.work_item_acceptances acceptance
      join pharmacy.work_items item on item.id = acceptance.work_item_id
    where item.source_ehr_prescription_id = any($1::uuid[]) order by acceptance.accepted_at`, [[rx7.id, rx9.id]]);
  assert.deepEqual(acceptanceRows, [{ rx: rx7.id, routed: false, accepted_with: 'dispensing' }],
    `acceptance rows for rx7 and rx9: ${JSON.stringify(acceptanceRows)}`);
  const rx9Held = await one(`select count(*)::int as items, count(*) filter (where item.order_route_id is null)::int as own,
      (select count(*)::int from pharmacy.dispensings dispensing join pharmacy.work_items dispensed
         on dispensed.id = dispensing.work_item_id where dispensed.source_ehr_prescription_id = $1) as dispensings
    from pharmacy.work_items item where item.source_ehr_prescription_id = $1`, [rx9.id]);
  assert.deepEqual(rx9Held, { items: 2, own: 1, dispensings: 1 }, `rx9 in the database: ${JSON.stringify(rx9Held)}`);
  const rx9Progress = expectStatus(await ehrCall(doctor, 'GET', `${enc}/prescriptions/${rx9.id}`), 200, 'rx9 with progress');
  assert.equal(rx9Progress.ownProgress?.status, 'sent_elsewhere', `rx9's ownProgress: ${JSON.stringify(rx9Progress.ownProgress)}`);
  assert.equal(typeof rx9Progress.ownProgress.receivedAt, 'string');
  assert.deepEqual([rx9Progress.orderRoute?.id, rx9Progress.orderRoute?.receivingFacility?.name],
    [rx9Route.id, pharmacyFacility.name]);
  const rx9Medicine = expectStatus(await call(ehr, doctor, 'GET', `/ehr/patients/${patient.id}/chart-summary`), 200,
    'the chart summary with rx9').sections.medications.items.find(item => item.id === rx9.id);
  assert.deepEqual([rx9Medicine?.ownProgress, rx9Medicine?.orderRoute], [rx9Progress.ownProgress, rx9Progress.orderRoute],
    `rx9 in the chart summary: ${JSON.stringify(rx9Medicine)}`);
  // The hospital's pharmacy says sent elsewhere for a second one too, which the outside pharmacy then takes back. A length
  // is counted from the dispensing there only while it stands: not before it, and not after its reversal. (Written into
  // the rows, as rx2's above.)
  const rx9b = await newPrescription('active', openEnded);
  const rx9bRoute = await sendPrescription(rx9b);
  await owner.query(`begin; set local session_replication_role = replica;
    update ehr.prescriptions set duration_value = 7, duration_unit = 'day' where id in ('${rx9.id}', '${rx9b.id}'); commit;`);
  await chartMedicines([[rx9, 'completed', false, 'dispensed'], [rx9b, 'sent', null, null]], 'sent_elsewhere');
  const rx9bAccepted = expectStatus(await acceptPrescription(rx9bRoute.id, 1, { kind: 'date_of_birth', value: patient.dob }),
    201, 'the outside pharmacy accepts rx9b');
  const rx9bItem = expectStatus(await pharmacyCall(pharmacist, 'GET', `/work-items/${rx9bAccepted.workItemId}`), 200,
    'rx9b at the outside pharmacy');
  await chartMedicines([[rx9b, 'accepted', null, null]], 'sent_elsewhere');
  const rx9bDispensed = expectStatus(await pharmacyCall(pharmacist, 'POST', `/work-items/${rx9bItem.id}/dispensings`,
    { expectedWorkItemVersion: Number(rx9bItem.version), quantityDispensed: 60, quantityUnit: 'tablet',
      reason: 'Synthetic dispensing at the outside pharmacy' }, { key: freshKey('dispense') }), 201,
  'the outside pharmacy dispenses rx9b');
  await chartMedicines([[rx9b, 'completed', false, 'dispensed']], 'sent_elsewhere');
  expectStatus(await pharmacyCall(pharmacist, 'POST', `/dispensings/${rx9bDispensed.id}/reversals`,
    { expectedDispensingVersion: Number(rx9bDispensed.version), reason: 'Synthetic reversal: not collected after all' },
    { key: freshKey('reverse') }), 201, 'the outside pharmacy reverses rx9b');
  await chartMedicines([[rx9, 'completed', false, 'dispensed'], [rx9b, 'completed', null, null, true]], 'sent_elsewhere');
  evidence.chartSummarySentElsewhere = { before: 'not known', dispensedThere: 'counted from there', reversedThere: 'not known, said' };
  await owner.query(`begin; set local session_replication_role = replica;
    update ehr.prescriptions set duration_value = null, duration_unit = null where id = '${rx9.id}'; commit;`);
  // Q132 A (V5): after rx9's dispensing at the outside pharmacy, the hospital's doctor puts rx9 on hold. The outside
  // pharmacist, who dispensed it, reads on_hold (one change) beside the route's card naming the ordering facility;
  // rx2's item, dispensed (and reversed) at the same outside pharmacy for the same patient and never changed, shows
  // nothing on the same list. Then the doctor marks rx9 entered
  // in error: that closes the route at once (0086), so the item leaves the outside list and its read answers 404
  // PHARMACY_WORK_ITEM_NOT_FOUND (the stated limit: a receiving pharmacy without a grant never sees "entered in
  // error"); both changes are still recorded.
  const rx9HeldAfter = expectStatus(await ehrCall(doctor, 'PATCH', `${enc}/prescriptions/${rx9.id}`,
    { expectedRowVersion: Number(rx9Progress.rowVersion), status: 'on_hold',
      changeReason: 'Synthetic hold after the outside dispensing' }), 200, 'hold rx9 after its outside dispensing');
  const rx9OutsideHeld = expectStatus(await pharmacyCall(pharmacist, 'GET', `/work-items/${rx9Item.id}`), 200,
    'rx9 at the outside pharmacy after the hold');
  assert.deepEqual([rx9OutsideHeld.changedAfterDispensing?.change, rx9OutsideHeld.changedAfterDispensing?.changeCount,
    typeof rx9OutsideHeld.changedAfterDispensing?.changedAt, rx9OutsideHeld.orderRoute?.orderingFacilityName],
  ['on_hold', 1, 'string', hospital.name], `rx9's outside item after the hold: ${JSON.stringify(rx9OutsideHeld)}`);
  const outsideListAfterHold = expectStatus(await pharmacyCall(pharmacist, 'GET', '/work-items'), 200,
    'the outside list after the hold').items;
  const rx9OutsideListed = outsideListAfterHold.find(item => item.id === rx9Item.id);
  assert.equal(rx9OutsideListed?.changedAfterDispensing?.change, 'on_hold',
    `rx9 on the outside list after the hold: ${JSON.stringify(rx9OutsideListed)}`);
  // A second dispensed item on the same list, whose prescription never changed: no notice (the notice is on the
  // changed item only, not on another item of the same patient at the same pharmacy).
  const rx2OutsideListed = outsideListAfterHold.find(item => item.id === rx2Accepted.workItemId);
  assert.deepEqual([rx2OutsideListed?.dispensing?.status, rx2OutsideListed?.dispensing?.reversed,
    rx2OutsideListed?.orderRoute?.id, rx2OutsideListed?.changedAfterDispensing], ['dispensed', true, rxRoute2.id, undefined],
  `rx2's dispensed, unchanged item on the outside list after rx9's hold: ${JSON.stringify(rx2OutsideListed)}`);
  expectStatus(await ehrCall(doctor, 'PATCH', `${enc}/prescriptions/${rx9.id}`,
    { expectedRowVersion: Number(rx9HeldAfter.rowVersion), status: 'entered_in_error',
      changeReason: 'Synthetic entry in error after the outside dispensing' }), 200, 'rx9 entered in error');
  assert(!expectStatus(await pharmacyCall(pharmacist, 'GET', '/work-items'), 200, 'the outside list after the error')
    .items.some(item => item.id === rx9Item.id), 'rx9 leaves the outside list once entered in error');
  expectProblem(await pharmacyCall(pharmacist, 'GET', `/work-items/${rx9Item.id}`), 404, 'PHARMACY_WORK_ITEM_NOT_FOUND');
  const rx9Changes = await all(`select status_before, status_after from pharmacy.prescription_changes_after_dispensing
    where work_item_id = $1 order by prescription_version`, [rx9Item.id]);
  assert.deepEqual(rx9Changes.map(row => [row.status_before, row.status_after]),
    [['active', 'on_hold'], ['on_hold', 'entered_in_error']], `rx9's recorded changes: ${JSON.stringify(rx9Changes)}`);
  const q132Route = { heldAfterOutsideDispensing: 'on_hold (1) with the ordering facility',
    unchangedDispensedItem: 'rx2\'s (dispensed and reversed, never changed): no notice on the same list',
    enteredInError: 'route closed: left the outside list, read 404 PHARMACY_WORK_ITEM_NOT_FOUND; both changes recorded' };
  step('Q132 A: a hold after the outside dispensing shows on the outside item; an entry in error closes the route');

  // Q132 A (V6, V7): the route-backed race. The outside pharmacist's dispensing in flight holds the order route FOR
  // UPDATE (0101) until it commits; the doctor's PATCH does not wait on the prescription for a routed item, but
  // 0086's prescriptions_order_routes_sync locks the same route, so the PATCH waits there. C4 fires after that
  // trigger (name order), so C2 runs once the dispensing has committed and records the change. V7, on this
  // disposable copy only: with C4 renamed to sort before the route sync, C2 runs before the wait, sees no dispensed
  // claim, and records nothing; its name is put back afterwards. Session A is the Pharmacy runtime in the outside
  // pharmacist's session (as pharmacy-api sets it); the wait is read from pg_stat_activity, no fixed sleep.
  const pharmacistSubject = (await one('select subject from auth.accounts where id = $1', [pharmacist.accountId])).subject;
  const routeRace = async label => {
    const rx = await newPrescription('active');
    const route = await sendPrescription(rx);
    const accepted = expectStatus(await acceptPrescription(route.id, 1, { kind: 'date_of_birth', value: patient.dob }),
      201, `the outside pharmacy accepts the ${label} prescription`);
    const item = await one(`select id::text as id, row_version, patient_id::text as patient_id, facility_id::text as facility_id,
        medication_code_system, medication_code, medication_display from pharmacy.work_items where id = $1`,
    [accepted.workItemId]);
    const before = (await ehrCall(doctor, 'GET', `${enc}/prescriptions/${rx.id}`)).body;
    const sessionA = new Client({ connectionString: databaseUrl('hid_pharmacy_api_runtime') });
    await sessionA.connect();
    let edit;
    try {
      await sessionA.query('begin');
      await sessionA.query(`select set_config('app.actor_subject', $1, true), set_config('app.facility_id', $2, true),
          set_config('app.correlation_id', 'order-routes-verifier-race', true), set_config('app.membership_id', $3, true),
          set_config('app.purpose_of_use', 'direct-care', true), set_config('app.own_facility_work', '0133', true)`,
      [pharmacistSubject, pharmacyFacility.facilityId, outsideMembership]);
      await sessionA.query(`insert into pharmacy.dispensings (id, work_item_id, work_item_version, patient_id, facility_id,
          medication_code_system, medication_code, medication_display, quantity_dispensed, quantity_unit, dispensed_by,
          dispensed_by_membership_id, reason, idempotency_key, request_sha256, correlation_id)
        values ($1, $2, $3, $4, $5, $6, $7, $8, 30, 'tablet', $9, $10, 'Synthetic outside dispensing in flight', $11, $12,
          'order-routes-verifier-race')`,
      [randomUUID(), item.id, item.row_version, item.patient_id, item.facility_id, item.medication_code_system,
        item.medication_code, item.medication_display, pharmacist.accountId, outsideMembership, freshKey('race-dispense'),
        randomBytes(32).toString('hex')]);
      edit = ehrCall(doctor, 'PATCH', `${enc}/prescriptions/${rx.id}`,
        { expectedRowVersion: Number(before.rowVersion), status: 'on_hold',
          changeReason: 'Synthetic hold while an outside dispensing is in flight' });
      let waiting = false;
      for (let tries = 0; tries < 200 && !waiting; tries += 1) {
        // ehr-api's backend: its login is the runtime role, or (a local cluster) the superuser with the runtime role
        // set, so it is found by its application name too (ehr-api's pool names itself hid-ehr-...).
        waiting = (await one(`select count(*)::int as n from pg_stat_activity
            where (usename = 'hid_ehr_api_runtime' or application_name like 'hid-ehr-%')
              and wait_event_type = 'Lock' and state = 'active'`)).n > 0;
        if (!waiting) await new Promise(done => setTimeout(done, 25));
      }
      assert(waiting, `${label}: the PATCH never waited on the outside dispensing in flight`);
      await sessionA.query('commit');
    } catch (error) {
      await sessionA.query('rollback').catch(() => {});
      throw error;
    } finally {
      await sessionA.end();
    }
    const edited = expectStatus(await edit, 200, `${label}: the PATCH after the outside dispensing committed`);
    const rows = await all(`select change_row.prescription_version::text as version,
        change_row.changed_at > claim.dispensed_at as after_dispensing
      from pharmacy.prescription_changes_after_dispensing change_row
      join pharmacy.prescription_item_claims claim on claim.work_item_id = change_row.work_item_id
     where change_row.work_item_id = $1`, [item.id]);
    return { rows, editedVersion: String(edited.rowVersion) };
  };
  const v6 = await routeRace('route race');
  assert.deepEqual(v6.rows, [{ version: v6.editedVersion, after_dispensing: true }],
    `the route race's recorded change: ${JSON.stringify(v6.rows)}`);
  const triggerName = 'prescriptions_pharmacy_change_after_dispensing';
  const earlyName = 'prescriptions_a_pharmacy_change_after_dispensing';
  await owner.query(`alter trigger ${triggerName} on ehr.prescriptions rename to ${earlyName}`);
  let v7;
  try {
    v7 = await routeRace('route race, trigger renamed first');
  } finally {
    await owner.query(`alter trigger ${earlyName} on ehr.prescriptions rename to ${triggerName}`);
  }
  assert.deepEqual(v7.rows, [], `with C4 named to fire before the route sync, nothing is recorded: ${JSON.stringify(v7.rows)}`);
  assert.equal((await one(`select count(*)::int as n from pg_trigger where tgrelid = 'ehr.prescriptions'::regclass
      and tgname = $1`, [triggerName])).n, 1, 'the trigger has its name back');
  q132Route.routeRace = { patchWaitedInRouteSync: true, rows: 1, afterDispensing: true,
    triggerRenamedFirst: 'nothing recorded (the name order matters); renamed back' };
  step('Q132 A: a PATCH racing an outside dispensing waits in the route sync and is recorded once; fired before the '
    + 'sync, the recorder would see nothing');
  // rx10: sent to the hospital's pharmacy, then elsewhere, then declined there. It never comes back to the
  // hospital's pharmacy ("Send to pharmacy" answers routed); it can still be sent to another outside pharmacy.
  const rx10 = await newPrescription('active');
  assert.deepEqual(rx10.pharmacyHandoff, SENT_TO_OWN, `rx10's automatic send: ${JSON.stringify(rx10.pharmacyHandoff)}`);
  const rx10Route = await sendPrescription(rx10);
  expectStatus(await pharmacyCall(pharmacist, 'POST', `/order-routes/${rx10Route.id}/decline`,
    { expectedVersion: 1, reason: 'medicine_unavailable' }), 200, 'the outside pharmacy declines rx10');
  const rx10View = expectStatus(await ehrCall(doctor, 'GET', routesPath('prescription', rx10.id)), 200, 'rx10 routes').items[0];
  assert.deepEqual([rx10View.id, rx10View.effectiveState, rx10View.resendAllowed], [rx10Route.id, 'declined', true],
    JSON.stringify(rx10View));
  const rx10Now = expectStatus(await ehrCall(doctor, 'GET', `${enc}/prescriptions/${rx10.id}`), 200, 'rx10');
  assert.equal(rx10Now.ownProgress?.status, 'sent_elsewhere', `rx10's ownProgress: ${JSON.stringify(rx10Now.ownProgress)}`);
  const rx10Again = expectStatus(await ehrCall(doctor, 'POST', `${enc}/prescriptions/${rx10.id}/own-pharmacy-send`,
    { expectedRowVersion: Number(rx10Now.rowVersion) }), 200, 'Send to pharmacy after the declined route');
  assert.deepEqual(rx10Again.pharmacyHandoff, { status: 'not_sent', reason: 'routed',
    message: 'Not sent: this prescription has been sent to another pharmacy.' }, JSON.stringify(rx10Again.pharmacyHandoff));
  assert(!expectStatus(await pharmacyCall(hospitalPharmacist, 'GET', '/work-items'), 200, 'hospital list after rx10')
    .items.some(item => item.sourceEhrPrescriptionId === rx10.id), 'rx10 came back to the hospital\'s list');
  assert.equal((await one(`select count(*)::int as n from pharmacy.work_items where source_ehr_prescription_id = $1
      and order_route_id is null`, [rx10.id])).n, 1, 'rx10 has one own item, withdrawn');
  const sentElsewhere = { q132: q132Route, rx9: { route: 201, hospitalList: 'left out', readById: 'withdrawn, sent_elsewhere',
    dispense: `409 ${rx9OwnDispense.code} (sent_elsewhere)`, sendToPharmacyWhileRouted: 'PRESCRIPTION_ROUTED',
    outsidePharmacy: { accept: 201, dispense: 201 }, database: rx9Held, ownProgress: rx9Progress.ownProgress.status,
    ord4: { pharmacyStep: 'accepted, then dispensed', acceptedWith: 'order_route (the route\'s member, the item\'s time)',
      pharmacistAccept: '200 alreadyAccepted, audited with basis order-route', acceptanceRows: 0 } },
  rx10: { declined: true, resendAllowed: true, sendToPharmacy: 'not_sent routed', hospitalList: 'left out' } };
  const rx2Now = expectStatus(await ehrCall(doctor, 'GET', `${enc}/prescriptions/${rx2.id}`), 200, 'rx2');
  expectProblem(await call(ehr, hospitalPharmacist, 'POST', `/ehr/patients/${patient.id}${enc}/prescriptions/${rx2.id}/pharmacy-work-item`,
    { expectedRowVersion: Number(rx2Now.rowVersion), reason: 'Synthetic pull of a routed prescription' }, { key: freshKey('pull') }),
  409, 'PRESCRIPTION_ROUTED');
  // A routed lab request changed by its doctor is withdrawn there and never handed to this facility's Lab.
  const lr8 = await newLabRequest();
  const route8 = expectStatus(await send(doctor, 'lab_request', lr8, laboratory.facilityId, labVersion), 201, 'send lr8').route;
  const lr8Changed = expectStatus(await ehrCall(doctor, 'PATCH', `${enc}/lab-requests/${lr8.id}`, { expectedRowVersion: 2,
    changeReason: 'Synthetic change of priority', priority: 'urgent' }), 200, 'lr8 change');
  assert.deepEqual(lr8Changed.labHandoff, { state: 'not_sent', code: 'ORDER_ROUTED' });
  assert.deepEqual([lr8Changed.orderRoute.id, lr8Changed.orderRoute.effectiveState, lr8Changed.orderRoute.endedKind],
    [route8.id, 'withdrawn', 'order_changed']);
  assert(!(await labCall(hospitalLab1, 'GET', '/work-items')).body.items.some(item => item.sourceEhrOrderId === lr8.id),
    'a routed request reached this facility\'s Lab');
  evidence.sameFacility = { labHandOff: { ...handedOff, workItem: 'listed at the hospital, no route card, patient masked' },
    chain: 'accession to release under consent, no route basis in audit', releasedResultsAtA: 200, orderRoute: null,
    automaticSend: 'sent', pullOfASentPrescription: pulled.code, routeAfterTheOwnDispensing: rx7Routed.code, dispensing: 201,
    sentElsewhere,
    routedPull: 'PRESCRIPTION_ROUTED', routedSendToLab: 'LAB_REQUEST_ROUTED',
    routedUpdate: { labHandoff: 'not_sent ORDER_ROUTED', route: 'withdrawn (order_changed)' } };
  // The hospital's pharmacist leaves (the administrator ends the membership): nobody at the hospital works on
  // pharmacy items any more, so from here its active prescriptions are not sent there (no_pharmacy) and can be sent
  // to another facility's pharmacy, as the switches below need.
  const pharmacistMembership = await one(`select id::text, row_version::text from identity.staff_facility_memberships
    where account_id=$1 and facility_id=$2`, [hospitalPharmacist.accountId, hospital.facilityId]);
  expectStatus(await call(identity, doctor, 'POST', `/identity/facility-staff/${pharmacistMembership.id}/end`,
    { expectedVersion: Number(pharmacistMembership.row_version), reason: 'Synthetic: left the hospital pharmacy',
      currentPassword: password }), 200, 'end the hospital pharmacist\'s membership');
  evidence.sameFacility.pharmacistLeft = 'membership ended by the administrator';
  step('same-facility paths: hand-off, Lab chain and release, the prescription sent to the hospital\'s own pharmacy by '
    + 'itself (not pulled again) and dispensed, then not routed elsewhere; one sent elsewhere before dispensing (D14: '
    + 'withdrawn here, dispensed once, outside), one declined there (never back); routed orders refused; the pharmacist leaves');

  // ── 10b. ORD-3: where each order is in the hospital's own pharmacy and laboratory ──
  // The doctor's browser session: the cookie only, a GET, no Origin and no CSRF token, as the website sends a read.
  // ehr-api asks pharmacy-api and lab-api with that cookie; they ask Identity, reporting the read as a GET. The only
  // grant in play is the doctor's own: the progress reads pass pharmacy.work_item_allows, lab and pharmacy
  // context_allows and the row-level security of dispensings, accessions, specimens, results, releases and
  // invalidations on it, never on the pharmacist's or the laboratory members' grants.
  // One correlation id for the doctor's reads here and one for the doctor without a grant, so their audit rows are these.
  const progressRead = { headers: { 'x-correlation-id': `verifier-own-progress-${randomUUID()}` } };
  const progressRefused = { headers: { 'x-correlation-id': `verifier-own-progress-refused-${randomUUID()}` } };
  const ownDispensedAt = (await one(`select d.dispensed_at from pharmacy.dispensings d where d.work_item_id=$1`,
    [ownRxItem.id])).dispensed_at.toISOString();
  const rx7Progress = expectStatus(await ehrCall(doctor, 'GET', `${enc}/prescriptions/${rx7.id}`, undefined, progressRead),
    200, 'rx7 with progress')
    .ownProgress;
  assert.equal(rx7Progress?.status, 'dispensed', `own pharmacy progress of a dispensed prescription, read with the doctor's `
    + `cookie: ${JSON.stringify(rx7Progress)}; ${(childLogs.get('ehr-api') ?? []).join('').split('\n')
      .filter(line => line.includes('progress is unknown')).slice(-2).join(' ')}`);
  assert.equal(rx7Progress.dispensedAt, ownDispensedAt, 'dispensedAt is the dispensing\'s time');
  assert.equal(typeof rx7Progress.receivedAt, 'string');
  assert.equal(rx7Progress.reversedAt, null);
  // A prescription routed to (and dispensed at) another pharmacy is not this hospital's own work.
  const rx2Progress = expectStatus(await ehrCall(doctor, 'GET', `${enc}/prescriptions/${rx2.id}`, undefined, progressRead),
    200, 'rx2 with progress')
    .ownProgress;
  assert.deepEqual(rx2Progress, { status: 'not_received', receivedAt: null, acceptedAt: null, dispensedAt: null,
    reversedAt: null },
    'a routed prescription in the hospital\'s own pharmacy');
  const lr7Progress = expectStatus(await ehrCall(doctor, 'GET', `${enc}/lab-requests/${lr7.id}`, undefined, progressRead),
    200, 'lr7 with progress')
    .ownProgress;
  assert.equal(lr7Progress?.status, 'results_ready', `own laboratory progress: ${JSON.stringify(lr7Progress)}`);
  assert.equal(typeof lr7Progress.collectedAt, 'string');
  assert.equal(typeof lr7Progress.lastResultAt, 'string');
  const lr1Progress = expectStatus(await ehrCall(doctor, 'GET', `${enc}/lab-requests/${lr1.id}`, undefined, progressRead),
    200, 'lr1 with progress')
    .ownProgress;
  assert.equal(lr1Progress?.status, 'not_received', `a routed lab request in the hospital's own laboratory: ${
    JSON.stringify(lr1Progress)}`);
  // The lists carry it on every item, and say it for rx7 the same way.
  const rxListed = expectStatus(await ehrCall(doctor, 'GET', `${enc}/prescriptions`, undefined, progressRead),
    200, 'prescriptions with progress').items;
  assert(rxListed.every(item => typeof item.ownProgress?.status === 'string'), 'a listed prescription without ownProgress');
  assert(!rxListed.some(item => item.ownProgress.status === 'unknown'), 'a listed prescription\'s progress is unknown');
  const rx7Listed = rxListed.find(item => item.id === rx7.id);
  if (rx7Listed) assert.deepEqual(rx7Listed.ownProgress, rx7Progress);
  const lrListed = expectStatus(await ehrCall(doctor, 'GET', `${enc}/lab-requests`, undefined, progressRead),
    200, 'lab requests with progress').items;
  assert(lrListed.every(item => typeof item.ownProgress?.status === 'string'), 'a listed lab request without ownProgress');
  assert(!lrListed.some(item => item.ownProgress.status === 'unknown'), 'a listed lab request\'s progress is unknown');
  // Each lookup is audited with the patient.
  const progressAudit = await all(`select action, outcome, patient_id from audit.events
    where action in ('pharmacy.work-item.progress.read', 'lab.work-item.progress.read') and actor_account_id=$1
      and correlation_id=$2
    group by action, outcome, patient_id order by action`, [doctor.accountId, progressRead.headers['x-correlation-id']]);
  assert.deepEqual(progressAudit, [
    { action: 'lab.work-item.progress.read', outcome: 'success', patient_id: patient.id },
    { action: 'pharmacy.work-item.progress.read', outcome: 'success', patient_id: patient.id }]);
  // A doctor at the hospital without a grant: ehr-api refuses the read, and pharmacy-api and lab-api, asked as
  // ehr-api with that doctor's cookie, refuse it too (403) and audit the denial.
  expectProblem(await ehrCall(secondDoctor, 'GET', `${enc}/prescriptions/${rx7.id}`, undefined, progressRefused), 403,
    'CONSENT_REQUIRED');
  const asEhr = (base, path, token, body) => http(base, 'POST', path, { cookie: secondDoctor.cookie,
    facility: hospital.facilityId, purpose: 'direct-care', body,
    headers: { ...progressRefused.headers, 'x-hid-internal-caller': 'ehr-api', 'x-hid-service-token': token } });
  const noGrantPharmacy = await asEhr(pharmacy, '/pharmacy/work-items/progress', tokens.pharmacy,
    { patientId: patient.id, sourceEhrPrescriptionIds: [rx7.id] });
  assert.equal(noGrantPharmacy.status, 403, `pharmacy progress without a grant: ${answerOf(noGrantPharmacy)}`);
  assert(!JSON.stringify(noGrantPharmacy.body ?? '').includes('dispensed'), 'progress in the pharmacy refusal');
  const noGrantLab = await asEhr(lab, '/lab/work-items/progress', tokens.lab,
    { patientId: patient.id, sourceEhrOrderIds: [lr7.id] });
  assert.equal(noGrantLab.status, 403, `lab progress without a grant: ${answerOf(noGrantLab)}`);
  assert(!JSON.stringify(noGrantLab.body ?? '').includes('results_ready'), 'progress in the lab refusal');
  const deniedAudit = await all(`select action, outcome, patient_id from audit.events
    where action in ('pharmacy.work-item.progress.read', 'lab.work-item.progress.read') and actor_account_id=$1
      and correlation_id=$2
    group by action, outcome, patient_id order by action`,
  [secondDoctor.accountId, progressRefused.headers['x-correlation-id']]);
  assert.deepEqual(deniedAudit, [
    { action: 'lab.work-item.progress.read', outcome: 'denied', patient_id: patient.id },
    { action: 'pharmacy.work-item.progress.read', outcome: 'denied', patient_id: patient.id }]);
  evidence.ownProgress = { transport: 'cookie, GET, no CSRF token',
    prescription: { status: rx7Progress.status, dispensedAt: 'the dispensing\'s time' },
    routedPrescription: rx2Progress.status, labRequest: lr7Progress.status, routedLabRequest: lr1Progress.status,
    withoutGrant: { ehr: 'CONSENT_REQUIRED', pharmacy: noGrantPharmacy.status, lab: noGrantLab.status },
    audit: { reads: 'success, with the patient', withoutGrant: 'denied, with the patient' } };
  step('ORD-3: the doctor\'s cookie read shows own pharmacy dispensed (with its time) and own lab results ready; '
    + 'routed orders not received; without a grant 403 and audited');

  // ── 10c. ORD-3 for several patients in one call (decision 4), asked as ehr-api with the doctor's cookie ──
  // The patient (the doctor's grant) and the second patient (no grant, never part of these orders) in one call:
  // each patient is checked and audited as by a call of its own, so one refusal does not refuse the call. Each
  // request has its own correlation id, so the audit rows counted below are that request's alone.
  const bothVersions = { 'x-hid-own-progress': '0133', 'x-hid-own-progress-accepted': 'ord4' };
  const progressAsEhr = async (base, path, token, body, { purpose = 'direct-care', headers = {} } = {}) => {
    const correlationId = `verifier-own-progress-batch-${randomUUID()}`;
    const began = Date.now();
    const response = await http(base, 'POST', path, { cookie: doctor.cookie, facility: hospital.facilityId, purpose, body,
      headers: { 'x-correlation-id': correlationId, 'x-hid-internal-caller': 'ehr-api', 'x-hid-service-token': token,
        ...headers } });
    return { correlationId, response, ms: Date.now() - began };
  };
  const auditCount = async (correlationId, action) => (await one(`select count(*)::int as n from audit.events
    where correlation_id = $1 and ($2::text is null or action = $2)`, [correlationId, action])).n;
  const checksByPatient = async correlationId => Object.fromEntries((await all(`select patient_id, count(*)::int as n
    from audit.events where correlation_id = $1 and action = 'identity.authorization.check' group by patient_id`,
  [correlationId])).map(row => [row.patient_id, row.n]));
  const batchReads = async (correlationId, action) => all(`select outcome, patient_id, details->>'via' as via
    from audit.events where correlation_id = $1 and action = $2 order by outcome desc`, [correlationId, action]);
  // One service's batch: the allowed patient's entry equals the one-patient route's answer, asked the same way.
  const batchOf = async ({ base, kind, token, idsField, ids, headers, shownOnlyWhenAnswered }) => {
    const single = await progressAsEhr(base, `/${kind}/work-items/progress`, token,
      { patientId: patient.id, [idsField]: ids }, { headers });
    const singleItems = expectStatus(single.response, 200, `${kind} progress for one patient`).items;
    const batch = await progressAsEhr(base, `/${kind}/work-items/progress/batch`, token, { patients: [
      { patientId: patient.id, [idsField]: ids }, { patientId: otherPatient.id, [idsField]: [randomUUID()] }] },
    { headers });
    const answer = expectStatus(batch.response, 200, `${kind} progress for two patients`);
    assert.equal(batch.response.headers.get('cache-control'), 'no-store', `${kind} batch Cache-Control`);
    assert.equal(answer.patients?.length, 2, `${kind} batch entries: ${JSON.stringify(answer)}`);
    const [allowed, other] = answer.patients;
    assert.deepEqual(allowed, { patientId: patient.id, outcome: 'answered', items: singleItems },
      `the allowed patient in the ${kind} batch, against the one-patient route: ${JSON.stringify(answer)}`);
    assert.deepEqual(Object.keys(allowed), ['patientId', 'outcome', 'items'], `${kind} answered entry's keys`);
    assert.deepEqual([Object.keys(other), other.patientId, other.outcome, typeof other.code],
      [['patientId', 'outcome', 'code'], otherPatient.id, 'denied', 'string'],
    `the patient without a grant in the ${kind} batch: ${JSON.stringify(other)}`);
    assert(!JSON.stringify(other).includes(shownOnlyWhenAnswered), `${kind} progress in the denied patient's entry`);
    return { correlationId: batch.correlationId, other: other.code, ms: batch.ms, singleItems };
  };
  const rxBatch = await batchOf({ base: pharmacy, kind: 'pharmacy', token: tokens.pharmacy,
    idsField: 'sourceEhrPrescriptionIds', ids: [rx7.id, rx2.id], headers: bothVersions, shownOnlyWhenAnswered: 'dispensed' });
  // The comparison means something only if the one-patient answer does: rx7 dispensed here, rx2 routed elsewhere.
  assert.deepEqual(rxBatch.singleItems.map(item => item.status), ['dispensed', 'not_received'],
    `the one-patient pharmacy answer compared against: ${JSON.stringify(rxBatch.singleItems)}`);
  const lrBatch = await batchOf({ base: lab, kind: 'lab', token: tokens.lab, idsField: 'sourceEhrOrderIds',
    ids: [lr7.id, lr1.id], headers: {}, shownOnlyWhenAnswered: 'results_ready' });
  assert.deepEqual(lrBatch.singleItems.map(item => item.status), ['results_ready', 'not_received'],
    `the one-patient lab answer compared against: ${JSON.stringify(lrBatch.singleItems)}`);
  // Audit: per patient, as the one-patient lookup, with "via": "batch"; the denial before the read.
  const bothRows = [{ outcome: 'success', patient_id: patient.id, via: 'batch' },
    { outcome: 'denied', patient_id: otherPatient.id, via: 'batch' }];
  assert.deepEqual(await batchReads(rxBatch.correlationId, 'pharmacy.work-item.progress.read'), bothRows,
    'the pharmacy batch\'s read rows');
  assert.deepEqual(await checksByPatient(rxBatch.correlationId), { [patient.id]: 1, [otherPatient.id]: 1 },
    'Identity\'s check rows for the pharmacy batch: one per patient');
  assert.equal(await auditCount(rxBatch.correlationId, 'api.identity.service.authorization.check.request'), 2,
    'Identity\'s request rows for the pharmacy batch: one per patient check');
  assert.deepEqual(await batchReads(lrBatch.correlationId, 'lab.work-item.progress.read'), bothRows,
    'the lab batch\'s read rows');
  // lab-api writes its own identity.authorization.check beside Identity's.
  assert.deepEqual(await checksByPatient(lrBatch.correlationId), { [patient.id]: 2, [otherPatient.id]: 2 },
    'the check rows for the lab batch: Identity\'s and lab-api\'s per patient');
  const labRequestRows = await all(`select outcome, patient_id, details->>'route' as route from audit.events
    where correlation_id = $1 and action = 'api.lab.work-item.progress.batch.request'`, [lrBatch.correlationId]);
  assert.equal(labRequestRows.length, 1, `lab's request row for the batch: ${JSON.stringify(labRequestRows)}`);
  assert.deepEqual([labRequestRows[0].outcome, labRequestRows[0].patient_id], ['success', null]);
  assert(labRequestRows[0].route?.endsWith('progress/batch'), `lab's request row's route: ${labRequestRows[0].route}`);
  // Refusals: the body rules and the purpose, each before any Identity check; nothing read or checked.
  const refusals = {};
  for (const [kind, base, token, idsField] of [['pharmacy', pharmacy, tokens.pharmacy, 'sourceEhrPrescriptionIds'],
    ['lab', lab, tokens.lab, 'sourceEhrOrderIds']]) {
    const sharedId = randomUUID();
    const cases = [
      ['101 ids in all', { patients: [{ patientId: patient.id, [idsField]: Array.from({ length: 51 }, () => randomUUID()) },
        { patientId: otherPatient.id, [idsField]: Array.from({ length: 50 }, () => randomUUID()) }] }, {},
      'VALIDATION_FAILED'],
      ['a patient twice', { patients: [{ patientId: patient.id, [idsField]: [randomUUID()] },
        { patientId: patient.id.toUpperCase(), [idsField]: [randomUUID()] }] }, {}, 'VALIDATION_FAILED'],
      ['an id under two patients', { patients: [{ patientId: patient.id, [idsField]: [sharedId] },
        { patientId: otherPatient.id, [idsField]: [sharedId] }] }, {}, 'VALIDATION_FAILED'],
      ['an emergency purpose', { patients: [{ patientId: patient.id, [idsField]: [randomUUID()] }] },
        { purpose: 'emergency' }, 'PURPOSE_OF_USE_REQUIRED'],
    ];
    refusals[kind] = {};
    for (const [label, body, options, code] of cases) {
      const refused = await progressAsEhr(base, `/${kind}/work-items/progress/batch`, token, body,
        { ...options, headers: kind === 'pharmacy' ? bothVersions : {} });
      const problem = expectProblem(refused.response, 400, code, `${kind} batch with ${label}`);
      if (code === 'PURPOSE_OF_USE_REQUIRED') {
        assert.equal(problem.detail, 'X-Purpose-Of-Use must be direct-care for this route', `${kind} purpose detail`);
      }
      assert.equal(await auditCount(refused.correlationId, `${kind}.work-item.progress.read`), 0,
        `${kind} batch with ${label}: a read row`);
      assert.equal(await auditCount(refused.correlationId, 'identity.authorization.check'), 0,
        `${kind} batch with ${label}: a check row`);
      if (kind === 'lab') {
        // Pipes run inside lab-api's audit interceptor, so its request row records the refusal.
        assert.deepEqual(await all(`select outcome from audit.events where correlation_id = $1
          and action = 'api.lab.work-item.progress.batch.request'`, [refused.correlationId]), [{ outcome: 'failure' }],
        `lab batch with ${label}: its request row`);
      }
      refusals[kind][label] = code;
    }
  }
  // What ehr-api reads as an image without the batch form: an unknown path under progress/ is 404 NOT_FOUND
  // before any guard, so nothing is checked or audited. The probe carries NO credentials: no cookie and no
  // x-hid-service-token, only x-hid-internal-caller: ehr-api. A guard that ran would answer 401
  // (INTERNAL_SERVICE_AUTH_REQUIRED or AUTHENTICATION_REQUIRED), so the 404 itself shows that none ran. With full
  // credentials it could not: a guard that ran and passed Identity's GET /auth/service-session leaves no audit row
  // either (that route audits failures only), so the zero below alone would not tell the two apart.
  for (const [kind, base] of [['pharmacy', pharmacy], ['lab', lab]]) {
    const correlationId = `verifier-own-progress-batch-${randomUUID()}`;
    const unknownForm = await http(base, 'POST', `/${kind}/work-items/progress/unknown-form`, {
      facility: hospital.facilityId, purpose: 'direct-care', body: { patients: [{ patientId: patient.id }] },
      headers: { 'x-correlation-id': correlationId, 'x-hid-internal-caller': 'ehr-api',
        ...(kind === 'pharmacy' ? bothVersions : {}) } });
    expectProblem(unknownForm, 404, 'NOT_FOUND', `${kind} progress/unknown-form without credentials`);
    assert.equal(await auditCount(correlationId, null), 0, `${kind} progress/unknown-form: an audit row`);
  }
  evidence.ownProgressBatch = {
    pharmacy: { answered: 'equals the single route', other: rxBatch.other },
    lab: { answered: 'equals the single route', other: lrBatch.other },
    audit: { reads: 'success and denied, each naming its patient, via batch', identityChecks: { pharmacy: '1 per patient',
      lab: '2 per patient (Identity\'s and lab-api\'s)' }, identityRequests: { pharmacy: 2 },
    labRequestRow: 'api.lab.work-item.progress.batch.request, no patient, success' },
    refusals, notFound: 404, ms: { pharmacyBatch: rxBatch.ms, labBatch: lrBatch.ms } };
  step('ORD-3 batch (decision 4): two patients in one call, the allowed one answered as by the single route, the other '
    + 'denied and audited; bad bodies 400; an unknown form 404');

  // ── 11. The switches ──
  const rx4 = await newPrescription('active');
  assert.deepEqual(rx4.pharmacyHandoff, { status: 'not_sent', reason: 'no_pharmacy',
    message: 'Not sent: nobody at this facility works on pharmacy orders on Health ID.' },
  `with no pharmacy staff left: ${JSON.stringify(rx4.pharmacyHandoff)}`);
  const rxRoute4 = await sendPrescription(rx4);
  const rx4Accepted = expectStatus(await acceptPrescription(rxRoute4.id, 1, { kind: 'health_id', value: patient.hid }), 201,
    'accept rx4');
  const rx6 = await newPrescription('active');
  const rxRoute6 = await sendPrescription(rx6);
  await setControl('cross_facility_orders_enabled', false);
  const ordersOff = {
    send: expectProblem(await send(doctor, 'prescription', await newPrescription('active'), pharmacyFacility.facilityId,
      prescriptionVersion), 423, 'CROSS_FACILITY_ORDERS_UNAVAILABLE').code,
    directory: expectProblem(await search(doctor, 'pharmacy', 'Verifier Pharmacy'), 423, 'CROSS_FACILITY_ORDERS_UNAVAILABLE').code,
    accept: expectProblem(await acceptPrescription(rxRoute6.id, 1, { kind: 'health_id', value: patient.hid }), 423,
      'CROSS_FACILITY_ORDERS_UNAVAILABLE').code,
  };
  const pausedIncoming = expectStatus(await pharmacyCall(pharmacist, 'GET', '/order-routes?view=incoming'), 200, 'paused incoming');
  const pausedPreview = pausedIncoming.items.find(item => item.id === rxRoute6.id);
  assert.equal(pausedIncoming.crossFacilityOrders, false);
  assert(pausedPreview && pausedPreview.medication?.display == null && pausedPreview.orderer?.name == null,
    `metadata only while orders are off: ${JSON.stringify(pausedPreview)}`);
  const rx4Item = expectStatus(await pharmacyCall(pharmacist, 'GET', `/work-items/${rx4Accepted.workItemId}`), 200, 'rx4 item');
  expectStatus(await pharmacyCall(pharmacist, 'POST', `/work-items/${rx4Accepted.workItemId}/dispensings`,
    { expectedWorkItemVersion: Number(rx4Item.version), quantityDispensed: 30, quantityUnit: 'tablet',
      reason: 'Synthetic dispensing while sends are off' }, { key: freshKey('dispense') }), 201, 'accepted work goes on');
  ordersOff.acceptedWork = 'dispensed (201)';
  ordersOff.incoming = 'metadata only, crossFacilityOrders false';
  await setControl('cross_facility_route_access_enabled', false);
  const accessOff = {
    itemRead: expectProblem(await pharmacyCall(pharmacist, 'GET', `/work-items/${rx4Accepted.workItemId}`), 423,
      'CROSS_FACILITY_ORDERS_UNAVAILABLE').code,
    dispense: expectProblem(await pharmacyCall(pharmacist, 'POST', `/work-items/${rx4Accepted.workItemId}/dispensings`,
      { expectedWorkItemVersion: Number(rx4Item.version) + 1, quantityDispensed: 30, quantityUnit: 'tablet',
        reason: 'Synthetic dispensing while route access is off' }, { key: freshKey('dispense') }), 423,
    'CROSS_FACILITY_ORDERS_UNAVAILABLE').code,
    // A chain row (a dispensing) is found only through rows the session can read, so it is refused, not "paused".
    chainRead: answerOf(await pharmacyCall(pharmacist, 'GET', `/dispensings/${dispensed.id}`)),
    incoming: await pharmacyCall(pharmacist, 'GET', '/order-routes?view=incoming'),
  };
  // Item 4: Incoming answers 423 as before and says nothing more; the work list, which that switch never refuses, says
  // the pharmacy receives and holds accepted work (the paused notice), and that one order still waits.
  expectProblem(accessOff.incoming, 423, 'CROSS_FACILITY_ORDERS_UNAVAILABLE', 'incoming while route access is off');
  assert(!('receives' in accessOff.incoming.body) && !('routesHere' in accessOff.incoming.body), JSON.stringify(accessOff.incoming.body));
  accessOff.incoming = answerOf(accessOff.incoming);
  assert([403, 404].includes(Number(accessOff.chainRead.split(' ')[0])), `chain read while off: ${accessOff.chainRead}`);
  const pausedList = expectStatus(await pharmacyCall(pharmacist, 'GET', '/work-items'), 200, 'paused list');
  assert.equal(pausedList.crossFacilityWork, false);
  assert.deepEqual([pausedList.receives, pausedList.routesHere, pausedList.crossFacilityOrders],
    [true, { waiting: true, held: true }, false]);
  evidence.contractFields.routeAccessOff = { incoming: '423, no fields', workList: { receives: true,
    routesHere: pausedList.routesHere, crossFacilityWork: false } };
  assert(!pausedList.items.some(item => item.id === rx4Accepted.workItemId), 'a routed item is listed while route access is off');
  accessOff.list = 'routed rows hidden, crossFacilityWork false';
  accessOff.orderingView = expectStatus(await ehrCall(doctor, 'GET', routesPath('prescription', rx4.id)), 200, 'ordering view')
    .items[0].effectiveState;
  await setControl('cross_facility_route_access_enabled', true);
  await setControl('cross_facility_orders_enabled', true);
  expectStatus(await pharmacyCall(pharmacist, 'GET', `/work-items/${rx4Accepted.workItemId}`), 200, 'back on');
  evidence.switches = { ordersOff, routeAccessOff: accessOff, bothBackOn: 'work resumes' };
  step('switches: orders off stops sends and acceptance while accepted work goes on; route access off stops it all');

  // ── 12. Support: find and close; the directory's hourly budget ──
  const rx3 = await newPrescription('active');
  const rxRoute3 = await sendPrescription(rx3);
  const foundByReference = expectStatus(await adminCall('GET', `/admin/order-routes?reference=${rxRoute3.reference.toLowerCase()}`),
    200, 'find by reference');
  // Item 3: support's Close form may send support to the receiver first (an earlier Identity sends no such field).
  assert.equal(foundByReference.wrongPatientReports, true);
  assert.equal(foundByReference.lateCorrection, true);
  const byReference = foundByReference.items;
  assert.deepEqual(byReference.map(item => [item.routeId, item.effectiveState, item.receivingFacilityName]),
    [[rxRoute3.id, 'sent', pharmacyFacility.name]]);
  assertNone(byReference, [...identityValues, ...clinicalOnly, medicine.medicationDisplay], 'support\'s lookup');
  // Item 4 (0089): when the receiving facility's access ends (none before acceptance) and whether Close acts now.
  assert.deepEqual([byReference[0].accessEndsAt, byReference[0].closable], [null, true]);
  // The Health ID in the body (CODEX §26); one in the GET's URL is refused, with or without a reference.
  const byHealthIdSupport = expectStatus(await adminCall('POST', '/admin/order-routes/search', { healthId: patient.hid }), 200,
    'find by HID').items;
  assert(byHealthIdSupport.some(item => item.routeId === rxRoute3.id) && byHealthIdSupport.length <= 20);
  const supportUrlRefusal = await refusedInUrl(extra => adminCall('GET', `/admin/order-routes?healthId=${patient.hid}`,
    undefined, extra), 'admin/order-routes/search', 'support GET with a Health ID');
  await refusedInUrl(extra => adminCall('GET', `/admin/order-routes?reference=${rxRoute3.reference}&healthId=${patient.hid}`,
    undefined, extra), 'admin/order-routes/search', 'support GET with a reference and a Health ID');
  expectProblem(await adminCall('POST', '/admin/order-routes/search', { reference: rxRoute3.reference, healthId: patient.hid }),
    400, 'ORDER_ROUTE_LOOKUP_INVALID');
  expectProblem(await adminCall('GET', '/admin/order-routes'), 400, 'ORDER_ROUTE_LOOKUP_INVALID');
  const closePath = `/admin/order-routes/${rxRoute3.id}/close`;
  const closeReason = { reason: 'Patient reported the pharmacy is the wrong one' };
  expectProblem(await adminCall('POST', closePath, closeReason), 428);
  expectProblem(await adminCall('POST', closePath, closeReason, { ifMatch: 7 }), 409, 'VERSION_CONFLICT');
  const closedBySupport = expectStatus(await adminCall('POST', closePath, closeReason, { ifMatch: 1 }), 200, 'support close');
  assert.deepEqual(closedBySupport, { routeId: rxRoute3.id, version: 2, effectiveState: 'withdrawn' });
  expectProblem(await adminCall('POST', closePath, closeReason, { ifMatch: 2 }), 409, 'ORDER_ROUTE_ALREADY_CLOSED');
  assert.equal(expectStatus(await ehrCall(doctor, 'GET', routesPath('prescription', rx3.id)), 200, 'closed').items[0].endedKind,
    'support');
  // Item 4 (0089): Find answers what Close would do now, at the database clock. Closed by support: no longer closable.
  const findRoute = async route => expectStatus(await adminCall('GET', `/admin/order-routes?reference=${route.reference}`), 200,
    `find ${route.reference}`).items.find(item => item.routeId === route.id);
  const afterClose = await findRoute(rxRoute3);
  assert.deepEqual([afterClose.effectiveState, afterClose.accessEndsAt, afterClose.closable], ['withdrawn', null, false]);
  // A completed prescription inside its window: Close acts; access ends exactly when the database says.
  const completedOpen = await findRoute(rxRoute2);
  const storedEnd = (await one('select access_ends_at from ehr.order_routes where id=$1', [rxRoute2.id])).access_ends_at;
  assert.deepEqual([completedOpen.effectiveState, completedOpen.closable, completedOpen.accessEndsAt],
    ['completed', true, storedEnd.toISOString()]);
  assert(Date.parse(completedOpen.accessEndsAt) > Date.now(), completedOpen.accessEndsAt);
  // The first lab request, completed and moved past its access (9b): Find says Close would not act, and Close refuses.
  const completedEnded = await findRoute(route1);
  assert.deepEqual([completedEnded.effectiveState, completedEnded.endedAt, completedEnded.closable], ['completed', null, false]);
  assert(Date.parse(completedEnded.accessEndsAt) < Date.now(), completedEnded.accessEndsAt);
  expectProblem(await adminCall('POST', `/admin/order-routes/${route1.id}/close`, closeReason,
    { ifMatch: completedEnded.version }), 409, 'ORDER_ROUTE_ALREADY_CLOSED');
  assert.deepEqual(await one('select state, ended_at from ehr.order_routes where id=$1', [route1.id]),
    { state: 'completed', ended_at: null });
  evidence.contractFields.support = { sent: { accessEndsAt: null, closable: true }, closedBySupport: { closable: false },
    completedInWindow: { closable: true, accessEndsAt: 'the stored access_ends_at' },
    completedPastAccess: { closable: false, close: 'ORDER_ROUTE_ALREADY_CLOSED' } };
  assert.deepEqual(await all(`select actor_type, facility_id, patient_id from audit.events where action='admin.order-route.close'
    and resource_id=$1`, [rxRoute3.id]), [{ actor_type: 'platform', facility_id: null, patient_id: null }]);
  // The directory: 60 searches an hour per member; the 61st is refused.
  let searchStatuses = [];
  for (let index = 0; index < 61; index += 1) searchStatuses.push((await search(thirdDoctor, 'laboratory', 'Verifier')).status);
  assert.deepEqual([searchStatuses.slice(0, 60).every(code => code === 200), searchStatuses[60]], [true, 429]);
  expectProblem(await search(thirdDoctor, 'laboratory', 'Verifier'), 429, 'ORDER_DESTINATION_SEARCH_LIMITED');
  assert.equal(expectStatus(await search(doctor, 'laboratory', 'Verifier Laboratory'), 200, 'another member').items.length, 1);
  assert.equal((await one(`select count(*)::int n from audit.events where action='identity.order-destinations.search'
    and (details::text like '%Verifier%' or details ? 'query')`)).n, 0, 'a search row names the query');
  evidence.support = { findByReference: 'one, no patient or content', findByHealthId: true,
    healthIdInGetUrl: supportUrlRefusal, lookupInvalid: 400,
    close: { withoutIfMatch: 428, stale: 'VERSION_CONFLICT', closed: 'withdrawn (support)', again: 'ORDER_ROUTE_ALREADY_CLOSED',
      platformRow: 'admin.order-route.close' }, directoryBudget: { first60: 200, sixtyFirst: 429, otherMember: 200,
      queryInAudit: 0 } };
  step('support finds and closes a route; the directory allows 60 searches an hour per member');

  // ── 12b. Wrong patient (item 3): a receiver ends an order it accepted for someone who was not the patient ──
  // A laboratory signed up for this block (so the first laboratory's counts stay as asserted below), its
  // administrator, a scientist invited through P4b, and an invited member whose role (owner SQL: no standard
  // role is one) may receive lab requests but not mark results entered in error. The pharmacy is the one above.
  const wpLab = await signUp({ label: 'Wrong-patient Laboratory', organizationType: 'laboratory', productCode: 'laboratory',
    administratorName: 'Ifeoma Nwosu' });
  await review(wpLab, 'lab', { body: 'MLSCN', number: 'MLSCN/70066' });
  const wpLabAdmin = await signInStaff(wpLab.email, HOSTS.lab, wpLab.facilityId, { name: wpLab.administratorName });
  const wpLabMember = await invited(wpLabAdmin, HOSTS.lab, wpLab.facilityId, { name: 'Jide Wrongpatient',
    email: synthetic('wp-lab-member'), role: 'lab', licenceBody: 'MLSCN', licenceNumber: 'MLSCN/80066' });
  const wpReceiver = await invited(wpLabAdmin, HOSTS.lab, wpLab.facilityId, { name: 'Kunle Receiveronly',
    email: synthetic('wp-lab-receiver'), role: 'lab', licenceBody: 'MLSCN', licenceNumber: 'MLSCN/80077' });
  await owner.query(`insert into auth.roles (code, description) values ('verifier_lab_receiver_only',
    'Order-route verifier: receives lab requests, cannot mark results entered in error') on conflict do nothing`);
  // Q88: lab. admits a login only with lab.work-item.read or lab.work-item.accept, so the
  // receive-only role also reads the work list; it still cannot mark results entered in error.
  await owner.query(`insert into auth.role_permissions (role_code, permission_code)
    values ('verifier_lab_receiver_only', 'lab.order-route.receive'),
      ('verifier_lab_receiver_only', 'lab.work-item.read') on conflict do nothing`);
  await age(`with old as (update auth.account_roles set revoked_at = clock_timestamp(), revoked_by = $2,
        revocation_reason = 'Order-route verifier: a receive-only member'
      where account_id = $1 and role_code = 'lab' and scope_type = 'facility' and revoked_at is null
      returning membership_id, facility_id)
    insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
    select gen_random_uuid(), $1, 'verifier_lab_receiver_only', 'facility', membership_id, facility_id,
      'Order-route verifier: a receive-only member' from old`, [wpReceiver.accountId, wpLabAdmin.accountId]);
  const wpNotes = {
    lab: 'He gave his cousin\'s Health ID at the counter; noticed when he asked for his own result',
    labAccepted: 'Wrong row picked at the counter; the person left before any sample',
    pharmacy: 'She collected it with another woman\'s date of birth; we think she was pretending',
  };
  const wpPath = (base, routeId) => `/${base === lab ? 'lab' : 'pharmacy'}/order-routes/${routeId}/wrong-patient`;
  const reportWrong = (who, base, routeId, body, key = freshKey('wrong-patient')) => call(base, who, 'POST', wpPath(base, routeId),
    body, key === null ? {} : { key });
  const routeVersion = async (who, base, routeId) => expectStatus(await call(base, who, 'GET',
    `/${base === lab ? 'lab' : 'pharmacy'}/order-routes/${routeId}`), 200, 'route').version;
  const myLabResults = async () => expectStatus(await http(lab, 'GET', '/lab/internal/me/released-results', {
    cookie: patientSession.cookie, headers: { 'x-hid-internal-caller': 'ehr-api', 'x-hid-service-token': tokens.lab } }), 200,
  'the patient\'s released results').records.map(record => record.id);
  const wpCounts = async routeId => one(`select
      (select count(*)::int from ehr.order_route_wrong_patient_reports where route_id = $1) as reports,
      (select state from ehr.order_routes where id = $1) as state,
      (select ended_kind from ehr.order_routes where id = $1) as ended_kind`, [routeId]);
  const wp = {};

  // Lab, completed: sent, refused while not accepted, accepted, worked and released, then reported.
  const lrW1 = await newLabRequest();
  const routeW1 = expectStatus(await send(doctor, 'lab_request', lrW1, wpLab.facilityId, labVersion), 201, 'send lrW1').route;
  wp.notAccepted = expectProblem(await reportWrong(wpLabAdmin, lab, routeW1.id, { expectedVersion: 1, reason: 'other',
    note: wpNotes.lab }), 409, 'ORDER_ROUTE_NOT_ACCEPTED').code;
  const acceptedW1 = expectStatus(await accept(wpLabAdmin, lab, routeW1.id, 1, { kind: 'date_of_birth', value: patient.dob },
    { body: { reference: routeW1.reference } }), 201, 'accept lrW1');
  const wpItem = expectStatus(await labCall(wpLabMember, 'GET', '/work-items'), 200, 'work list').items
    .find(item => item.id === acceptedW1.workItemId);
  assert(wpItem && typeof wpItem.orderRoute.version === 'number' && wpItem.orderRoute.endedKind === null,
    `card: ${JSON.stringify(wpItem?.orderRoute)}`);
  const wpAccession = expectStatus(await labCall(wpLabMember, 'POST', `/work-items/${acceptedW1.workItemId}/accession`,
    { requirements: [{ specimenType: 'blood' }], reason: 'Synthetic accession of an order from another facility' },
  { key: freshKey('accession') }), 201, 'accession W1');
  let wpSpecimen = wpAccession.specimens[0];
  wpSpecimen = expectStatus(await labCall(wpLabMember, 'POST', `/accessions/${wpAccession.id}/specimens/${wpSpecimen.id}/collect`,
    { expectedVersion: wpSpecimen.version, collectedAt: now() }, { key: freshKey('collect') }), 201, 'collect W1');
  wpSpecimen = expectStatus(await labCall(wpLabMember, 'POST', `/accessions/${wpAccession.id}/specimens/${wpSpecimen.id}/receive`,
    { expectedVersion: wpSpecimen.version, receivedAt: now() }, { key: freshKey('receive') }), 201, 'receive W1');
  let wpRun = expectStatus(await labCall(wpLabMember, 'POST', `/specimens/${wpSpecimen.id}/executions`,
    { expectedSpecimenVersion: wpSpecimen.version, startedAt: now(), reason: 'Synthetic run of a routed order' },
  { key: freshKey('execution') }), 201, 'execution W1');
  wpRun = expectStatus(await labCall(wpLabMember, 'POST', `/executions/${wpRun.id}/complete`,
    { expectedVersion: wpRun.version, completedAt: now() }, { key: freshKey('complete') }), 201, 'complete W1');
  const wpResult = expectStatus(await labCall(wpLabMember, 'POST', `/executions/${wpRun.id}/results`,
    { expectedExecutionVersion: wpRun.version, resultType: 'numeric', numericValue: 9.4, unit: '%', referenceRange: '4.0-5.6',
      abnormalFlag: 'high' }, { key: freshKey('result') }), 201, 'result W1');
  const wpResultId = wpResult.id ?? wpResult.result?.id;
  expectStatus(await labCall(wpLabAdmin, 'POST', `/results/${wpResultId}/verify`, { expectedResultVersion: 1, occurredAt: now(),
    reason: 'Verified by a second laboratory member' }, { key: freshKey('verify') }), 201, 'verify W1');
  expectStatus(await labCall(wpLabAdmin, 'POST', `/results/${wpResultId}/release`, { expectedResultVersion: 1, occurredAt: now(),
    reason: 'Released to the ordering facility' }, { key: freshKey('release') }), 201, 'release W1');
  assert(await myLabResults().then(ids => ids.includes(wpResultId)), 'the released result is not in the patient\'s record');
  // Refusals, each writing nothing: a stale version (the release moved it), the receive-only member with a
  // result to withdraw, no Idempotency-Key, a note too short once trimmed, another laboratory.
  const releasedVersion = await routeVersion(wpLabMember, lab, routeW1.id);
  assert(releasedVersion > acceptedW1.route.version, 'the release did not move the route version');
  wp.staleVersion = expectProblem(await reportWrong(wpLabMember, lab, routeW1.id, { expectedVersion: acceptedW1.route.version,
    reason: 'someone_elses_details', note: wpNotes.lab }), 412, 'VERSION_CONFLICT').code;
  const withoutPermission = expectProblem(await reportWrong(wpReceiver, lab, routeW1.id, { expectedVersion: releasedVersion,
    reason: 'someone_elses_details', note: wpNotes.lab }), 403, 'ORDER_ROUTE_CORRECTION_PERMISSION_REQUIRED');
  assert.equal(withoutPermission.permission, 'lab.result.entered-in-error');
  wp.correctionPermissionRequired = `403 ${withoutPermission.code} (${withoutPermission.permission})`;
  wp.withoutKey = expectProblem(await reportWrong(wpLabMember, lab, routeW1.id, { expectedVersion: releasedVersion,
    reason: 'someone_elses_details', note: wpNotes.lab }, null), 400, 'IDEMPOTENCY_KEY_REQUIRED').code;
  wp.shortNote = expectProblem(await reportWrong(wpLabMember, lab, routeW1.id, { expectedVersion: releasedVersion,
    reason: 'other', note: '   Not him    ' }), 400, 'ORDER_ROUTE_INVALID').code;
  wp.badReason = expectProblem(await reportWrong(wpLabMember, lab, routeW1.id, { expectedVersion: releasedVersion,
    reason: 'cannot_complete', note: wpNotes.lab }), 400, 'VALIDATION_FAILED').code;
  wp.otherLaboratory = expectProblem(await reportWrong(labAdmin, lab, routeW1.id, { expectedVersion: releasedVersion,
    reason: 'other', note: wpNotes.lab }), 404, 'ORDER_ROUTE_NOT_FOUND').code;
  assert.deepEqual(await wpCounts(routeW1.id), { reports: 0, state: 'completed', ended_kind: null }, 'a refusal wrote');
  // The scientist (not the acceptor) reports it: the result is withdrawn, access ends, the patient is told.
  const wpKey = freshKey('wrong-patient-w1');
  const wpBody = { expectedVersion: releasedVersion, reason: 'someone_elses_details', note: `  ${wpNotes.lab}  ` };
  const endedW1 = expectStatus(await reportWrong(wpLabMember, lab, routeW1.id, wpBody, wpKey), 200, 'wrong patient (lab)');
  assert.deepEqual(endedW1, { route: { id: routeW1.id, version: endedW1.route.version, effectiveState: 'completed',
    endedKind: 'wrong_patient' }, resultsVoided: 1, resultReportsMarked: 1, dispensingReversed: false, replayed: false });
  assert(endedW1.route.version > releasedVersion);
  const replayW1 = expectStatus(await reportWrong(wpLabMember, lab, routeW1.id, wpBody, wpKey), 200, 'replay');
  assert.deepEqual(replayW1, { ...endedW1, replayed: true });
  wp.anotherKey = expectProblem(await reportWrong(wpLabMember, lab, routeW1.id, { ...wpBody,
    expectedVersion: endedW1.route.version }), 409, 'ORDER_ROUTE_ALREADY_ENDED').code;
  // State before version: the old version is refused as already ended, not as a version conflict.
  wp.oldVersionAfterEnd = expectProblem(await reportWrong(wpLabAdmin, lab, routeW1.id, { ...wpBody,
    expectedVersion: releasedVersion }), 409, 'ORDER_ROUTE_ALREADY_ENDED').code;
  // B: the route is metadata, the item leaves the work list, and nothing more can be recorded on it.
  const routeAtB = expectStatus(await call(lab, wpLabMember, 'GET', `/lab/order-routes/${routeW1.id}`), 200, 'route at B');
  assert.deepEqual([routeAtB.patient, routeAtB.clinicalInformation, routeAtB.effectiveState], [undefined, undefined, 'completed']);
  assert(!expectStatus(await labCall(wpLabMember, 'GET', '/work-items'), 200, 'work list').items
    .some(item => item.id === acceptedW1.workItemId), 'the reported item is still on the work list');
  const itemAfter = await labCall(wpLabMember, 'GET', `/work-items/${acceptedW1.workItemId}`);
  const writeAfter = await labCall(wpLabAdmin, 'POST', `/executions/${wpRun.id}/results`, { expectedExecutionVersion: wpRun.version,
    resultType: 'numeric', numericValue: 9.5, unit: '%' }, { key: freshKey('result') });
  assert([403, 404].includes(itemAfter.status), `item after the report: ${answerOf(itemAfter)}`);
  assert([403, 404, 409].includes(writeAfter.status), `a result after the report: ${answerOf(writeAfter)}`);
  if (writeAfter.status === 409) assert.equal(writeAfter.body.code, 'ORDER_ROUTE_CLOSED');
  // A member holding the patient's own consent at B still reads the item on that basis: the card says how the
  // route ended, with no patient, and any write answers 409 ORDER_ROUTE_CLOSED, consent or not.
  await approvedAccess(wpLabAdmin, 'write_records');
  const consentCard = expectStatus(await labCall(wpLabAdmin, 'GET', '/work-items'), 200, 'consent holder\'s list').items
    .find(item => item.id === acceptedW1.workItemId);
  assert.deepEqual([consentCard?.orderRoute.access, consentCard?.orderRoute.endedKind, typeof consentCard?.orderRoute.version,
    consentCard?.patient], ['none', 'wrong_patient', 'number', undefined], JSON.stringify(consentCard));
  const closedWrite = expectProblem(await labCall(wpLabAdmin, 'POST', `/executions/${wpRun.id}/results`,
    { expectedExecutionVersion: wpRun.version, resultType: 'numeric', numericValue: 9.5, unit: '%' }, { key: freshKey('result') }),
  409, 'ORDER_ROUTE_CLOSED').code;
  // A: the status, the released row beside its entered-in-error row (no value), the receiving side's events.
  const viewW1 = expectStatus(await ehrCall(doctor, 'GET', routesPath('lab_request', lrW1.id)), 200, 'A\'s view').items[0];
  assert.deepEqual([viewW1.effectiveState, viewW1.endedKind, viewW1.resendAllowed, Boolean(viewW1.endedAt)],
    ['completed', 'wrong_patient', false, true]);
  assert.deepEqual(viewW1.results.map(item => [item.kind, item.resultId, item.numericValue === null ? null : Number(item.numericValue)]),
    [['released', wpResultId, 9.4], ['entered_in_error', wpResultId, null]]);
  const endedEvent = viewW1.events.find(event => event.type === 'access_ended');
  assert.deepEqual([endedEvent?.side, endedEvent?.reasonCode], ['receiving', 'wrong_patient']);
  assert(viewW1.events.some(event => event.type === 'result_marked_in_error'));
  assertNone(viewW1, [wpNotes.lab, wpLabMember.name, wpLabMember.accountId], 'A\'s view');
  // P: the order in full, no Stop, the new inbox notice; the result has left the record.
  const myW1 = expectStatus(await patientCall(ehr, 'GET', '/ehr/me/order-routes'), 200, 'my routes').items
    .find(item => item.id === routeW1.id);
  assert.deepEqual([myW1.effectiveState, myW1.endedKind, myW1.actions, myW1.enteredInError, myW1.content.testDisplay,
    myW1.content.clinicalInformation], ['completed', 'wrong_patient', [], false, labTest.testDisplay, clinicalNote]);
  const wpInbox = expectStatus(await patientCall(identity, 'GET', '/identity/me/notifications?limit=100'), 200, 'inbox')
    .filter(item => item.notificationCode === 'ORDER_ROUTE_WRONG_PATIENT');
  const noticeW1 = wpInbox.find(item => item.resourceId === routeW1.id);
  assert.deepEqual([noticeW1?.resourceType, noticeW1?.metadata], ['order-route', { routeId: routeW1.id, kind: 'lab_request',
    orderingFacilityName: hospital.name, receivingFacilityName: wpLab.name }], JSON.stringify(wpInbox));
  const resultsAfter = await myLabResults();
  assert(!resultsAfter.includes(wpResultId), 'the withdrawn result is still in the patient\'s record');
  assert(resultsAfter.includes(resultId), 'another result left the patient\'s record');
  // What the database holds: one report, the invalidation's event for delivery, B's own audit row (no note).
  assert.deepEqual(await one(`select (select count(*)::int from lab.result_invalidations where result_id = $1) as invalidations,
      (select count(*)::int from lab.outbox_events where event_type = 'LabResultEnteredInError' and aggregate_id = $1
        and patient_id = $2 and facility_id = $3) as outbox`, [wpResultId, patient.id, wpLab.facilityId]),
  { invalidations: 1, outbox: 1 });
  const bRows = await all(`select patient_id, details from audit.events where action = 'lab.order-route.wrong-patient'
    and resource_id = $1 order by sequence_id`, [routeW1.id]);
  assert.deepEqual(bRows.map(row => [row.patient_id, row.details.replayed, row.details.reasonCode, row.details.resultsVoided]),
    [[patient.id, false, 'someone_elses_details', 1], [patient.id, true, 'someone_elses_details', 1]]);
  assert.deepEqual(await all(`select facility_id from audit.events where action = 'ehr.order-route.wrong-patient'
    and resource_id = $1 order by facility_id`, [routeW1.id]), [hospital.facilityId, wpLab.facilityId].sort()
    .map(facility_id => ({ facility_id })));
  wp.labCompleted = { answer: { effectiveState: 'completed', endedKind: 'wrong_patient', resultsVoided: 1,
    resultReportsMarked: 1 }, replay: 'replayed true', reportedBy: 'a scientist, not the acceptor',
  receiver: { routeRead: 'no patient', workList: 'item gone', itemRead: itemAfter.status, resultWrite: answerOf(writeAfter),
    consentHolder: { card: 'access none, endedKind wrong_patient, no patient', resultWrite: closedWrite } },
  ordering: { results: ['released', 'entered_in_error (no value)'], event: 'access_ended (receiving, wrong_patient)',
    resendAllowed: false }, patient: { route: 'full content, no Stop', inbox: 'ORDER_ROUTE_WRONG_PATIENT',
    labRecord: 'result gone, the earlier result kept' }, audit: 'B with the patient (and the replay), A and B system rows' };

  // Lab, accepted, nothing returned: the receive-only member may end it (nothing to withdraw); no resend (D5).
  const lrW2 = await newLabRequest();
  const routeW2 = expectStatus(await send(doctor, 'lab_request', lrW2, wpLab.facilityId, labVersion), 201, 'send lrW2').route;
  const acceptedW2 = expectStatus(await accept(wpLabAdmin, lab, routeW2.id, 1, { kind: 'health_id', value: patient.hid }), 201,
    'accept lrW2');
  const endedW2 = expectStatus(await reportWrong(wpReceiver, lab, routeW2.id, { expectedVersion: acceptedW2.route.version,
    reason: 'other', note: wpNotes.labAccepted }), 200, 'wrong patient, nothing returned');
  assert.deepEqual(endedW2, { route: { id: routeW2.id, version: endedW2.route.version, effectiveState: 'cancelled',
    endedKind: 'wrong_patient' }, resultsVoided: 0, resultReportsMarked: 0, dispensingReversed: false, replayed: false });
  const viewW2 = expectStatus(await ehrCall(doctor, 'GET', routesPath('lab_request', lrW2.id)), 200, 'A\'s view W2').items[0];
  assert.deepEqual([viewW2.effectiveState, viewW2.endedKind, viewW2.results, viewW2.resendAllowed],
    ['cancelled', 'wrong_patient', [], false]);
  const lrW2Now = expectStatus(await ehrCall(doctor, 'GET', `${enc}/lab-requests/${lrW2.id}`), 200, 'lrW2');
  wp.resend = expectProblem(await send(doctor, 'lab_request', lrW2Now, wpLab.facilityId, labVersion), 409,
    'ORDER_ROUTE_ORDER_IN_WORK').code;
  wp.labAccepted = { reportedBy: 'a member who may receive but not mark results in error', answer: 'cancelled, nothing withdrawn',
    ordering: 'cancelled (wrong_patient), no results', resend: wp.resend };

  // Lab, accepted and past B's window: already ended (the window is aged by owner SQL).
  const lrW3 = await newLabRequest();
  const routeW3 = expectStatus(await send(doctor, 'lab_request', lrW3, wpLab.facilityId, labVersion), 201, 'send lrW3').route;
  const acceptedW3 = expectStatus(await accept(wpLabAdmin, lab, routeW3.id, 1, { kind: 'health_id', value: patient.hid }), 201,
    'accept lrW3');
  await age(`update ehr.order_routes set writes_end_at = clock_timestamp() - interval '1 minute',
      access_ends_at = clock_timestamp() - interval '1 minute' where id = $1`, [routeW3.id]);
  wp.outsideWindow = expectProblem(await reportWrong(wpLabAdmin, lab, routeW3.id, { expectedVersion: acceptedW3.route.version,
    reason: 'other', note: wpNotes.labAccepted }), 409, 'ORDER_ROUTE_ALREADY_ENDED').code;
  assert.deepEqual(await wpCounts(routeW3.id), { reports: 0, state: 'accepted', ended_kind: null });

  // Pharmacy, dispensed: the dispensing is reversed and the prescription ends.
  const rxW1 = await newPrescription('active');
  const rxRouteW1 = await sendPrescription(rxW1);
  const rxAcceptedW1 = expectStatus(await acceptPrescription(rxRouteW1.id, 1, { kind: 'health_id', value: patient.hid }), 201,
    'accept rxW1');
  const rxItemW1 = expectStatus(await pharmacyCall(pharmacist, 'GET', `/work-items/${rxAcceptedW1.workItemId}`), 200, 'rxW1 item');
  assert(typeof rxItemW1.orderRoute.version === 'number' && rxItemW1.orderRoute.endedKind === null);
  expectStatus(await pharmacyCall(pharmacist, 'POST', `/work-items/${rxAcceptedW1.workItemId}/dispensings`,
    { expectedWorkItemVersion: Number(rxItemW1.version), quantityDispensed: 60, quantityUnit: 'tablet',
      reason: 'Synthetic dispensing at the counter' }, { key: freshKey('dispense') }), 201, 'dispense rxW1');
  const rxVersion = await routeVersion(pharmacist, pharmacy, rxRouteW1.id);
  const endedRx = expectStatus(await reportWrong(pharmacist, pharmacy, rxRouteW1.id, { expectedVersion: rxVersion,
    reason: 'suspected_misuse', note: wpNotes.pharmacy }), 200, 'wrong patient (pharmacy)');
  assert.deepEqual(endedRx, { route: { id: rxRouteW1.id, version: endedRx.route.version, effectiveState: 'completed',
    endedKind: 'wrong_patient' }, resultsVoided: 0, resultReportsMarked: 0, dispensingReversed: true, replayed: false });
  wp.pharmacyAgain = expectProblem(await reportWrong(pharmacist, pharmacy, rxRouteW1.id, { expectedVersion: endedRx.route.version,
    reason: 'suspected_misuse', note: wpNotes.pharmacy }), 409, 'ORDER_ROUTE_ALREADY_ENDED').code;
  const rxViewW1 = expectStatus(await ehrCall(doctor, 'GET', routesPath('prescription', rxW1.id)), 200, 'A\'s rx view').items[0];
  assert.deepEqual([rxViewW1.effectiveState, rxViewW1.endedKind, rxViewW1.dispensings.map(item => item.kind)],
    ['completed', 'wrong_patient', ['dispensed', 'reversed']]);
  assert.equal((await one(`select count(*)::int as n from pharmacy.outbox_events where event_type = 'MedicationDispensingReversed'
    and aggregate_type = 'medication-dispensing-reversal' and patient_id = $1 and facility_id = $2
    and payload->>'workItemId' = $3`, [patient.id, pharmacyFacility.facilityId, rxAcceptedW1.workItemId])).n, 1);
  const rxNotice = expectStatus(await patientCall(identity, 'GET', '/identity/me/notifications?limit=100'), 200, 'inbox')
    .find(item => item.notificationCode === 'ORDER_ROUTE_WRONG_PATIENT' && item.resourceId === rxRouteW1.id);
  assert.deepEqual(rxNotice?.metadata, { routeId: rxRouteW1.id, kind: 'prescription', orderingFacilityName: hospital.name,
    receivingFacilityName: pharmacyFacility.name });
  wp.pharmacyDispensed = { answer: 'completed, dispensing reversed', again: wp.pharmacyAgain,
    ordering: ['dispensed', 'reversed'], outbox: 'MedicationDispensingReversed', patientNotice: 'ORDER_ROUTE_WRONG_PATIENT' };

  // The ordering facility's Overview card (D10's alternative (a)): the sender sees their own orders in full; a
  // colleague a count and the references; another facility nothing; a member without ehr.order-route.send 403.
  const overview = who => call(ehr, who, 'GET', '/ehr/order-routes/wrong-patient');
  const wpReferences = [routeW1.reference, routeW2.reference, rxRouteW1.reference];
  const own = expectStatus(await overview(doctor), 200, 'Overview (sender)');
  assert.equal(own.windowDays, 30);
  assert.deepEqual(own.others, { count: 0, references: [] });
  assert.deepEqual(own.items.map(item => item.routeId).sort(), [routeW1.id, routeW2.id, rxRouteW1.id].sort());
  const ownW1 = own.items.find(item => item.routeId === routeW1.id);
  // D17 (0090): each item also says when it was reported, whether late, and how the order had ended before a late
  // report; for these in-window reports late is false, there is no earlier ending, and the report is the ending's
  // transaction, milliseconds apart.
  assert.deepEqual({ ...ownW1, endedAt: undefined, reportedAt: undefined }, { routeId: routeW1.id, reference: routeW1.reference,
    kind: 'lab_request', receivingFacility: { id: wpLab.facilityId, name: wpLab.name }, patient: { name: patient.fullName },
    endedAt: undefined, reportedAt: undefined, late: false, endedKindBefore: null, resultsWithdrawn: 1, dispensingReversed: false,
    link: { patientId: patient.id, encounterId: encounter.id, kind: 'lab_request', orderId: lrW1.id } });
  assert(Number.isFinite(Date.parse(ownW1.endedAt)));
  for (const item of own.items) {
    assert.deepEqual([item.late, item.endedKindBefore], [false, null], JSON.stringify(item));
    assert(Math.abs(Date.parse(item.reportedAt) - Date.parse(item.endedAt)) < 1000, JSON.stringify(item));
  }
  assert.equal(own.lateCorrection, true);
  assert.deepEqual(own.items.filter(item => item.routeId !== routeW1.id).map(item => [item.kind, item.resultsWithdrawn,
    item.dispensingReversed]).sort(), [['lab_request', 0, false], ['prescription', 0, true]]);
  const overviewRows = await all(`select action, patient_id, details from audit.events
    where action like 'ehr.order-route.wrong-patient-overview%' and actor_account_id = $1 order by sequence_id`, [doctor.accountId]);
  assert.deepEqual(overviewRows.map(row => [row.action, row.patient_id]), [['ehr.order-route.wrong-patient-overview', null],
    ...own.items.map(() => ['ehr.order-route.wrong-patient-overview.item', patient.id])]);
  assert.deepEqual(overviewRows[0].details, { itemCount: 3, otherCount: 0 });
  // A reference is its route id's first 8 hex digits, upper-cased, and each item row names its route by id
  // (details.routeId): a reference of digits alone is then inside that id. Look for references with the ids taken out.
  const overviewRowsWithoutRouteIds = JSON.parse([routeW1.id, routeW2.id, rxRouteW1.id]
    .reduce((text, routeId) => text.split(routeId).join('<route id>'), JSON.stringify(overviewRows)));
  assertNone(overviewRowsWithoutRouteIds, [patient.fullName, ...wpReferences], 'the Overview audit rows');
  // The report usually comes days after the order, once the grant it was sent under has expired: the sender still
  // sees their orders in full (D10's rule as the owner gave it). Owner SQL expires the sender's grants for the patient
  // (triggers off), then puts them back as they were.
  const grants = await all(`select id, starts_at, expires_at from identity.consent_grants
    where account_id = $1 and patient_id = $2 and status = 'active' and expires_at > now()`, [doctor.accountId, patient.id]);
  assert(grants.length > 0, 'the sender holds a live grant for the patient before it is expired');
  const grantsOwner = async (sql, values) => {
    const client = await owner.connect();
    try {
      await client.query('begin');
      await client.query('set local session_replication_role = replica');
      await client.query(sql, values);
      await client.query('commit');
    } catch (error) { await client.query('rollback'); throw error; } finally { client.release(); }
  };
  await grantsOwner(`update identity.consent_grants set starts_at = now() - interval '3 days',
    expires_at = now() - interval '2 days' where id = any($1::uuid[])`, [grants.map(grant => grant.id)]);
  let expiredOverview;
  try {
    expiredOverview = expectStatus(await overview(doctor), 200, 'Overview (sender, grant expired)');
  } finally {
    await grantsOwner(`update identity.consent_grants grant_row set starts_at = kept.starts_at, expires_at = kept.expires_at
      from unnest($1::uuid[], $2::timestamptz[], $3::timestamptz[]) kept(id, starts_at, expires_at) where grant_row.id = kept.id`,
    [grants.map(grant => grant.id), grants.map(grant => grant.starts_at), grants.map(grant => grant.expires_at)]);
  }
  assert.deepEqual(expiredOverview.items.map(item => [item.routeId, item.patient.name]).sort(),
    own.items.map(item => [item.routeId, item.patient.name]).sort());
  assert(expiredOverview.items.every(item => item.patient.name === patient.fullName));
  assert.deepEqual(expiredOverview.others, { count: 0, references: [] });
  const colleague = expectStatus(await overview(secondDoctor), 200, 'Overview (colleague)');
  assert.deepEqual([colleague.items, colleague.others.count, [...colleague.others.references].sort()], [[], 3, [...wpReferences].sort()]);
  assertNone(colleague, [patient.fullName, patient.id, lrW1.id, encounter.id], 'the colleague\'s Overview');
  assert.deepEqual(expectStatus(await overview(thirdDoctor), 200, 'Overview (other facility)'),
    { windowDays: 30, items: [], others: { count: 0, references: [] }, lateCorrection: true });
  // A hospital laboratory member holds no ehr.order-route.send: refused before the database is read.
  const noSendResponse = await overview(hospitalLab1);
  expectProblem(noSendResponse, 403);
  const noSend = answerOf(noSendResponse);
  const emergencyOverview = expectProblem(await call(ehr, doctor, 'GET', '/ehr/order-routes/wrong-patient', undefined,
    { purpose: 'emergency' }), 403, 'PERMISSION_DENIED').code;
  wp.overview = { sender: { items: 3, others: 0, patientName: true, link: 'patient, encounter, kind, order',
    audit: 'one read row (no patient) and one row per item naming the patient',
    afterGrantExpired: 'the same three in full, with the patient\'s name' },
  colleague: { items: 0, count: 3, references: 'the three, no patient' }, otherFacility: 'empty',
  withoutSendPermission: noSend, emergency: emergencyOverview };

  // Support: the reports (unreviewed, flagged first), the facility filter, the review (once, If-Match), the tile.
  const unreviewed = expectStatus(await adminCall('GET', '/admin/wrong-patient-reports?status=unreviewed'), 200,
    'support\'s reports').items;
  const reportOf = routeId => unreviewed.find(item => item.routeId === routeId);
  assert.deepEqual(unreviewed.map(item => item.routeId).sort(), [routeW1.id, routeW2.id, rxRouteW1.id].sort());
  const reportW1 = reportOf(routeW1.id);
  assert.deepEqual({ reference: reportW1.reference, kind: reportW1.kind, receiving: reportW1.receivingFacility,
    ordering: reportW1.orderingFacility, reportedBy: reportW1.reportedBy.accountId, acceptedBy: reportW1.acceptedBy.accountId,
    sameMember: reportW1.sameMember, acceptedWith: reportW1.acceptedWith, reason: reportW1.reason, note: reportW1.note,
    stateBefore: reportW1.stateBefore, resultsVoided: reportW1.resultsVoided, resultReportsMarked: reportW1.resultReportsMarked,
    specimensCollected: reportW1.specimensCollected, reporterRecordedWork: reportW1.reporterRecordedWork, flags: reportW1.flags,
    facility30: reportW1.facilityReportsLast30Days, review: reportW1.review },
  { reference: routeW1.reference, kind: 'lab_request', receiving: { id: wpLab.facilityId, name: wpLab.name },
    ordering: { id: hospital.facilityId, name: hospital.name }, reportedBy: wpLabMember.accountId,
    acceptedBy: wpLabAdmin.accountId, sameMember: false, acceptedWith: 'date_of_birth_with_reference',
    reason: 'someone_elses_details', note: wpNotes.lab, stateBefore: 'completed', resultsVoided: 1, resultReportsMarked: 1,
    specimensCollected: 1, reporterRecordedWork: true, flags: ['something_came_back', 'reporter_recorded_work'], facility30: 2,
    review: null });
  assert.deepEqual(reportW1.recordedBy.map(entry => entry.accountId).sort(), [wpLabAdmin.accountId, wpLabMember.accountId].sort());
  // D17 (0090): a report on a route of a patient reported before in the last 90 days is flagged patient_reported_before
  // (routeW1's came first); in-window reports carry no late fact and require nothing new at review.
  assert.deepEqual([reportOf(routeW2.id).flags, reportOf(routeW2.id).acceptedWith, reportOf(routeW2.id).reporterRecordedWork],
    [['other_reason_nothing_recorded', 'patient_reported_before'], 'health_id', false]);
  assert.deepEqual(reportOf(rxRouteW1.id).flags, ['something_came_back', 'reporter_recorded_work', 'suspected_misuse',
    'patient_reported_before']);
  for (const item of unreviewed) {
    assert.deepEqual([item.late, item.endedKindBefore, item.discoveredBy, item.discoveredOn, item.requiredActions],
      [false, null, null, null, []], JSON.stringify(item));
  }
  assert.equal(reportW1.orderingSenderActive, true);
  assertNone(unreviewed, [patient.fullName, patient.hid, patient.id, labTest.testDisplay, medicine.medicationDisplay, clinicalNote],
    'support\'s reports');
  const tileBefore = unreviewed.length;
  const ofLab = expectStatus(await adminCall('GET', `/admin/wrong-patient-reports?status=recent&facilityId=${wpLab.facilityId}`), 200,
    'reports of one facility').items;
  assert.deepEqual(ofLab.map(item => item.routeId).sort(), [routeW1.id, routeW2.id].sort());
  wp.unknownFacility = expectProblem(await adminCall('GET', `/admin/wrong-patient-reports?status=recent&facilityId=${randomUUID()}`),
    404, 'ADMIN_FACILITY_NOT_FOUND').code;
  const reviewPath = `/admin/wrong-patient-reports/${reportW1.reportId}/review`;
  const reviewBody = { actions: ['ordering_facility_told', 'referred_to_dpo'],
    note: 'Phoned the hospital the same day and referred it to the DPO', removeNote: true };
  wp.reviewWithoutIfMatch = expectProblem(await adminCall('POST', reviewPath, reviewBody), 428, 'IF_MATCH_REQUIRED').code;
  wp.reviewStale = expectProblem(await adminCall('POST', reviewPath, reviewBody, { ifMatch: reportW1.version + 6 }), 409,
    'VERSION_CONFLICT').code;
  wp.reviewMixed = expectProblem(await adminCall('POST', `/admin/wrong-patient-reports/${reportOf(routeW2.id).reportId}/review`,
    { actions: ['no_further_action', 'facility_contacted'], note: 'Phoned the laboratory manager' },
    { ifMatch: reportOf(routeW2.id).version }), 400, 'WRONG_PATIENT_REVIEW_INVALID').code;
  const reviewedW1 = expectStatus(await adminCall('POST', reviewPath, reviewBody, { ifMatch: reportW1.version }), 200, 'review');
  assert.deepEqual({ ...reviewedW1, reviewedAt: undefined }, { reportId: reportW1.reportId, version: reportW1.version + 1,
    reviewedAt: undefined, actions: ['ordering_facility_told', 'referred_to_dpo'], noteRemoved: true });
  wp.reviewAgain = expectProblem(await adminCall('POST', reviewPath, reviewBody, { ifMatch: reviewedW1.version }), 409,
    'WRONG_PATIENT_REPORT_ALREADY_REVIEWED').code;
  const afterReview = expectStatus(await adminCall('GET', '/admin/wrong-patient-reports?status=unreviewed'), 200, 'unreviewed').items;
  assert.deepEqual(afterReview.map(item => item.routeId).sort(), [routeW2.id, rxRouteW1.id].sort());
  const recentW1 = expectStatus(await adminCall('GET', '/admin/wrong-patient-reports?status=recent'), 200, 'recent').items
    .find(item => item.routeId === routeW1.id);
  assert.deepEqual([recentW1.note, recentW1.noteRemoved, recentW1.review?.actions, recentW1.review?.note,
    recentW1.review?.reviewedBy?.accountId], ['Removed by Health ID support at review.', true,
    ['ordering_facility_told', 'referred_to_dpo'], reviewBody.note, support.accountId]);
  assert.deepEqual(await all(`select actor_type, reason, details from audit.events where action = 'admin.wrong-patient-report.review'
    and resource_id = $1`, [reportW1.reportId]), [{ actor_type: 'platform', reason: reviewBody.note,
    details: { reportId: reportW1.reportId, routeId: routeW1.id, actions: reviewBody.actions, noteRemoved: true,
      version: reviewedW1.version } }]);
  assert(await one(`select count(*)::int as n from audit.events where action = 'api.admin.wrong-patient-reports.list'
    and outcome = 'success'`).then(row => row.n) >= 4, 'support\'s list reads are audited');
  wp.support = { unreviewed: tileBefore, tile: `${tileBefore} to review, then ${afterReview.length}`,
    flags: { labCompleted: reportW1.flags, labAccepted: reportOf(routeW2.id).flags, pharmacy: reportOf(rxRouteW1.id).flags },
    facilityFilter: 'the laboratory\'s two', unknownFacility: wp.unknownFacility,
    review: { withoutIfMatch: wp.reviewWithoutIfMatch, stale: wp.reviewStale, mixedActions: wp.reviewMixed, reviewed: 200,
      noteRemoved: 'fixed text', again: wp.reviewAgain, platformRow: 'admin.wrong-patient-report.review, the review note as reason' } };

  // The reporters' notes reach support's list only: no audit row, inbox item or service log carries one.
  const noteValues = Object.values(wpNotes);
  const noteRows = await all(`select action from audit.events where ${noteValues.map((_, index) =>
    `strpos(coalesce(details::text, '') || coalesce(reason, ''), $${index + 1}) > 0`).join(' or ')}`, noteValues);
  assert.deepEqual(noteRows, [], `a note reached an audit row: ${JSON.stringify(noteRows)}`);
  const noteNotices = await all(`select notification_code from notification.inbox_items
    where ${noteValues.map((_, index) => `strpos(metadata::text, $${index + 1}) > 0`).join(' or ')}`, noteValues);
  assert.deepEqual(noteNotices, []);
  for (const [name, log] of childLogs) {
    const text = log.join('');
    for (const note of noteValues) assert(!text.includes(note) && !text.includes(note.slice(0, 24)), `${name} logged a note`);
  }
  wp.notes = { auditRows: 0, inbox: 0, serviceLogs: 0, onlyIn: 'support\'s list' };
  evidence.wrongPatient = wp;
  step('wrong patient: lab (result withdrawn), nothing returned, outside the window, pharmacy (reversed); Overview card; support\'s list and review');

  // ── 12c. Item 4 (0089, D4): a laboratory unlisted after orders were sent to it still sees them ──
  // Support lists the laboratory checked as Other; the doctor sends it two lab requests and it accepts one; support
  // unlists it again. Its work list and Incoming then say it does not receive, and that one order is held there and
  // one waits: the website keeps the paused notice for the accepted work and shows the waiting one for Decline.
  assert.equal(expectStatus(await listOther(true), 200, 'list other again').listed, true);
  const lrHeld = await newLabRequest();
  const routeHeld = expectStatus(await send(doctor, 'lab_request', lrHeld, otherLab.facilityId, labVersion), 201,
    'send to the laboratory checked as Other').route;
  const lrWaiting = await newLabRequest();
  const routeWaiting = expectStatus(await send(doctor, 'lab_request', lrWaiting, otherLab.facilityId, labVersion), 201,
    'send to the laboratory checked as Other (2)').route;
  const heldAccepted = expectStatus(await accept(otherLabAdmin, lab, routeHeld.id, 1, { kind: 'health_id', value: patient.hid }),
    201, 'accept at the laboratory checked as Other');
  assert.equal(expectStatus(await listOther(false), 200, 'unlist other again').listed, false);
  const unlistedIncoming = expectStatus(await call(lab, otherLabAdmin, 'GET', '/lab/order-routes?view=incoming'), 200,
    'Incoming once unlisted');
  assert.deepEqual([unlistedIncoming.receives, unlistedIncoming.routesHere, unlistedIncoming.items.map(item => item.id)],
    [false, { waiting: true, held: true }, [routeWaiting.id]]);
  const unlistedWork = expectStatus(await call(lab, otherLabAdmin, 'GET', '/lab/work-items'), 200, 'work list once unlisted');
  assert.deepEqual([unlistedWork.receives, unlistedWork.routesHere], [false, { waiting: true, held: true }]);
  assert(unlistedWork.items.some(item => item.id === heldAccepted.workItemId), 'the accepted order left the work list');
  const unlistedAccept = expectProblem(await accept(otherLabAdmin, lab, routeWaiting.id, 1,
    { kind: 'health_id', value: patient.hid }), 409, 'ORDER_ROUTE_DESTINATION_INELIGIBLE').code;
  expectStatus(await call(lab, otherLabAdmin, 'POST', `/lab/order-routes/${routeWaiting.id}/decline`,
    { expectedVersion: 1, reason: 'test_not_offered' }), 200, 'decline once unlisted');
  const afterDecline = expectStatus(await call(lab, otherLabAdmin, 'GET', '/lab/order-routes?view=incoming'), 200,
    'Incoming after the decline');
  assert.deepEqual([afterDecline.receives, afterDecline.routesHere, afterDecline.items], [false, { waiting: false, held: true }, []]);
  evidence.contractFields.unlistedAfterOrders = { incoming: { receives: false, routesHere: unlistedIncoming.routesHere,
    listed: 'the waiting order' }, workList: { receives: false, routesHere: unlistedWork.routesHere, accepted: 'listed' },
    accept: unlistedAccept, decline: 200, afterDecline: afterDecline.routesHere };
  step('contract fields (item 4): receives and routesHere on every list, Find\'s accessEndsAt and closable, the summary\'s destination');

  // ── 12d. Late correction (D17, 0090): after an order ended, the laboratory or pharmacy withdraws what it recorded
  // for someone who was not the patient ──
  // At the wrong-patient laboratory above: a completed order support closed (group 2), item 3's routeW3 (accepted,
  // lapsed) and a completed order whose window lapsed (group 1), an order past the 180 days, a prescription the
  // pharmacy dispensed and support closed, then the limits (5 a member, 20 a facility in 24 hours). Owner SQL only
  // ages routes, adds a role that reads the work list without receiving lab requests, and reads what the database
  // holds (the capability table, its statistics, the reports).
  const late = {};
  const lagosDay = offsetHours => new Date(Date.now() + (1 + offsetHours) * 3600_000).toISOString().slice(0, 10);
  const lateNotes = {
    labSupport: 'The patient phoned: she never gave a sample at this laboratory that week',
    labLapsed: 'Picked the wrong row at the counter; found in our own weekly audit',
    labCompleted: 'His brother came in with his Health ID; the result was the brother\'s',
    pharmacy: 'The dispensing went to a woman giving another woman\'s date of birth',
    batch: 'A batch mix-up at the counter, found in our own weekly check',
  };
  const kindPath = base => (base === lab ? 'lab' : 'pharmacy');
  const lookupLate = (who, base, reference) => call(base, who, 'POST', `/${kindPath(base)}/order-routes/correctable`,
    { reference });
  const correctLate = (who, base, routeId, body, key = freshKey('late')) => call(base, who, 'POST',
    `/${kindPath(base)}/order-routes/${routeId}/wrong-patient-correction`, body, key === null ? {} : { key });
  const lateBody = (expectedVersion, note, extra = {}) => ({ expectedVersion, reason: 'someone_elses_details',
    discoveredBy: 'patient', discoveredOn: lagosDay(0), note, ...extra });
  const capabilityRows = async () => (await one('select count(*)::int as n from ehr.order_route_correction_capabilities')).n;
  let lateCommitted = 0;
  // Refusals that come after the command wrote its capability (the version, the withdrawal permission): the row
  // rolls back with them, so the table's statistics count an insert without a delete.
  let capabilityRollbacks = 0;
  const lookupOne = async (who, base, route) => {
    const answer = expectStatus(await lookupLate(who, base, route.reference.toLowerCase()), 200, `lookup ${route.reference}`);
    assert.equal(answer.lateCorrection, true);
    const items = answer.items.filter(item => item.id === route.id);
    assert.equal(items.length, 1, JSON.stringify(answer));
    assert.deepEqual(Object.keys(items[0]), ['id', 'reference', 'kind', 'version', 'effectiveState', 'orderingFacilityName',
      'acceptedAt', 'completedAt', 'endedAt', 'endedKind', 'returned', 'correction', 'correctableUntil', 'wrongPatient', 'details']);
    assertNone(answer, [...identityValues, clinicalNote, medicine.instructions], 'the lookup');
    return items[0];
  };
  const deadlineOf = async routeId => (await one(`select to_char((accepted_at + interval '4320 hours') at time zone 'UTC',
    'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') as until from ehr.order_routes where id = $1`, [routeId])).until;
  const ordersPath = kind => (kind === 'lab_request' ? 'lab-requests' : 'prescriptions');
  // What A, the patient and support read of one route: C4 (the order's own read), C3, C5 and C21.
  const readsOf = async (kind, order, route) => ({
    c4: expectStatus(await ehrCall(doctor, 'GET', `${enc}/${ordersPath(kind)}/${order.id}`), 200, 'C4').orderRoute,
    c3: expectStatus(await ehrCall(doctor, 'GET', routesPath(kind, order.id)), 200, 'C3').items.find(item => item.id === route.id),
    c5: expectStatus(await patientCall(ehr, 'GET', '/ehr/me/order-routes'), 200, 'C5').items.find(item => item.id === route.id),
    c21: await findRoute(route),
  });
  const untilOnAll = reads => [reads.c4.correctableUntil, reads.c3.correctableUntil, reads.c5.correctableUntil,
    reads.c21.correctableUntil];
  const inboxNotice = async (code, routeId) => expectStatus(await patientCall(identity, 'GET',
    '/identity/me/notifications?limit=100'), 200, 'inbox').find(item => item.notificationCode === code && item.resourceId === routeId);
  const releaseResult = async (workItemId, value) => {
    const accessioned = expectStatus(await labCall(wpLabMember, 'POST', `/work-items/${workItemId}/accession`,
      { requirements: [{ specimenType: 'blood' }], reason: 'Synthetic accession of an order from another facility' },
    { key: freshKey('accession') }), 201, 'accession');
    let sample = accessioned.specimens[0];
    sample = expectStatus(await labCall(wpLabMember, 'POST', `/accessions/${accessioned.id}/specimens/${sample.id}/collect`,
      { expectedVersion: sample.version, collectedAt: now() }, { key: freshKey('collect') }), 201, 'collect');
    sample = expectStatus(await labCall(wpLabMember, 'POST', `/accessions/${accessioned.id}/specimens/${sample.id}/receive`,
      { expectedVersion: sample.version, receivedAt: now() }, { key: freshKey('receive') }), 201, 'receive');
    let run = expectStatus(await labCall(wpLabMember, 'POST', `/specimens/${sample.id}/executions`,
      { expectedSpecimenVersion: sample.version, startedAt: now(), reason: 'Synthetic run of a routed order' },
    { key: freshKey('execution') }), 201, 'execution');
    run = expectStatus(await labCall(wpLabMember, 'POST', `/executions/${run.id}/complete`,
      { expectedVersion: run.version, completedAt: now() }, { key: freshKey('complete') }), 201, 'complete');
    const entered = expectStatus(await labCall(wpLabMember, 'POST', `/executions/${run.id}/results`,
      { expectedExecutionVersion: run.version, resultType: 'numeric', numericValue: value, unit: '%', referenceRange: '4.0-5.6',
        abnormalFlag: 'high' }, { key: freshKey('result') }), 201, 'result');
    const enteredId = entered.id ?? entered.result?.id;
    expectStatus(await labCall(wpLabAdmin, 'POST', `/results/${enteredId}/verify`, { expectedResultVersion: 1, occurredAt: now(),
      reason: 'Verified by a second laboratory member' }, { key: freshKey('verify') }), 201, 'verify');
    expectStatus(await labCall(wpLabAdmin, 'POST', `/results/${enteredId}/release`, { expectedResultVersion: 1, occurredAt: now(),
      reason: 'Released to the ordering facility' }, { key: freshKey('release') }), 201, 'release');
    return enteredId;
  };

  // Lab, group 2: completed, then closed by support inside its window; corrected late.
  const lrL1 = await newLabRequest();
  const routeL1 = expectStatus(await send(doctor, 'lab_request', lrL1, wpLab.facilityId, labVersion), 201, 'send lrL1').route;
  const acceptedL1 = expectStatus(await accept(wpLabAdmin, lab, routeL1.id, 1, { kind: 'health_id', value: patient.hid }), 201,
    'accept lrL1');
  const resultL1 = await releaseResult(acceptedL1.workItemId, 7.9);
  assert(await myLabResults().then(ids => ids.includes(resultL1)), 'the released result is not in the patient\'s record');
  // While it is open: the lookup shows it with the laboratory's own facts; the late command sends it to item 3's report.
  const openL1 = await lookupOne(wpLabMember, lab, routeL1);
  assert.deepEqual([openL1.correction, openL1.returned, openL1.endedKind, openL1.wrongPatient, openL1.details?.what,
    openL1.details?.acceptedWith, openL1.details?.returned.map(item => item.withdrawn)],
  ['open', true, null, null, labTest.testDisplay, 'health_id', [false]]);
  assert.equal(typeof openL1.details.acceptedBy, 'string');
  const deadlineL1 = await deadlineOf(routeL1.id);
  assert.equal(openL1.correctableUntil, deadlineL1);
  late.stillOpen = expectProblem(await correctLate(wpLabMember, lab, routeL1.id, lateBody(openL1.version, lateNotes.labSupport)),
    409, 'ORDER_ROUTE_STILL_OPEN').code;
  const openReads = await readsOf('lab_request', lrL1, routeL1);
  assert.deepEqual(untilOnAll(openReads), [deadlineL1, deadlineL1, deadlineL1, deadlineL1]);
  assert.deepEqual([openReads.c21.correction, openReads.c21.closable, openReads.c4.wrongPatient], ['open', true, null]);
  // Support closes it (C22): access ends now; the order is still correctable until its deadline.
  expectStatus(await adminCall('POST', `/admin/order-routes/${routeL1.id}/close`,
    { reason: 'The patient asked support to stop this order' }, { ifMatch: openReads.c21.version }), 200, 'support closes routeL1');
  const correctableL1 = await lookupOne(wpLabMember, lab, routeL1);
  assert.deepEqual([correctableL1.correction, correctableL1.endedKind, correctableL1.returned, correctableL1.correctableUntil,
    correctableL1.details?.returned.length], ['correctable', 'support', true, deadlineL1, 1]);
  const supportClosedReads = await readsOf('lab_request', lrL1, routeL1);
  assert.deepEqual(untilOnAll(supportClosedReads), [deadlineL1, deadlineL1, deadlineL1, deadlineL1],
    'C4, C3, C5 and C21 carry the same deadline');
  assert.deepEqual([supportClosedReads.c21.correction, supportClosedReads.c3.endedKind], ['correctable', 'support']);
  // Refusals, each writing nothing.
  const { discoveredBy: _withoutDiscoveredBy, ...noDiscoveredBy } = lateBody(correctableL1.version, lateNotes.labSupport);
  late.refusals = {
    withoutDiscoveredBy: expectProblem(await correctLate(wpLabMember, lab, routeL1.id, noDiscoveredBy), 400,
      'VALIDATION_FAILED').code,
    unknownField: expectProblem(await correctLate(wpLabMember, lab, routeL1.id, { ...lateBody(correctableL1.version,
      lateNotes.labSupport), patientId: patient.id }), 400, 'VALIDATION_FAILED').code,
    shortNote: expectProblem(await correctLate(wpLabMember, lab, routeL1.id, lateBody(correctableL1.version, '   Not her    ')),
      400, 'ORDER_ROUTE_INVALID').code,
    foundOutTomorrow: expectProblem(await correctLate(wpLabMember, lab, routeL1.id, lateBody(correctableL1.version,
      lateNotes.labSupport, { discoveredOn: lagosDay(24) })), 400, 'ORDER_ROUTE_INVALID').code,
    foundOutBeforeAcceptance: expectProblem(await correctLate(wpLabMember, lab, routeL1.id, lateBody(correctableL1.version,
      lateNotes.labSupport, { discoveredOn: lagosDay(-48) })), 400, 'ORDER_ROUTE_INVALID').code,
    withoutKey: expectProblem(await correctLate(wpLabMember, lab, routeL1.id, lateBody(correctableL1.version,
      lateNotes.labSupport), null), 400, 'IDEMPOTENCY_KEY_REQUIRED').code,
    otherLaboratory: expectProblem(await correctLate(labAdmin, lab, routeL1.id, lateBody(correctableL1.version,
      lateNotes.labSupport)), 404, 'ORDER_ROUTE_NOT_FOUND').code,
    emergency: answerOf(await call(lab, wpLabMember, 'POST', `/lab/order-routes/${routeL1.id}/wrong-patient-correction`,
      lateBody(correctableL1.version, lateNotes.labSupport), { key: freshKey('late'), purpose: 'emergency' })),
  };
  assert(late.refusals.emergency.startsWith('403'), late.refusals.emergency);
  const withoutWithdrawal = expectProblem(await correctLate(wpReceiver, lab, routeL1.id, lateBody(correctableL1.version,
    lateNotes.labSupport)), 403, 'ORDER_ROUTE_CORRECTION_PERMISSION_REQUIRED');
  assert.equal(withoutWithdrawal.permission, 'lab.result.entered-in-error');
  late.refusals.receiveOnlyMember = `403 ${withoutWithdrawal.code} (${withoutWithdrawal.permission})`;
  capabilityRollbacks += 1;
  late.refusals.staleVersion = expectProblem(await correctLate(wpLabMember, lab, routeL1.id, lateBody(acceptedL1.route.version,
    lateNotes.labSupport)), 412, 'VERSION_CONFLICT').code;
  capabilityRollbacks += 1;
  assert.deepEqual(await wpCounts(routeL1.id), { reports: 0, state: 'completed', ended_kind: 'support' }, 'a refusal wrote');
  assert.equal(await capabilityRows(), 0, 'a refusal left a capability');
  // The scientist corrects it: the result is withdrawn, the ending (support's) kept, the patient told.
  const keyL1 = freshKey('late-l1');
  const bodyL1 = lateBody(correctableL1.version, `  ${lateNotes.labSupport}  `);
  const correctedL1 = expectStatus(await correctLate(wpLabMember, lab, routeL1.id, bodyL1, keyL1), 200,
    'late correction (lab, group 2)');
  lateCommitted += 1;
  assert.deepEqual(correctedL1, { route: { id: routeL1.id, version: correctedL1.route.version,
    effectiveState: correctableL1.effectiveState, endedKind: 'support' }, late: true, endedKindBefore: 'support', resultsVoided: 1,
  resultReportsMarked: 1, dispensingReversed: false, correctableUntil: deadlineL1, replayed: false });
  assert.equal(typeof correctedL1.route.version, 'number');
  assert.equal(await capabilityRows(), 0, 'the capability outlived its command');
  const afterL1 = await readsOf('lab_request', lrL1, routeL1);
  assert.deepEqual(untilOnAll(afterL1), [null, null, null, null], 'a deadline after the correction');
  for (const read of [afterL1.c4, afterL1.c3, afterL1.c5, afterL1.c21]) {
    assert.equal(read.wrongPatient?.late, true, JSON.stringify(read));
  }
  assert.equal(afterL1.c21.correction, 'reported');
  assert.deepEqual([afterL1.c3.endedKind, afterL1.c3.endedAt, afterL1.c3.results.map(item => [item.kind, item.resultId])],
    ['support', supportClosedReads.c3.endedAt, [['released', resultL1], ['entered_in_error', resultL1]]]);
  assert(afterL1.c3.results.find(item => item.kind === 'entered_in_error').numericValue === null);
  const reportedL1 = await lookupOne(wpLabMember, lab, routeL1);
  assert.deepEqual([reportedL1.correction, reportedL1.details, reportedL1.wrongPatient?.late], ['reported', null, true]);
  assert.equal(reportedL1.wrongPatient.reportedAt, afterL1.c3.wrongPatient.reportedAt);
  // The sender's Overview: the late item, its ending support's close, reported after it.
  const lateOverview = expectStatus(await call(ehr, doctor, 'GET', '/ehr/order-routes/wrong-patient'), 200, 'Overview');
  assert.equal(lateOverview.lateCorrection, true);
  const overviewL1 = lateOverview.items.find(item => item.routeId === routeL1.id);
  assert.deepEqual([overviewL1?.late, overviewL1?.endedKindBefore, overviewL1?.endedAt, overviewL1?.resultsWithdrawn],
    [true, 'support', supportClosedReads.c3.endedAt, 1], JSON.stringify(overviewL1));
  assert(Date.parse(overviewL1.reportedAt) > Date.parse(overviewL1.endedAt));
  // The patient: told in the inbox, the result gone from the record.
  const noticeL1 = await inboxNotice('ORDER_ROUTE_WRONG_PATIENT_CORRECTED', routeL1.id);
  assert.deepEqual(noticeL1?.metadata, { routeId: routeL1.id, kind: 'lab_request', orderingFacilityName: hospital.name,
    receivingFacilityName: wpLab.name });
  assert(!(await myLabResults()).includes(resultL1), 'the withdrawn result is still in the patient\'s record');
  // B: no read of the patient's records came with the correction.
  const itemAfterL1 = await labCall(wpLabMember, 'GET', `/work-items/${acceptedL1.workItemId}`);
  assert([403, 404].includes(itemAfterL1.status), `B read the item after the correction: ${answerOf(itemAfterL1)}`);
  // Replay, another key, item 3's report.
  const replayL1 = expectStatus(await correctLate(wpLabMember, lab, routeL1.id, bodyL1, keyL1), 200, 'late replay');
  assert.deepEqual(replayL1, { ...correctedL1, route: { ...correctedL1.route, version: replayL1.route.version }, replayed: true });
  late.anotherKey = expectProblem(await correctLate(wpLabMember, lab, routeL1.id, lateBody(replayL1.route.version,
    lateNotes.labSupport)), 409, 'ORDER_ROUTE_ALREADY_REPORTED').code;
  late.itemThreesReport = expectProblem(await reportWrong(wpLabMember, lab, routeL1.id, { expectedVersion: replayL1.route.version,
    reason: 'other', note: lateNotes.labSupport }), 409, 'ORDER_ROUTE_ALREADY_ENDED').code;
  // Support: the late report, flagged, with what its review requires (D17-6); the console cannot close it without them.
  const lateReports = expectStatus(await adminCall('GET', '/admin/wrong-patient-reports?status=unreviewed'), 200, 'reports');
  assert.equal(lateReports.lateCorrection, true);
  const reportL1 = lateReports.items.find(item => item.routeId === routeL1.id);
  assert.deepEqual([reportL1.late, reportL1.endedKindBefore, reportL1.discoveredBy, reportL1.discoveredOn,
    reportL1.orderingSenderActive, reportL1.requiredActions, reportL1.reporterLateReportsLast30Days, reportL1.stateBefore,
    reportL1.note], [true, 'support', 'patient', bodyL1.discoveredOn, true, ['referred_to_dpo', 'ordering_facility_told'], 1, 'completed',
    lateNotes.labSupport]);
  assert(reportL1.flags.includes('late_correction'), JSON.stringify(reportL1.flags));
  const lateReview = (actions, version) => adminCall('POST', `/admin/wrong-patient-reports/${reportL1.reportId}/review`,
    { actions, note: 'Phoned the hospital the same day and referred it to the DPO' }, { ifMatch: version });
  const noFurther = expectProblem(await lateReview(['no_further_action'], reportL1.version), 400,
    'WRONG_PATIENT_REVIEW_REFERRAL_REQUIRED');
  assert.equal(noFurther.required, 'referred_to_dpo,ordering_facility_told');
  const dpoOnly = expectProblem(await lateReview(['referred_to_dpo'], reportL1.version), 400,
    'WRONG_PATIENT_REVIEW_REFERRAL_REQUIRED');
  assert.equal(dpoOnly.required, 'ordering_facility_told');
  const reviewedL1 = expectStatus(await lateReview(['ordering_facility_told', 'referred_to_dpo'], reportL1.version), 200,
    'late review');
  assert.deepEqual(reviewedL1.actions, ['ordering_facility_told', 'referred_to_dpo']);
  late.labSupportClosed = { open: { lookup: 'open, with details', command: late.stillOpen, deadline: 'the same on C4, C3, C5, C21' },
    afterSupportClose: { lookup: 'correctable, details with one return', deadline: 'unchanged on all four' },
    corrected: { endedKind: 'support (kept)', endedKindBefore: 'support', resultsVoided: 1, resultReportsMarked: 1 },
    after: { deadline: 'null on all four', c21: 'reported', ordering: ['released', 'entered_in_error (no value)'],
      overview: 'late, endedAt support\'s close', patient: 'ORDER_ROUTE_WRONG_PATIENT_CORRECTED, result gone',
      receiverItemRead: itemAfterL1.status },
    replay: 'replayed true', anotherKey: late.anotherKey, itemThreesReport: late.itemThreesReport,
    support: { flags: reportL1.flags, requiredActions: reportL1.requiredActions,
      review: { noFurtherAction: `400 ${noFurther.code} (${noFurther.required})`, dpoOnly: `400 (${dpoOnly.required})`,
        both: 200 } } };

  // The served signal: the lists, Find, the reports list and the Overview carry lateCorrection; the work list only
  // for a member who may receive (a role that reads the work list without receiving, owner SQL).
  const lateLists = { labRequests: expectStatus(await ehrCall(doctor, 'GET', `${enc}/lab-requests`), 200, 'lab requests'),
    prescriptions: expectStatus(await ehrCall(doctor, 'GET', `${enc}/prescriptions`), 200, 'prescriptions'),
    find: expectStatus(await adminCall('GET', `/admin/order-routes?reference=${routeL1.reference}`), 200, 'find'),
    workList: expectStatus(await labCall(wpLabMember, 'GET', '/work-items'), 200, 'work list'),
    pharmacyWorkList: expectStatus(await pharmacyCall(pharmacist, 'GET', '/work-items'), 200, 'pharmacy work list') };
  for (const [name, answer] of Object.entries(lateLists)) assert.equal(answer.lateCorrection, true, name);
  const wpReader = await invited(wpLabAdmin, HOSTS.lab, wpLab.facilityId, { name: 'Lola Workreader',
    email: synthetic('wp-lab-reader'), role: 'lab', licenceBody: 'MLSCN', licenceNumber: 'MLSCN/80088' });
  await owner.query(`insert into auth.roles (code, description) values ('verifier_lab_work_reader',
    'Order-route verifier: reads the lab work list, does not receive lab requests') on conflict do nothing`);
  await owner.query(`insert into auth.role_permissions (role_code, permission_code)
    values ('verifier_lab_work_reader', 'lab.work-item.read') on conflict do nothing`);
  await age(`with old as (update auth.account_roles set revoked_at = clock_timestamp(), revoked_by = $2,
        revocation_reason = 'Order-route verifier: a work-list reader'
      where account_id = $1 and role_code = 'lab' and scope_type = 'facility' and revoked_at is null
      returning membership_id, facility_id)
    insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
    select gen_random_uuid(), $1, 'verifier_lab_work_reader', 'facility', membership_id, facility_id,
      'Order-route verifier: a work-list reader' from old`, [wpReader.accountId, wpLabAdmin.accountId]);
  const readerList = expectStatus(await labCall(wpReader, 'GET', '/work-items'), 200, 'reader work list');
  assert(!('lateCorrection' in readerList) && !('receives' in readerList), JSON.stringify(Object.keys(readerList)));
  const readerLookup = expectProblem(await lookupLate(wpReader, lab, routeL1.reference), 403, 'PERMISSION_DENIED').code;
  late.servedSignal = { labRequests: true, prescriptions: true, find: true, reports: true, overview: true, workList: true,
    pharmacyWorkList: true, memberWithoutReceive: { workList: 'no lateCorrection', lookup: `403 ${readerLookup}` } };

  // Lab, group 1 (accepted, lapsed): item 3's routeW3, refused as already ended there, is corrected late by the
  // member who may receive but not mark results entered in error (nothing to withdraw); it ends wrong_patient now.
  const lapsedW3 = await lookupOne(wpReceiver, lab, routeW3);
  assert.deepEqual([lapsedW3.correction, lapsedW3.returned, lapsedW3.endedKind, lapsedW3.details?.returned],
    ['correctable', false, null, []]);
  const correctedW3 = expectStatus(await correctLate(wpReceiver, lab, routeW3.id, lateBody(lapsedW3.version, lateNotes.labLapsed,
    { reason: 'wrong_order_chosen', discoveredBy: 'own_check' })), 200, 'late correction (lab, group 1, accepted)');
  lateCommitted += 1;
  assert.deepEqual({ ...correctedW3, route: { ...correctedW3.route, version: 0 } }, { route: { id: routeW3.id, version: 0,
    effectiveState: 'cancelled', endedKind: 'wrong_patient' }, late: true, endedKindBefore: null, resultsVoided: 0,
  resultReportsMarked: 0, dispensingReversed: false, correctableUntil: await deadlineOf(routeW3.id), replayed: false });
  assert.deepEqual(await wpCounts(routeW3.id), { reports: 1, state: 'cancelled', ended_kind: 'wrong_patient' });
  assert((await inboxNotice('ORDER_ROUTE_WRONG_PATIENT', routeW3.id)), 'no ORDER_ROUTE_WRONG_PATIENT notice for routeW3');
  const overviewW3 = expectStatus(await call(ehr, doctor, 'GET', '/ehr/order-routes/wrong-patient'), 200, 'Overview').items
    .find(item => item.routeId === routeW3.id);
  assert.deepEqual([overviewW3?.late, overviewW3?.endedKindBefore, overviewW3?.resultsWithdrawn], [true, null, 0]);
  // Lab, group 1 (completed, lapsed): a completed order aged past its window.
  const lrL2 = await newLabRequest();
  const routeL2 = expectStatus(await send(doctor, 'lab_request', lrL2, wpLab.facilityId, labVersion), 201, 'send lrL2').route;
  const acceptedL2 = expectStatus(await accept(wpLabAdmin, lab, routeL2.id, 1, { kind: 'health_id', value: patient.hid }), 201,
    'accept lrL2');
  const resultL2 = await releaseResult(acceptedL2.workItemId, 8.3);
  await age(`update ehr.order_routes set writes_end_at = clock_timestamp() - interval '1 minute',
      access_ends_at = clock_timestamp() - interval '1 minute' where id = $1`, [routeL2.id]);
  const lapsedL2 = await lookupOne(wpLabMember, lab, routeL2);
  assert.deepEqual([lapsedL2.correction, lapsedL2.returned, lapsedL2.endedKind], ['correctable', true, null]);
  const correctedL2 = expectStatus(await correctLate(wpLabMember, lab, routeL2.id, lateBody(lapsedL2.version,
    lateNotes.labCompleted, { discoveredBy: 'ordering_facility' })), 200, 'late correction (lab, group 1, completed)');
  lateCommitted += 1;
  assert.deepEqual([correctedL2.route.effectiveState, correctedL2.route.endedKind, correctedL2.endedKindBefore,
    correctedL2.resultsVoided, correctedL2.resultReportsMarked], ['completed', 'wrong_patient', null, 1, 1]);
  const viewL2 = expectStatus(await ehrCall(doctor, 'GET', routesPath('lab_request', lrL2.id)), 200, 'C3 L2').items[0];
  assert.deepEqual([viewL2.endedKind, viewL2.wrongPatient?.late, viewL2.correctableUntil,
    viewL2.results.map(item => [item.kind, item.resultId])], ['wrong_patient', true, null,
    [['released', resultL2], ['entered_in_error', resultL2]]]);
  assert(await inboxNotice('ORDER_ROUTE_WRONG_PATIENT', routeL2.id), 'no ORDER_ROUTE_WRONG_PATIENT notice for routeL2');
  assert(!(await myLabResults()).includes(resultL2));
  late.labLapsed = { accepted: { route: 'cancelled (wrong_patient)', endedKindBefore: null, by: 'a receive-only member',
    notice: 'ORDER_ROUTE_WRONG_PATIENT', overview: 'late, nothing withdrawn' },
  completed: { route: 'completed (wrong_patient)', ordering: ['released', 'entered_in_error'], notice: 'ORDER_ROUTE_WRONG_PATIENT' } };

  // Too late: an order accepted 181 days ago (every time of the route aged, keeping 0086's CHECKs).
  const lrL3 = await newLabRequest();
  const routeL3 = expectStatus(await send(doctor, 'lab_request', lrL3, wpLab.facilityId, labVersion), 201, 'send lrL3').route;
  expectStatus(await accept(wpLabAdmin, lab, routeL3.id, 1, { kind: 'health_id', value: patient.hid }), 201, 'accept lrL3');
  await age(`update ehr.order_routes set created_at = created_at - interval '181 days',
      respond_by = respond_by - interval '181 days', accepted_at = accepted_at - interval '181 days',
      writes_end_at = writes_end_at - interval '181 days', access_ends_at = access_ends_at - interval '181 days'
    where id = $1`, [routeL3.id]);
  const tooLate = await lookupOne(wpLabMember, lab, routeL3);
  assert.deepEqual([tooLate.correction, tooLate.details, tooLate.correctableUntil], ['too_late', null, await deadlineOf(routeL3.id)]);
  assert(Date.parse(tooLate.correctableUntil) < Date.now());
  late.tooLate = { lookup: 'too_late, no details', command: expectProblem(await correctLate(wpLabMember, lab, routeL3.id,
    lateBody(tooLate.version, lateNotes.labLapsed, { discoveredOn: lagosDay(0) })), 409, 'ORDER_ROUTE_CORRECTION_TOO_LATE').code };
  const foundTooLate = await findRoute(routeL3);
  assert.deepEqual([foundTooLate.correction, foundTooLate.correctableUntil], ['too_late', tooLate.correctableUntil]);
  late.tooLate.find = 'too_late, the deadline past';
  assert.deepEqual(await wpCounts(routeL3.id), { reports: 0, state: 'accepted', ended_kind: null });

  // Pharmacy, group 2: dispensed, closed by support, then the dispensing reversed late.
  const rxL = await newPrescription('active');
  const rxRouteL = await sendPrescription(rxL);
  const rxAcceptedL = expectStatus(await acceptPrescription(rxRouteL.id, 1, { kind: 'health_id', value: patient.hid }), 201,
    'accept rxL');
  const rxItemL = expectStatus(await pharmacyCall(pharmacist, 'GET', `/work-items/${rxAcceptedL.workItemId}`), 200, 'rxL item');
  expectStatus(await pharmacyCall(pharmacist, 'POST', `/work-items/${rxAcceptedL.workItemId}/dispensings`,
    { expectedWorkItemVersion: Number(rxItemL.version), quantityDispensed: 60, quantityUnit: 'tablet',
      reason: 'Synthetic dispensing at the counter' }, { key: freshKey('dispense') }), 201, 'dispense rxL');
  const foundRxL = await findRoute(rxRouteL);
  expectStatus(await adminCall('POST', `/admin/order-routes/${rxRouteL.id}/close`,
    { reason: 'The pharmacy asked support to close it' }, { ifMatch: foundRxL.version }), 200, 'support closes rxRouteL');
  const rxCorrectable = await lookupOne(pharmacist, pharmacy, rxRouteL);
  assert.deepEqual([rxCorrectable.correction, rxCorrectable.kind, rxCorrectable.details?.what,
    rxCorrectable.details?.returned.map(item => item.withdrawn)], ['correctable', 'prescription', medicine.medicationDisplay, [false]]);
  const rxDeadline = await deadlineOf(rxRouteL.id);
  assert.deepEqual(untilOnAll(await readsOf('prescription', rxL, rxRouteL)), [rxDeadline, rxDeadline, rxDeadline, rxDeadline]);
  const rxCorrected = expectStatus(await correctLate(pharmacist, pharmacy, rxRouteL.id, lateBody(rxCorrectable.version,
    lateNotes.pharmacy, { reason: 'suspected_misuse', discoveredBy: 'ordering_facility' })), 200, 'late correction (pharmacy)');
  lateCommitted += 1;
  assert.deepEqual([rxCorrected.route.endedKind, rxCorrected.endedKindBefore, rxCorrected.dispensingReversed,
    rxCorrected.resultsVoided], ['support', 'support', true, 0]);
  const rxAfter = await readsOf('prescription', rxL, rxRouteL);
  assert.deepEqual(untilOnAll(rxAfter), [null, null, null, null]);
  assert.deepEqual([rxAfter.c3.dispensings.map(item => item.kind), rxAfter.c3.wrongPatient?.late, rxAfter.c21.correction],
    [['dispensed', 'reversed'], true, 'reported']);
  assert(await inboxNotice('ORDER_ROUTE_WRONG_PATIENT_CORRECTED', rxRouteL.id), 'no notice for the prescription');
  assert.equal((await one(`select count(*)::int as n from pharmacy.outbox_events where event_type = 'MedicationDispensingReversed'
    and patient_id = $1 and facility_id = $2 and payload->>'workItemId' = $3`,
  [patient.id, pharmacyFacility.facilityId, rxAcceptedL.workItemId])).n, 1);
  late.pharmacy = { lookup: 'correctable, the medicine, the dispensing', deadline: 'the same on C4, C3, C5, C21',
    corrected: 'dispensing reversed, support\'s ending kept', ordering: ['dispensed', 'reversed'],
    notice: 'ORDER_ROUTE_WRONG_PATIENT_CORRECTED', outbox: 'MedicationDispensingReversed' };

  // The limits (D17-9): 5 late corrections per member and 20 per facility in any 24 hours, exact; the refusal says
  // from when another is possible (the oldest counted report + 24 hours, rounded up to the millisecond).
  const lapsedRoute = async () => {
    const order = await newLabRequest();
    const route = expectStatus(await send(doctor, 'lab_request', order, wpLab.facilityId, labVersion), 201, 'send').route;
    const accepted = expectStatus(await accept(wpLabAdmin, lab, route.id, 1, { kind: 'health_id', value: patient.hid }), 201,
      'accept');
    await age(`update ehr.order_routes set writes_end_at = clock_timestamp() - interval '1 minute',
        access_ends_at = clock_timestamp() - interval '1 minute' where id = $1`, [route.id]);
    return { route, version: accepted.route.version };
  };
  const correctLapsed = async (who, label) => {
    const { route, version } = await lapsedRoute();
    const answer = await correctLate(who, lab, route.id, lateBody(version, lateNotes.batch,
      { reason: 'other', discoveredBy: 'own_check' }));
    if (answer.status === 200) lateCommitted += 1;
    return { route, answer, label };
  };
  const freeAt = async (column, value, limit) => (await one(`select to_char(date_trunc('milliseconds',
      reported_at + interval '24 hours' + interval '999 microseconds') at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') as at
    from ehr.order_route_wrong_patient_reports
    where late and ${column} = $1 and reported_at > clock_timestamp() - interval '24 hours'
    order by reported_at, id offset (select count(*) - $2 from ehr.order_route_wrong_patient_reports
      where late and ${column} = $1 and reported_at > clock_timestamp() - interval '24 hours') limit 1`, [value, limit])).at;
  // The receive-only member: routeW3 and four more, then the sixth is refused.
  for (let index = 0; index < 4; index += 1) expectStatus((await correctLapsed(wpReceiver, 'receiver')).answer, 200, 'receiver');
  const memberLimited = await correctLapsed(wpReceiver, 'receiver sixth');
  const memberRefusal = expectProblem(memberLimited.answer, 429, 'ORDER_ROUTE_CORRECTION_LIMIT');
  const memberFree = await freeAt('reported_by_account_id', wpReceiver.accountId, 5);
  assert.equal(memberRefusal.retryAfter, memberFree);
  assert.deepEqual(await wpCounts(memberLimited.route.id), { reports: 0, state: 'accepted', ended_kind: null });
  // Up to 20 at the laboratory: the administrator 5, the scientist 3 more (5), a fourth member 5; a fifth member's
  // first is refused for the facility, from the laboratory's oldest counted report + 24 hours.
  for (let index = 0; index < 5; index += 1) expectStatus((await correctLapsed(wpLabAdmin, 'administrator')).answer, 200, 'admin');
  for (let index = 0; index < 3; index += 1) expectStatus((await correctLapsed(wpLabMember, 'scientist')).answer, 200, 'member');
  const wpExtra = await invited(wpLabAdmin, HOSTS.lab, wpLab.facilityId, { name: 'Musa Fourthmember',
    email: synthetic('wp-lab-extra'), role: 'lab', licenceBody: 'MLSCN', licenceNumber: 'MLSCN/80099' });
  const wpFifth = await invited(wpLabAdmin, HOSTS.lab, wpLab.facilityId, { name: 'Ngozi Fifthmember',
    email: synthetic('wp-lab-fifth'), role: 'lab', licenceBody: 'MLSCN', licenceNumber: 'MLSCN/80100' });
  for (let index = 0; index < 5; index += 1) expectStatus((await correctLapsed(wpExtra, 'fourth')).answer, 200, 'fourth');
  const lateAtLab = (await one(`select count(*)::int as n from ehr.order_route_wrong_patient_reports where late
    and receiving_facility_id = $1 and reported_at > clock_timestamp() - interval '24 hours'`, [wpLab.facilityId])).n;
  assert.equal(lateAtLab, 20);
  const facilityLimited = await correctLapsed(wpFifth, 'fifth');
  const facilityRefusal = expectProblem(facilityLimited.answer, 429, 'ORDER_ROUTE_CORRECTION_LIMIT');
  const facilityFree = await freeAt('receiving_facility_id', wpLab.facilityId, 20);
  assert.equal(facilityRefusal.retryAfter, facilityFree);
  assert.notEqual(facilityFree, memberFree);
  assert.deepEqual(await wpCounts(facilityLimited.route.id), { reports: 0, state: 'accepted', ended_kind: null });
  // The pharmacy is another facility: its count is its own.
  late.limits = { member: { corrected: 5, sixth: `429 ${memberRefusal.code}`, retryAfter: 'the member\'s oldest + 24 h, exact' },
    facility: { corrected: lateAtLab, twentyFirst: `429 ${facilityRefusal.code} (a member with none)`,
      retryAfter: 'the laboratory\'s oldest + 24 h, exact' }, refusedRoutes: 'unchanged, no report' };

  // The capability never outlives its command, and the runtimes can neither read nor write it, nor call the command.
  assert.equal(await capabilityRows(), 0, 'a capability row is left');
  const labRuntime = new Client({ connectionString: databaseUrl('hid_lab_api_runtime') });
  await labRuntime.connect();
  const runtimeCodes = {};
  try {
    for (const [name, sql] of [['read', 'select count(*) from ehr.order_route_correction_capabilities'],
      ['insert', `insert into ehr.order_route_correction_capabilities (transaction_id, route_id, kind, receiving_facility_id,
        patient_id, membership_id) values (pg_current_xact_id(), '${routeL3.id}', 'lab_request', '${wpLab.facilityId}',
        '${patient.id}', '${randomUUID()}')`],
      ['command', `select * from ehr.correct_wrong_patient_order_route('lab_request', '${routeL3.id}', 1, 'other', 'own_check',
        current_date, 'Synthetic attempt by the runtime itself', 'verifier-runtime-attempt-0001', repeat('a', 64)::char(64))`]]) {
      runtimeCodes[name] = await labRuntime.query(sql).then(() => 'allowed', error => error.code);
    }
  } finally {
    await labRuntime.end();
  }
  assert.deepEqual(runtimeCodes, { read: '42501', insert: '42501', command: '42501' });
  // Inserts = deletes + the refusals that came after the capability was written; read from fresh owner sessions until
  // every service process has flushed its statistics.
  const statsDeadline = Date.now() + 30_000;
  let capabilityStats;
  for (;;) {
    const fresh = new Client({ host: socket, port, user: pgUser, database: isolated });
    await fresh.connect();
    try {
      capabilityStats = (await fresh.query(`select n_tup_ins::int as inserted, n_tup_del::int as deleted, n_tup_upd::int as updated
        from pg_stat_user_tables where schemaname = 'ehr' and relname = 'order_route_correction_capabilities'`)).rows[0];
    } finally {
      await fresh.end();
    }
    if (capabilityStats.inserted === lateCommitted + capabilityRollbacks && capabilityStats.deleted === lateCommitted) break;
    assert(Date.now() < statsDeadline, `capability statistics ${JSON.stringify(capabilityStats)}, expected ${lateCommitted} committed`
      + ` and ${capabilityRollbacks} rolled back`);
    await new Promise(done => setTimeout(done, 500));
  }
  assert.equal(capabilityStats.updated, 0);
  late.capability = { rowsLeft: 0, runtime: runtimeCodes, statistics: { ...capabilityStats, committed: lateCommitted,
    rolledBackAfterWriting: capabilityRollbacks } };

  // Audit: B's own rows (with the patient, never the note), the lookups' rows (no patient, the route ids), the
  // system rows at A and B (late), and no note anywhere.
  const bLateRows = await all(`select patient_id, details from audit.events where action = 'lab.order-route.wrong-patient-correction'
    and resource_id = $1 order by sequence_id`, [routeL1.id]);
  assert.deepEqual(bLateRows.map(row => [row.patient_id, row.details.replayed, row.details.late, row.details.endedKindBefore,
    row.details.discoveredBy, row.details.discoveredOn]), [[patient.id, false, true, 'support', 'patient', bodyL1.discoveredOn],
    [patient.id, true, true, 'support', 'patient', bodyL1.discoveredOn]]);
  const lookupRows = await all(`select action, patient_id, details from audit.events
    where action in ('lab.order-route.correctable', 'pharmacy.order-route.correctable') order by sequence_id`);
  assert(lookupRows.length >= 7 && lookupRows.every(row => row.patient_id === null && Array.isArray(row.details.routeIds)
    && Array.isArray(row.details.states) && row.details.found === row.details.routeIds.length), JSON.stringify(lookupRows.slice(0, 3)));
  const lookupRowsWithoutIds = lookupRows.map(row => JSON.stringify(row.details.routeIds.reduce((text, id) => text.split(id)
    .join('<route id>'), JSON.stringify(row.details))));
  assertNone(lookupRowsWithoutIds, [routeL1.reference, rxRouteL.reference, patient.fullName, patient.hid, labTest.testDisplay],
    'the lookups\' rows');
  const requestRows = await all(`select patient_id from audit.events where action in
    ('api.lab.order-route.correctable.request', 'api.lab.order-route.wrong-patient-correction.request')`);
  assert(requestRows.length > 0 && requestRows.every(row => row.patient_id === null), 'an interceptor row names a patient');
  const systemLateRows = await all(`select facility_id, details from audit.events where action = 'ehr.order-route.wrong-patient'
    and resource_id = $1 order by facility_id`, [routeL1.id]);
  assert.deepEqual(systemLateRows.map(row => [row.facility_id, row.details.late, row.details.endedKindBefore,
    row.details.discoveredBy]), [hospital.facilityId, wpLab.facilityId].sort().map(facility => [facility, true, 'support', 'patient']));
  const lateNoteValues = Object.values(lateNotes);
  const lateNoteRows = await all(`select action from audit.events where ${lateNoteValues.map((_, index) =>
    `strpos(coalesce(details::text, '') || coalesce(reason, ''), $${index + 1}) > 0`).join(' or ')}`, lateNoteValues);
  assert.deepEqual(lateNoteRows, [], `a late note reached an audit row: ${JSON.stringify(lateNoteRows)}`);
  for (const [name, log] of childLogs) {
    const text = log.join('');
    for (const note of lateNoteValues) assert(!text.includes(note.slice(0, 24)), `${name} logged a late note`);
  }
  late.audit = { receiver: 'with the patient, how and when found out, never the note', lookups: `${lookupRows.length} rows, no patient,`
    + ' route ids and states only', interceptor: 'no patient', system: 'A and B, late, endedKindBefore', notes: 'in no row or log' };
  evidence.lateCorrection = late;
  step('late correction (D17): lab group 2 after support\'s close, lab group 1 accepted and completed, too late, pharmacy, '
    + 'refusals, the lookup, the limits, the capability');

  // ── 12e. "We can't complete this order" (D18, 0091): a laboratory or pharmacy ends an order it accepted and cannot
  // complete ──
  // At a laboratory signed up for this block (its administrator and a scientist invited through P4b, so a result can
  // be entered by one and checked by the other, and the other laboratories' counts stay as asserted below) and at the
  // pharmacy above. Owner SQL only ages routes, writes synthetic endings for the limits (their key and guard off, and
  // removed again), and reads what the database holds.
  const unable = {};
  const ulLab = await signUp({ label: 'Unable Laboratory', organizationType: 'laboratory', productCode: 'laboratory',
    administratorName: 'Obinna Eke' });
  await review(ulLab, 'lab', { body: 'MLSCN', number: 'MLSCN/70088' });
  const ulLabAdmin = await signInStaff(ulLab.email, HOSTS.lab, ulLab.facilityId, { name: ulLab.administratorName });
  const ulLabMember = await invited(ulLabAdmin, HOSTS.lab, ulLab.facilityId, { name: 'Pelumi Unablemember',
    email: synthetic('ul-lab-member'), role: 'lab', licenceBody: 'MLSCN', licenceNumber: 'MLSCN/80122' });
  const cannotComplete = (who, base, routeId, body, key = freshKey('unable'), extra = {}) => call(base, who, 'POST',
    `/${kindPath(base)}/order-routes/${routeId}/cannot-complete`, body, { ...(key === null ? {} : { key }), ...extra });
  const unableCounts = async routeId => one(`select
      (select count(*)::int from ehr.order_route_unable_endings where route_id = $1) as endings,
      (select state from ehr.order_routes where id = $1) as state,
      (select ended_kind from ehr.order_routes where id = $1) as ended_kind`, [routeId]);
  const storedRoute = async routeId => one(`select row_version, state, ended_kind, ended_at, writes_end_at, access_ends_at,
      ended_by_account_id from ehr.order_routes where id = $1`, [routeId]);
  const endingOf = async routeId => one(`select reason_code, accession_made, specimens_collected, results_recorded,
      critical_candidates, critical_value_told, ended_by_acceptor, minutes_after_acceptance
    from ehr.order_route_unable_endings where route_id = $1`, [routeId]);
  const sendU = async () => {
    const order = await newLabRequest();
    const route = expectStatus(await send(doctor, 'lab_request', order, ulLab.facilityId, labVersion), 201, 'send to ulLab').route;
    return { order, route };
  };
  const acceptU = async route => expectStatus(await accept(ulLabAdmin, lab, route.id, 1,
    { kind: 'health_id', value: patient.hid }), 201, `accept ${route.reference}`);
  // The laboratory's work on an order: the scientist accessions, collects, receives, runs and enters a result; the
  // administrator (a second member) verifies and releases it when asked.
  const ulWork = async (workItemId, { value = 7.1, flag = 'high', verify = false, release = false } = {}) => {
    const accessioned = expectStatus(await labCall(ulLabMember, 'POST', `/work-items/${workItemId}/accession`,
      { requirements: [{ specimenType: 'blood' }], reason: 'Synthetic accession of an order from another facility' },
    { key: freshKey('accession') }), 201, 'accession');
    let sample = accessioned.specimens[0];
    sample = expectStatus(await labCall(ulLabMember, 'POST', `/accessions/${accessioned.id}/specimens/${sample.id}/collect`,
      { expectedVersion: sample.version, collectedAt: now() }, { key: freshKey('collect') }), 201, 'collect');
    sample = expectStatus(await labCall(ulLabMember, 'POST', `/accessions/${accessioned.id}/specimens/${sample.id}/receive`,
      { expectedVersion: sample.version, receivedAt: now() }, { key: freshKey('receive') }), 201, 'receive');
    let run = expectStatus(await labCall(ulLabMember, 'POST', `/specimens/${sample.id}/executions`,
      { expectedSpecimenVersion: sample.version, startedAt: now(), reason: 'Synthetic run of a routed order' },
    { key: freshKey('execution') }), 201, 'execution');
    run = expectStatus(await labCall(ulLabMember, 'POST', `/executions/${run.id}/complete`,
      { expectedVersion: run.version, completedAt: now() }, { key: freshKey('complete') }), 201, 'complete');
    const entered = expectStatus(await labCall(ulLabMember, 'POST', `/executions/${run.id}/results`,
      { expectedExecutionVersion: run.version, resultType: 'numeric', numericValue: value, unit: '%', referenceRange: '4.0-5.6',
        abnormalFlag: flag }, { key: freshKey('result') }), 201, 'result');
    const resultId = entered.id ?? entered.result?.id;
    if (verify || release) {
      expectStatus(await labCall(ulLabAdmin, 'POST', `/results/${resultId}/verify`, { expectedResultVersion: 1, occurredAt: now(),
        reason: 'Verified by a second laboratory member' }, { key: freshKey('verify') }), 201, 'verify');
    }
    if (release) {
      expectStatus(await labCall(ulLabAdmin, 'POST', `/results/${resultId}/release`, { expectedResultVersion: 1, occurredAt: now(),
        reason: 'Released to the ordering facility' }, { key: freshKey('release') }), 201, 'release');
    }
    return { accessionId: accessioned.id, specimen: sample, run, resultId };
  };
  // What the ordering facility reads of one order: C4 on the list and on the order's own read, and C3's view.
  const orderingReads = async (kind, order, route) => ({
    list: expectStatus(await ehrCall(doctor, 'GET', `${enc}/${ordersPath(kind)}`), 200, 'list').items
      .find(item => item.id === order.id)?.orderRoute,
    c4: expectStatus(await ehrCall(doctor, 'GET', `${enc}/${ordersPath(kind)}/${order.id}`), 200, 'C4').orderRoute,
    c3: expectStatus(await ehrCall(doctor, 'GET', routesPath(kind, order.id)), 200, 'C3').items.find(item => item.id === route.id),
  });
  const notCompletedOnAll = reads => [reads.list?.notCompleted, reads.c4?.notCompleted, reads.c3?.notCompleted];
  const myRouteU = async route => expectStatus(await patientCall(ehr, 'GET', '/ehr/me/order-routes'), 200, 'C5').items
    .find(item => item.id === route.id);
  const ulWorkList = async who => expectStatus(await labCall(who, 'GET', '/work-items'), 200, 'work list');
  const unableNotes = { withSample: 'The person who gave the sample was not the patient; found when the patient phoned',
    nothingRecorded: 'We accepted it for her sister at the counter; found in our own weekly check',
    refused: 'The analyser is down until Friday' };

  // 1. Nothing recorded (D18-1, D18-2): the scientist ends it; the laboratory stops reading it at once.
  const { order: lrU1, route: routeU1 } = await sendU();
  unable.beforeAcceptance = expectProblem(await cannotComplete(ulLabMember, lab, routeU1.id, { expectedVersion: 1,
    reason: 'test_not_offered', confirmedPatient: true }), 409, 'ORDER_ROUTE_NOT_ACCEPTED').code;
  const acceptedU1 = await acceptU(routeU1);
  const versionU1 = acceptedU1.route.version;
  // The served signal (D18-13): the work list says so to a member who may receive lab requests, and to no one else.
  const listU1 = await ulWorkList(ulLabMember);
  assert.equal(listU1.cannotComplete, true);
  assert.deepEqual(Object.keys(listU1).slice(-4), ['lateCorrection', 'cannotComplete', 'crossFacilityOrders',
    'crossFacilityWork']);
  const cardU1 = listU1.items.find(item => item.id === acceptedU1.workItemId);
  assert.deepEqual([cardU1?.orderRoute.effectiveState, cardU1?.orderRoute.access, cardU1?.orderRoute.endedKind,
    cardU1?.orderRoute.version], ['accepted', 'work', null, versionU1]);
  const readerU = await ulWorkList(wpReader);
  assert(!('cannotComplete' in readerU) && !('lateCorrection' in readerU), JSON.stringify(Object.keys(readerU)));
  // Refusals, each writing nothing.
  const bodyU1 = { expectedVersion: versionU1, reason: 'test_not_offered', confirmedPatient: true };
  const { confirmedPatient: _confirmed, ...unconfirmedU1 } = bodyU1;
  unable.refusals = {
    withoutKey: expectProblem(await cannotComplete(ulLabMember, lab, routeU1.id, bodyU1, null), 400,
      'IDEMPOTENCY_KEY_REQUIRED').code,
    pharmacyReason: expectProblem(await cannotComplete(ulLabMember, lab, routeU1.id, { ...bodyU1, reason: 'out_of_stock' }), 400,
      'VALIDATION_FAILED').code,
    withoutConfirmedPatient: expectProblem(await cannotComplete(ulLabMember, lab, routeU1.id, unconfirmedU1), 400,
      'VALIDATION_FAILED').code,
    confirmedPatientFalse: expectProblem(await cannotComplete(ulLabMember, lab, routeU1.id, { ...bodyU1,
      confirmedPatient: false }), 400, 'VALIDATION_FAILED').code,
    freeText: expectProblem(await cannotComplete(ulLabMember, lab, routeU1.id, { ...bodyU1,
      note: unableNotes.refused }), 400, 'VALIDATION_FAILED').code,
    staleVersion: expectProblem(await cannotComplete(ulLabMember, lab, routeU1.id, { ...bodyU1, expectedVersion: versionU1 - 1 }),
      412, 'VERSION_CONFLICT').code,
    otherLaboratory: expectProblem(await cannotComplete(labAdmin, lab, routeU1.id, bodyU1), 404, 'ORDER_ROUTE_NOT_FOUND').code,
    emergency: answerOf(await cannotComplete(ulLabMember, lab, routeU1.id, bodyU1, freshKey('unable'), { purpose: 'emergency' })),
    withoutReceivePermission: expectProblem(await cannotComplete(wpReader, lab, routeU1.id, bodyU1), 403,
      'PERMISSION_DENIED').code,
  };
  assert(unable.refusals.emergency.startsWith('403'), unable.refusals.emergency);
  assert.deepEqual(await unableCounts(routeU1.id), { endings: 0, state: 'accepted', ended_kind: null }, 'a refusal wrote');
  // The ending: cancelled / receiving_unable, writes and reads closed at once, the reason and B's facts kept.
  const keyU1 = freshKey('unable-u1');
  const endedU1 = expectStatus(await cannotComplete(ulLabMember, lab, routeU1.id, bodyU1, keyU1), 200,
    'cannot complete (lab, nothing recorded)');
  const storedU1 = await storedRoute(routeU1.id);
  assert.deepEqual(endedU1, { route: { id: routeU1.id, version: versionU1 + 1, effectiveState: 'cancelled',
    endedKind: 'receiving_unable' }, reason: 'test_not_offered', readUntil: storedU1.access_ends_at.toISOString(),
  specimensCollected: 0, resultsRecorded: 0, criticalCandidates: 0, replayed: false });
  assert.deepEqual([Number(storedU1.row_version), storedU1.state, storedU1.ended_kind, storedU1.ended_by_account_id],
    [versionU1 + 1, 'cancelled', 'receiving_unable', ulLabMember.accountId]);
  assert(Math.abs(storedU1.access_ends_at - storedU1.ended_at) < 1000 && storedU1.access_ends_at <= Date.now()
    && storedU1.writes_end_at <= Date.now(), `reads end at once: ${JSON.stringify(storedU1)}`);
  assert.deepEqual(await endingOf(routeU1.id), { reason_code: 'test_not_offered', accession_made: false, specimens_collected: 0,
    results_recorded: 0, critical_candidates: 0, critical_value_told: false, ended_by_acceptor: false,
    minutes_after_acceptance: 0 });
  // Replay, the key with another request, another key, item 3's report, support's Close, the same order again.
  const replayU1 = expectStatus(await cannotComplete(ulLabMember, lab, routeU1.id, bodyU1, keyU1), 200, 'replay');
  assert.deepEqual(replayU1, { ...endedU1, replayed: true });
  unable.keyReused = expectProblem(await cannotComplete(ulLabMember, lab, routeU1.id, { ...bodyU1, reason: 'other' }, keyU1), 409,
    'IDEMPOTENCY_KEY_REUSED').code;
  unable.anotherKey = expectProblem(await cannotComplete(ulLabAdmin, lab, routeU1.id, { ...bodyU1,
    expectedVersion: endedU1.route.version }), 409, 'ORDER_ROUTE_ALREADY_ENDED').code;
  unable.itemThreesReport = expectProblem(await reportWrong(ulLabMember, lab, routeU1.id, { expectedVersion: endedU1.route.version,
    reason: 'other', note: 'Synthetic attempt after the ending' }), 409, 'ORDER_ROUTE_ALREADY_ENDED').code;
  unable.supportClose = expectProblem(await adminCall('POST', `/admin/order-routes/${routeU1.id}/close`,
    { reason: 'The laboratory asked support to close it' }, { ifMatch: endedU1.route.version }), 409,
  'ORDER_ROUTE_ALREADY_CLOSED').code;
  const lrU1Now = expectStatus(await ehrCall(doctor, 'GET', `${enc}/lab-requests/${lrU1.id}`), 200, 'lrU1');
  unable.resend = expectProblem(await send(doctor, 'lab_request', lrU1Now, ulLab.facilityId, labVersion), 409,
    'ORDER_ROUTE_ORDER_IN_WORK').code;
  assert.equal(await one('select count(*)::int as n from ehr.order_route_unable_endings where route_id = $1', [routeU1.id])
    .then(row => row.n), 1);
  // A: why, and that nothing was recorded; the ending as a receiving-side event; no re-send.
  const readsU1 = await orderingReads('lab_request', lrU1, routeU1);
  assert.deepEqual(notCompletedOnAll(readsU1), Array(3).fill({ reason: 'test_not_offered', sampleTaken: false,
    resultRecorded: false }));
  assert.deepEqual([readsU1.c3.effectiveState, readsU1.c3.endedKind, readsU1.c3.resendAllowed, readsU1.c3.wrongPatient,
    readsU1.c3.correctableUntil, readsU1.c3.results], ['cancelled', 'receiving_unable', false, null, await deadlineOf(routeU1.id), []]);
  const endingEvent = readsU1.c3.events.find(event => event.type === 'cancelled');
  assert.deepEqual([endingEvent?.side, endingEvent?.reasonCode, endingEvent?.stateAfter], ['receiving', 'receiving_unable',
    'cancelled'], JSON.stringify(readsU1.c3.events));
  assertNone(readsU1, [ulLabMember.name, ulLabMember.accountId, keyU1], 'A\'s reads');
  // P: the order as cancelled at B, correctable as D17 says, no reason; the new inbox notice.
  const myU1 = await myRouteU(routeU1);
  assert.deepEqual([myU1?.effectiveState, myU1?.endedKind, myU1?.correctableUntil, 'notCompleted' in (myU1 ?? {})],
    ['cancelled', 'receiving_unable', await deadlineOf(routeU1.id), false]);
  const noticeU1 = await inboxNotice('ORDER_ROUTE_NOT_COMPLETED', routeU1.id);
  assert.deepEqual(noticeU1?.metadata, { routeId: routeU1.id, kind: 'lab_request', orderingFacilityName: hospital.name,
    receivingFacilityName: ulLab.name });
  assertNone(noticeU1, ['test_not_offered'], 'the patient\'s notice');
  // B: the order leaves its work list at once; its own item read is refused; the lookup says it may still be corrected.
  assert(!(await ulWorkList(ulLabMember)).items.some(item => item.id === acceptedU1.workItemId), 'still on the work list');
  const itemU1 = await labCall(ulLabMember, 'GET', `/work-items/${acceptedU1.workItemId}`);
  assert([403, 404].includes(itemU1.status), `B read the item after its reads ended: ${answerOf(itemU1)}`);
  const lookupU1 = await lookupOne(ulLabMember, lab, routeU1);
  assert.deepEqual([lookupU1.correction, lookupU1.effectiveState, lookupU1.endedKind, lookupU1.returned, lookupU1.wrongPatient],
    ['correctable', 'cancelled', 'receiving_unable', false, null]);
  // Support: Find shows the ending and the served signal.
  const foundU1 = await findRoute(routeU1);
  assert.deepEqual([foundU1.effectiveState, foundU1.endedKind, foundU1.closable, foundU1.correction], ['cancelled',
    'receiving_unable', false, 'correctable']);
  assert.equal(expectStatus(await adminCall('GET', `/admin/order-routes?reference=${routeU1.reference}`), 200, 'find')
    .cannotComplete, true);
  unable.nothingRecorded = { answer: 'cancelled, receiving_unable, readUntil = the ending', replay: 'replayed true',
    keyReused: unable.keyReused, anotherKey: unable.anotherKey, itemThreesReport: unable.itemThreesReport,
    supportClose: unable.supportClose, resend: unable.resend, ordering: 'notCompleted on the list, C4 and C3; cancelled event',
    patient: 'ORDER_ROUTE_NOT_COMPLETED; C5 correctable, no reason', receiver: `off the work list, item read ${itemU1.status}`,
    lookup: 'correctable', find: 'cancelled, receiving_unable, closable false' };

  // 2. The pharmacy (D18-2: its reads end at once): out of stock; nothing can be dispensed afterwards.
  const rxU = await newPrescription('active');
  const rxRouteU = await sendPrescription(rxU);
  const rxAcceptedU = expectStatus(await acceptPrescription(rxRouteU.id, 1, { kind: 'health_id', value: patient.hid }), 201,
    'accept rxU');
  const rxItemU = expectStatus(await pharmacyCall(pharmacist, 'GET', `/work-items/${rxAcceptedU.workItemId}`), 200, 'rxU item');
  const rxList = expectStatus(await pharmacyCall(pharmacist, 'GET', '/work-items'), 200, 'pharmacy work list');
  assert.equal(rxList.cannotComplete, true);
  const rxBody = { expectedVersion: rxAcceptedU.route.version, reason: 'out_of_stock', confirmedPatient: true };
  unable.pharmacyRefusals = {
    criticalValueTold: expectProblem(await cannotComplete(pharmacist, pharmacy, rxRouteU.id, { ...rxBody, criticalValueTold: true }),
      400, 'VALIDATION_FAILED').code,
    labReason: expectProblem(await cannotComplete(pharmacist, pharmacy, rxRouteU.id, { ...rxBody, reason: 'test_not_offered' }), 400,
      'VALIDATION_FAILED').code,
  };
  const rxEnded = expectStatus(await cannotComplete(pharmacist, pharmacy, rxRouteU.id, rxBody), 200, 'cannot complete (pharmacy)');
  const rxStored = await storedRoute(rxRouteU.id);
  assert.deepEqual(rxEnded, { route: { id: rxRouteU.id, version: rxAcceptedU.route.version + 1, effectiveState: 'cancelled',
    endedKind: 'receiving_unable' }, reason: 'out_of_stock', readUntil: rxStored.access_ends_at.toISOString(),
  specimensCollected: 0, resultsRecorded: 0, criticalCandidates: 0, replayed: false });
  assert(Math.abs(rxStored.access_ends_at - rxStored.ended_at) < 1000, 'a pharmacy keeps no reading days');
  const rxDispense = await pharmacyCall(pharmacist, 'POST', `/work-items/${rxAcceptedU.workItemId}/dispensings`,
    { expectedWorkItemVersion: Number(rxItemU.version), quantityDispensed: 60, quantityUnit: 'tablet',
      reason: 'Synthetic dispensing after the ending' }, { key: freshKey('dispense') });
  unable.pharmacyDispensingAfter = answerOf(rxDispense);
  assert.equal(rxDispense.status, 409, `a dispensing after the ending: ${unable.pharmacyDispensingAfter}`);
  assert.equal(rxDispense.body.code, 'ORDER_ROUTE_CLOSED');
  assert.equal((await one('select count(*)::int as n from pharmacy.dispensings where work_item_id = $1',
    [rxAcceptedU.workItemId])).n, 0);
  const rxReads = await orderingReads('prescription', rxU, rxRouteU);
  assert.deepEqual(notCompletedOnAll(rxReads), Array(3).fill({ reason: 'out_of_stock', sampleTaken: null, resultRecorded: null }));
  const rxUNotice = await inboxNotice('ORDER_ROUTE_NOT_COMPLETED', rxRouteU.id);
  assert.deepEqual(rxUNotice?.metadata, { routeId: rxRouteU.id, kind: 'prescription', orderingFacilityName: hospital.name,
    receivingFacilityName: pharmacyFacility.name });
  assert.deepEqual(await endingOf(rxRouteU.id), { reason_code: 'out_of_stock', accession_made: false, specimens_collected: 0,
    results_recorded: 0, critical_candidates: 0, critical_value_told: false, ended_by_acceptor: true,
    minutes_after_acceptance: 0 });
  unable.pharmacy = { refusals: unable.pharmacyRefusals, answer: 'cancelled, receiving_unable, reads end at once',
    dispensingAfter: unable.pharmacyDispensingAfter, ordering: 'notCompleted { out_of_stock, null, null }',
    patient: 'ORDER_ROUTE_NOT_COMPLETED (prescription)' };

  // 3. With a sample and an unverified result (D18-2, D18-15): reads kept 7 days, nothing more recorded; then D17's
  // late correction withdraws the result, after the ending.
  const { order: lrU2, route: routeU2 } = await sendU();
  const acceptedU2 = await acceptU(routeU2);
  const workU2 = await ulWork(acceptedU2.workItemId, { value: 6.9, flag: 'high' });
  const endedU2 = expectStatus(await cannotComplete(ulLabMember, lab, routeU2.id, { expectedVersion: acceptedU2.route.version,
    reason: 'supplies_unavailable', confirmedPatient: true }), 200, 'cannot complete (lab, with a sample)');
  const storedU2 = await storedRoute(routeU2.id);
  assert.deepEqual([endedU2.readUntil, endedU2.specimensCollected, endedU2.resultsRecorded, endedU2.criticalCandidates],
    [storedU2.access_ends_at.toISOString(), 1, 1, 0]);
  assert(Math.abs(storedU2.access_ends_at - storedU2.ended_at - 168 * 3600_000) < 1000, 'reads kept 7 days');
  const readsU2 = await orderingReads('lab_request', lrU2, routeU2);
  assert.deepEqual(notCompletedOnAll(readsU2), Array(3).fill({ reason: 'supplies_unavailable', sampleTaken: true,
    resultRecorded: true }));
  assert.deepEqual(readsU2.c3.results, [], 'an unreleased result reached the ordering facility');
  const cardU2 = (await ulWorkList(ulLabMember)).items.find(item => item.id === acceptedU2.workItemId);
  assert.deepEqual([cardU2?.orderRoute.access, cardU2?.orderRoute.endedKind, cardU2?.orderRoute.effectiveState],
    ['read', 'receiving_unable', 'cancelled'], JSON.stringify(cardU2?.orderRoute));
  expectStatus(await labCall(ulLabMember, 'GET', `/work-items/${acceptedU2.workItemId}`), 200, 'B reads it for 7 days');
  // Nothing more can be recorded: a write the route alone allowed is refused (the route now allows reading only, so a
  // row the write would lock is not found: 404, as for item 3's ending; with the patient's consent it would be 409
  // ORDER_ROUTE_CLOSED), and nothing is written.
  const revisionsU2 = async () => (await one(`select (select count(*)::int from lab.result_revisions where result_id = $1) as revisions,
      (select count(*)::int from lab.result_verifications where result_id = $1) as verifications`, [workU2.resultId]));
  const beforeWritesU2 = await revisionsU2();
  const writeAfterU2 = await labCall(ulLabMember, 'POST', `/executions/${workU2.run.id}/results`,
    { expectedExecutionVersion: workU2.run.version, resultType: 'numeric', numericValue: 7.0, unit: '%' },
  { key: freshKey('result') });
  const verifyAfterU2 = await labCall(ulLabAdmin, 'POST', `/results/${workU2.resultId}/verify`,
    { expectedResultVersion: 1, occurredAt: now(), reason: 'Verified after the ending' }, { key: freshKey('verify') });
  for (const refused of [writeAfterU2, verifyAfterU2]) {
    assert([403, 404, 409].includes(refused.status), `a write after the ending: ${answerOf(refused)}`);
    if (refused.status === 409) assert.equal(refused.body.code, 'ORDER_ROUTE_CLOSED');
  }
  assert.deepEqual(await revisionsU2(), beforeWritesU2, 'a write after the ending landed');
  unable.writeAfter = answerOf(writeAfterU2);
  unable.verifyAfter = answerOf(verifyAfterU2);
  // D17's late correction on the ended order (C29): the result withdrawn, the ending kept.
  const lookupU2 = await lookupOne(ulLabMember, lab, routeU2);
  assert.deepEqual([lookupU2.correction, lookupU2.endedKind], ['correctable', 'receiving_unable']);
  const correctedU2 = expectStatus(await correctLate(ulLabMember, lab, routeU2.id, lateBody(lookupU2.version,
    unableNotes.withSample, { discoveredBy: 'patient' })), 200,
  'late correction after "can\'t complete" (reads kept)');
  assert.deepEqual([correctedU2.late, correctedU2.endedKindBefore, correctedU2.route.effectiveState, correctedU2.route.endedKind,
    correctedU2.resultsVoided, correctedU2.dispensingReversed], [true, 'receiving_unable', 'cancelled', 'receiving_unable', 1, false]);
  const readsU2After = await orderingReads('lab_request', lrU2, routeU2);
  assert.deepEqual(notCompletedOnAll(readsU2After), [null, null, null], 'notCompleted after a wrong-patient report');
  assert.deepEqual([readsU2After.c4.wrongPatient?.late, readsU2After.c4.correctableUntil], [true, null]);
  assert(await inboxNotice('ORDER_ROUTE_WRONG_PATIENT_CORRECTED', routeU2.id), 'no ORDER_ROUTE_WRONG_PATIENT_CORRECTED notice');
  // D17's late correction once B's reads have ended (the capability path): the order with nothing recorded.
  const lookupU1Late = await lookupOne(ulLabMember, lab, routeU1);
  const correctedU1 = expectStatus(await correctLate(ulLabMember, lab, routeU1.id, lateBody(lookupU1Late.version,
    unableNotes.nothingRecorded, { reason: 'wrong_order_chosen', discoveredBy: 'own_check' })), 200, 'late correction after "can\'t complete" (reads ended)');
  assert.deepEqual([correctedU1.endedKindBefore, correctedU1.route.endedKind, correctedU1.resultsVoided], ['receiving_unable',
    'receiving_unable', 0]);
  assert.deepEqual(notCompletedOnAll(await orderingReads('lab_request', lrU1, routeU1)), [null, null, null]);
  // Support (D18-12): both late reports flagged late_correction, listed first, naming the earlier ending; reviewed
  // as any late report where nothing came back (no DPO referral required).
  const reportsU = expectStatus(await adminCall('GET', '/admin/wrong-patient-reports?status=unreviewed'), 200, 'reports');
  const reportU2 = reportsU.items.find(item => item.routeId === routeU2.id);
  const reportU1 = reportsU.items.find(item => item.routeId === routeU1.id);
  for (const report of [reportU2, reportU1]) {
    assert.deepEqual([report?.late, report?.endedKindBefore, report?.stateBefore, report?.requiredActions,
      report?.flags.includes('late_correction')], [true, 'receiving_unable', 'cancelled', [], true], JSON.stringify(report));
  }
  const firstUnflagged = reportsU.items.findIndex(item => item.flags.length === 0);
  assert(firstUnflagged === -1 || [reportU1, reportU2].every(report => reportsU.items.indexOf(report) < firstUnflagged),
    'a later report after "can\'t complete" is not listed among the flagged reports first');
  const reviewedU2 = expectStatus(await adminCall('POST', `/admin/wrong-patient-reports/${reportU2.reportId}/review`,
    { actions: ['facility_contacted'], note: 'Phoned the laboratory: it had ended the order, then found the mix-up' },
  { ifMatch: reportU2.version }), 200, 'review without the DPO');
  assert.deepEqual(reviewedU2.actions, ['facility_contacted']);
  unable.withSample = { answer: 'readUntil 7 days on, 1 specimen, 1 result', ordering: 'notCompleted { true, true }, no result',
    receiver: 'read, receiving_unable', writeAfter: unable.writeAfter, verifyAfter: unable.verifyAfter,
    lateCorrection: { readsKept: 'late, endedKindBefore receiving_unable, 1 voided', readsEnded: 'late, 0 voided',
      ordering: 'notCompleted null', patient: 'ORDER_ROUTE_WRONG_PATIENT_CORRECTED' },
    support: { flags: reportU2.flags, requiredActions: [], listed: 'among the flagged, first', review: 'facility_contacted: 200' } };

  // 4. A checked result and a possibly critical value (D18-15).
  const { order: lrU3, route: routeU3 } = await sendU();
  const acceptedU3 = await acceptU(routeU3);
  const workU3 = await ulWork(acceptedU3.workItemId, { value: 7.4, flag: 'high', verify: true });
  const bodyU3 = { expectedVersion: acceptedU3.route.version, reason: 'equipment_unavailable', confirmedPatient: true };
  unable.resultReady = expectProblem(await cannotComplete(ulLabMember, lab, routeU3.id, bodyU3), 409,
    'ORDER_ROUTE_RESULT_READY').code;
  unable.resultReadyStale = expectProblem(await cannotComplete(ulLabMember, lab, routeU3.id, { ...bodyU3,
    expectedVersion: bodyU3.expectedVersion - 1, criticalValueTold: true }), 409, 'ORDER_ROUTE_RESULT_READY').code;
  // The scientist corrects it (a new, unverified version) and flags it possibly critical.
  expectStatus(await labCall(ulLabMember, 'POST', `/executions/${workU3.run.id}/results/${workU3.resultId}/corrections`,
    { expectedExecutionVersion: workU3.run.version, resultType: 'numeric', numericValue: 15.2, unit: '%',
      referenceRange: '4.0-5.6', abnormalFlag: 'critical_candidate', expectedResultVersion: 1,
      reason: 'Synthetic correction: the re-run gave a much higher value' }, { key: freshKey('correct') }), 201, 'correction');
  unable.criticalNotTold = expectProblem(await cannotComplete(ulLabMember, lab, routeU3.id, bodyU3), 409,
    'ORDER_ROUTE_CRITICAL_VALUE_NOT_TOLD').code;
  unable.criticalToldFalse = expectProblem(await cannotComplete(ulLabMember, lab, routeU3.id, { ...bodyU3,
    criticalValueTold: false }), 409, 'ORDER_ROUTE_CRITICAL_VALUE_NOT_TOLD').code;
  assert.deepEqual(await unableCounts(routeU3.id), { endings: 0, state: 'accepted', ended_kind: null }, 'a refusal wrote');
  const endedU3 = expectStatus(await cannotComplete(ulLabMember, lab, routeU3.id, { ...bodyU3, criticalValueTold: true },
    freshKey('unable-u3-told')), 200, 'cannot complete (lab, critical value told)');
  assert.deepEqual([endedU3.specimensCollected, endedU3.resultsRecorded, endedU3.criticalCandidates, endedU3.replayed],
    [1, 1, 1, false]);
  assert.deepEqual(await endingOf(routeU3.id), { reason_code: 'equipment_unavailable', accession_made: true,
    specimens_collected: 1, results_recorded: 1, critical_candidates: 1, critical_value_told: true, ended_by_acceptor: false,
    minutes_after_acceptance: 0 });
  assert.deepEqual(notCompletedOnAll(await orderingReads('lab_request', lrU3, routeU3)), Array(3).fill({
    reason: 'equipment_unavailable', sampleTaken: true, resultRecorded: true }));
  const systemU3 = await all(`select facility_id, patient_id, details from audit.events
    where action = 'ehr.order-route.not-completed' and resource_id = $1 order by facility_id`, [routeU3.id]);
  assert.deepEqual(systemU3.map(row => [row.facility_id, row.patient_id, row.details]),
    [hospital.facilityId, ulLab.facilityId].sort().map(facility => [facility, patient.id, { routeId: routeU3.id,
      kind: 'lab_request', state: 'cancelled', reason: 'equipment_unavailable', specimensCollected: 1, resultsRecorded: 1,
      criticalCandidates: 1, criticalValueTold: true }]));
  unable.checkedAndCritical = { verified: unable.resultReady, verifiedStaleVersion: unable.resultReadyStale,
    corrected: { notTold: unable.criticalNotTold, toldFalse: unable.criticalToldFalse, told: '200, criticalCandidates 1' },
    systemRows: 'A and B, criticalCandidates 1, criticalValueTold true' };

  // 5. The other refusals over HTTP: a completed order, an order past its window, one never accepted.
  const { route: routeU4 } = await sendU();
  const acceptedU4 = await acceptU(routeU4);
  await ulWork(acceptedU4.workItemId, { value: 5.2, flag: 'normal', release: true });
  const versionU4 = Number((await storedRoute(routeU4.id)).row_version);
  unable.completed = expectProblem(await cannotComplete(ulLabMember, lab, routeU4.id, { expectedVersion: versionU4,
    reason: 'other', confirmedPatient: true }), 409, 'ORDER_ROUTE_ALREADY_RETURNED').code;
  const { route: routeU5 } = await sendU();
  const acceptedU5 = await acceptU(routeU5);
  await age(`update ehr.order_routes set writes_end_at = clock_timestamp() - interval '1 minute',
      access_ends_at = clock_timestamp() - interval '1 minute' where id = $1`, [routeU5.id]);
  unable.lapsed = expectProblem(await cannotComplete(ulLabMember, lab, routeU5.id, { expectedVersion: acceptedU5.route.version,
    reason: 'other', confirmedPatient: true }), 409, 'ORDER_ROUTE_ALREADY_ENDED').code;
  const { route: routeU6 } = await sendU();
  unable.sent = expectProblem(await cannotComplete(ulLabMember, lab, routeU6.id, { expectedVersion: 1, reason: 'other',
    confirmedPatient: true }), 409, 'ORDER_ROUTE_NOT_ACCEPTED').code;
  for (const route of [routeU4, routeU5, routeU6]) {
    assert.equal((await unableCounts(route.id)).endings, 0, `a refusal wrote an ending for ${route.reference}`);
  }
  // An order ended more than 7 days after acceptance (every time of the route aged 8 days, keeping 0086's CHECKs).
  const { order: lrU7, route: routeU7 } = await sendU();
  const acceptedU7 = await acceptU(routeU7);
  await age(`update ehr.order_routes set created_at = created_at - interval '8 days', respond_by = respond_by - interval '8 days',
      accepted_at = accepted_at - interval '8 days', writes_end_at = writes_end_at - interval '8 days',
      access_ends_at = access_ends_at - interval '8 days' where id = $1`, [routeU7.id]);
  expectStatus(await cannotComplete(ulLabAdmin, lab, routeU7.id, { expectedVersion: acceptedU7.route.version,
    reason: 'patient_did_not_return', confirmedPatient: true }), 200, 'cannot complete (8 days after acceptance)');
  assert.deepEqual(await endingOf(routeU7.id).then(row => [row.ended_by_acceptor, row.minutes_after_acceptance >= 11520]),
    [true, true]);
  assert.deepEqual(notCompletedOnAll(await orderingReads('lab_request', lrU7, routeU7)), Array(3).fill({
    reason: 'patient_did_not_return', sampleTaken: false, resultRecorded: false }));

  // 6. Support's counts (D18-11) on the facility panel, merged into the summary, with the served signal.
  const summaryOf = async target => expectStatus(await adminCall('GET', `/admin/facilities/${target.facilityId}/order-route-summary`),
    200, `summary ${target.label}`);
  // At the laboratory: four endings (U1 nothing recorded, so soon after acceptance; U2 and U3 with an accession; U7 eight
  // days after acceptance), two of them later reported as accepted for the wrong person (D18-12).
  const ulSummary = await summaryOf(ulLab);
  assert.deepEqual(Object.keys(ulSummary).slice(-2), ['notCompleted', 'cannotComplete']);
  assert.equal(ulSummary.cannotComplete, true);
  const { byReason: ulByReason, ...ulCounts } = ulSummary.notCompleted;
  assert.deepEqual(ulCounts, { last30Days: 4, soonAfterAcceptance: 1, afterSevenDays: 1, laterReportedWrongPatient: 2 });
  assert.deepEqual(Object.entries(ulByReason).sort(), [['equipment_unavailable', 1], ['patient_did_not_return', 1],
    ['supplies_unavailable', 1], ['test_not_offered', 1]]);
  const rxSummary = await summaryOf(pharmacyFacility);
  assert.deepEqual(rxSummary.notCompleted, { last30Days: 1, soonAfterAcceptance: 1, afterSevenDays: 0,
    laterReportedWrongPatient: 0, byReason: { out_of_stock: 1 } });
  assert.deepEqual((await summaryOf(otherLab)).notCompleted, { last30Days: 0, soonAfterAcceptance: 0, afterSevenDays: 0,
    laterReportedWrongPatient: 0, byReason: {} });
  assertNone([ulSummary, rxSummary], [...identityValues, ...clinicalOnly, ulLabMember.name, routeU1.reference], 'support\'s counts');
  unable.supportCounts = { laboratory: ulSummary.notCompleted, pharmacy: rxSummary.notCompleted, none: 'zeros, byReason {}' };

  // 7. The limits (D18-7): 20 a member and 50 a facility in any 24 hours, exact; the refusal says from when another is
  // possible. Synthetic endings by owner SQL, in transactions with triggers off (session_replication_role replica), so
  // neither their key to the route nor the endings' guard fires: 20 by the scientist and 30 more at the laboratory,
  // older; removed afterwards the same way, so the counts below and later are the real ones again.
  const { route: routeU8 } = await sendU();
  const acceptedU8 = await acceptU(routeU8);
  const ulMembership = async who => (await one(`select id from identity.staff_facility_memberships
    where account_id = $1 and facility_id = $2`, [who.accountId, ulLab.facilityId])).id;
  const [memberMembership, adminMembership] = [await ulMembership(ulLabMember), await ulMembership(ulLabAdmin)];
  const syntheticOther = randomUUID();
  await grantsOwner(`insert into ehr.order_route_unable_endings (route_id, kind, receiving_facility_id, receiving_organization_id,
      ordering_facility_id, reason_code, ended_by_account_id, ended_by_membership_id, accepted_by_membership_id, accepted_at,
      ended_by_acceptor, minutes_after_acceptance, accession_made, specimens_collected, results_recorded, idempotency_key,
      request_sha256, correlation_id, recorded_at)
    select gen_random_uuid(), 'lab_request', $1::uuid, $2::uuid, $3::uuid, 'other',
      case when n <= 20 then $4::uuid else gen_random_uuid() end, case when n <= 20 then $5::uuid else $6::uuid end,
      $7::uuid, clock_timestamp() - interval '2 days', false, 2880, false, 0, 0, 'verifier-synthetic-ending-' || n,
      repeat('a', 64), 'verifier-synthetic-limit', clock_timestamp() - make_interval(mins => 10 * n)
    from generate_series(1, 50) n`, [ulLab.facilityId, ulLab.organizationId, hospital.facilityId, ulLabMember.accountId,
    memberMembership, syntheticOther, adminMembership]);
  const freeAtUnable = async (column, value, limit) => (await one(`select to_char(date_trunc('milliseconds',
      recorded_at + interval '24 hours' + interval '999 microseconds') at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"') as at
    from ehr.order_route_unable_endings
    where ${column} = $1 and recorded_at > clock_timestamp() - interval '24 hours'
    order by recorded_at, id offset (select count(*) - $2 from ehr.order_route_unable_endings
      where ${column} = $1 and recorded_at > clock_timestamp() - interval '24 hours') limit 1`, [value, limit])).at;
  const bodyU8 = { expectedVersion: acceptedU8.route.version, reason: 'other', confirmedPatient: true };
  let limitCounts;
  try {
    limitCounts = (await summaryOf(ulLab)).notCompleted;
    // The scientist: 20 of their own and 54 at the laboratory: the later of the two times.
    const memberLimitedU = expectProblem(await cannotComplete(ulLabMember, lab, routeU8.id, bodyU8), 429,
      'ORDER_ROUTE_CANNOT_COMPLETE_LIMIT');
    // The member's limit counts their account, at every facility it belongs to.
    const memberFreeU = await freeAtUnable('ended_by_account_id', ulLabMember.accountId, 20);
    const facilityFreeU = await freeAtUnable('receiving_facility_id', ulLab.facilityId, 50);
    assert.equal(memberLimitedU.retryAfter, memberFreeU > facilityFreeU ? memberFreeU : facilityFreeU);
    // The administrator, with one ending of their own (U7): the laboratory's limit alone.
    const facilityLimitedU = expectProblem(await cannotComplete(ulLabAdmin, lab, routeU8.id, bodyU8), 429,
      'ORDER_ROUTE_CANNOT_COMPLETE_LIMIT');
    assert.equal(facilityLimitedU.retryAfter, facilityFreeU);
    assert.notEqual(memberFreeU, facilityFreeU);
    assert.deepEqual(await unableCounts(routeU8.id), { endings: 0, state: 'accepted', ended_kind: null }, 'a limited ending wrote');
    unable.limits = { member: `429 ${memberLimitedU.code}, retryAfter the later of the member's and the laboratory's`,
      facility: `429 ${facilityLimitedU.code}, retryAfter the laboratory's oldest counted + 24 h, exact`,
      countsWithSynthetic: limitCounts };
  } finally {
    await grantsOwner(`delete from ehr.order_route_unable_endings where correlation_id = 'verifier-synthetic-limit'`);
  }
  assert.equal(limitCounts.last30Days, 54);
  assert.equal(limitCounts.byReason.other, 50);
  assert.deepEqual((await summaryOf(ulLab)).notCompleted, ulSummary.notCompleted, 'the synthetic endings are gone');

  // 8. Audit: B's own rows (with the patient, the reason and the statements), the system rows at A and B, the
  // interceptor's rows (no patient, no body), and no free text anywhere.
  const unableRows = await all(`select action, facility_id, patient_id, details from audit.events
    where action in ('lab.order-route.cannot-complete', 'pharmacy.order-route.cannot-complete') order by sequence_id`);
  assert.deepEqual(unableRows.map(row => [row.action, row.details.routeId, row.details.reasonCode, row.details.replayed]), [
    ['lab.order-route.cannot-complete', routeU1.id, 'test_not_offered', false],
    ['lab.order-route.cannot-complete', routeU1.id, 'test_not_offered', true],
    ['pharmacy.order-route.cannot-complete', rxRouteU.id, 'out_of_stock', false],
    ['lab.order-route.cannot-complete', routeU2.id, 'supplies_unavailable', false],
    ['lab.order-route.cannot-complete', routeU3.id, 'equipment_unavailable', false],
    ['lab.order-route.cannot-complete', routeU7.id, 'patient_did_not_return', false]]);
  for (const row of unableRows) {
    assert.equal(row.patient_id, patient.id);
    assert.deepEqual(Object.keys(row.details).sort(), ['confirmedPatient', 'criticalCandidates', 'criticalValueTold', 'endingId',
      'kind', 'reasonCode', 'replayed', 'resultsRecorded', 'routeId', 'specimensCollected', 'state']);
    assert.deepEqual([row.details.confirmedPatient, row.details.state], [true, 'cancelled']);
  }
  assert.deepEqual(unableRows.find(row => row.details.routeId === routeU3.id).details.criticalValueTold, true);
  const systemRows = await all(`select resource_id, count(*)::int as n, count(distinct facility_id)::int as facilities,
      bool_and(patient_id = $1) as with_patient from audit.events where action = 'ehr.order-route.not-completed'
    group by resource_id order by resource_id collate "C"`, [patient.id]);
  assert.deepEqual(systemRows, [routeU1.id, rxRouteU.id, routeU2.id, routeU3.id, routeU7.id].sort()
    .map(resource_id => ({ resource_id, n: 2, facilities: 2, with_patient: true })));
  const requestRowsU = await all(`select patient_id, details from audit.events
    where action = 'api.lab.order-route.cannot-complete.request'`);
  assert(requestRowsU.length >= 10 && requestRowsU.every(row => row.patient_id === null), 'an interceptor row names a patient');
  assertNone(requestRowsU, [unableNotes.refused, 'confirmedPatient'], 'the interceptor\'s rows');
  const unableNoteValues = Object.values(unableNotes);
  const freeTextRows = await all(`select action from audit.events where ${unableNoteValues.map((_, index) =>
    `strpos(coalesce(details::text, '') || coalesce(reason, ''), $${index + 1}) > 0`).join(' or ')}`, unableNoteValues);
  assert.deepEqual(freeTextRows, [], `a note reached an audit row: ${JSON.stringify(freeTextRows)}`);
  for (const [name, log] of childLogs) {
    const text = log.join('');
    for (const note of unableNoteValues) assert(!text.includes(note.slice(0, 24)), `${name} logged a note`);
  }
  unable.audit = { receiver: `${unableRows.length} rows with the patient, the reason, confirmedPatient`, system: 'A and B for each ending',
    interceptor: `${requestRowsU.length} rows, no patient, no body`, freeText: 'in no row' };
  evidence.cannotComplete = { beforeAcceptance: unable.beforeAcceptance, refusals: unable.refusals,
    nothingRecorded: unable.nothingRecorded, pharmacy: unable.pharmacy, withSample: unable.withSample,
    checkedAndCritical: unable.checkedAndCritical,
    otherRefusals: { completed: unable.completed, lapsed: unable.lapsed, neverAccepted: unable.sent },
    supportCounts: unable.supportCounts, limits: unable.limits, audit: unable.audit };
  step('cannot complete (D18): lab with nothing recorded, with a sample, a checked result and a critical value, pharmacy; '
    + 'refusals, the readers, the patient\'s notice, support\'s counts, the limits, D17\'s late correction after the ending');

  // ── 12f. The chart summary: a result that the other laboratory marked entered in error is no result ──
  const { order: lrE, route: routeE } = await sendU();
  const acceptedE = await acceptU(routeE);
  const workE = await ulWork(acceptedE.workItemId, { release: true });
  const chartRequests = async () => {
    const section = expectStatus(await call(ehr, doctor, 'GET', `/ehr/patients/${patient.id}/chart-summary`), 200,
      'the chart summary after the other laboratory').sections.openLabRequests;
    const place = [['waiting', section.items], ['finished', section.finished.items]].find(([, items]) =>
      items.some(item => item.id === lrE.id));
    return [place?.[0], place?.[1].find(item => item.id === lrE.id).orderRoute.effectiveState, section.finishedKnown];
  };
  assert.deepEqual(await chartRequests(), ['finished', 'completed', true], 'a released result from the other laboratory');
  // lab-api's withdrawal is for a laboratory's own orders, and an order from another facility has none yet, so the row
  // is written as the laboratory's runtime role, in the administrator's session and with every trigger on; 0086 reports
  // it to the ordering facility.
  const ulLabSession = new Client({ connectionString: databaseUrl('hid_lab_api_runtime') });
  await ulLabSession.connect();
  try {
    await ulLabSession.query('begin');
    const { subject, membership } = await one(`select account.subject, membership.id::text as membership from auth.accounts account
        join identity.staff_facility_memberships membership on membership.account_id = account.id
       where account.id = $1 and membership.facility_id = $2`, [ulLabAdmin.accountId, ulLab.facilityId]);
    await ulLabSession.query(`select set_config('app.actor_subject', $1, true), set_config('app.facility_id', $2, true),
        set_config('app.membership_id', $3, true), set_config('app.correlation_id', 'order-routes-verifier-in-error', true),
        set_config('app.purpose_of_use', 'direct-care', true)`, [subject, ulLab.facilityId, membership]);
    await ulLabSession.query(`insert into lab.result_invalidations (result_id, execution_id, patient_id, facility_id,
        result_version, disposition, actor_id, actor_membership_id, reason, idempotency_key, request_sha256, correlation_id)
      values ($1, $2, $3, $4, 1, 'entered_in_error', $5, $6, 'Synthetic: the analyser was out of calibration', $7, $8,
        'order-routes-verifier-in-error')`, [workE.resultId, workE.run.id, patient.id, ulLab.facilityId, ulLabAdmin.accountId,
      membership, freshKey('in-error'), randomBytes(32).toString('hex')]);
    await ulLabSession.query('commit');
  } finally { await ulLabSession.end(); }
  const viewE = expectStatus(await ehrCall(doctor, 'GET', routesPath('lab_request', lrE.id)), 200, 'the marked order').items[0];
  assert.deepEqual([viewE.effectiveState, viewE.endedKind, viewE.results.map(item => item.kind)],
    ['completed', null, ['released', 'entered_in_error']]);
  assert.deepEqual(await chartRequests(), ['waiting', 'completed', true], 'its only result was marked entered in error');
  // Nothing puts it back: a marked result is not corrected, checked or released, whatever its version.
  const refusedE = {
    correction: expectProblem(await labCall(ulLabMember, 'POST', `/executions/${workE.run.id}/results/${workE.resultId}/corrections`,
      { expectedExecutionVersion: workE.run.version, resultType: 'numeric', numericValue: 5.1, unit: '%',
        referenceRange: '4.0-5.6', abnormalFlag: 'normal', expectedResultVersion: 1,
        reason: 'Synthetic correction after the calibration' }, { key: freshKey('correct') }), 409, 'LAB_RESULT_WITHDRAWN').code };
  for (const step of ['verify', 'release']) {
    refusedE[step] = expectProblem(await labCall(ulLabAdmin, 'POST', `/results/${workE.resultId}/${step}`,
      { expectedResultVersion: 1, occurredAt: now(), reason: `Synthetic ${step} of the marked version` },
      { key: freshKey(step) }), 409, 'LAB_RESULT_WITHDRAWN').code;
  }
  assert.deepEqual(await all('select version::int as version from lab.result_revisions where result_id = $1', [workE.resultId]), [{ version: 1 }],
    'a refused correction saved a version');
  assert.deepEqual(await chartRequests(), ['waiting', 'completed', true], 'a marked result stays no result');
  evidence.chartSummaryInError = { released: 'finished', markedInError: 'waiting', refused: refusedE };
  step('the chart summary keeps a request waiting while the other laboratory\'s only result is marked in error');

  // ── Timing (p95 of 25 calls each, with this run's routes and work) ──
  const p95 = async request => {
    const samples = [];
    for (let index = 0; index < 25; index += 1) {
      const started = process.hrtime.bigint();
      const response = await request();
      samples.push(Number(process.hrtime.bigint() - started) / 1e6);
      assert.equal(response.status, 200);
    }
    samples.sort((left, right) => left - right);
    return Number(samples[Math.ceil(samples.length * 0.95) - 1].toFixed(2));
  };
  evidence.timingMs = {
    labWorkListAtTheReceiver: await p95(() => labCall(labAdmin, 'GET', '/work-items')),
    labIncoming: await p95(() => labCall(labAdmin, 'GET', '/order-routes?view=incoming')),
    labRecent: await p95(() => labCall(labAdmin, 'GET', '/order-routes?view=recent')),
    sameFacilityLabWorkList: await p95(() => labCall(hospitalLab1, 'GET', '/work-items')),
    orderingLabRequestList: await p95(() => ehrCall(doctor, 'GET', `${enc}/lab-requests`)),
  };

  // ── 13. Release: a reviewed sign-up released by support closes its routes both ways ──
  await approvedAccess(thirdDoctor, 'write_records');
  const thirdEncounter = expectStatus(await call(ehr, thirdDoctor, 'POST', `/ehr/patients/${patient.id}/encounters`,
    { encounterType: 'ambulatory', status: 'in_progress', startedAt: new Date().toISOString() }, { key: freshKey('encounter') }),
  201, 'third encounter');
  const thirdRx = expectStatus(await call(ehr, thirdDoctor, 'POST',
    `/ehr/patients/${patient.id}/encounters/${thirdEncounter.id}/prescriptions`, { ...medicine, status: 'active' },
    { key: freshKey('prescription') }), 201, 'third prescription');
  const thirdRoute = expectStatus(await call(ehr, thirdDoctor, 'POST',
    `/ehr/patients/${patient.id}/encounters/${thirdEncounter.id}/prescriptions/${thirdRx.id}/order-routes`,
    { expectedRowVersion: Number(thirdRx.rowVersion), receivingFacilityId: pharmacyFacility.facilityId, patientAgreed: true,
      attestationTextVersion: prescriptionVersion }, { key: freshKey('send') }), 201, 'third send').route;
  const summaryBefore = expectStatus(await adminCall('GET', `/admin/facilities/${laboratory.facilityId}/order-route-summary`), 200,
    'summary');
  assert.deepEqual([summaryBefore.receivedAcceptedLifetime, summaryBefore.receivedPatientsLifetime], [1, 1]);
  assert(summaryBefore.counterparts.some(item => item.direction === 'received' && item.facilityId === hospital.facilityId));
  assertNone(summaryBefore, [...identityValues, ...clinicalOnly], 'support\'s summary');
  const releaseFacility = async (target, adminAccount) => {
    const facilityVersion = (await one('select row_version from identity.facilities where id=$1', [target.facilityId])).row_version;
    const suspended = await adminCall('POST', `/admin/facilities/${target.facilityId}/status`,
      { status: 'suspended', reason: 'Order-route verifier releases this sign-up' },
      { ifMatch: facilityVersion, key: freshKey('suspend') });
    assert([200, 201].includes(suspended.status), `suspend: ${JSON.stringify(suspended.body)}`);
    const accountVersion = (await one('select row_version from auth.accounts where id=$1', [adminAccount])).row_version;
    const disabled = await adminCall('POST', `/admin/principals/${adminAccount}/status`,
      { status: 'disabled', reason: 'Order-route verifier releases this sign-up' },
      { ifMatch: accountVersion, key: freshKey('disable') });
    assert([200, 201].includes(disabled.status), `disable: ${JSON.stringify(disabled.body)}`);
    const applicationVersion = (await one('select row_version from identity.organization_applications where id=$1',
      [target.applicationId])).row_version;
    return expectStatus(await adminCall('POST', `/admin/self-service-facilities/${target.applicationId}/release`,
      { reason: 'Order-route verifier releases this sign-up' }, { ifMatch: applicationVersion }), 200, `release ${target.label}`);
  };
  await releaseFacility(laboratory, laboratory.accountId);
  // Item 4: a released sign-up is no destination (the release suspends its products).
  const releasedDestination = await destinationOf(laboratory);
  assert.deepEqual(releasedDestination, { receivingTypes: [], review: 'released' });
  evidence.contractFields.releasedDestination = releasedDestination;
  const released = await all(`select id, state, ended_kind, access_ends_at <= clock_timestamp() as access_ended
    from ehr.order_routes where id = any($1::uuid[]) order by created_at`, [[route1.id, route2b.id, route6.id]]);
  assert.deepEqual(released.map(row => [row.state, row.ended_kind]), [['completed', 'receiving_released'],
    ['withdrawn', 'receiving_released'], ['withdrawn', 'receiving_released']]);
  // D17-3: the released laboratory can no longer act on its orders. Its completed order is receiver_released with no
  // deadline for the clinician (C4, C3), the patient (C5) and support (C21), so no screen sends anyone to it.
  const releasedReads = await readsOf('lab_request', lr1, route1);
  assert.deepEqual(untilOnAll(releasedReads), [null, null, null, null], 'a released laboratory still has a deadline');
  assert.equal(releasedReads.c21.correction, 'receiver_released');
  evidence.receiverReleased = { correction: releasedReads.c21.correction, correctableUntil: untilOnAll(releasedReads) };
  const releaseRow = await one(`select actor_type, facility_id, patient_id, details from audit.events
    where action='admin.self-service-facility.release-order-routes' and resource_id=$1`, [laboratory.applicationId])
    ?? await one(`select actor_type, facility_id, patient_id, details from audit.events
      where action='admin.self-service-facility.release-order-routes' order by sequence_id desc limit 1`);
  assert.deepEqual([releaseRow.actor_type, releaseRow.facility_id, releaseRow.patient_id], ['platform', null, null]);
  assert.deepEqual({ withdrawn: releaseRow.details.withdrawn, accessEnded: releaseRow.details.accessEnded,
    acceptedLifetime: releaseRow.details.acceptedLifetime, patientsLifetime: releaseRow.details.patientsLifetime },
  { withdrawn: 2, accessEnded: 1, acceptedLifetime: 1, patientsLifetime: 1 });
  expectProblem(await send(doctor, 'lab_request', await newLabRequest(), laboratory.facilityId, labVersion), 409,
    'ORDER_ROUTE_DESTINATION_INELIGIBLE');
  await releaseFacility(thirdHospital, thirdHospital.accountId);
  assert.deepEqual(await one('select state, ended_kind from ehr.order_routes where id=$1', [thirdRoute.id]),
    { state: 'withdrawn', ended_kind: 'ordering_released' });
  const cancelledNotices = (expectStatus(await patientCall(identity, 'GET', '/identity/me/notifications?limit=100'), 200, 'inbox'))
    .filter(item => item.notificationCode === 'ORDER_ROUTE_CANCELLED').map(item => item.resourceId);
  for (const routeId of [route2b.id, route6.id, thirdRoute.id]) assert(cancelledNotices.includes(routeId), `no notice for ${routeId}`);
  evidence.release = { receiving: { completed: 'access ended', sent: 'withdrawn (receiving_released)', platformRow:
    { withdrawn: 2, accessEnded: 1, acceptedLifetime: 1, patientsLifetime: 1 }, sendAfter: 'ORDER_ROUTE_DESTINATION_INELIGIBLE' },
  ordering: 'withdrawn (ordering_released)', patientsTold: 'ORDER_ROUTE_CANCELLED for each' };
  step('release closes the released facility\'s routes both ways and tells the patients');

  // ── 14. Audit: what each facility's rows carry ──
  const routes = await all('select id, accepted_at, ordering_facility_id, receiving_facility_id from ehr.order_routes');
  const neverAccepted = routes.filter(route => route.accepted_at === null);
  const leakedPatient = await all(`select event.action, event.resource_id from audit.events event
    join ehr.order_routes route on route.id::text = event.resource_id
    where route.accepted_at is null and event.facility_id = route.receiving_facility_id and event.patient_id is not null`);
  assert.deepEqual(leakedPatient, [], 'a row at B about a route it never accepted names the patient');
  const systemActors = await all(`select action from audit.events where action like 'ehr.order-route.%' and actor_type='system'
    and (actor_account_id is not null or actor_membership_id is not null)`);
  assert.deepEqual(systemActors, [], 'a cross-facility system row carries an actor');
  const staffIds = (await all(`select id::text from auth.accounts where subject not like 'synthetic:platform-admin:%'`))
    .map(row => row.id);
  const crossRows = await all(`select details::text as details from audit.events where action like 'ehr.order-route.%'
    and actor_type='system'`);
  for (const row of crossRows) for (const id of staffIds) assert(!row.details.includes(id), 'a system row names a member');
  const sensitive = [...identityValues, otherPatient.hid, clinicalNote, medicine.instructions, medicine.medicationDisplay,
    labTest.testDisplay, 'Synthetic own glucose test', '6.8', '9.4', 'MDCN/70011', 'MDCN/80022', 'MLSCN/70022', 'MLSCN/80011',
    'MLSCN/80066', 'PCN/70033', patientEmail, ...Object.values(wpNotes), ...Object.values(lateNotes),
    ...Object.values(unableNotes)];
  const scanned = await all(`select action, details::text as details from audit.events
    where action like '%order-route%' or action like '%order-destination%' or details ? 'orderRouteId'`);
  const leaks = scanned.filter(row => sensitive.some(value => row.details.includes(value)))
    .map(row => `${row.action}: ${sensitive.find(value => row.details.includes(value))}`);
  assert.deepEqual(leaks, []);
  // Item 4: nothing new is audited; no row carries the new fields.
  const contractFieldRows = await all(`select action from audit.events
    where coalesce(details::text, '') ~ '"(receives|routesHere|closable|accessEndsAt|receivingTypes|lateCorrection|correctableUntil|cannotComplete|notCompleted)"'`);
  assert.deepEqual(contractFieldRows, [], `a row carries a contract field: ${JSON.stringify(contractFieldRows)}`);
  evidence.audit = { routes: routes.length, neverAccepted: neverAccepted.length, rowsScanned: scanned.length,
    sensitiveValues: sensitive.length, leaks: 0, patientOnBRowsBeforeAcceptance: 0, actorsOnSystemRows: 0,
    contractFieldRows: 0 };
  step('audit: no patient at B before acceptance, no actor on cross-facility rows, no content or identifier in any row');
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
