#!/usr/bin/env node
// Accepting an outreach invitation with a login, in one request (POST
// /identity/outreach-invitations/accept/with-login, owner decision of
// 30 December 2026), over HTTP: the whole Identity service (src/main.ts) runs
// as its own process, as the deployed role hid_identity_api_runtime, against a
// disposable copy of a loopback PostgreSQL 16 database with the migrations
// applied. A local server stands in for the email delivery (it keeps each
// link) and for Turnstile's check (each token names its host and action and
// works once). Nothing leaves the machine and every value is synthetic.
//
// It proves, for ten kinds of person (hospital administrator, community
// health worker, a login with no workplace, doctor, nurse, clinician,
// receptionist, lab scientist, pharmacist, cashier): what the outreach. sign-in
// answers before (Q97, unchanged), the refusals before a right password, the
// session after it and the sign-in that works from then on. Then a person
// removed and invited again, a disabled login, a suspended group, cancelled,
// expired, used, foreign and made-up links (each leaves one audit row naming the
// account), two taps at once, wrong passwords
// up to the lock and shared with POST /auth/login, accounts that are no staff
// login (told nothing, also by the link itself), an old password hash, a session that cannot be opened after
// accepting, and the order of the checks before the password.
//
// Usage (a loopback test cluster only; the database is copied first):
//   NODE_ENV=test HID_OUTREACH_RUNTIME_LOCAL_CLUSTER=loopback PGHOST=127.0.0.1 PGPORT=55461 PGUSER=postgres \
//     PGDATABASE=hid node services/identity-api/scripts/verify-outreach-accept-with-login-runtime.mjs
import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { randomBytes, randomUUID } from 'node:crypto';
import { createServer, request as httpRequest } from 'node:http';
import { createRequire } from 'node:module';
import { join, resolve } from 'node:path';

const root = resolve(import.meta.dirname, '..');
const require = createRequire(join(root, 'package.json'));
const host = process.env.PGHOST ?? '';
assert(process.env.NODE_ENV === 'test' && process.env.HID_OUTREACH_RUNTIME_LOCAL_CLUSTER === 'loopback'
  && ['127.0.0.1', '::1', 'localhost'].includes(host) && /^[a-z][a-z0-9_]{0,40}$/.test(process.env.PGDATABASE ?? ''),
  'Only an explicitly named loopback test cluster is supported');
const { Pool } = require('pg');
const argon2 = require('argon2');
const bcrypt = require('bcryptjs');

const source = process.env.PGDATABASE;
const isolated = `${source}_with_login_${randomUUID().replaceAll('-', '').slice(0, 12)}`;
const url = (database, role) => `postgresql://${process.env.PGUSER ?? 'postgres'}@${host === '::1' ? '[::1]' : host}`
  + `:${Number(process.env.PGPORT ?? 5432)}/${database}${role ? `?options=${encodeURIComponent(`-c role=${role}`)}` : ''}`;
const OUTREACH = 'https://outreach.healthidentitydirectory.com';
const site = (name) => `https://${name}.healthidentitydirectory.com`;
const ROUTE = '/identity/outreach-invitations/accept/with-login';

let passed = 0;
let failures = 0;
async function step(name, work) {
  try {
    await work();
    passed += 1;
    process.stdout.write(`ok   ${name}\n`);
  } catch (error) {
    failures += 1;
    process.stdout.write(`FAIL ${name}\n     ${error?.message ?? error}\n`);
  }
}

const links = new Map(); // invited email -> the last link's token
const spentTokens = new Set();
const outside = createServer((incoming, answer) => {
  let text = '';
  incoming.on('data', (chunk) => { text += chunk; });
  incoming.on('end', () => {
    const body = JSON.parse(text || '{}');
    const reply = (value) => answer.writeHead(200, { 'content-type': 'application/json' }).end(JSON.stringify(value));
    if (incoming.url === '/siteverify') {
      const [hostname, action] = String(body.response).split('|');
      if (spentTokens.has(body.response)) return reply({ success: false, 'error-codes': ['timeout-or-duplicate'] });
      spentTokens.add(body.response);
      return reply({ success: true, hostname, action, 'error-codes': [] });
    }
    if (incoming.url === '/api/v1/notifications/staff-invitation') links.set(body.recipient, body.token);
    return reply({ outcome: 'accepted', status: 'accepted', provider: 'ses' });
  });
});
const listen = (server) => new Promise((done) => server.listen(0, '127.0.0.1', () => done(server.address().port)));
const outsidePort = await listen(outside);
const spare = createServer();
const apiPort = await listen(spare);
await new Promise((done) => spare.close(done));

