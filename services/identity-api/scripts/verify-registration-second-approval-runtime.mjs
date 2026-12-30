#!/usr/bin/env node
// 0177: a NIN registration is decided on the patients who match it now, or closed. Identity's own NinRegistrationController, its
// services, the real security guard, validation pipe, problem filter and audit interceptor, over HTTP, with every
// statement run as hid_identity_api_runtime in the context Identity's transactions set. The token check and the NIN
// service are replaced: each request names a fictional member whose facility permissions are read from
// auth.role_permissions, and every NIN check answers "match". Executes only against the owned disposable synthetic
// rehearsal. No delivery, NIN provider or cloud calls; fictional people, places and identifiers only.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { randomInt, randomUUID } from 'node:crypto';
import { resolve, join } from 'node:path';
const service = resolve(import.meta.dirname, '..');
const require = createRequire(join(service, 'package.json'));
const socket = process.env.PGHOST;
assert(process.env.NODE_ENV === 'test' && socket?.startsWith('/tmp/hid-tuf-migration.')
  && process.env.PGDATABASE === 'hid_rehearsal', 'Only the owned synthetic rehearsal is supported');
// Synthetic keys for this disposable run only (the lookup HMACs and the NIN and desk contact encryption).
Object.assign(process.env, { AUTH_COOKIE_SECURE: 'true', AUTH_COOKIE_DOMAIN: '.example.invalid',
  HID_DEPLOYMENT_ENV: 'staging', NIN_PROVIDER_MODE: 'deferred', TURNSTILE_MODE: 'disabled',
  IDENTITY_SERVICE_IDENTITY_MODE: 'local-secret', IDENTITY_EHR_INTERNAL_SERVICE_TOKEN: 'public-synthetic-ehr-workload-token',
  CONTACT_LOOKUP_HMAC_KEY_B64: Buffer.alloc(32, 0x51).toString('base64'),
  NIN_LOOKUP_HMAC_KEY_B64: Buffer.alloc(32, 0x53).toString('base64'),
  NIN_ENCRYPTION_KEY_B64: Buffer.alloc(32, 0x52).toString('base64'), NIN_KEY_VERSION: 'synthetic-runtime-v1' });
for (const key of ['METAMAP_CLIENT_ID', 'METAMAP_CLIENT_SECRET', 'QOREID_CLIENT_ID', 'QOREID_CLIENT_SECRET',
  'QOREID_API_KEY']) delete process.env[key];
require('ts-node').register({ project: join(service, 'tsconfig.json'), transpileOnly: true });
require('reflect-metadata');
const load = path => require(join(service, 'src', path));
const { Pool } = require('pg');
const { Test } = require('@nestjs/testing');
const { APP_GUARD, APP_INTERCEPTOR, Reflector } = require('@nestjs/core');
const { ValidationPipe } = require('@nestjs/common');
const request = require('supertest');
const { DatabaseService } = load('database/database.service.ts');
const { TokenService } = load('auth/token.service.ts');
const { AuditService } = load('audit/audit.service.ts');
const { AuditInterceptor } = load('audit/audit.interceptor.ts');
const { SecurityGuard } = load('auth/security.guard.ts');
const { DomainProblem, ProblemDetailsFilter } = load('common/problem.ts');
const { NinRegistrationController } = load('identity/nin-registration.controller.ts');
const { NinRegistrationService } = load('identity/nin-registration.service.ts');
const { RegistrationWithoutNinService } = load('identity/registration-without-nin.service.ts');
const { NinProviderBreaker } = load('identity/nin-provider-breaker.ts');
const { NinIdentifierProtector } = load('identity/nin-identifier-protector.ts');
const { HidCodeGenerator } = load('identity/hid-code-generator.service.ts');
const { NIN_VERIFICATION_PROVIDER } = load('identity/nin.types.ts');

