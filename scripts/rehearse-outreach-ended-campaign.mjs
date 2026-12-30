#!/usr/bin/env node
// Results after a campaign's end (INTERFACE_CONTRACT §48.9), run through the
// real Outreach service on a throwaway database.
//
// It never touches staging or production. It builds a database on a disposable
// local PostgreSQL 16 in production's shape: every migration of this commit
// applied by a migration login that is neither a superuser nor BYPASSRLS, then
// runtime-grants.sql. The service runs as hid_outreach_api_runtime under the
// session it sets for each request, so the real row policies, triggers and
// locks decide. Request bodies pass the route's own DTO. Nothing calls the
// network. All people, groups and numbers are made up.
//
// What it rehearses, each step printed as one PASS or FAIL line:
//   1. who holds outreach.campaign.write, read from the applied grants, and
//      that every role that may save results can take the campaign lock;
//   2. a running campaign: a volunteer changes and clears results as before;
//   3. closing: saved results stay, the follow-up and values nobody has saved
//      yet may be added, a late result over an unchanged "not done" or
//      "invalid" too but not over a withdrawn one, more after a saved outcome
//      text or its blood group before it, the same request again answers the
//      saved state, and who may still correct;
//   4. a campaign past its end date, without anybody closing it;
//   5. a save and a closing at the same moment, in both orders, and many saves
//      around one closing;
//   6. a registration without a campaign, and a hospital's campaign with a
//      community health worker;
//   7. both constants the other way;
//   8. a closed campaign opened again or its end date moved (no route does it);
//   9. correcting a registration's age (0180, §48.10): who may, after the end,
//      under 18, and two corrections, a closing, a Health ID or a removal at
//      the same moment;
//  10. a Health ID for a person under 18 (0181, §50.5), through Identity's own
//      service: a parent's phone, brother and sister, no guardian's name, the
//      way by email, ages corrected in every direction, a creation with a
//      correction or a removal at the same moment in both orders, a hospital
//      doctor's read, and the yearly clean-up;
//  11. a campaign row the session cannot lock is never read as still running.
//
// Usage (HID_REHEARSAL_ADMIN_URL: a superuser of a disposable local
// PostgreSQL 16 with pgvector, on 127.0.0.1, ::1 or localhost):
//   npm ci --prefix services/ehr-api && npm ci --prefix services/outreach-api && npm ci --prefix services/identity-api
//   HID_REHEARSAL_ADMIN_URL=postgresql://postgres@127.0.0.1:55432/postgres node scripts/rehearse-outreach-ended-campaign.mjs
// The database and the migration login it makes are dropped at the end
// (HID_REHEARSAL_KEEP=1 keeps them). Exit code 0 only when every line is PASS.
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { randomBytes, randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { join, resolve } from 'node:path';

const repository = resolve(import.meta.dirname, '..');
const outreachRoot = join(repository, 'services/outreach-api');
const ehrRoot = join(repository, 'services/ehr-api');
const requireOutreach = createRequire(join(outreachRoot, 'package.json'));
const { Pool } = requireOutreach('pg');

const adminUrl = process.env.HID_REHEARSAL_ADMIN_URL ?? '';
const keep = process.env.HID_REHEARSAL_KEEP === '1';
let admin;
try { admin = new URL(adminUrl); } catch { admin = null; }
if (!admin || !['postgres:', 'postgresql:'].includes(admin.protocol)
  || !['127.0.0.1', '[::1]', 'localhost'].includes(admin.hostname)) {
  process.stderr.write('HID_REHEARSAL_ADMIN_URL must name a superuser of a disposable PostgreSQL 16 on this machine '
    + '(127.0.0.1, ::1 or localhost). This rehearsal never connects anywhere else.\n');
  process.exit(2);
}
const runId = randomBytes(6).toString('hex');
const database = `hid_rehearsal_${runId}_ended`;
const migrator = `hid_rehearsal_migrator_${runId}`;
const migratorPassword = randomBytes(24).toString('hex');
const urlFor = (user, password, db, role) => {
  const url = new URL(adminUrl);
  url.username = encodeURIComponent(user);
  url.password = password ? encodeURIComponent(password) : '';
  url.pathname = `/${db}`;
  url.search = role ? `?options=${encodeURIComponent(`-c role=${role}`)}` : '';
  return url.href;
};
const adminUser = decodeURIComponent(admin.username || 'postgres');
const adminPassword = decodeURIComponent(admin.password);

let passed = 0;
let failed = 0;
const say = (line) => process.stdout.write(`${line}\n`);
async function step(name, work) {
  try {
    await work();
    passed += 1;
    say(`PASS  ${name}`);
  } catch (error) {
    failed += 1;
    const detail = [error?.status, error?.code, error?.message ?? String(error)].filter((part) => part !== undefined && part !== '')
      .join(' ').replace(/\s+/g, ' ').slice(0, 400);
    say(`FAIL  ${name}\n      ${detail}`);
  }
}
/** The promise must be refused with each of the expected fields (status, code). */
async function refused(promise, expected) {
  let outcome;
  try { outcome = await promise; } catch (error) {
    for (const [key, value] of Object.entries(expected)) {
      assert.deepEqual(error?.[key], value, `refused, but with ${error?.status ?? ''} ${error?.code ?? ''}: ${error?.message ?? error}`);
    }
    return error;
  }
  throw new Error(`it was allowed: ${JSON.stringify(outcome)?.slice(0, 200)}`);
}
const ENDED = { status: 409, code: 'OUTREACH_CAMPAIGN_ENDED' };
const pause = (milliseconds) => new Promise((settle) => { setTimeout(settle, milliseconds); });

const adminPool = new Pool({ connectionString: urlFor(adminUser, adminPassword, admin.pathname.slice(1) || 'postgres') });
let created = false;
let db;
const databases = [];
say(`Results after a campaign's end, run ${runId}, ${new Date().toISOString()}`);
try {
  const server = (await adminPool.query(`select rolsuper, current_setting('server_version_num')::int as version
    from pg_roles where rolname = current_user`)).rows[0];
  assert(server?.rolsuper === true && server.version >= 160000 && server.version < 170000,
    'HID_REHEARSAL_ADMIN_URL is not a superuser of a PostgreSQL 16');
  await adminPool.query(`create role ${migrator} login nosuperuser nobypassrls createrole password '${migratorPassword}'`);
  await adminPool.query(`create database ${database} owner ${migrator}`);
  created = true;
  db = new Pool({ connectionString: urlFor(adminUser, adminPassword, database) });
  for (const extension of ['vector', 'pgcrypto', '"uuid-ossp"']) await db.query(`create extension ${extension} with schema public`);
  await step('throwaway database: every migration applied by a login without SUPERUSER or BYPASSRLS', async () => {
    const env = { ...process.env, NODE_ENV: 'test', MIGRATION_TARGET: 'rds', DATABASE_SSL: 'false',
      DATABASE_URL: urlFor(migrator, migratorPassword, database) };
    delete env.DATABASE_SSL_ROOT_CERT_BASE64;
    delete env.HID_TEST_MIGRATION_DIRECTORY;
    delete env.HID_REHEARSAL_ADMIN_URL;
    execFileSync(process.execPath, [join(ehrRoot, 'scripts/apply-migrations.mjs')],
      { env, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], timeout: 300_000 });
    await db.query((await readFile(join(ehrRoot, 'database/runtime-grants.sql'), 'utf8')).replace(/^\\set ON_ERROR_STOP on\r?\n/m, ''));
    const owner = (await db.query(`select pg_get_userbyid(relation.relowner) as name, role.rolsuper, role.rolbypassrls,
      relation.relforcerowsecurity from pg_class relation join pg_roles role on role.oid = relation.relowner
      where relation.oid = 'outreach.campaigns'::regclass`)).rows[0];
    assert.deepEqual(owner, { name: migrator, rolsuper: false, rolbypassrls: false, relforcerowsecurity: true });
  });
  if (failed) throw new Error('stopped: the throwaway database could not be built');

  // ------------------------------------------------------------- the people --
  // An outreach group with an organiser and volunteers, and a hospital with one person for each other role that may
  // save results (triggers off for these rows only; every campaign, registration and result goes through the service).
  const grants = new Map((await db.query(`select role_code, array_agg(permission_code order by permission_code) as codes
    from auth.role_permissions group by role_code`)).rows.map((row) => [row.role_code, row.codes]));
  const holders = (code) => [...grants].filter(([, codes]) => codes.includes(code)).map(([role]) => role).sort();
  const people = {};
  const sites = { group: { organization: randomUUID(), facility: randomUUID(), name: 'Rehearsal Street Volunteers' },
    hospital: { organization: randomUUID(), facility: randomUUID(), name: 'Rehearsal Hospital' } };
  const fixture = await db.connect();
  try {
    await fixture.query('begin');
    await fixture.query('set local session_replication_role = replica');
    for (const [slug, site] of Object.entries(sites)) {
      await fixture.query('insert into identity.organizations (id, name, slug) values ($1, $2, $3)',
        [site.organization, site.name, `rehearsal-${slug}-${runId}`]);
      await fixture.query(`insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
        values ($1, $2, $3, $4, 'Africa/Lagos', true, 'verified')`,
      [site.facility, site.organization, site.name, `R-${slug}-${runId}`.toUpperCase()]);
    }
    const hire = async (name, role, site) => {
      const person = { name, role, site, account: randomUUID(), staff: randomUUID(), membership: randomUUID(),
        subject: `synthetic:${name}-${runId}` };
      await fixture.query(`insert into auth.accounts (id, subject, email, display_name, status)
        values ($1, $2, $3, $4, 'active')`, [person.account, person.subject, `${name}-${runId}@example.test`, `Fictional ${name}`]);
      await fixture.query(`insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active)
        values ($1, $2, $3, $4, 'verified', $5, true)`,
      [person.staff, person.account, `Fictional ${name}`, `${name}-${runId}@example.test`, role]);
      await fixture.query(`insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
        membership_role, app_role, is_primary, active) values ($1, $2, $3, $4, $5, $6, $6, true, true)`,
      [person.membership, person.staff, person.account, site.organization, site.facility, role]);
      await fixture.query(`insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
        values (gen_random_uuid(), $1, $2, 'facility', $3, $4, 'Rehearsal role')`,
      [person.account, role, person.membership, site.facility]);
      people[name] = person;
    };
    await hire('organiser', 'outreach_organiser', sites.group);
    await hire('volunteer', 'outreach_volunteer', sites.group);
    await hire('volunteer-two', 'outreach_volunteer', sites.group);
    for (const role of holders('outreach.registration.write').filter((code) => !code.startsWith('outreach_'))) {
      await hire(role, role, sites.hospital);
    }
    await fixture.query(`insert into identity.outreach_organisations (organization_id, facility_id, kind, display_name,
      organiser_account_id, contact_phone_lookup_hmac, contact_phone_ciphertext, contact_key_version, origin, terms_version,
      terms_accepted_at) values ($1, $2, 'group', $3, $4, $5, $6, 'rehearsal-v1', 'existing_account', '2026-11-01', now())`,
    [sites.group.organization, sites.group.facility, sites.group.name, people.organiser.account, 'a'.repeat(64), randomBytes(48)]);
    await fixture.query(`update platform.control_settings set enabled = (control_key = 'outreach_portal_enabled')
      where control_key in ('outreach_portal_enabled', 'maintenance_mode')`);
    await fixture.query('commit');
  } finally { fixture.release(); }

  // ------------------------------------------------------------ the service --
  Object.assign(process.env, { NODE_ENV: 'test', DATABASE_SSL: 'false', AUTH_MODE: 'local', DATABASE_POOL_MAX: '10',
    DATABASE_URL: urlFor(adminUser, adminPassword, database, 'hid_outreach_api_runtime'),
    CORS_ORIGINS: 'https://outreach.healthidentitydirectory.com',
    OUTREACH_IDENTITY_INTERNAL_SERVICE_TOKEN: randomBytes(32).toString('base64url') });
  delete process.env.DATABASE_SSL_ROOT_CERT_BASE64;
  requireOutreach('ts-node').register({ project: join(outreachRoot, 'tsconfig.json'), transpileOnly: true });
  requireOutreach('reflect-metadata');
  const load = (path) => requireOutreach(join(outreachRoot, 'src', path));
  const { plainToInstance } = requireOutreach('class-transformer');
  const { validateSync } = requireOutreach('class-validator');
  const { DatabaseService } = load('database/database.service.ts');
  const { AuditService } = load('audit/audit.service.ts');
  const { OutreachService } = load('outreach/outreach.service.ts');
  const { SensitiveTestsService } = load('outreach/sensitive-tests.service.ts');
  const { CorrectRegistrationAgeDto } = load('outreach/dto/correct-registration-age.dto.ts');
  const { SaveRegistrationScreeningDto } = load('outreach/dto/registration-screening.dto.ts');
  const { SaveRegistrationSensitiveTestsDto } = load('outreach/dto/registration-sensitive-tests.dto.ts');
  const { LATE_FIRST_VALUES_ACCEPTED, CAMPAIGN_WRITERS_MAY_CORRECT } = load('outreach/ended-campaign.ts');
  const pool = new DatabaseService();
  databases.push(pool);
  const identity = { authorizeExistingPatient: async () => { throw new Error('not used in this rehearsal'); } };
  const audit = new AuditService();
  const services = (rules, auditor = audit) => {
    const Outreach = rules ? class extends OutreachService { endedCampaignRules = rules; } : OutreachService;
    const Sensitive = rules ? class extends SensitiveTestsService { endedCampaignRules = rules; } : SensitiveTestsService;
    return { outreach: new Outreach(pool, auditor, identity), sensitive: new Sensitive(pool, auditor) };
  };
  const live = services();
  const as = (name) => {
    const person = people[name];
    const permissions = grants.get(person.role);
    const { facility, organization } = person.site;
    return { correlationId: `ended-campaign-${randomUUID()}`, facilityId: facility, membershipId: person.membership,
      purposeOfUse: 'direct-care', actor: { id: person.subject, subject: person.subject, accountId: person.account,
        roles: [person.role], permissions, facilityIds: [facility], facilities: [], authenticationMethod: 'local',
        facility: { id: facility, membershipId: person.membership, organizationId: organization, name: person.site.name,
          roles: [person.role], permissions, isPrimary: true } } };
  };
  const body = (Dto, plain) => {
    const made = plainToInstance(Dto, plain, { enableImplicitConversion: false });
    const errors = validateSync(made, { whitelist: true, forbidNonWhitelisted: true, forbidUnknownValues: true });
    assert.equal(errors.length, 0, `invalid body: ${errors.map((error) => error.property).join(', ')}`);
    return made;
  };
  const newKey = () => `ended-${randomUUID()}`;
  const saveChecks = (who, caseId, plain, version, { on = live, key = newKey() } = {}) =>
    on.outreach.saveScreening(caseId, body(SaveRegistrationScreeningDto, plain), version, key, as(who));
  const saveTests = (who, caseId, tests, version, { on = live, key = newKey() } = {}) =>
    on.sensitive.save(caseId, body(SaveRegistrationSensitiveTestsDto, { tests }), version, key, as(who));
  /** What the page sends: every 0118 field, null when empty. */
  const page = (given = {}) => ({ bpSystolic: null, bpDiastolic: null, pulseBpm: null, temperatureC: null, weightKg: null,
    heightCm: null, glucoseValue: null, glucoseUnit: null, glucoseTiming: null, malariaRdt: null, hearingLeft: null,
    hearingRight: null, mainComplaint: null, seenByClinician: null, clinicianName: null, outcome: null,
    medicinesGiven: [], referred: null, referredTo: null, ...given });
  /** What the page sends for a person it has loaded: every field as stored, with a change. */
  const loaded = async (caseId, change = {}) => {
    const { caseId: _case, version: _version, recordedAt: _at, recordedByMembershipId: _by, updatedAt: _updated, ...fields } =
      (await live.outreach.getScreening(caseId, as('organiser'))).screening;
    return { ...fields, ...change };
  };
  /** Everything stored for a registration, with its audit rows: what "nothing was written" is compared with. */
  const stored = async (caseId) => ({
    checks: (await db.query('select * from outreach.registration_screenings where registration_case_id = $1', [caseId])).rows,
    tests: (await db.query('select * from outreach.registration_sensitive_tests where registration_case_id = $1 order by test', [caseId])).rows,
    audits: Number((await db.query(`select count(*) as rows from audit.events where resource_id = $1
      and action like 'outreach.registration-%.recorded'`, [caseId])).rows[0].rows) });
  const unchanged = async (caseId, work) => {
    const before = await stored(caseId);
    const answer = await work();
    assert.deepEqual(await stored(caseId), before, 'something was written');
    return answer;
  };
  let campaigns = 0;
  const campaignOf = async (admin, members, endsAt) => {
    campaigns += 1;
    const made = await live.outreach.createCampaign({ name: `Rehearsal day ${campaigns}`, services: ['registration'],
      startsAt: new Date(Date.now() - 60_000).toISOString(), ...(endsAt ? { endsAt } : {}) }, as(admin));
    const active = await live.outreach.updateCampaignStatus(made.id, { status: 'active', reason: 'The rehearsal day starts' },
      made.rowVersion, as(admin));
    // At an outreach group every volunteer is in a new campaign already (0178); at a hospital its admin adds people.
    for (const member of members.filter((name) => people[name].site !== sites.group)) {
      await live.outreach.addCampaignMember(made.id, { membershipId: people[member].membership, role: 'enumerator' }, as(admin));
    }
    return { id: made.id, version: active.rowVersion, admin };
  };
  const register = async (who, campaign, person = {}, guardianName) => (await live.outreach.create({ localCommandId: randomUUID(),
    temporaryPatientId: `tmp_${randomUUID()}`, fullName: 'Ngozi Fictional', sex: 'female', ageYears: 34, ...person,
    ...(campaign ? { campaignId: campaign.id } : {}),
    consent: { textVersion: 'outreach-notice-2026-11-01', language: 'en',
      ...(guardianName ? { method: 'guardian', guardianName } : { method: 'self_ticked' }) } }, newKey(), as(who))).id;
  const close = (campaign, on = live) => on.outreach.updateCampaignStatus(campaign.id,
    { status: 'closed', reason: 'The rehearsal day has ended' }, campaign.version, as(campaign.admin));
  const reactive = { test: 'hiv', result: 'reactive', consented: true, consentMethod: 'self', guardianName: null,
    consentNoticeVersion: 'sensitive-notice-2026-12-17', hivPretestCounselled: false, repeatedAfterInvalid: false,
    resultGivenInPerson: null, posttestCounselled: null, referredTo: null, testerName: 'Bisi Tester', counsellorName: null };
  const TODAY = { lateFirstValues: true, campaignWritersCorrect: true };

  // --------------------------------------------------------- 1. who may what --
  say('-- 1. Who may save, who may still correct, and the campaign lock');
  await step('grants: outreach.campaign.write is held by the organiser and hospital roles, not by volunteers or community health workers', async () => {
    say(`      outreach.registration.write:   ${holders('outreach.registration.write').join(', ')}`);
    say(`      outreach.sensitive-test.write: ${holders('outreach.sensitive-test.write').join(', ')}`);
    say(`      outreach.campaign.write:       ${holders('outreach.campaign.write').join(', ')}`);
    assert.deepEqual(holders('outreach.registration.write').filter((role) => !holders('outreach.campaign.write').includes(role)),
      ['community_health_worker', 'outreach_volunteer']);
    for (const role of ['outreach_organiser', 'clinician', 'nurse']) assert(holders('outreach.campaign.write').includes(role), role);
    for (const role of holders('outreach.sensitive-test.write')) assert(holders('outreach.registration.write').includes(role), role);
  });
  await step('constants: both are on in this build', async () =>
    assert.deepEqual([LATE_FIRST_VALUES_ACCEPTED, CAMPAIGN_WRITERS_MAY_CORRECT], [true, true]));
  const hospitalRoles = Object.keys(people).filter((name) => people[name].site === sites.hospital);
  const lockCampaigns = { group: await campaignOf('organiser', ['volunteer']),
    hospital: await campaignOf('nurse', hospitalRoles.filter((name) => name !== 'nurse')) };
  for (const name of ['organiser', 'volunteer', ...hospitalRoles]) {
    const campaign = lockCampaigns[people[name].site === sites.group ? 'group' : 'hospital'];
    await step(`lock: ${people[name].role} (a member of the campaign) can lock it FOR SHARE and save`, async () => {
      const rows = await pool.withTransaction(as(name), async (client) => (await client.query(
        'select status from outreach.campaigns where id = $1 for share', [campaign.id])).rows, { isolationLevel: 'SERIALIZABLE' });
      assert.deepEqual(rows, [{ status: 'active' }]);
      const caseId = await register(name, campaign);
      assert.equal((await saveChecks(name, caseId, page({ pulseBpm: 72 }))).status, 201);
      if (grants.get(people[name].role).includes('outreach.sensitive-test.write')) {
        assert.equal((await saveTests(name, caseId, [reactive])).status, 201);
      }
      people[name].lockCase = caseId;
    });
  }
  await close(lockCampaigns.group);
  await close(lockCampaigns.hospital);
  for (const name of ['organiser', 'volunteer', ...hospitalRoles]) {
    const corrects = grants.get(people[name].role).includes('outreach.campaign.write');
    await step(`after closing: ${people[name].role} ${corrects ? 'may still correct (next version, audited)' : 'may not change a saved value'}`, async () => {
      const { lockCase } = people[name];
      const tests = grants.get(people[name].role).includes('outreach.sensitive-test.write');
      if (corrects) {
        const before = await stored(lockCase);
        assert.deepEqual(await saveChecks(name, lockCase, page({ pulseBpm: 90 }), 1)
          .then(({ status, screening }) => [status, screening.version, screening.pulseBpm]), [200, 2, 90]);
        if (tests) assert.equal((await saveTests(name, lockCase, [{ ...reactive, result: 'non_reactive' }], 1)).sensitiveTests.version, 2);
        assert.equal((await stored(lockCase)).audits, before.audits + (tests ? 2 : 1));
      } else {
        await unchanged(lockCase, () => refused(saveChecks(name, lockCase, page({ pulseBpm: 90 }), 1), ENDED));
        if (tests) await unchanged(lockCase, () => refused(saveTests(name, lockCase, [{ ...reactive, result: 'non_reactive' }], 1), ENDED));
      }
    });
  }

  // ------------------------------------------------------------ 2. and 3. --
  say('-- 2. A running campaign: as before');
  const main = await campaignOf('organiser', ['volunteer', 'volunteer-two']);
  const caseA = await register('volunteer', main);
  const empty = await register('volunteer', main);
  await step('running: a volunteer saves, changes and clears results', async () => {
    assert.equal((await saveChecks('volunteer', caseA, page({ pulseBpm: 72, weightKg: 70 }))).status, 201);
    const changed = await saveChecks('volunteer', caseA, page({ pulseBpm: 80 }), 1);
    assert.deepEqual([changed.status, changed.screening.version, changed.screening.weightKg], [200, 2, null]);
    assert.equal((await saveTests('volunteer', caseA, [{ ...reactive, result: 'non_reactive' }])).status, 201);
    assert.equal((await saveTests('volunteer', caseA, [reactive], 1)).sensitiveTests.tests[0].result, 'reactive');
  });
  // Stored before the closing, for a phone that sends late: each case one test, by another volunteer ("the desk").
  const desk = { ...reactive, testerName: 'Ada Desk', consentMethod: 'guardian', guardianName: 'Mama Ada' };
  const lateCases = {};
  for (const [name, results] of Object.entries({ notDone: ['not_done'], notDoneToInvalid: ['not_done'], invalid: ['invalid'],
    invalidToNotDone: ['invalid'], reactive: ['reactive'], withdrawn: ['reactive', 'not_done'], madeInvalid: ['reactive', 'invalid'] })) {
    lateCases[name] = await register('volunteer', main);
    for (const [index, result] of results.entries()) {
      await saveTests('volunteer-two', lateCases[name], [{ ...desk, result }], index || undefined);
    }
  }
  const notDoneChecks = { malariaRdt: 'not_done', hearingLeft: 'not_done', hearingRight: 'pass', urineProtein: 'not_done', urineGlucose: 'not_done' };
  // "Outcome or advice" saved by the desk: the blood group first, or the advice first.
  const advice = 'To hospital today';
  const bloodGroups = ['A+', 'A\u2212', 'B+', 'B\u2212', 'AB+', 'AB\u2212', 'O+', 'O\u2212', 'Not known'];
  const outcomeCases = [];
  for (const group of bloodGroups) {
    for (const outcome of [`Blood group: ${group}.`, advice]) {
      const caseId = await register('volunteer', main);
      await saveChecks('volunteer-two', caseId, page({ outcome }));
      outcomeCases.push({ caseId, group, outcome });
    }
  }
  // Two tests with every name on them, to be sent again without their details.
  const named = { ...desk, counsellorName: 'Uche Counsellor' };
  lateCases.named = await register('volunteer', main);
  await saveTests('volunteer-two', lateCases.named, [named, { ...named, test: 'hbsag', hivPretestCounselled: null }]);
  lateCases.checks = await register('volunteer', main);
  await saveChecks('volunteer-two', lateCases.checks, page(notDoneChecks));
  const lastKey = newKey();
  const saved = page({ bpSystolic: 120, bpDiastolic: 80, pulseBpm: 80, glucoseValue: 5.6, glucoseUnit: 'mmol/L',
    medicinesGiven: [{ name: 'Paracetamol', dose: null }], referred: false, respiratoryRate: 18 });
  await step('running: the last save before closing', async () =>
    assert.equal((await saveChecks('volunteer', caseA, saved, 2, { key: lastKey })).screening.version, 3));
  main.closed = await close(main);

  say('-- 3. After closing');
  await step('closed: the request saved before, sent again with its key, answers the saved state and writes nothing', async () => {
    const answer = await unchanged(caseA, () => saveChecks('volunteer', caseA, saved, 2, { key: lastKey }));
    assert.deepEqual([answer.status, answer.screening.version], [200, 3]);
  });
  await step('closed: the same values with a new key are accepted and write nothing', async () => {
    const answer = await unchanged(caseA, () => saveChecks('volunteer', caseA, saved, 3));
    assert.deepEqual([answer.status, answer.screening.version], [200, 3]);
    assert.equal((await unchanged(caseA, () => saveTests('volunteer', caseA, [reactive], 2))).status, 200);
  });
  for (const [what, change] of Object.entries({ 'another value': { pulseBpm: 81 }, 'an empty value': { pulseBpm: null },
    'another unit': { glucoseUnit: 'mg/dL', glucoseValue: 101 }, 'a medicine left off the list': { medicinesGiven: [] },
    '0170\'s value emptied': { respiratoryRate: null }, 'a change beside a permitted follow-up': { referred: true, pulseBpm: 81 } })) {
    await step(`closed: ${what} is refused with 409 and nothing is written`, async () => {
      const error = await unchanged(caseA, () => refused(saveChecks('volunteer', caseA, { ...saved, ...change }, 3), ENDED));
      assert.equal(error.message, 'This campaign is closed, so the saved result was not changed.');
    });
  }
  await step('closed: a refused test beside a permitted first one: nothing of the request is written', () =>
    unchanged(caseA, () => refused(saveTests('volunteer', caseA, [{ test: 'hbsag', result: 'non_reactive' },
      { ...reactive, result: 'non_reactive' }], 2), ENDED)));
  await step('closed: follow-up is filled in and corrected, and a value nobody has saved is added', async () => {
    const filled = await saveChecks('volunteer', caseA, { ...saved, referred: true, referredTo: 'Clinic A', seenByClinician: true,
      weightKg: 70.5, outcome: 'Rest and fluids', medicinesGiven: [{ name: 'Paracetamol', dose: '500 mg' }, { name: 'ORS', dose: null }] }, 3);
    assert.deepEqual([filled.status, filled.screening.version, filled.screening.weightKg, filled.screening.medicinesGiven.length], [200, 4, 70.5, 2]);
    const corrected = await saveChecks('volunteer-two', caseA, await loaded(caseA, { referredTo: 'Clinic B' }), 4);
    assert.deepEqual([corrected.screening.referredTo, corrected.screening.pulseBpm, corrected.screening.respiratoryRate], ['Clinic B', 80, 18]);
    for (const change of [{ referred: false, referredTo: null }, { referredTo: '' }, { referredTo: null }]) {
      const again = await loaded(caseA, change);
      await unchanged(caseA, () => refused(saveChecks('volunteer', caseA, again, 5), ENDED));
    }
  });
  await step('closed: a 0170 check left out keeps its value; a 0118 field left out would empty it, so that is refused', async () => {
    const { respiratoryRate: _left, ...withoutCheck } = await loaded(caseA);
    assert.equal((await unchanged(caseA, () => saveChecks('volunteer', caseA, withoutCheck, 5))).screening.respiratoryRate, 18);
    const { pulseBpm: _pulse, ...withoutPulse } = await loaded(caseA);
    await unchanged(caseA, () => refused(saveChecks('volunteer', caseA, withoutPulse, 5), ENDED));
  });
  await step('closed: a sensitive result\'s follow-up is filled in and its text corrected, not emptied or turned to no', async () => {
    const followed = { ...reactive, resultGivenInPerson: true, posttestCounselled: true, referredTo: 'Clinic A' };
    assert.equal((await saveTests('volunteer', caseA, [followed], 2)).sensitiveTests.tests[0].followUpNeeded, false);
    assert.equal((await saveTests('volunteer', caseA, [{ ...followed, referredTo: 'Clinic B' }], 3)).sensitiveTests.tests[0].referredTo, 'Clinic B');
    await unchanged(caseA, () => refused(saveTests('volunteer', caseA, [{ ...followed, posttestCounselled: false }], 4), ENDED));
    await unchanged(caseA, () => refused(saveTests('volunteer', caseA, [{ ...followed, referredTo: null }], 4), ENDED));
  });
  await step('closed: names left out of one save for two tests stay on both; each of them sent empty is refused', async () => {
    const names = ['testerName', 'counsellorName', 'guardianName'];
    const { testerName: _tester, counsellorName: _counsellor, guardianName: _guardian, ...bare } = { ...named, referredTo: 'Clinic A' };
    const { sensitiveTests } = await saveTests('volunteer', lateCases.named, [bare, { ...bare, test: 'hbsag', hivPretestCounselled: null }], 1);
    assert.equal(sensitiveTests.tests.length, 2);
    for (const test of sensitiveTests.tests) {
      assert.deepEqual([test.referredTo, ...names.map((name) => test[name])], ['Clinic A', ...names.map((name) => named[name])]);
    }
    for (const name of names) {
      await unchanged(lateCases.named, () => refused(saveTests('volunteer', lateCases.named, [{ ...bare, [name]: null }], 2), ENDED));
    }
  });
  await step('closed: a late phone\'s first health checks and first results are saved', async () => {
    assert.equal((await saveChecks('volunteer', empty, page({ pulseBpm: 66 }))).status, 201);
    assert.equal((await saveTests('volunteer', empty, [reactive])).status, 201);
    assert.equal((await saveTests('volunteer', empty, [{ test: 'syphilis', result: 'non_reactive' }], 1)).sensitiveTests.tests.length, 2);
  });
  for (const [name, result] of [['notDone', 'reactive'], ['notDoneToInvalid', 'invalid'], ['invalid', 'reactive']]) {
    await step(`closed: a late "${result}" replaces a stored "${name === 'invalid' ? 'invalid' : 'not_done'}" nobody has changed, the whole entry with its own tester`, async () => {
      const sent = { ...reactive, result, repeatedAfterInvalid: name === 'invalid' };
      const { audits } = await stored(lateCases[name]);
      const { status, sensitiveTests } = await saveTests('volunteer', lateCases[name], [sent], 1);
      const [entry] = sensitiveTests.tests;
      assert.deepEqual([status, entry.version, entry.followUpNeeded], [200, 2, result === 'reactive']);
      assert.deepEqual(Object.fromEntries(Object.keys(sent).map((field) => [field, entry[field]])), sent);
      assert.equal((await stored(lateCases[name])).audits, audits + 1);
      await unchanged(lateCases[name], () => refused(saveTests('volunteer', lateCases[name], [{ ...sent, result: 'non_reactive' }], 2), ENDED));
    });
  }
  await step('closed: "invalid" to "not done", and a result to "not done", "invalid" or another result, are refused', async () => {
    await unchanged(lateCases.invalidToNotDone, () => refused(saveTests('volunteer', lateCases.invalidToNotDone, [{ ...desk, result: 'not_done' }], 1), ENDED));
    for (const result of ['not_done', 'invalid', 'non_reactive']) {
      await unchanged(lateCases.reactive, () => refused(saveTests('volunteer', lateCases.reactive, [{ ...desk, result }], 1), ENDED));
    }
  });
  await step('closed: a late phone does not bring back a withdrawn result, or replace one changed to "invalid"; the organiser may', async () => {
    for (const name of ['withdrawn', 'madeInvalid']) {
      await unchanged(lateCases[name], () => refused(saveTests('volunteer', lateCases[name], [reactive], 2), ENDED));
      assert.equal((await saveTests('organiser', lateCases[name], [reactive], 2)).sensitiveTests.tests[0].result, 'reactive');
    }
  });
  await step('closed: a health check stored as "not done" takes a late value, with a referral in the same save; a value does not become "not done"', async () => {
    const found = { malariaRdt: 'positive', hearingLeft: 'refer', hearingRight: 'pass', urineProtein: 'plus3', urineGlucose: 'trace' };
    await unchanged(lateCases.checks, () => refused(saveChecks('volunteer', lateCases.checks, page({ ...found, hearingRight: 'not_done' }), 1), ENDED));
    await unchanged(lateCases.checks, () => refused(saveChecks('volunteer', lateCases.checks, page({ ...notDoneChecks, malariaRdt: null }), 1), ENDED));
    const { screening } = await saveChecks('volunteer', lateCases.checks, page({ ...found, referred: true, referredTo: 'Clinic A' }), 1);
    assert.deepEqual([screening.version, screening.malariaRdt, screening.hearingLeft, screening.urineProtein, screening.urineGlucose, screening.referred],
      [2, 'positive', 'refer', 'plus3', 'trace', true]);
  });
  await step('closed: advice after a saved blood group, and each blood group before saved advice, are stored as sent with the rest of the save', async () => {
    for (const { caseId, group, outcome } of outcomeCases) {
      const sent = page({ bpSystolic: 200, bpDiastolic: 125, outcome: `Blood group: ${group}. ${advice}`, referred: true, referredTo: 'Clinic A' });
      const another = group === 'O+' ? 'A+' : 'O+';
      const changes = outcome === advice
        ? ['To hospital', `Blood group: ${group}. To hospital`, `Blood group: ${group}. To the hospital today`, `Blood group: ${group}.`]
        // "Not known" gives way to a blood group, never the other way round.
        : [advice, `Blood group: ${another}. ${outcome}`,
          ...(group === 'Not known' ? [] : [`Blood group: ${another}.`, `Blood group: ${another}. ${advice}`, 'Blood group: Not known.'])];
      for (const changed of [null, ...changes]) {
        await unchanged(caseId, () => refused(saveChecks('volunteer', caseId, { ...sent, outcome: changed }, 1), ENDED));
      }
      const { status, screening } = await saveChecks('volunteer', caseId, sent, 1);
      assert.deepEqual([status, screening.version, screening.outcome, screening.bpSystolic, screening.referred],
        [200, 2, sent.outcome, 200, true]);
      const row = (await db.query('select outcome from outreach.registration_screenings where registration_case_id = $1', [caseId])).rows[0];
      assert.equal(row.outcome, sent.outcome);
      assert.equal((await unchanged(caseId, () => saveChecks('volunteer', caseId, sent, 2))).status, 200);
    }
  });
  await step('closed: reading stays, and a registration into it is refused as before', async () => {
    assert.equal((await live.outreach.getScreening(caseA, as('volunteer'))).screening.pulseBpm, 80);
    assert.equal((await live.sensitive.read(caseA, as('volunteer'))).sensitiveTests.tests.length, 1);
    await refused(register('volunteer', main), { status: 409, code: 'OUTREACH_CAMPAIGN_NOT_ACCEPTING_REGISTRATIONS' });
  });

  // -------------------------------------------------------- 4. the end date --
  say('-- 4. A campaign past its end date');
  await step('end date: before it passes a volunteer changes a result; after it the saved result stays, and the organiser corrects', async () => {
    const endsAt = Date.now() + 4_000;
    const dated = await campaignOf('organiser', ['volunteer'], new Date(endsAt).toISOString());
    const caseId = await register('volunteer', dated);
    await saveChecks('volunteer', caseId, page({ pulseBpm: 72 }));
    assert.equal((await saveChecks('volunteer', caseId, page({ pulseBpm: 74 }), 1)).screening.version, 2);
    await pause(endsAt - Date.now() + 300);
    const error = await unchanged(caseId, () => refused(saveChecks('volunteer', caseId, page({ pulseBpm: 75 }), 2), ENDED));
    assert.equal(error.message, 'This campaign has ended, so the saved result was not changed.');
    assert.equal((await saveChecks('volunteer', caseId, page({ pulseBpm: 74, heightCm: 160 }), 2)).screening.version, 3);
    assert.equal((await saveChecks('organiser', caseId, page({ pulseBpm: 75 }), 3)).screening.pulseBpm, 75);
    assert.equal((await db.query('select status from outreach.campaigns where id = $1', [dated.id])).rows[0].status, 'active');
  });

  // ---------------------------------------------------- 5. the same moment --
  say('-- 5. A save and a closing at the same moment');
  /** An audit writer that stops the transaction after its writes, before its commit. */
  const held = () => {
    let release;
    let reached;
    const waiting = new Promise((settle) => { release = settle; });
    const written = new Promise((settle) => { reached = settle; });
    const reach = async () => { reached(); await waiting; };
    return { release, written, reach, auditor: { recordWithClient: async (...args) => {
      await audit.recordWithClient(...args);
      await reach();
    } } };
  };
  const lockWaits = async (application = 'hid-outreach-api') => {
    for (let attempt = 0; attempt < 50; attempt += 1) {
      const { rows } = await db.query(`select count(*)::int as waiting from pg_stat_activity
        where datname = $1 and wait_event_type = 'Lock' and application_name = $2`, [database, application]);
      if (rows[0].waiting > 0) return;
      await pause(20);
    }
    throw new Error('nobody waited for a lock');
  };
  for (const kind of ['health checks', 'sensitive tests']) {
    const first = (who, caseId, on) => kind === 'health checks' ? saveChecks(who, caseId, page({ pulseBpm: 72 }), undefined, { on })
      : saveTests(who, caseId, [reactive], undefined, { on });
    const change = (who, caseId, version, on) => kind === 'health checks'
      ? saveChecks(who, caseId, page({ pulseBpm: 99 }), version, { on })
      : saveTests(who, caseId, [{ ...reactive, result: 'non_reactive' }], version, { on });
    await step(`${kind}: the save is first, so the closing waits; the save is kept whole, and the next change is refused`, async () => {
      const campaign = await campaignOf('organiser', ['volunteer']);
      const caseId = await register('volunteer', campaign);
      await first('volunteer', caseId);
      const hold = held();
      const saving = change('volunteer', caseId, 1, services(null, hold.auditor));
      await hold.written;
      const closing = close(campaign);
      await lockWaits().finally(hold.release);
      assert.equal((await saving).status, 200);
      assert.equal((await closing).status, 'closed');
      await unchanged(caseId, () => refused(first('volunteer', caseId), { status: 409 }));
      await unchanged(caseId, () => refused(kind === 'health checks' ? saveChecks('volunteer', caseId, page({ pulseBpm: 72 }), 2)
        : saveTests('volunteer', caseId, [reactive], 2), ENDED));
    });
    await step(`${kind}: the closing is first, so the save waits, is judged by the rule for after the end, and writes nothing`, async () => {
      const campaign = await campaignOf('organiser', ['volunteer']);
      const caseId = await register('volunteer', campaign);
      const late = await register('volunteer', campaign);
      await first('volunteer', caseId);
      const hold = held();
      const closing = close(campaign, services(null, hold.auditor));
      await hold.written;
      const saving = unchanged(caseId, () => refused(change('volunteer', caseId, 1), ENDED));
      const lateSave = first('volunteer', late);
      await lockWaits().finally(hold.release);
      await closing;
      await saving;
      assert.equal((await lateSave).status, 201);
    });
  }
  await step('many volunteers changing results around one closing: no change of a saved result commits after it', async () => {
    const campaign = await campaignOf('organiser', ['volunteer', 'volunteer-two']);
    const cases = [];
    for (let index = 0; index < 6; index += 1) {
      const caseId = await register('volunteer', campaign);
      await saveChecks('volunteer', caseId, page({ pulseBpm: 60 }));
      cases.push(caseId);
    }
    const outcomes = { saved: 0, refused: 0 };
    const savers = cases.map(async (caseId, index) => {
      for (let version = 1; ; version += 1) {
        try {
          await saveChecks(index % 2 ? 'volunteer' : 'volunteer-two', caseId, page({ pulseBpm: 60 + version }), version);
          outcomes.saved += 1;
        } catch (error) {
          assert.equal(error?.code, ENDED.code, `${error?.code} ${error?.message}`);
          outcomes.refused += 1;
          return;
        }
      }
    });
    const values = async () => (await db.query(`select registration_case_id, pulse_bpm, version from outreach.registration_screenings
      where registration_case_id = any($1) order by 1`, [cases])).rows;
    await pause(150);
    await close(campaign);
    const atClosing = await values();
    await Promise.all(savers);
    assert.deepEqual(await values(), atClosing);
    assert.equal(outcomes.refused, cases.length);
    assert(outcomes.saved > 0, 'no save was tried before the closing');
    say(`      ${outcomes.saved} changes saved before the closing, ${outcomes.refused} refused after it`);
  });

  // --------------------------------------- 6. no campaign, and the hospital --
  say('-- 6. No campaign, and a hospital\'s campaign');
  await step('no campaign: a registration without one has no end (community health worker and nurse)', async () => {
    for (const name of ['community_health_worker', 'nurse']) {
      const caseId = await register(name, null);
      await saveChecks(name, caseId, page({ pulseBpm: 72 }));
      assert.equal((await saveChecks(name, caseId, page({ weightKg: 60 }), 1)).screening.pulseBpm, null);
    }
  });
  await step('hospital: a community health worker follows the same rule in a closed campaign; the nurse corrects', async () => {
    const campaign = await campaignOf('nurse', ['community_health_worker']);
    const caseId = await register('community_health_worker', campaign);
    await saveChecks('community_health_worker', caseId, page({ pulseBpm: 72 }));
    await close(campaign);
    await unchanged(caseId, () => refused(saveChecks('community_health_worker', caseId, page({ pulseBpm: 73 }), 1), ENDED));
    assert.equal((await saveChecks('community_health_worker', caseId, page({ pulseBpm: 72, referred: true }), 1)).screening.version, 2);
    assert.equal((await saveChecks('nurse', caseId, page({ pulseBpm: 73 }), 2)).screening.version, 3);
  });

  // ------------------------------------------------------- 7. the constants --
  say('-- 7. The two constants the other way');
  const off = await campaignOf('organiser', ['volunteer']);
  const offCase = await register('volunteer', off);
  const offEmpty = await register('volunteer', off);
  await saveChecks('volunteer', offCase, page({ pulseBpm: 72 }));
  await saveTests('volunteer', offCase, [reactive]);
  const offNotDone = await register('volunteer', off);
  await saveChecks('volunteer', offNotDone, page({ malariaRdt: 'not_done' }));
  await saveTests('volunteer', offNotDone, [{ ...reactive, result: 'not_done' }]);
  await close(off);
  await step('late first values off: a new value and a first result are refused, the follow-up is still taken', async () => {
    const on = services({ ...TODAY, lateFirstValues: false });
    const error = await unchanged(offCase, () => refused(saveChecks('volunteer', offCase, page({ pulseBpm: 72, weightKg: 70 }), 1, { on }), ENDED));
    assert.equal(error.message, 'This campaign is closed, so a new result cannot be added.');
    await unchanged(offCase, () => refused(saveTests('volunteer', offCase, [{ test: 'hbsag', result: 'non_reactive' }], 1, { on }), ENDED));
    await unchanged(offEmpty, () => refused(saveChecks('volunteer', offEmpty, page({ pulseBpm: 72 }), undefined, { on }), ENDED));
    await unchanged(offEmpty, () => refused(saveTests('volunteer', offEmpty, [reactive], undefined, { on }), ENDED));
    assert.equal((await saveChecks('volunteer', offCase, page({ pulseBpm: 72, referred: true, referredTo: 'Clinic A' }), 1, { on })).screening.version, 2);
    assert.equal((await saveTests('volunteer', offCase, [{ ...reactive, posttestCounselled: true }], 1, { on })).sensitiveTests.version, 2);
    assert.equal((await saveChecks('organiser', offCase, page({ pulseBpm: 72, weightKg: 70, referred: true, referredTo: 'Clinic A' }), 2, { on })).screening.weightKg, 70);
  });
  await step('late first values off: a late result over "not done" is refused too, in both kinds', async () => {
    const on = services({ ...TODAY, lateFirstValues: false });
    for (const late of [() => saveChecks('volunteer', offNotDone, page({ malariaRdt: 'positive' }), 1, { on }),
      () => saveTests('volunteer', offNotDone, [reactive], 1, { on })]) {
      const error = await unchanged(offNotDone, () => refused(late(), ENDED));
      assert.equal(error.message, 'This campaign is closed, so a new result cannot be added.');
    }
  });
  await step('correcting off: the organiser follows the same rule as a volunteer', async () => {
    const on = services({ ...TODAY, campaignWritersCorrect: false });
    await unchanged(offCase, () => refused(saveChecks('organiser', offCase, page({ pulseBpm: 99 }), 3, { on }), ENDED));
    await unchanged(offCase, () => refused(saveTests('organiser', offCase, [{ ...reactive, result: 'invalid' }], 2, { on }), ENDED));
    assert.equal((await saveChecks('organiser', offCase, await loaded(offCase, { heightCm: 160 }), 3, { on })).screening.version, 4);
  });

  // ------------------------------------------------------ 8. opening again --
  say('-- 8. Opening a closed campaign again, and moving its end date');
  await step('opening again: the route refuses it for the campaign\'s own admin (409 OUTREACH_CAMPAIGN_CLOSED)', async () => {
    for (const status of ['active', 'planned']) {
      await refused(live.outreach.updateCampaignStatus(main.id, { status, reason: 'Opening it again' }, main.closed.rowVersion, as('organiser')),
        { status: 409, code: 'OUTREACH_CAMPAIGN_CLOSED' });
    }
  });
  await step('opened again or given a later end date in SQL by the campaign\'s admin: the rule judges the campaign as it is now', async () => {
    const change = (sql) => pool.withTransaction(as('organiser'), (client) => client.query(sql, [main.id]));
    const version = (await stored(caseA)).checks[0].version;
    await change('update outreach.campaigns set status = \'active\', row_version = row_version + 1 where id = $1');
    assert.equal((await saveChecks('volunteer', caseA, await loaded(caseA, { pulseBpm: 81 }), Number(version))).screening.pulseBpm, 81);
    await change('update outreach.campaigns set ends_at = clock_timestamp(), row_version = row_version + 1 where id = $1');
    const next = await loaded(caseA, { pulseBpm: 82 });
    await unchanged(caseA, () => refused(saveChecks('volunteer', caseA, next, Number(version) + 1), ENDED));
    await change('update outreach.campaigns set ends_at = clock_timestamp() + interval \'1 day\', row_version = row_version + 1 where id = $1');
    assert.equal((await saveChecks('volunteer', caseA, next, Number(version) + 1)).screening.pulseBpm, 82);
  });
  await step('a volunteer cannot change the campaign itself, although they may lock it', async () => {
    await assert.rejects(pool.withTransaction(as('volunteer'), (client) => client.query(
      'update outreach.campaigns set status = \'closed\', row_version = row_version + 1 where id = $1', [main.id])), { code: '42501' });
  });

  // ---------------------------------------------------------------- 9. age --
  say('-- 9. Correcting the age of a registration');
  const correct = (who, caseId, from, to, { guardianName, on = live, key = newKey() } = {}) => on.outreach.correctAge(caseId,
    body(CorrectRegistrationAgeDto, { ageYears: to, expectedAgeYears: from, ...(guardianName ? { guardianName } : {}) }), key, as(who));
  /** The registration, its corrections and its age audit rows. */
  const kept = async (caseId) => ({
    row: (await db.query('select * from outreach.registration_cases where id = $1', [caseId])).rows[0],
    corrections: (await db.query(`select registration_version::int as version, previous_age_years as before, new_age_years as after,
      guardian_name as guardian, corrected_by_membership_id as who from outreach.registration_age_corrections
      where registration_case_id = $1 order by 1`, [caseId])).rows,
    audits: Number((await db.query(`select count(*) as rows from audit.events where resource_id = $1
      and action = 'outreach.registration-case.age-corrected'`, [caseId])).rows[0].rows) });
  const ageUnchanged = async (caseId, work) => {
    const before = await kept(caseId);
    const answer = await work();
    assert.deepEqual(await kept(caseId), before, 'something was written');
    return answer;
  };
  const CHANGED = { status: 409, code: 'OUTREACH_AGE_CHANGED' };
  const aged = await campaignOf('organiser', ['volunteer', 'volunteer-two']);
  const person = await register('volunteer', aged);
  await step('age: a volunteer corrects it; only the age, the version and the time of the registration change, and it is kept who did', async () => {
    const before = await kept(person);
    const key = newKey();
    const answer = await correct('volunteer-two', person, 34, 63, { key });
    assert.deepEqual([answer.id, answer.ageYears, answer.rowVersion, answer.fullName], [person, 63, 2, 'Ngozi Fictional']);
    const after = await kept(person);
    assert.deepEqual({ ...after.row, age_years: 34, row_version: before.row.row_version, updated_at: before.row.updated_at }, before.row);
    assert.deepEqual(after.corrections, [{ version: 2, before: 34, after: 63, guardian: null, who: people['volunteer-two'].membership }]);
    assert.equal(after.audits, 1);
    assert.equal((await ageUnchanged(person, () => correct('volunteer-two', person, 34, 63, { key }))).ageYears, 63);
    await ageUnchanged(person, () => refused(correct('volunteer-two', person, 34, 64, { key }), { status: 409, code: 'IDEMPOTENCY_CONFLICT' }));
  });
  await step('age: the same age again writes nothing; over an age somebody changed meanwhile it is refused with the saved one', async () => {
    assert.equal((await ageUnchanged(person, () => correct('volunteer', person, 34, 63))).ageYears, 63);
    const error = await ageUnchanged(person, () => refused(correct('volunteer', person, 34, 43), CHANGED));
    assert.deepEqual(error.problemOptions.details, { ageYears: 63 });
  });
  await step('age: a person outside the campaign or the group finds no registration (404)', async () => {
    const campaign = await campaignOf('nurse', []);
    const inside = await register('nurse', campaign);
    const missing = { status: 404, code: 'OUTREACH_REGISTRATION_NOT_FOUND' };
    await ageUnchanged(inside, () => refused(correct('clinician', inside, 34, 35), missing));
    await ageUnchanged(person, () => refused(correct('nurse', person, 63, 64), missing));
  });
  await step('age: to under 18 needs the parent\'s or guardian\'s name at a group and for a consent record; a second correction below 18 does not', async () => {
    const child = await register('volunteer', aged);
    const needed = { status: 422, code: 'OUTREACH_GUARDIAN_REQUIRED' };
    await ageUnchanged(child, () => refused(correct('volunteer', child, 34, 4), needed));
    assert.equal((await correct('volunteer', child, 34, 4, { guardianName: ' Bisi   Fictional ' })).ageYears, 4);
    assert.equal((await correct('volunteer', child, 4, 14)).ageYears, 14);
    assert.deepEqual((await kept(child)).corrections.map(({ guardian }) => guardian), ['Bisi Fictional', null]);
    const field = await register('community_health_worker', null);
    await ageUnchanged(field, () => refused(correct('community_health_worker', field, 34, 4), needed));
  });
  await step('age: after the end a volunteer changes nothing (the same age is still answered), and the organiser corrects', async () => {
    const campaign = await campaignOf('organiser', ['volunteer']);
    const caseId = await register('volunteer', campaign);
    await close(campaign);
    const error = await ageUnchanged(caseId, () => refused(correct('volunteer', caseId, 34, 63), ENDED));
    assert.equal(error.message, 'This campaign is closed, so the saved age was not changed.');
    assert.equal((await ageUnchanged(caseId, () => correct('volunteer', caseId, 20, 34))).ageYears, 34);
    assert.equal((await correct('organiser', caseId, 34, 63)).ageYears, 63);
  });
  await step('age: a closing waits for a correction, and a correction that waited for a closing is refused', async () => {
    const campaign = await campaignOf('organiser', ['volunteer']);
    const [first, second] = [await register('volunteer', campaign), await register('volunteer', campaign)];
    const before = held();
    const correcting = correct('volunteer', first, 34, 63, { on: services(null, before.auditor) });
    await before.written;
    const waiting = pool.withTransaction(as('organiser'), (client) => client.query(
      'select 1 from outreach.campaigns where id = $1 for update', [campaign.id]));
    await lockWaits().finally(before.release);
    assert.equal((await correcting).ageYears, 63);
    await waiting;
    const after = held();
    const closing = close(campaign, services(null, after.auditor));
    await after.written;
    const late = ageUnchanged(second, () => refused(correct('volunteer', second, 34, 63), ENDED));
    await lockWaits().finally(after.release);
    await closing;
    await late;
  });
  await step('age: two people correcting the same age at the same moment: one is kept, the other is told the saved one', async () => {
    const caseId = await register('volunteer', aged);
    const hold = held();
    const first = correct('volunteer', caseId, 34, 63, { on: services(null, hold.auditor) });
    await hold.written;
    const second = refused(correct('volunteer-two', caseId, 34, 36), CHANGED);
    const same = correct('volunteer-two', caseId, 34, 63);
    await lockWaits().finally(hold.release);
    assert.equal((await first).ageYears, 63);
    assert.deepEqual((await second).problemOptions.details, { ageYears: 63 });
    assert.equal((await same).ageYears, 63);
    assert.equal((await kept(caseId)).corrections.length, 1);
  });
  /** Identity's own command, as its runtime role in the volunteer's session: a Health ID for a person with no contact. */
  const makeHealthId = async (caseId, beforeCommit = async () => undefined) => {
    const client = await db.connect();
    const { site, membership, subject } = people.volunteer;
    try {
      await client.query('begin');
      await client.query('set local role hid_identity_api_runtime');
      await client.query(`select set_config('app.actor_subject', $1, true), set_config('app.facility_id', $2, true),
        set_config('app.membership_id', $3, true), set_config('app.purpose_of_use', 'direct-care', true),
        set_config('app.correlation_id', 'age-rehearsal-health-id', true)`, [subject, site.facility, membership]);
      const letters = [...randomBytes(8)].map((byte) => 'ABCDEFGHJKMNPQRSTUVWXYZ23456789'[byte % 31]).join('');
      await client.query(`select * from identity.outreach_health_id_create_unclaimed($1, $2, null, null, null, $3, 'claim-v1', 'otp-v1')`,
        [caseId, `HID-${letters}`, randomBytes(32).toString('hex')]);
      await beforeCommit();
      await client.query('commit');
    } catch (error) {
      await client.query('rollback');
      throw error;
    } finally { client.release(); }
  };
  await step('age: an adult\'s Health ID made with no email, also when it is being made at the same moment: to another adult age, and to under 18 with the name', async () => {
    const caseId = await register('volunteer', aged);
    let release;
    const hold = new Promise((settle) => { release = settle; });
    let reached;
    const made = new Promise((settle) => { reached = settle; });
    const making = makeHealthId(caseId, async () => { reached(); await hold; });
    await Promise.race([made, making]);
    const late = correct('volunteer', caseId, 34, 43);
    await lockWaits().finally(release);
    await making;
    assert.equal((await late).healthIdStatus, 'unclaimed');
    await ageUnchanged(caseId, () => refused(correct('organiser', caseId, 43, 13), { status: 422, code: 'OUTREACH_GUARDIAN_REQUIRED' }));
    assert.deepEqual(await correct('organiser', caseId, 43, 13, { guardianName: 'Bisi Fictional' })
      .then(({ ageYears, healthIdStatus }) => [ageYears, healthIdStatus]), [13, 'unclaimed']);
  });
  await step('age: a Health ID that waited for a correction to under 18 is not made', async () => {
    const caseId = await register('volunteer', aged);
    const hold = held();
    const correcting = correct('volunteer', caseId, 34, 13, { guardianName: 'Bisi Fictional', on: services(null, hold.auditor) });
    await hold.written;
    const making = makeHealthId(caseId).then(() => 'made', (error) => error.message);
    await pause(300);
    hold.release();
    assert.equal((await correcting).ageYears, 13);
    assert.equal(await making, 'OUTREACH_HEALTH_ID_UNDER_18');
  });
  await step('age: a removed registration takes no correction, and the guardian\'s name is gone from the ones it had', async () => {
    const caseId = await register('volunteer', aged);
    await correct('volunteer', caseId, 34, 4, { guardianName: 'Bisi Fictional' });
    const client = await db.connect();
    try {
      await client.query('begin');
      await client.query(`set local role ${migrator}`);
      await client.query('select set_config(\'app.correlation_id\', \'age-rehearsal-redaction\', true)');
      await client.query('select outreach.begin_privileged_run(\'retention\')');
      const { rows } = await client.query('select outreach.redact_registration_case($1, \'retention\', \'The time to keep it has passed\', null) as done', [caseId]);
      await client.query('select outreach.end_privileged_run()');
      await client.query('commit');
      assert.equal(rows[0].done, true);
    } catch (error) {
      await client.query('rollback');
      throw error;
    } finally { client.release(); }
    assert.deepEqual((await kept(caseId)).corrections.map(({ before, after, guardian }) => [before, after, guardian]), [[34, 4, '[redacted]']]);
    await ageUnchanged(caseId, () => refused(correct('volunteer', caseId, 4, 5), { status: 409, code: 'OUTREACH_REGISTRATION_REDACTED' }));
  });

  // ----------------------------------------------- 10. a Health ID under 18 --
  say('-- 10. A Health ID for a person under 18');
  const identityRoot = join(repository, 'services/identity-api');
  const requireIdentity = createRequire(join(identityRoot, 'package.json'));
  Object.assign(process.env, { DATABASE_URL: urlFor(adminUser, adminPassword, database, 'hid_identity_api_runtime'),
    AUTH_SIGNING_SECRET: randomBytes(32).toString('hex'), AUTH_LOGIN_PEPPER: randomBytes(32).toString('hex'), STORAGE_MODE: 'disabled',
    OTP_HMAC_KEY_B64: randomBytes(32).toString('base64'), OTP_HMAC_KEY_VERSION: 'otp-rehearsal',
    CONTACT_LOOKUP_HMAC_KEY_B64: randomBytes(32).toString('base64'), NIN_ENCRYPTION_KEY_B64: randomBytes(32).toString('base64'),
    NIN_KEY_VERSION: 'nin-rehearsal' });
  const loadIdentity = (path) => requireIdentity(join(identityRoot, 'src', path));
  const { DatabaseService: IdentityDatabase } = loadIdentity('database/database.service.ts');
  const { OutreachHealthIdService } = loadIdentity('identity/outreach-health-id.service.ts');
  const { HidCodeGenerator } = loadIdentity('identity/hid-code-generator.service.ts');
  const { createContactLookupHmac } = loadIdentity('identity/contact-lookup.ts');
  const identityPool = new IdentityDatabase();
  databases.push(identityPool);
  let sentCode;
  const healthIdsOn = (on) => new OutreachHealthIdService(on,
    { deliverOutreachHealthIdCode: async ({ code }) => { sentCode = code; return { outcome: 'accepted' }; } }, new HidCodeGenerator());
  const healthIds = healthIdsOn(identityPool);
  /** create-unverified through both services; the call between them is direct here, not over the network. */
  const makeOn = (on) => (who, caseId) => new OutreachService(pool, audit, { createUnclaimedHealthId: (id, context) =>
    on.createUnclaimed({ caseId: id }, context) }).createUnverifiedHealthId(caseId, as(who));
  const make = makeOn(healthIds);
  /** The same, stopped with the Health ID written and before it is committed. */
  const makeHeld = () => {
    const hold = held();
    const on = { withSystemTransaction: (...args) => identityPool.withSystemTransaction(...args),
      withTransaction: (context, operation) => identityPool.withTransaction(context, async (client) => {
        let creates = false;
        const answer = await operation({ query: (sql, values) => { creates ||= sql.includes('outreach_health_id_create_'); return client.query(sql, values); } });
        if (creates) await hold.reach();
        return answer;
      }) };
    return { ...hold, make: makeOn(healthIdsOn(on)) };
  };
  /** What a doctor at the hospital reads through Identity, in a read-only session (no registration of the group is in it). */
  const recordedAge = async (healthId) => {
    const { rows: [{ id }] } = await db.query('select id from identity.patients where hid_code = $1', [healthId]);
    return identityPool.withTransaction(as('clinician'), async (client) => (await client.query(
      'select age_years as age, registered_on::text as day from identity.outreach_recorded_age($1)', [id])).rows[0] ?? null, { readOnly: true });
  };
  const lagosDay = async (caseId) => (await db.query(`select (created_at at time zone 'Africa/Lagos')::date::text as day
    from outreach.registration_cases where id = $1`, [caseId])).rows[0].day;
  const patientOf = async (healthId) => (await db.query('select * from identity.patients where hid_code = $1', [healthId])).rows[0];
  const claimsOf = async (caseId) => Number((await db.query(`select count(*) as rows from identity.outreach_health_id_claims
    where registration_case_id = $1`, [caseId])).rows[0].rows);
  const parentPhone = '+2348000000001';
  const parentLookup = createContactLookupHmac('phone', parentPhone);
  const parent = await db.connect();
  try {
    await parent.query('begin');
    await parent.query('set local session_replication_role = replica');
    await parent.query(`insert into identity.patients (id, hid_code, first_name, last_name, full_name, gender, phone_e164_ciphertext,
      phone_lookup_hmac, contact_key_version, source_system, status) values (gen_random_uuid(), 'HID-PARENT23', 'Bisi', 'Fictional',
      'Bisi Fictional', 'female', $1, $2, 'nin-rehearsal', 'hid-public-signup', 'active')`, [randomBytes(48), parentLookup]);
    await parent.query('commit');
  } finally { parent.release(); }
  const children = await campaignOf('organiser', ['volunteer']);
  const child = (person = {}) => register('volunteer', children, { fullName: 'Ada Fictional', ageYears: 6, phone: parentPhone, ...person }, 'Bisi Fictional');
  await step('under 18: a child whose registration has the parent\'s phone, which is on the parent\'s own Health ID: made, with no claim code; the phone is stored nowhere new', async () => {
    const grown = await register('volunteer', children, { fullName: 'Femi Fictional', phone: parentPhone });
    await refused(make('volunteer', grown), { status: 409, code: 'OUTREACH_HEALTH_ID_PHONE_TAKEN' });
    const caseId = await child();
    const answer = await make('volunteer', caseId);
    assert.deepEqual([answer.claimCode, answer.claimExpiresAt, answer.registration.healthId, answer.registration.healthIdStatus,
      answer.registration.healthIdCreatedByOutreach, answer.registration.rowVersion], [null, null, answer.healthId, 'made', true, 1]);
    const patient = await patientOf(answer.healthId);
    assert.deepEqual([patient.full_name, patient.gender, patient.dob, patient.account_id, patient.phone_lookup_hmac, patient.phone_e164_ciphertext,
      patient.email_lookup_hmac], ['Ada Fictional', 'female', null, null, null, null, null]);
    assert.equal(await claimsOf(caseId), 0);
    assert.equal(Number((await db.query('select count(*) as rows from identity.patients where phone_lookup_hmac = $1', [parentLookup])).rows[0].rows), 1);
    const error = await refused(make('volunteer', caseId), { status: 409, code: 'OUTREACH_HEALTH_ID_ALREADY_CREATED' });
    assert.deepEqual(error.extensions, { healthId: answer.healthId });
    assert.equal((await live.outreach.get(caseId, as('volunteer'))).healthIdStatus, 'made');
  });
  await step('under 18: a brother and a sister on one phone each have their own; the same name and sex again is made and marked, not refused', async () => {
    const [brother, sister] = [await child({ fullName: 'Bayo Fictional', sex: 'male', ageYears: 0 }), await child({ fullName: 'Sade Fictional', ageYears: 17 })];
    const [one, two] = [await make('volunteer', brother), await make('organiser', sister)];
    assert.notEqual(one.healthId, two.healthId);
    const again = await child({ fullName: 'sade  FICTIONAL', phone: '+2348000000002' });
    await make('volunteer', again);
    const marks = (await db.query(`select registration_case_id as id, possible_duplicate as mark from identity.outreach_registration_health_ids
      where registration_case_id = any($1)`, [[brother, sister, again]])).rows;
    assert.deepEqual(marks.filter(({ mark }) => mark).map(({ id }) => id), [again]);
    assert.equal(marks.length, 3);
  });
  await step('under 18: a parent and two children on one phone: no child is taken for somebody already registered; the same child again is', async () => {
    const hint = async (fullName, ageYears, phone) => (await live.outreach.create({ localCommandId: randomUUID(),
      temporaryPatientId: `tmp_${randomUUID()}`, fullName, sex: 'female', ageYears, phone, campaignId: children.id,
      consent: { textVersion: 'outreach-notice-2026-11-01', language: 'en', ...(ageYears < 18
        ? { method: 'guardian', guardianName: 'Halima Fictional' } : { method: 'self_ticked' }) } }, newKey(), as('volunteer'))).possibleDuplicate;
    const phone = '+2348000000003';
    assert.deepEqual([await hint('Halima Fictional', 34, phone), await hint('Zara Fictional', 6, phone), await hint('Amina Fictional', 17, phone)],
      [false, false, false]);
    assert.equal(await hint('zara fictional', 6, undefined), true);
    // 18 or over is as before.
    assert.equal(await hint('Talatu Fictional', 18, phone), true);
    // The child first and the parent after: the parent isn't taken for the child.
    const other = '+2348000000004';
    assert.deepEqual([await hint('Sani Fictional', 9, other), await hint('Bala Fictional', 41, other)], [false, false]);
  });
  await step('under 18: two taps at the same moment make one Health ID, and the second answers it', async () => {
    const caseId = await child();
    const hold = makeHeld();
    const first = hold.make('volunteer', caseId);
    await hold.written;
    const second = refused(make('volunteer', caseId), { status: 409, code: 'OUTREACH_HEALTH_ID_ALREADY_CREATED' });
    await lockWaits('hid-identity-api').finally(hold.release);
    assert.deepEqual((await second).extensions, { healthId: (await first).healthId });
  });
  await step('under 18: without a parent\'s or guardian\'s name nothing is made (422); a name kept with a correction is enough', async () => {
    await refused(register('volunteer', children, { ageYears: 6 }), { status: 422 });
    const older = await child();
    const strip = await db.connect();
    try {
      await strip.query('begin');
      await strip.query('set local session_replication_role = replica');
      await strip.query('update outreach.registration_consents set guardian_name = null, method = \'self_ticked\' where registration_case_id = $1', [older]);
      await strip.query('commit');
    } finally { strip.release(); }
    await refused(make('volunteer', older), { status: 422, code: 'OUTREACH_GUARDIAN_REQUIRED' });
    assert.equal((await live.outreach.get(older, as('volunteer'))).healthId, null);
    const typed = await register('volunteer', children);
    await correct('volunteer', typed, 34, 4, { guardianName: 'Bisi Fictional' });
    await correct('volunteer', typed, 4, 5);
    assert.equal((await make('volunteer', typed)).registration.healthIdStatus, 'made');
  });
  await step('under 18: the way by email is refused at its start, and at the code when the age was corrected in between', async () => {
    const caseId = await child();
    const start = (id) => healthIds.start({ caseId: id, channel: 'email', email: `${id}@example.test` }, as('volunteer'));
    await refused(start(caseId), { status: 422, code: 'OUTREACH_HEALTH_ID_UNDER_18' });
    const typed = await register('volunteer', children);
    await start(typed);
    await correct('volunteer', typed, 34, 12, { guardianName: 'Bisi Fictional' });
    await refused(healthIds.confirm({ caseId: typed, code: sentCode }, as('volunteer')), { status: 422, code: 'OUTREACH_HEALTH_ID_UNDER_18' });
    assert.equal((await make('volunteer', typed)).claimCode, null);
  });
  await step('under 18: ages corrected in every direction with a Health ID; it stays the same one, and a doctor at a hospital reads the corrected age', async () => {
    const caseId = await child();
    const { healthId } = await make('volunteer', caseId);
    const day = await lagosDay(caseId);
    assert.deepEqual(await recordedAge(healthId), { age: 6, day });
    let from = 6;
    for (const [to, guardianName] of [[16], [61], [19], [9, 'Bisi Fictional'], [8]]) {
      if (from >= 18 && to < 18) {
        await ageUnchanged(caseId, () => refused(correct('volunteer', caseId, from, to), { status: 422, code: 'OUTREACH_GUARDIAN_REQUIRED' }));
      }
      const answer = await correct('volunteer', caseId, from, to, { guardianName });
      assert.deepEqual([answer.ageYears, answer.healthId, answer.healthIdStatus], [to, healthId, 'made']);
      assert.deepEqual(await recordedAge(healthId), { age: to, day });
      from = to;
    }
    assert.equal(await claimsOf(caseId), 0);
  });
  await step('under 18: an adult\'s Health ID with a claim code: the code stays when the age is corrected to under 18; one made by email is not corrected there', async () => {
    const grown = await register('volunteer', children);
    const made = await make('volunteer', grown);
    assert.match(made.claimCode, /^[A-Z2-9]{8}$/);
    assert.equal(await recordedAge(made.healthId), null);
    const answer = await correct('volunteer', grown, 34, 13, { guardianName: 'Bisi Fictional' });
    assert.deepEqual([answer.healthId, answer.healthIdStatus, await claimsOf(grown)], [made.healthId, 'unclaimed', 1]);
    assert.deepEqual(await recordedAge(made.healthId), { age: 13, day: await lagosDay(grown) });
    const emailed = await register('volunteer', children);
    await healthIds.start({ caseId: emailed, channel: 'email', email: `${emailed}@example.test` }, as('volunteer'));
    const { healthId } = await healthIds.confirm({ caseId: emailed, code: sentCode }, as('volunteer'));
    const exists = { status: 409, code: 'OUTREACH_AGE_HEALTH_ID_EXISTS' };
    await ageUnchanged(emailed, () => refused(correct('organiser', emailed, 34, 13, { guardianName: 'Bisi Fictional' }), exists));
    assert.deepEqual(await correct('volunteer', emailed, 34, 43).then((row) => [row.healthId, row.healthIdStatus]), [healthId, 'verified']);
  });
  await step('under 18: made first and a correction waiting for it, in every direction: the recorded age is the corrected one', async () => {
    for (const [ageYears, to] of [[6, 16], [6, 61], [34, 13]]) {
      const caseId = ageYears < 18 ? await child({ ageYears }) : await register('volunteer', children);
      const hold = makeHeld();
      const making = hold.make('volunteer', caseId);
      await Promise.race([hold.written, making]);
      const correcting = correct('volunteer', caseId, ageYears, to, { guardianName: ageYears < 18 ? undefined : 'Bisi Fictional' });
      await lockWaits().finally(hold.release);
      const { healthId } = await making;
      assert.deepEqual([(await correcting).ageYears, (await recordedAge(healthId)).age], [to, to]);
    }
  });
  await step('under 18: a correction first and the Health ID waiting for it: it is made for the corrected age, with a claim code or without', async () => {
    for (const [ageYears, to] of [[6, 16], [6, 61], [34, 13]]) {
      const caseId = ageYears < 18 ? await child({ ageYears, phone: undefined }) : await register('volunteer', children);
      const hold = held();
      const correcting = correct('volunteer', caseId, ageYears, to, { guardianName: ageYears < 18 ? undefined : 'Bisi Fictional', on: services(null, hold.auditor) });
      await hold.written;
      const making = make('volunteer', caseId);
      await lockWaits('hid-identity-api').finally(hold.release);
      const [{ ageYears: saved }, { healthId, claimCode, registration }] = [await correcting, await making];
      assert.deepEqual([saved, registration.ageYears, registration.healthIdStatus, claimCode === null],
        [to, to, to < 18 ? 'made' : 'unclaimed', to < 18]);
      assert.deepEqual(await recordedAge(healthId), to < 18 ? { age: to, day: await lagosDay(caseId) } : null);
    }
  });
  /** The details of a registration are removed; between the two calls the work waits, uncommitted. */
  const remove = async (caseId, beforeCommit = async () => undefined) => {
    const client = await db.connect();
    try {
      await client.query('begin');
      await client.query(`set local role ${migrator}`);
      await client.query('set local application_name = \'removal\'');
      await client.query('select set_config(\'app.correlation_id\', \'under-18-rehearsal-removal\', true)');
      await client.query('select outreach.begin_privileged_run(\'retention\')');
      const { rows } = await client.query('select outreach.redact_registration_case($1, \'retention\', \'The guardian asked for it\', null) as done', [caseId]);
      await client.query('select outreach.end_privileged_run()');
      await beforeCommit();
      await client.query('commit');
      return rows[0].done;
    } catch (error) {
      await client.query('rollback');
      throw error;
    } finally { client.release(); }
  };
  await step('under 18: details removed while the Health ID is being made: the removal waits, and takes the recorded age; the Health ID stays', async () => {
    const caseId = await child();
    const hold = makeHeld();
    const making = hold.make('volunteer', caseId);
    await hold.written;
    const removing = remove(caseId);
    await lockWaits('removal').finally(hold.release);
    const { healthId } = await making;
    assert.equal(await removing, true);
    assert.equal(await recordedAge(healthId), null);
    assert.equal((await patientOf(healthId)).status, 'active');
    assert.equal((await kept(caseId)).row.full_name, '[redacted]');
  });
  await step('under 18: a Health ID asked for while the details are being removed waits, and is not made', async () => {
    const caseId = await child();
    let release;
    let reached;
    const waiting = new Promise((settle) => { release = settle; });
    const written = new Promise((settle) => { reached = settle; });
    const removing = remove(caseId, async () => { reached(); await waiting; });
    await written;
    const making = refused(make('volunteer', caseId), { status: 409, code: 'OUTREACH_REGISTRATION_REDACTED' });
    await lockWaits('hid-identity-api').finally(release);
    assert.equal(await removing, true);
    await making;
    assert.equal(Number((await db.query('select count(*) as rows from identity.outreach_registration_health_ids where registration_case_id = $1', [caseId])).rows[0].rows), 0);
  });
  await step('under 18: the yearly clean-up leaves a child with a Health ID as they are, and removes the details of one without', async () => {
    const year = await campaignOf('organiser', ['volunteer']);
    const [has, none] = [await register('volunteer', year, { ageYears: 6 }, 'Bisi Fictional'), await register('volunteer', year, { ageYears: 6 }, 'Bisi Fictional')];
    const { healthId } = await make('volunteer', has);
    await close(year);
    const past = await db.connect();
    try {
      await past.query('begin');
      await past.query('set local session_replication_role = replica');
      await past.query(`update outreach.campaigns set starts_at = now() - interval '500 days', closed_at = now() - interval '400 days',
        updated_at = now() - interval '400 days' where id = $1`, [year.id]);
      await past.query('commit');
    } finally { past.release(); }
    const swept = await identityPool.withSystemTransaction('under-18-rehearsal-sweep', async (client) =>
      Number((await client.query('select identity.sweep_expired_outreach_registrations(100) as removed')).rows[0].removed));
    assert.equal(swept, 1);
    assert.deepEqual([(await kept(has)).row.full_name, (await kept(none)).row.full_name], ['Ngozi Fictional', '[redacted]']);
    assert.equal((await recordedAge(healthId)).age, 6);
  });

  // -------------------------------------------------------- 11. no lock row --
  say('-- 11. A campaign row the session cannot lock');
  await step('no lock row: a save over something saved is refused (403) and nothing is written, never read as still running', async () => {
    const campaign = await campaignOf('organiser', ['volunteer']);
    const caseId = await register('volunteer', campaign);
    const first = await register('volunteer', campaign);
    await saveChecks('volunteer', caseId, page({ pulseBpm: 72 }));
    await saveTests('volunteer', caseId, [reactive]);
    await db.query('drop policy outreach_campaigns_member_lock on outreach.campaigns');
    const denied = { status: 403, code: 'OUTREACH_CAMPAIGN_ACCESS_DENIED' };
    await unchanged(caseId, () => refused(saveChecks('volunteer', caseId, page({ pulseBpm: 73 }), 1), denied));
    await unchanged(caseId, () => refused(saveTests('volunteer', caseId, [reactive], 1), denied));
    // With nothing saved yet the end decides nothing, so a first save needs no lock.
    assert.equal((await saveChecks('volunteer', first, page({ pulseBpm: 72 }))).status, 201);
    assert.equal((await saveTests('volunteer', first, [reactive])).status, 201);
  });
} catch (error) {
  failed += 1;
  say(`FAIL  the rehearsal stopped: ${error?.message ?? error}`);
} finally {
  for (const service of databases) await service.onApplicationShutdown?.().catch(() => undefined);
  await db?.end().catch(() => undefined);
  if (created && !keep) {
    for (let attempt = 0; attempt < 50; attempt += 1) {
      const open = await adminPool.query('select count(*)::int as count from pg_stat_activity where datname = $1', [database]);
      if (open.rows[0].count === 0) break;
      await pause(100);
    }
    await adminPool.query(`drop database if exists ${database} with (force)`).catch(() => undefined);
    await adminPool.query(`drop role if exists ${migrator}`).catch(() => undefined);
  } else if (created) {
    say(`(kept: database ${database}, migration login ${migrator})`);
  }
  await adminPool.end().catch(() => undefined);
}
say(`\n${passed} passed, ${failed} failed`);
process.exit(failed === 0 ? 0 : 1);