/** One browser: its site, its network and its cookies. */
let networks = 0;
function browser(origin, network) {
  const jar = new Map();
  networks += 1;
  const address = network ?? `198.51.${100 + Math.floor(networks / 250)}.${1 + (networks % 250)}`;
  return {
    jar,
    async send(method, path, body, { headers = {}, from = origin } = {}) {
      const payload = body === undefined ? undefined : JSON.stringify(body);
      const cookie = [...jar].map(([name, value]) => `${name}=${value}`).join('; ');
      const answer = await new Promise((done, fail) => {
        const call = httpRequest({ host: '127.0.0.1', port: apiPort, method, path: `/api/v1${path}`, headers: {
          ...(from ? { origin: from } : {}), 'x-forwarded-for': address, 'user-agent': 'synthetic-browser',
          ...(cookie ? { cookie } : {}), ...(jar.get('hid_access_csrf') ? { 'x-csrf-token': jar.get('hid_access_csrf') } : {}),
          ...(payload ? { 'content-type': 'application/json', 'content-length': Buffer.byteLength(payload) } : {}), ...headers,
        } }, (response) => {
          let text = '';
          response.on('data', (chunk) => { text += chunk; });
          response.on('end', () => done({ status: response.statusCode, body: text ? JSON.parse(text) : undefined,
            cookies: response.headers['set-cookie'] ?? [] }));
        });
        call.on('error', fail);
        call.end(payload);
      });
      for (const line of answer.cookies) {
        const [pair, ...attributes] = line.split(';');
        const at = pair.indexOf('=');
        const expires = attributes.map((part) => part.trim()).find((part) => part.toLowerCase().startsWith('expires='));
        if (expires && new Date(expires.slice(8)) <= new Date()) jar.delete(pair.slice(0, at));
        else jar.set(pair.slice(0, at), decodeURIComponent(pair.slice(at + 1)));
      }
      return answer;
    },
  };
}
const human = (origin, action) => `${new URL(origin).hostname}|${action}|${randomUUID()}`;
const LOGIN_ACTIONS = { outreach: 'outreach-login', ehr: 'ehr-login', lab: 'lab-login', pharmacy: 'pharmacy-login', admin: 'admin-login' };
async function signIn(name, person, password = person.password, network) {
  const from = browser(site(name), network);
  const action = LOGIN_ACTIONS[name];
  return { from, answer: await from.send('POST', '/auth/login', { email: person.email, password,
    turnstileAction: action, turnstileToken: human(site(name), action) }) };
}
async function accept(person, link, { password = person.password, network, from = browser(OUTREACH, network) } = {}) {
  return { from, answer: await from.send('POST', ROUTE, { ...link, email: person.email, password,
    turnstileAction: 'outreach-invitation', turnstileToken: human(OUTREACH, 'outreach-invitation') }) };
}
/** What a person can tell a refusal by: everything but the request's own ids. */
const told = ({ status, body, cookies }) => {
  const { instance, correlationId, ...rest } = body;
  return { status, cookies, ...rest };
};
function refused(answer, status, code) {
  assert.deepEqual([answer.status, answer.body?.code], [status, code], JSON.stringify(answer.body));
  assert.deepEqual(answer.cookies, [], 'a refusal sets no cookie');
}

const adminPool = new Pool({ connectionString: url(source), max: 1 });
await adminPool.query(`create database ${isolated} template ${source}`);
const db = new Pool({ connectionString: url(isolated), max: 4 });
const one = async (sql, values) => (await db.query(sql, values)).rows[0];
let api;
let apiLog = '';