const pool = new Pool({ host: socket, user: process.env.PGUSER, database: process.env.PGDATABASE, max: 6 });
async function asRuntime(context, operation) {
  const client = await pool.connect();
  try {
    await client.query('begin');
    await client.query('set local role hid_identity_api_runtime');
    if (context) {
      await client.query(`select set_config('app.actor_subject', $1, true), set_config('app.facility_id', $2, true),
        set_config('app.correlation_id', $3, true), set_config('app.membership_id', $4, true),
        set_config('app.purpose_of_use', $5, true)`,
        [context.actor.subject, context.facilityId ?? '', context.correlationId, context.membershipId ?? '', context.purposeOfUse]);
    }
    const result = await operation(client);
    await client.query('commit');
    return result;
  } catch (error) { await client.query('rollback'); throw error; } finally { client.release(); }
}
const database = {
  query: (sql, values) => asRuntime(null, client => client.query(sql, values)),
  withTransaction: (context, operation, options = {}) => asRuntime(context, async client => {
    if (options.readOnly) await client.query('set transaction read only');
    return operation(client);
  }),
};

// Fixtures, as the database's owner: one facility with two at the desk and two approvers.
const run = randomUUID().slice(0, 8);
const letters = Array.from({ length: 8 }, () => 'abcdefghijklmnopqrstuvwxyz'[randomInt(26)]).join('');
const ids = { organization: randomUUID(), facility: randomUUID() };
const members = { desk: { role: 'receptionist' }, neighbour: { role: 'receptionist' }, approver: { role: 'admin' }, colleague: { role: 'admin' } };
const hid = (prefix) => `HID-${prefix}${Array.from({ length: 6 }, () => 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'[randomInt(32)]).join('')}`;
await pool.query(`insert into identity.organizations (id, name, slug) values ($1, 'Runtime Approval Group', $2)`,
  [ids.organization, `runtime-approval-${run}`]);
await pool.query(`insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
  values ($1, $2, 'Runtime Approval Clinic', $3, 'Africa/Lagos', true, 'verified')`,
  [ids.facility, ids.organization, `RT-APPR-${run}`]);
const actors = {};
for (const [name, member] of Object.entries(members)) {
  Object.assign(member, { account: randomUUID(), staff: randomUUID(), membership: randomUUID() });
  const subject = `synthetic:runtime-approval-${name}-${run}`, email = `runtime-approval-${name}-${run}@example.invalid`;
  await pool.query(`insert into auth.accounts (id, subject, email, display_name, status) values ($1, $2, $3, $4, 'active')`,
    [member.account, subject, email, `Runtime ${name}`]);
  await pool.query(`insert into identity.staff (id, account_id, full_name, email, verification_status, default_role)
    values ($1, $2, $3, $4, 'verified', $5)`, [member.staff, member.account, `Runtime ${name}`, email, member.role]);
  await pool.query(`insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
    membership_role, app_role, is_primary, active) values ($1, $2, $3, $4, $5, $6, $6, true, true)`,
    [member.membership, member.staff, member.account, ids.organization, ids.facility, member.role]);
  await pool.query(`insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
    values ($1, $2, $3, 'facility', $4, $5, 'Synthetic runtime second approval role')`,
    [randomUUID(), member.account, member.role, member.membership, ids.facility]);
  const permissions = (await pool.query('select permission_code from auth.role_permissions where role_code = $1 order by 1',
    [member.role])).rows.map(row => row.permission_code);
  const facility = { id: ids.facility, membershipId: member.membership, organizationId: ids.organization, name: 'Runtime clinic',
    roles: [member.role], permissions, isPrimary: true };
  actors[name] = { kind: 'staff', id: `staff:${name}`, subject, accountId: member.account, roles: [member.role], permissions,
    platformRoles: [], platformPermissions: [], facilityIds: [ids.facility], facilities: [facility], facility,
    authenticationMethod: 'local' };
}

const tokens = { verify: async (token) => {
  const actor = actors[token];
  if (!actor) throw new DomainProblem(401, 'AUTHENTICATION_REQUIRED', 'Authentication is required');
  return { actor, claims: {} };
}, verifyCsrf: () => true };
const matchingNinProvider = { name: 'synthetic-match', verify: async ({ claimedDemographics }) => ({ verified: true,
  provider: 'synthetic-match', reference: `synthetic-${randomUUID()}`, verifiedAt: new Date().toISOString(),
  demographics: claimedDemographics, outcome: 'match' }) };