try {
  // Fixtures (superuser, triggers off): a hospital with one person of each kind, and a few logins with none.
  const ids = { org: randomUUID(), hospital: randomUUID() };
  const PASSWORD = 'a-long-fictional-password';
  const passwordHash = await argon2.hash(PASSWORD, { type: argon2.argon2id, memoryCost: 65_536, timeCost: 3, parallelism: 1 });
  const people = {};
  const fixture = await db.connect();
  async function person(key, { role, staff = true, verification = 'verified', platform, status = 'active',
    password = PASSWORD, hash = passwordHash, algorithm = 'argon2id' } = {}) {
    const row = { id: randomUUID(), subject: `synthetic:${key}`, email: `${key}@example.test`, password, role };
    await fixture.query(`insert into auth.accounts (id, subject, email, display_name, status, password_hash, password_algorithm,
      password_changed_at, email_verified_at) values ($1, $2, $3, $4, $5, $6, $7, clock_timestamp(), clock_timestamp())`,
    [row.id, row.subject, row.email, `Ada ${key}`, status, hash, algorithm]);
    const staffId = randomUUID();
    if (staff) {
      await fixture.query(`insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active)
        values ($1, $2, $3, $4, $5, $6, true)`, [staffId, row.id, `Ada ${key}`, row.email, verification, role ?? 'outreach_volunteer']);
    }
    if (role) {
      const membership = randomUUID();
      await fixture.query(`insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
        membership_role, app_role, is_primary, active) values ($1, $2, $3, $4, $5, $6, $6, true, true)`,
      [membership, staffId, row.id, ids.org, ids.hospital, role]);
      await fixture.query(`insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
        values (gen_random_uuid(), $1, $2, 'facility', $3, $4, 'Verifier role')`, [row.id, role, membership, ids.hospital]);
    }
    if (platform) {
      await fixture.query(`insert into auth.account_roles (id, account_id, role_code, scope_type, grant_reason)
        values (gen_random_uuid(), $1, 'platform_admin', 'platform', 'Verifier support role')`, [row.id]);
    }
    people[key] = row;
  }
  try {
    await fixture.query('begin');
    // As in production (scripts/rehearse-outreach-open-signup.mjs): an ordinary owner reads its own controls.
    await fixture.query('alter table platform.control_settings no force row level security');
    await fixture.query('set local session_replication_role = replica');
    await fixture.query(`insert into identity.organizations (id, name, slug) values ($1, 'Verifier Hospital Group', 'verifier-hospital-group')`, [ids.org]);
    await fixture.query(`insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
      values ($1, $2, 'Verifier Hospital', 'VERIFIER-H', 'Africa/Lagos', true, 'verified')`, [ids.hospital, ids.org]);
    for (const [key, role] of [['admin', 'admin'], ['chw', 'community_health_worker'], ['no-workplace', undefined],
      ['doctor', 'doctor'], ['nurse', 'nurse'], ['clinician', 'clinician'], ['receptionist', 'receptionist'], ['lab', 'lab'],
      ['pharmacist', 'pharmacist'], ['cashier', 'cashier'], ['organiser', undefined], ['paused-organiser', undefined],
      ['cancelled', 'doctor'], ['expired', 'nurse'], ['paused', 'doctor'], ['twice', 'doctor'], ['twice-more', 'cashier'], ['guessed', 'doctor'],
      ['guessed-both', 'nurse'], ['control', 'doctor'], ['network', 'doctor'], ['own-site', 'doctor'], ['no-session', 'doctor'],
      ['stranger', 'lab']]) await person(key, { role });
    await person('disabled', { role: 'doctor', status: 'disabled' });
    await person('support', { platform: true });
    await person('patient', { staff: false });
    await person('unverified', { verification: 'pending' });
    await person('old-hash', { role: 'nurse', password: 'six-ch', hash: await bcrypt.hash('six-ch', 10), algorithm: 'bcrypt_legacy' });
    await fixture.query(`update platform.control_settings set enabled = (control_key <> 'maintenance_mode')
      where control_key in ('outreach_organiser_signup_enabled', 'outreach_portal_enabled', 'maintenance_mode')`);
    await fixture.query('commit');
  } finally { fixture.release(); }

  // The service itself, as its runtime role, with Turnstile required.
  const secret = () => randomBytes(32).toString('base64url');
  api = spawn(process.execPath, ['-r', 'ts-node/register/transpile-only', '-r', 'reflect-metadata', 'src/main.ts'], {
    cwd: root, stdio: ['ignore', 'pipe', 'pipe'], env: {
      PATH: process.env.PATH, HOME: process.env.HOME, NODE_ENV: 'test', PORT: String(apiPort),
      TS_NODE_PROJECT: join(root, 'tsconfig.json'),
      DATABASE_URL: url(isolated, 'hid_identity_api_runtime'), DATABASE_SSL: 'false', TRUST_PROXY_CIDRS: '127.0.0.1/32',
      CORS_ORIGINS: ['outreach', 'ehr', 'lab', 'pharmacy', 'admin'].map(site).join(','), AUTH_MODE: 'local',
      AUTH_SIGNING_SECRET: secret(), AUTH_LOGIN_PEPPER: secret(), AUTH_COOKIE_SECURE: 'true',
      HID_DEPLOYMENT_ENV: 'production', TURNSTILE_MODE: 'required', TURNSTILE_SECRET_KEY: secret(),
      TURNSTILE_SITEVERIFY_URL: `http://127.0.0.1:${outsidePort}/siteverify`, NOTIFICATION_API_URL: `http://127.0.0.1:${outsidePort}`,
      NOTIFICATION_IDENTITY_INTERNAL_SERVICE_TOKEN: secret(), OTP_HMAC_KEY_B64: randomBytes(32).toString('base64'),
      CONTACT_LOOKUP_HMAC_KEY_B64: randomBytes(32).toString('base64'), IDENTITY_SERVICE_IDENTITY_MODE: 'local-secret',
      IDENTITY_EHR_INTERNAL_SERVICE_TOKEN: secret(), NIN_PROVIDER_MODE: 'unavailable', OUTREACH_RETENTION_SWEEP_SECONDS: '0',
    },
  });
  for (const stream of [api.stdout, api.stderr]) stream.on('data', (chunk) => { apiLog += chunk; });
  for (let tries = 0; ; tries += 1) {
    assert(api.exitCode === null && tries < 240, `Identity did not start: ${apiLog.slice(-2000)}`);
    const ready = await browser(undefined).send('GET', '/health/ready').catch(() => undefined);
    if (ready?.status === 200) break;
    await new Promise((done) => setTimeout(done, 250));
  }

  // Two groups, started and led over HTTP by logins with no workplace.
  async function startGroup(organiser, groupName, phone) {
    const { from, answer } = await signIn('outreach', organiser);
    assert.equal(answer.status, 200, JSON.stringify(answer.body));
    const started = await from.send('POST', '/identity/outreach-organisers/for-my-account',
      { groupName, kind: 'group', phone, termsVersion: '2026-11-01', acceptTerms: true });
    assert.equal(started.status, 201, JSON.stringify(started.body));
    const again = await signIn('outreach', organiser);
    const facility = again.answer.body.actor.facilities[0];
    return { from: again.from, id: facility.id, organizationId: facility.organizationId, headers: { 'x-facility-id': facility.id } };
  }
  const group = await startGroup(people.organiser, 'Verifier Community Volunteers', '08012345678');
  const pausedGroup = await startGroup(people['paused-organiser'], 'Verifier Second Volunteers', '08012345679');
  async function invite(invited, by = group) {
    const made = await by.from.send('POST', '/identity/outreach-invitations', { name: 'Ada Invited', email: invited.email },
      { headers: by.headers });
    assert.equal(made.status, 201, JSON.stringify(made.body));
    assert.equal(made.body.deliveryOutcome, 'accepted');
    return { invitationId: made.body.invitationId, token: links.get(invited.email) };
  }
  const invitationRow = (link) => one('select status, failed_attempts, row_version, accepted_account_id from identity.outreach_invitations where id = $1',
    [link.invitationId]);
  const sessions = async (who) => Number((await one('select count(*) from auth.sessions where account_id = $1', [who.id])).count);
  const memberships = async (who, at = group) => Number((await one(`select count(*) from identity.staff_facility_memberships
    where account_id = $1 and facility_id = $2 and active`, [who.id, at.id])).count);
  const failed = async () => Number((await one(`select count(*) from auth.session_events where event_type = 'login_failed'`)).count);
  /** The audit rows that name the account of a right password that was refused, newest last. */
  const named = async (who) => (await db.query(`select outcome, details from audit.events
    where action = 'auth.login.refused' and actor_subject = $1 order by sequence_id`, [who.subject])).rows;
  const locks = async () => (await db.query('select failure_count, locked_until is not null as locked from auth.login_attempts order by updated_at desc')).rows;

  // Ten kinds of person: who may sign in on outreach. before they are in a group (Q97) is unchanged.
  const before = { admin: 200, chw: 200, 'no-workplace': 200 };
  const beside = { admin: 1, chw: 1 }; // also at the hospital on outreach., before and after
  const ownSite = { chw: 'outreach', lab: 'lab', pharmacist: 'pharmacy' };
  for (const key of ['admin', 'chw', 'no-workplace', 'doctor', 'nurse', 'clinician', 'receptionist', 'lab', 'pharmacist', 'cashier']) {
    const who = people[key];
    await step(`${key}: outreach. sign-in before, then one request accepts and signs in, and sign-in works from then on`, async () => {
      const first = await signIn('outreach', who);
      if (before[key]) assert.equal(first.answer.status, 200, JSON.stringify(first.answer.body));
      else refused(first.answer, 403, 'PRODUCT_NOT_AUTHORISED');
      const link = await invite(who);
      const untouched = await invitationRow(link);

      const wrong = await accept(who, link, { password: 'not-the-password' });
      const wrongAtLogin = await signIn('outreach', who, 'not-the-password');
      refused(wrong.answer, 401, 'AUTHENTICATION_REQUIRED');
      assert.deepEqual(told(wrong.answer), told(wrongAtLogin.answer), 'as at POST /auth/login');
      assert.deepEqual(await invitationRow(link), untouched, 'a wrong password does not touch the invitation');

      const { from, answer } = await accept(who, link);
      assert.equal(answer.status, 200, JSON.stringify(answer.body));
      assert.deepEqual([answer.body.accepted, answer.body.facilityId, answer.body.roleCode], [true, group.id, 'outreach_volunteer']);
      const facilities = answer.body.actor.facilities.map((facility) => facility.id).sort();
      assert.deepEqual(facilities, [group.id, ...(beside[key] ? [ids.hospital] : [])].sort(), 'this site\'s places of work only');
      assert.equal(answer.body.actor.accountOnly, undefined);
      assert.deepEqual([...from.jar.keys()].sort(), ['hid_access', 'hid_access_csrf', 'hid_access_refresh']);

      const session = await from.send('GET', '/auth/session', undefined, { headers: group.headers });
      assert.equal(session.status, 200, JSON.stringify(session.body));
      const at = session.body.actor.facility;
      assert.deepEqual([at.id, [...at.roles]], [group.id, ['outreach_volunteer']]);
      assert(at.permissions.includes('outreach.registration.read') && !at.permissions.some((code) => code.startsWith('ehr.')));
      refused(await from.send('GET', '/identity/outreach-invitations', undefined, { headers: group.headers }), 403, 'OUTREACH_ORGANISER_REQUIRED');
      const refreshed = await from.send('POST', '/auth/refresh', {});
      assert.equal(refreshed.status, 200, JSON.stringify(refreshed.body));
      assert.equal((await from.send('POST', '/auth/logout', {})).status, 204);

      refused((await accept(who, link)).answer, 409, 'OUTREACH_INVITATION_ALREADY_ACCEPTED');
      const later = await signIn('outreach', who);
      assert.equal(later.answer.status, 200, JSON.stringify(later.answer.body));
      assert.equal(await memberships(who), 1);
      if (who.role) {
        const own = await signIn(ownSite[key] ?? 'ehr', who);
        assert.equal(own.answer.status, 200, JSON.stringify(own.answer.body));
        assert(own.answer.body.actor.facilities.some((facility) => facility.id === ids.hospital), 'their own work stays');
      }
      const row = await one(`select actor_type, actor_subject, outcome from audit.events
        where action = 'identity.outreach-invitation.accept' and resource_id = $1`, [link.invitationId]);
      assert.deepEqual(row, { actor_type: 'staff', actor_subject: who.subject, outcome: 'success' });
      const signed = await one(`select count(*)::int as rows from audit.events where action = 'auth.login' and outcome = 'success'
        and correlation_id in (select correlation_id from audit.events where action = 'identity.outreach-invitation.accept'
          and resource_id = $1)`, [link.invitationId]);
      assert.equal(signed.rows, 1, 'one auth.login row, as at any sign-in');
    });
  }

  await step('removed and invited again: the open session ends, sign-in is refused, one request brings the doctor back', async () => {
    const who = people.doctor;
    const open = await signIn('outreach', who);
    const membershipId = open.answer.body.actor.facilities[0].membershipId;
    const removed = await group.from.send('POST', `/identity/outreach-team/${membershipId}/remove`, {}, { headers: group.headers });
    assert.equal(removed.status, 200, JSON.stringify(removed.body));
    assert.equal((await open.from.send('GET', '/auth/session')).status, 401);
    refused((await signIn('outreach', who)).answer, 403, 'PRODUCT_NOT_AUTHORISED');
    // On the same phone: the ended session's cookies are still there until a refused refresh clears them.
    const link = await invite(who);
    refused((await accept(who, link, { from: open.from })).answer, 409, 'OUTREACH_INVITATION_REQUIRES_SIGN_OUT');
    assert.equal((await open.from.send('POST', '/auth/refresh', {})).status, 401);
    const { answer } = await accept(who, link, { from: open.from });
    assert.equal(answer.status, 200, JSON.stringify(answer.body));
    assert.equal(answer.body.membershipId, membershipId, 'the same membership');
    assert.deepEqual(answer.body.actor.facilities.map((facility) => facility.id), [group.id]);
  });

  await step('a login with an old password hash and a short password: accepted, and the hash is renewed as at any sign-in', async () => {
    const who = people['old-hash'];
    const { answer } = await accept(who, await invite(who));
    assert.equal(answer.status, 200, JSON.stringify(answer.body));
    assert.equal((await one('select password_algorithm from auth.accounts where id = $1', [who.id])).password_algorithm, 'argon2id');
    assert.equal((await signIn('outreach', who)).answer.status, 200);
  });

  await step('a disabled login: a right password gets the wrong password\'s answer, and the invitation is not touched', async () => {
    const link = await invite(people.disabled);
    const untouched = await invitationRow(link);
    const right = (await accept(people.disabled, link)).answer;
    const wrong = (await accept(people.disabled, link, { password: 'not-the-password' })).answer;
    refused(right, 401, 'AUTHENTICATION_REQUIRED');
    assert.deepEqual(told(right), told(wrong));
    assert.deepEqual(await invitationRow(link), untouched);
  });

  await step('an invitation that cannot be accepted: its own answer after a right password, none before, never a session', async () => {
    const cancelled = await invite(people.cancelled);
    assert.equal((await group.from.send('POST', `/identity/outreach-invitations/${cancelled.invitationId}/revoke`, {},
      { headers: group.headers })).status, 200);
    const expired = await invite(people.expired);
    await db.query(`update identity.outreach_invitations set created_at = created_at - interval '30 days',
      expires_at = clock_timestamp() - interval '1 minute' where id = $1`, [expired.invitationId]);
    const paused = await invite(people.paused, pausedGroup);
    const support = await signIn('admin', people.support);
    assert.equal(support.answer.status, 200, JSON.stringify(support.answer.body));
    const listed = await support.from.send('GET', '/admin/outreach-organisers');
    const version = (listed.body.organisers ?? listed.body.items ?? listed.body)
      .find((item) => item.organizationId === pausedGroup.organizationId).version;
    const suspended = await support.from.send('POST', `/admin/outreach-organisers/${pausedGroup.organizationId}/suspend`,
      { version, reason: 'Verifier pauses this group' });
    assert.equal(suspended.status, 200, JSON.stringify(suspended.body));
    const foreign = await invite(people.stranger);
    const madeUp = { invitationId: randomUUID(), token: 'A'.repeat(43) };
    for (const [who, link, status, code] of [
      [people.cancelled, cancelled, 410, 'OUTREACH_INVITATION_EXPIRED'],
      [people.expired, expired, 410, 'OUTREACH_INVITATION_EXPIRED'],
      // Pausing a group cancels its waiting invitations (0115).
      [people.paused, paused, 410, 'OUTREACH_INVITATION_EXPIRED'],
      [people.cancelled, foreign, 403, 'OUTREACH_INVITATION_WRONG_ACCOUNT'],
      [people.cancelled, madeUp, 400, 'OUTREACH_INVITATION_INVALID'],
      [people.cancelled, { ...foreign, token: 'B'.repeat(43) }, 400, 'OUTREACH_INVITATION_INVALID'],
    ]) {
      const open = await sessions(who);
      const row = await invitationRow(link);
      const rows = await named(who);
      const wrong = (await accept(who, link, { password: 'not-the-password' })).answer;
      refused(wrong, 401, 'AUTHENTICATION_REQUIRED');
      assert.deepEqual(await invitationRow(link), row);
      assert.deepEqual(await named(who), rows, 'a wrong password names no account');
      const failures = await failed();
      const { from, answer } = await accept(who, link);
      refused(answer, status, code);
      assert.equal(await failed(), failures, 'a right password is not a failed sign-in');
      assert.deepEqual(await named(who), [...rows, { outcome: 'denied', details: { reason: code.toLowerCase(), product: 'outreach' } }],
        'one audit row names the account, as at POST /auth/login');
      assert.equal(from.jar.size, 0);
      assert.equal(await sessions(who), open, 'no session');
      assert.equal(await memberships(who) + await memberships(who, pausedGroup), 0);
      await db.query('delete from auth.login_attempts');
    }
    // One still waiting there, as when the pause comes at the same moment.
    await db.query(`update identity.outreach_invitations set status = 'pending', revoked_at = null,
      revoked_by_account_id = null where id = $1`, [paused.invitationId]);
    refused((await accept(people.paused, paused)).answer, 423, 'OUTREACH_ORGANISER_SUSPENDED');
    assert.equal(await sessions(people.paused), 0);
    assert.deepEqual([(await invitationRow(foreign)).status, (await invitationRow(foreign)).failed_attempts], ['pending', 1]);
    assert.equal((await accept(people.stranger, foreign)).answer.status, 200, 'still good for the person it was sent to');
  });

  await step('two taps at once: one session, one membership, and the other tap reads "already accepted" (6 rounds)', async () => {
    for (let round = 0; round < 6; round += 1) {
      const who = round % 2 ? people['twice-more'] : people.twice; // one address gets 3 emails a day
      const link = await invite(who);
      const open = await sessions(who);
      const answers = (await Promise.all([accept(who, link), accept(who, link)])).map(({ answer }) => answer)
        .sort((left, right) => left.status - right.status);
      assert.equal(answers[0].status, 200, JSON.stringify(answers[0].body));
      refused(answers[1], 409, 'OUTREACH_INVITATION_ALREADY_ACCEPTED');
      assert.equal(await sessions(who), open + 1);
      assert.equal(await memberships(who), 1);
      const removed = await group.from.send('POST', `/identity/outreach-team/${answers[0].body.membershipId}/remove`, {}, { headers: group.headers });
      assert.equal(removed.status, 200, JSON.stringify(removed.body));
    }
  });

  await step('five wrong passwords lock the login, here as at POST /auth/login, and the invitation stays good', async () => {
    const { guessed, control } = people;
    const link = await invite(guessed);
    const untouched = await invitationRow(link);
    await db.query('delete from auth.login_attempts');
    for (const once of [() => accept(guessed, link, { password: 'not-the-password' }), () => signIn('ehr', guessed, 'not-the-password')]) {
      refused((await once()).answer, 401, 'AUTHENTICATION_REQUIRED');
      assert.deepEqual(await locks(), [{ failure_count: 1, locked: false }], 'one wrong password counts once');
      await db.query('delete from auth.login_attempts');
    }
    let failures = await failed();
    for (let attempt = 0; attempt < 5; attempt += 1) refused((await accept(guessed, link, { password: `wrong-${attempt}` })).answer, 401, 'AUTHENTICATION_REQUIRED');
    const here = await locks();
    assert.equal(await failed(), failures + 5);
    failures += 5;
    for (let attempt = 0; attempt < 5; attempt += 1) refused((await signIn('outreach', control, `wrong-${attempt}`)).answer, 401, 'AUTHENTICATION_REQUIRED');
    assert.equal(await failed(), failures + 5);
    assert.deepEqual(here, [{ failure_count: 5, locked: true }]);
    assert.deepEqual(await locks(), [here[0], here[0]], 'the same count and lock as at the sign-in');
    refused((await accept(guessed, link)).answer, 401, 'AUTHENTICATION_REQUIRED');
    refused((await signIn('ehr', guessed)).answer, 401, 'AUTHENTICATION_REQUIRED');
    assert.deepEqual(await invitationRow(link), untouched);
    // The 15 minutes pass.
    await db.query(`update auth.login_attempts set locked_until = clock_timestamp() - interval '1 second',
      window_started_at = window_started_at - interval '16 minutes'`);
    assert.equal((await accept(guessed, link)).answer.status, 200);
    assert.equal((await locks()).length, 1, 'signing in clears its own count');
  });

  await step('wrong passwords here and at the sign-in are one count: three and two lock both', async () => {
    const who = people['guessed-both'];
    const link = await invite(who);
    for (let attempt = 0; attempt < 3; attempt += 1) await accept(who, link, { password: `wrong-${attempt}` });
    for (let attempt = 0; attempt < 2; attempt += 1) await signIn('ehr', who, `wrong-${attempt}`);
    refused((await signIn('ehr', who)).answer, 401, 'AUTHENTICATION_REQUIRED');
    refused((await accept(who, link)).answer, 401, 'AUTHENTICATION_REQUIRED');
    assert.equal((await invitationRow(link)).status, 'pending');
  });

  await step('an account that is no staff login: a made-up link gets the wrong password\'s answer and counts; its own invitation says why', async () => {
    const madeUp = { invitationId: randomUUID(), token: 'A'.repeat(43) };
    for (const [who, status, code] of [[people.patient, 409, 'OUTREACH_INVITATION_PATIENT_LOGIN'],
      [people.unverified, 403, 'OUTREACH_INVITATION_NOT_ELIGIBLE']]) {
      const failures = await failed();
      const right = (await accept(who, madeUp)).answer;
      const wrong = (await accept(who, madeUp, { password: 'not-the-password' })).answer;
      assert.deepEqual(told(right), told(wrong));
      refused(right, 401, 'AUTHENTICATION_REQUIRED');
      assert.equal(await failed(), failures + 2);
      refused((await accept(who, await invite(who))).answer, status, code);
      assert.equal(await sessions(who), 0);
    }
    refused((await accept(people.support, await invite(people.support))).answer, 403, 'OUTREACH_INVITATION_NOT_ELIGIBLE');
  });

  await step('an account that is no staff login: a right password leaves nothing on an invitation the asker can look at', async () => {
    // The asker holds a good link, nine wrong openings away from its end: a tenth wrong try would close it.
    const own = await invite({ email: 'askers-own-mailbox@example.test' });
    const wrongLink = { ...own, token: 'B'.repeat(43) };
    const open = (link) => browser(OUTREACH).send('POST', '/identity/outreach-invitations/preview', link);
    for (let tries = 0; tries < 9; tries += 1) refused(await open(wrongLink), 400, 'OUTREACH_INVITATION_INVALID');
    const untouched = await invitationRow(own);
    for (const who of [people.patient, people.unverified]) {
      refused((await accept(who, wrongLink)).answer, 401, 'AUTHENTICATION_REQUIRED');
      assert.deepEqual(await invitationRow(own), untouched);
      assert.equal((await open(own)).status, 200, 'the asker\'s own link still opens');
    }
    // A staff login is told that the link is wrong, and there the try counts as at the other routes.
    refused((await accept(people.stranger, wrongLink)).answer, 400, 'OUTREACH_INVITATION_INVALID');
    assert.equal((await invitationRow(own)).failed_attempts, 10);
    refused(await open(own), 410, 'OUTREACH_INVITATION_EXPIRED');
  });

  await step('accepted, but the session could not be opened: the same request reads "already accepted" and the sign-in works', async () => {
    const who = people['no-session'];
    const link = await invite(who);
    await db.query(`create function auth.verifier_refuses() returns trigger language plpgsql as $$ begin raise exception 'verifier'; end $$`);
    await db.query(`create trigger verifier_refuses before insert on auth.sessions for each row
      when (new.account_id = '${who.id}'::uuid) execute function auth.verifier_refuses()`);
    const { answer } = await accept(who, link);
    assert(answer.status >= 500, JSON.stringify(answer.body));
    assert.deepEqual(answer.cookies, []);
    await db.query('drop trigger verifier_refuses on auth.sessions');
    assert.equal(await memberships(who), 1);
    refused((await accept(who, link)).answer, 409, 'OUTREACH_INVITATION_ALREADY_ACCEPTED');
    const later = await signIn('outreach', who);
    assert.deepEqual(later.answer.body.actor.facilities.map((facility) => facility.id), [group.id]);
  });

  await step('the checks before the password, in the order of the route that sets one: Origin, signed out, Turnstile, the network', async () => {
    const who = people.network;
    const link = await invite(who);
    const body = () => ({ ...link, email: who.email, password: 'not-the-password', turnstileAction: 'outreach-invitation',
      turnstileToken: human(OUTREACH, 'outreach-invitation') });
    const failures = await failed();
    for (const path of [ROUTE, ROUTE.replace('/with-login', '')]) {
      const send = (value, from = OUTREACH) => browser(OUTREACH).send('POST', path,
        path === ROUTE ? value : { ...value, email: undefined }, { from });
      refused(await send({ ...body(), turnstileToken: undefined }, null), 403, 'ORIGIN_DENIED');
      // An Origin that is not on the list never reaches the route (main.ts, CORS).
      assert((await send(body(), 'https://outreach.example.test')).status >= 400);
      refused(await send({ ...body(), turnstileToken: undefined }), 400, 'TURNSTILE_REQUIRED');
      refused(await send({ ...body(), turnstileToken: human(OUTREACH, 'outreach-login') }), 403, 'TURNSTILE_ACTION_MISMATCH');
      refused(await send(body(), site('ehr')), 403, 'TURNSTILE_CONTEXT_MISMATCH');
      const signedIn = await group.from.send('POST', path, path === ROUTE ? { ...body(), turnstileToken: undefined }
        : { ...body(), email: undefined, turnstileToken: undefined });
      assert.deepEqual([signedIn.status, signedIn.body.code], [409, 'OUTREACH_INVITATION_REQUIRES_SIGN_OUT']);
    }
    assert.equal(await failed(), failures, 'no password was looked at');
    const network = '203.0.113.77';
    await db.query('delete from auth.login_attempts');
    for (let attempt = 0; attempt < 20; attempt += 1) {
      refused((await accept({ email: `nobody-${attempt}@example.test`, password: 'not-the-password' }, link, { network })).answer, 401, 'AUTHENTICATION_REQUIRED');
    }
    refused((await accept(who, link, { network })).answer, 429, 'OUTREACH_INVITATION_RATE_LIMITED');
    assert.equal(await failed(), failures + 20);
    assert.equal((await invitationRow(link)).status, 'pending');
    refused(await browser(OUTREACH).send('POST', ROUTE, { ...body(), facilityId: group.id }), 400, 'VALIDATION_FAILED');
    assert.equal((await accept(who, link)).answer.status, 200, 'from another network');
  });

  await step('the signed-in way stays: a doctor accepts from their own site', async () => {
    const who = people['own-site'];
    const link = await invite(who);
    const { from } = await signIn('ehr', who);
    const accepted = await from.send('POST', '/identity/outreach-invitations/signed-in/accept', link);
    assert.equal(accepted.status, 200, JSON.stringify(accepted.body));
    assert.equal((await signIn('outreach', who)).answer.status, 200);
  });

  await step('neither a password nor a link\'s token is in the service\'s log or the audit rows', async () => {
    const written = apiLog + JSON.stringify((await db.query('select details, reason from audit.events')).rows)
      + JSON.stringify((await db.query('select details from auth.session_events')).rows);
    for (const secretValue of [PASSWORD, 'not-the-password', ...links.values()]) assert(!written.includes(secretValue));
  });
} finally {
  if (api && api.exitCode === null) {
    api.kill('SIGTERM');
    await new Promise((done) => { api.once('exit', done); setTimeout(() => { api.kill('SIGKILL'); done(); }, 10_000).unref(); });
  }
  outside.closeAllConnections();
  outside.close();
  await db.end();
  await adminPool.query(`drop database if exists ${isolated} with (force)`);
  await adminPool.end();
}
if (failures > 0 && process.env.HID_VERIFIER_LOG) process.stdout.write(apiLog.slice(-6000));
process.stdout.write(`${passed} passed, ${failures} failed\n`);
process.exitCode = failures === 0 ? 0 : 1;