let app;
try {
  const module = await Test.createTestingModule({
    controllers: [NinRegistrationController],
    providers: [NinRegistrationService, RegistrationWithoutNinService, NinProviderBreaker, NinIdentifierProtector,
      HidCodeGenerator, AuditService,
      { provide: DatabaseService, useValue: database },
      { provide: TokenService, useValue: tokens },
      { provide: NIN_VERIFICATION_PROVIDER, useValue: matchingNinProvider },
      { provide: APP_GUARD, useFactory: (reflector, audit) => new SecurityGuard(reflector, tokens, audit, database),
        inject: [Reflector, AuditService] },
      { provide: APP_INTERCEPTOR, useFactory: (reflector, audit) => new AuditInterceptor(reflector, audit),
        inject: [Reflector, AuditService] }],
  }).compile();
  app = module.createNestApplication({ logger: false });
  app.use((req, _res, next) => { req.correlationId = `runtime-approval-${randomUUID()}`; next(); });
  app.setGlobalPrefix('api/v1');
  app.useGlobalPipes(new ValidationPipe({ whitelist: true, forbidNonWhitelisted: true, forbidUnknownValues: true,
    transform: true, transformOptions: { enableImplicitConversion: false }, stopAtFirstError: false,
    exceptionFactory: (errors) => new DomainProblem(400, 'VALIDATION_FAILED', 'One or more request fields are invalid.',
      errors.map((error) => ({ field: error.property, messages: Object.values(error.constraints ?? {}) }))) }));
  app.useGlobalFilters(new ProblemDetailsFilter());
  // Listening, so that two requests can be sent at once.
  await app.listen(0, '127.0.0.1');
  const http = request(app.getHttpServer());
  const as = (name, method, path) => http[method](`/api/v1/identity/registration-cases${path}`)
    .set('Authorization', `Bearer ${name}`).set('X-Facility-ID', ids.facility).set('X-Purpose-Of-Use', 'healthcare-operations');
  let keys = 0;
  const send = async (name, path, body, expected) => {
    const response = await as(name, 'post', path).set('Idempotency-Key', `runtime-approval-${run}-${String(keys += 1).padStart(4, '0')}`)
      .send({ ...body, purpose: 'healthcare-operations' });
    assert.equal(response.status, expected, `${name} ${path}: ${JSON.stringify(response.body)}`);
    return response.body;
  };
  const open = async (name, caseId) => (await as(name, 'get', `/${caseId}`).expect(200)).body;
  const resolveNin = (name, person, nin) => http.post('/api/v1/identity/nin/resolve')
    .set('Authorization', `Bearer ${name}`).set('X-Facility-ID', ids.facility).set('X-Purpose-Of-Use', 'healthcare-operations')
    .set('Idempotency-Key', `runtime-approval-${run}-${String(keys += 1).padStart(4, '0')}`)
    .send({ ...person, nin, gender: 'female', purpose: 'healthcare-operations' });
  const someNin = () => String(randomInt(10 ** 10, 10 ** 11 - 1));
  const withNin = async (name, person, nin = someNin()) => (await resolveNin(name, person, nin).expect(201)).body;
  let phones = 0;
  const withoutNin = (person) => send('desk', '/without-nin', { ...person, noNinReason: 'not_carried',
    phone: `0803${String(randomInt(10 ** 5)).padStart(5, '0')}${String(phones += 1).padStart(2, '0')}`, addressLine: '1 Synthetic Close, Yaba',
    city: 'Lagos', stateCode: 'LA', lga: 'Lagos Mainland', hasExistingHealthId: false }, 201);
  const decide = (name, registration, expected, version = registration.version) => send(name, `/${registration.caseId}/approve-new`,
    { expectedVersion: version, reason: 'Seen with their card at the desk' }, expected);
  const link = (name, registration, patientId, expected) => send(name, `/${registration.caseId}/link-existing`,
    { patientId, expectedVersion: registration.version, reason: 'The same person as the one listed' }, expected);
  const close = (name, registration, expected) => send(name, `/${registration.caseId}/close`,
    { expectedVersion: registration.version, reason: 'The patient left before a decision' }, expected);
  const active = async (person) => Number((await pool.query(`select count(*) from identity.patients
    where status = 'active' and first_name = $1 and last_name = $2 and dob = $3::date`,
    [person.firstName, person.lastName, person.dateOfBirth])).rows[0].count);
  const listed = (registration) => registration.candidates.map(patient => patient.patientId).sort();

  // 1. One patient is listed when it is started, and one more matches by the time it is decided.
  const person = { firstName: 'Ngozi', lastName: `Approval${letters}`, dateOfBirth: '1986-07-08' };
  const relative = randomUUID();
  await pool.query(`insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, status, source_system)
    values ($1, $2, 'Ngozika', $3, 'Ngozika ' || $3, $4::date, 'active', 'hid')`, [relative, hid('RT'), person.lastName, person.dateOfBirth]);
  //    The one listed.
  const started = await withNin('desk', person);
  assert.equal(started.status, 'review_required');
  const before = await open('approver', started.caseId);
  assert.deepEqual([listed(before), before.version], [[relative], 1]);
  //    Who started it sees that too; another member at the desk sees that it waits, and who started it.
  const own = await open('desk', started.caseId), others = await open('neighbour', started.caseId);
  assert.deepEqual([own.candidatesShown, listed(own), own.createdByMe], [true, [relative], true]);
  assert.deepEqual([others.status, others.candidatesShown, others.candidates, others.createdByMe, others.createdByName, others.createdByMembershipId],
    ['review_required', false, [], false, 'Runtime desk', members.desk.membership]);
  for (const field of ['candidateCount', 'fullName', 'dateOfBirth', 'gender']) assert(!(field in others), field);
  //    Another registration, approved: one more patient who matches.
  const other = await withoutNin(person);
  assert.equal(other.outcome, 'sent_for_review');
  const registered = (await decide('approver', other, 201)).patient.patientId;
  //    Refused until the case is opened again, with nothing written, and still so on another try.
  for (const name of ['approver', 'approver', 'colleague']) {
    assert.equal((await decide(name, before, 409)).code, 'REGISTRATION_NEW_MATCH_FOUND');
  }
  assert.equal(await active(person), 1);
  //    Opening it shows both; two approvers at once list the new match once.
  const [seen, seenToo] = await Promise.all([open('approver', started.caseId), open('colleague', started.caseId)]);
  for (const view of [seen, seenToo]) {
    assert.deepEqual([view.status, view.version, view.candidateCount, listed(view)],
      ['review_required', 2, 2, [relative, registered].sort()]);
  }
  //    What was read before no longer decides it; the patient found since can be linked.
  assert.equal((await decide('approver', before, 412)).code, 'VERSION_CONFLICT');
  assert.deepEqual((await link('approver', seen, registered, 201)).patient.patientId, registered);
  assert.equal(await active(person), 1);

  // 2. Nobody is listed when it is started, by an approver this time.
  const second = { firstName: 'Bukola', lastName: `Desk${letters}`, dateOfBirth: '1979-11-12' };
  const alone = await withNin('approver', second);
  assert.equal(alone.status, 'pending_new_identity_approval');
  const since = await withoutNin(second);
  assert.equal(since.outcome, 'registered');
  //    The desk's own reading of it neither searches nor changes it.
  assert.deepEqual([(await open('desk', alone.caseId)).status, (await open('desk', alone.caseId)).version],
    ['pending_new_identity_approval', 1]);
  for (const name of ['approver', 'colleague']) {
    assert.equal((await decide(name, alone, 409)).code, 'REGISTRATION_NEW_MATCH_FOUND');
  }
  const underReview = await open('colleague', alone.caseId);
  assert.deepEqual([underReview.status, underReview.version, listed(underReview)], ['review_required', 2, [since.patient.patientId]]);
  //    Seen and another person after all: a new patient, by someone other than the approver who started it.
  assert.equal((await decide('approver', underReview, 403)).code, 'REGISTRATION_REVIEW_SECOND_PERSON_REQUIRED');
  assert.equal((await decide('colleague', underReview, 201)).status, 'approved_new_identity');
  assert.equal(await active(second), 2);

  // 3. Nobody new: opening it changes nothing, and it is decided as before.
  const third = { firstName: 'Halima', lastName: `Alone${letters}`, dateOfBirth: '1993-02-01' };
  const nobody = await withNin('desk', third);
  const unchanged = await open('approver', nobody.caseId);
  assert.deepEqual([unchanged.status, unchanged.version, unchanged.candidates], ['pending_new_identity_approval', 1, []]);
  assert.equal((await decide('approver', unchanged, 201)).status, 'approved_new_identity');

  // 4. More match than are listed when it is started: opening it lists the others, and then one registered later.
  const common = { firstName: 'Musa', lastName: `Common${letters}`, dateOfBirth: '1991-01-01' };
  await pool.query(`insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, status, source_system, created_at)
    select gen_random_uuid(), 'HID-' || translate(upper(substr(md5($1 || n), 1, 12)), '01', 'GH'), 'Musa', $1, 'Musa ' || $1, $2::date,
      'active', 'hid', timestamptz '2024-01-01' + n * interval '1 day' from generate_series(1, 60) n`, [common.lastName, common.dateOfBirth]);
  const crowded = await withNin('desk', common);
  assert.deepEqual([crowded.status, crowded.candidateCount], ['review_required', 20]);
  const all = await open('approver', crowded.caseId);
  assert.deepEqual([all.version, all.candidates.length], [2, 60]);
  const newest = (await decide('approver', await withoutNin(common), 201)).patient.patientId;
  assert.equal((await decide('approver', all, 409)).code, 'REGISTRATION_NEW_MATCH_FOUND');
  const withNewest = await open('approver', crowded.caseId);
  assert.deepEqual([withNewest.version, withNewest.candidates.length, withNewest.candidates[0].patientId], [3, 61, newest]);
  assert.equal((await decide('approver', withNewest, 201)).version, 4);

  // 5. A listed patient gets one verified NIN: of two registrations linked to them at once, one is, and the other stays
  //    open. It is still so on another try, and it can be registered as a new patient.
  const twin = { firstName: 'Taiwo', lastName: `Linked${letters}`, dateOfBirth: '1988-05-06' };
  const onRecord = randomUUID(), merged = randomUUID();
  await pool.query(`insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, status, source_system)
    select id, code, 'Taiwo', $3, 'Taiwo ' || $3, $4::date, 'active', 'hid'
      from (values ($1::uuid, $5), ($2::uuid, $6)) patient(id, code)`,
    [onRecord, merged, twin.lastName, twin.dateOfBirth, hid('RT'), hid('RT')]);
  const twins = [];
  for (let n = 0; n < 2; n += 1) twins.push(await open('approver', (await withNin('desk', twin)).caseId));
  for (const view of twins) assert.deepEqual([view.status, listed(view)], ['review_required', [onRecord, merged].sort()]);
  const verifiedNins = async (patientId) => Number((await pool.query(`select count(*) from identity.patient_identifiers
    where patient_id = $1 and identifier_type = 'nin' and verified and revoked_at is null`, [patientId])).rows[0].count);
  const both = await Promise.all(twins.map((view, n) => as(['approver', 'colleague'][n], 'post', `/${view.caseId}/link-existing`)
    .set('Idempotency-Key', `runtime-approval-${run}-link-${n}`).send({ patientId: onRecord, expectedVersion: view.version,
      reason: 'The same person as the one listed', purpose: 'healthcare-operations' })));
  assert.deepEqual(both.map(({ status }) => status).sort(), [201, 409]);
  assert.equal(both.find(({ status }) => status === 409).body.code, 'PATIENT_ALREADY_HAS_NIN');
  assert.equal(await verifiedNins(onRecord), 1);
  const left = twins[both.findIndex(({ status }) => status === 409)];
  assert.equal((await link('approver', left, onRecord, 409)).code, 'PATIENT_ALREADY_HAS_NIN');
  //    Nor to a listed patient who is no longer active.
  await pool.query("update identity.patients set status = 'inactive' where id = $1", [merged]);
  assert.equal((await link('approver', left, merged, 409)).code, 'PATIENT_NOT_A_REVIEW_CANDIDATE');
  assert.equal(await verifiedNins(merged), 0);
  const stillOpen = await open('approver', left.caseId);
  assert.deepEqual([stillOpen.status, stillOpen.version], ['review_required', left.version]);
  //    They stay on the list, marked.
  assert.deepEqual(Object.fromEntries(stillOpen.candidates.map(patient => [patient.patientId, patient.active])),
    { [onRecord]: true, [merged]: false });
  assert.equal((await decide('approver', stillOpen, 201)).status, 'approved_new_identity');

  // 6. Two registrations of one person, nobody listed for either, approved at once: the second finds the patient
  //    the first made, and opening it lists them.
  const same = { firstName: 'Zainab', lastName: `Twice${letters}`, dateOfBirth: '1996-09-10' };
  const pair = [await withNin('desk', same), await withNin('desk', same)];
  for (const registration of pair) assert.equal(registration.status, 'pending_new_identity_approval');
  const decided = await Promise.all(pair.map((registration, n) => as(['approver', 'colleague'][n], 'post', `/${registration.caseId}/approve-new`)
    .set('Idempotency-Key', `runtime-approval-${run}-pair-${n}`).send({ expectedVersion: registration.version,
      reason: 'Seen with their card at the desk', purpose: 'healthcare-operations' })));
  assert.deepEqual(decided.map(({ status }) => status).sort(), [201, 409]);
  assert.equal(decided.find(({ status }) => status === 409).body.code, 'REGISTRATION_NEW_MATCH_FOUND');
  assert.equal(await active(same), 1);
  const waiting = await open('approver', pair[decided.findIndex(({ status }) => status === 409)].caseId);
  assert.deepEqual([waiting.status, waiting.version, listed(waiting)],
    ['review_required', 2, [decided.find(({ status }) => status === 201).body.patient.patientId]]);

  // 7. A patient whose name is corrected while an approval waits is found: the approval holds until the correction is
  //    in, and then reads that patient again.
  const known = { firstName: 'Ifeoma', lastName: `Named${letters}`, dateOfBirth: '1984-07-01' };
  const unknown = randomUUID();
  await pool.query(`insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, status, source_system)
    values ($1, $2, 'Unknown', 'Patient', 'Unknown Patient', $3::date, 'active', 'hid')`, [unknown, hid('RT'), known.dateOfBirth]);
  const waits = await withNin('desk', known);
  assert.equal(waits.status, 'pending_new_identity_approval');
  const correction = await pool.connect();
  await correction.query('begin');
  await correction.query("select pg_advisory_xact_lock(hashtextextended('no-nin-registration-dob:' || $1::date::text, 0))", [known.dateOfBirth]);
  const approval = decide('approver', waits, 409);
  for (let tries = 0; ; tries += 1) {
    const { rows } = await pool.query(`select count(*)::integer as n from pg_locks where locktype = 'advisory' and not granted
      and database = (select oid from pg_database where datname = current_database())`);
    if (rows[0].n > 0) break;
    assert(tries < 200, 'the approval did not wait for the date of birth');
    await new Promise(done => setTimeout(done, 25));
  }
  await correction.query(`update identity.patients set first_name = $2, last_name = $3, full_name = $2 || ' ' || $3,
    row_version = row_version + 1 where id = $1`, [unknown, known.firstName, known.lastName]);
  await correction.query('commit');
  correction.release();
  assert.equal((await approval).code, 'REGISTRATION_NEW_MATCH_FOUND');
  assert.deepEqual(listed(await open('approver', waits.caseId)), [unknown]);

  // 8. Closed with a reason, by an approver who started it too: nobody is registered, and the NIN can be registered again.
  const leaves = { firstName: 'Sade', lastName: `Closed${letters}`, dateOfBirth: '1990-04-05' }, nin = someNin();
  const undecided = await withNin('approver', leaves, nin);
  assert.equal((await resolveNin('desk', leaves, nin)).body.code, 'NIN_REGISTRATION_IN_PROGRESS');
  await close('desk', undecided, 403);
  await send('approver', `/${undecided.caseId}/close`, { expectedVersion: 1, reason: 'Short' }, 400);
  assert.equal((await close('approver', { ...undecided, version: 2 }, 412)).code, 'VERSION_CONFLICT');
  const closed = await close('approver', undecided, 201);
  assert.deepEqual([closed.status, closed.version, 'patient' in closed], ['cancelled', 2, false]);
  assert.equal((await close('colleague', closed, 409)).code, 'REGISTRATION_CASE_ALREADY_DECIDED');
  assert.equal((await decide('colleague', closed, 409)).status, 409);
  const elsewhere = randomUUID();
  await link('colleague', closed, elsewhere, 409);
  assert.equal(await active(leaves), 0);
  const again = await withNin('desk', leaves, nin);
  assert.notEqual(again.caseId, undecided.caseId);
  assert.equal((await decide('approver', again, 201)).status, 'approved_new_identity');
  //    One without a NIN is rejected instead, as before.
  const sent = await withoutNin(leaves);
  assert.equal(sent.outcome, 'sent_for_review');
  assert.equal((await close('approver', sent, 409)).code, 'REGISTRATION_CASE_HAS_NO_NIN');
  assert.equal((await link('approver', sent, elsewhere, 409)).code, 'PATIENT_NOT_A_REVIEW_CANDIDATE');

  // On record: each refusal with the case, who closed one, and who listed whom.
  const refusals = (await pool.query(`select details ->> 'code' as code, count(*)::integer as n from audit.events
    where action = 'identity.registration-case.approve-new' and facility_id = $1 and outcome = 'denied' group by 1 order by 1`,
    [ids.facility])).rows;
  assert.deepEqual(refusals, [{ code: 'REGISTRATION_NEW_MATCH_FOUND', n: 8 }, { code: 'REGISTRATION_REVIEW_SECOND_PERSON_REQUIRED', n: 1 }]);
  const refusedLinks = (await pool.query(`select resource_id as "caseId", details ->> 'code' as code, details ->> 'patientId' as "patientId",
    patient_id from audit.events where action in ('identity.registration-case.link-existing', 'identity.registration.without-nin.review')
    and facility_id = $1 and outcome = 'denied' and details ? 'patientId' order by sequence_id`, [ids.facility])).rows;
  assert.deepEqual(refusedLinks, [[left, 'PATIENT_ALREADY_HAS_NIN', onRecord], [left, 'PATIENT_ALREADY_HAS_NIN', onRecord],
    [left, 'PATIENT_NOT_A_REVIEW_CANDIDATE', merged], [undecided, 'CONFLICT', elsewhere], [sent, 'PATIENT_NOT_A_REVIEW_CANDIDATE', elsewhere]]
    .map(([registration, code, patientId]) => ({ caseId: registration.caseId, code, patientId, patient_id: null })));
  const closings = (await pool.query(`select actor_account_id::text as account, reason, details from audit.events
    where action = 'identity.registration-case.close' and resource_id = $1 and outcome = 'success'`, [undecided.caseId])).rows;
  assert.deepEqual(closings, [{ account: members.approver.account, reason: 'The patient left before a decision',
    details: { status: 'cancelled', closedFrom: 'pending_new_identity_approval', candidateCount: 0 } }]);
  const events = (await pool.query(`select case_id::text as "caseId", details from identity.registration_case_events
    where facility_id = $1 and event_type = 'review_required' and details ? 'newlyListed' order by id`, [ids.facility])).rows;
  assert.deepEqual(events, [{ caseId: started.caseId, details: { newlyListed: 1, candidateCount: 2 } },
    { caseId: alone.caseId, details: { newlyListed: 1, candidateCount: 1 } },
    { caseId: crowded.caseId, details: { newlyListed: 40, candidateCount: 60 } },
    { caseId: crowded.caseId, details: { newlyListed: 1, candidateCount: 61 } },
    { caseId: waiting.caseId, details: { newlyListed: 1, candidateCount: 1 } },
    { caseId: waits.caseId, details: { newlyListed: 1, candidateCount: 1 } }]);

  process.stdout.write(JSON.stringify({ status: 'passed', scope: 'local-synthetic-only', role: 'hid_identity_api_runtime',
    registered_since: { refused_until_opened: true, listed_once: true, older_reading_refused: true, linked: true },
    nobody_listed: { refused_until_opened: true, under_review: true, second_person: true },
    nobody_new: 'unchanged', many_listed: { all_listed: true, registered_since: 'listed first' },
    one_nin_each: { linked_at_once: true, another_refused: true, no_longer_active_refused: true, still_open: true },
    approved_at_once: { one_registered: true, the_other_listed: true },
    matches_shown_to: 'who started it and approvers', name_corrected_while_waiting: 'found',
    closed: { by_who_started_it: true, nobody_registered: true, nin_registered_again: true }, refusals, refused_links: refusedLinks.length }) + '\n');
} finally { if (app) await app.close(); await pool.end(); }
