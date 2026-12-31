#!/usr/bin/env node
// 0177 and 0182: a registration, with a NIN or without, is decided on the patients who match it now, or closed. Identity's own NinRegistrationController, its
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
const { NinRegistrationService, sameName, oneNameInCommon } = load('identity/nin-registration.service.ts');
const { RegistrationWithoutNinService } = load('identity/registration-without-nin.service.ts');
const { NinProviderBreaker } = load('identity/nin-provider-breaker.ts');
const { NinIdentifierProtector } = load('identity/nin-identifier-protector.ts');
const { HidCodeGenerator } = load('identity/hid-code-generator.service.ts');
const { NIN_VERIFICATION_PROVIDER } = load('identity/nin.types.ts');

const pool = new Pool({ host: socket, user: process.env.PGUSER, database: process.env.PGDATABASE, max: 6 });
/** Done after a statement of Identity's, before it reads the answer. */
let meanwhile = null;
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
    const result = await operation({ query: async (sql, values) => {
      const answer = await client.query(sql, values);
      await meanwhile?.(sql);
      return answer;
    } });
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
  const as = (name, method, path, purpose = 'healthcare-operations') => http[method](`/api/v1/identity/registration-cases${path}`)
    .set('Authorization', `Bearer ${name}`).set('X-Facility-ID', ids.facility).set('X-Purpose-Of-Use', purpose);
  let keys = 0;
  const send = async (name, path, body, expected) => {
    const response = await as(name, 'post', path).set('Idempotency-Key', `runtime-approval-${run}-${String(keys += 1).padStart(4, '0')}`)
      .send({ ...body, purpose: 'healthcare-operations' });
    assert.equal(response.status, expected, `${name} ${path}: ${JSON.stringify(response.body)}`);
    return response.body;
  };
  /** The last decision sent again, as after a lost answer: the same request under the same key. */
  const sentAgain = async (operation) => { keys -= 1; return operation(); };
  /** The same for an earlier request, whose key was the given one. */
  const sentAgainAs = async (key, operation) => { const latest = keys; keys = key - 1; const answer = await operation(); keys = latest; return answer; };
  const open = async (name, caseId, purpose) => (await as(name, 'get', `/${caseId}`, purpose).expect(200)).body;
  const resolveNin = (name, person, nin) => http.post('/api/v1/identity/nin/resolve')
    .set('Authorization', `Bearer ${name}`).set('X-Facility-ID', ids.facility).set('X-Purpose-Of-Use', 'healthcare-operations')
    .set('Idempotency-Key', `runtime-approval-${run}-${String(keys += 1).padStart(4, '0')}`)
    .send({ ...person, nin, gender: 'female', purpose: 'healthcare-operations' });
  const someNin = () => String(randomInt(10 ** 10, 10 ** 11 - 1));
  const withNin = async (name, person, nin = person.nin ?? someNin()) => (await resolveNin(name, person, nin).expect(201)).body;
  /** A registration with a NIN whose patient gives a Health ID, or says they have none. */
  const withNinAndHid = (name, person, existingHealthId) => withNin(name, { ...person, phone: '08030000001',
    addressLine: '1 Synthetic Close, Yaba', city: 'Lagos', stateCode: 'LA', lga: 'Lagos Mainland', hasExistingHealthId: Boolean(existingHealthId),
    ...(existingHealthId ? { existingHealthId } : {}) });
  let phones = 0;
  const withoutNin = ({ phone, existingHealthId, ...person }) => send('desk', '/without-nin', { ...person, noNinReason: 'not_carried',
    phone: phone ?? `0803${String(randomInt(10 ** 5)).padStart(5, '0')}${String(phones += 1).padStart(2, '0')}`, addressLine: '1 Synthetic Close, Yaba',
    city: 'Lagos', stateCode: 'LA', lga: 'Lagos Mainland', hasExistingHealthId: Boolean(existingHealthId),
    ...(existingHealthId ? { existingHealthId } : {}) }, 201);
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

  /** A registration with a NIN, as an approver reads it. */
  const withNinSeen = async (person) => open('approver', (await withNin('desk', person)).caseId);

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
  //    The same without a NIN: the 20 best are listed when it is started, and the others when an approver opens it.
  const alike = await withoutNin(common);
  assert.equal((await decide('approver', alike, 409)).code, 'REGISTRATION_NEW_MATCH_FOUND');
  const alikeSeen = await open('approver', alike.caseId);
  assert.deepEqual([alikeSeen.version, alikeSeen.candidates.length], [2, 60]);
  const newest = (await decide('approver', alikeSeen, 201)).patient.patientId;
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
  const oneOfThem = [waiting.status, waiting.version, listed(waiting)];
  assert.deepEqual(oneOfThem,
    ['review_required', 2, [decided.find(({ status }) => status === 201).body.patient.patientId]]);

  //    One whose own sign-up is saved while the approval searches: no lock of theirs, and the search does not see them.
  const overlooked = { firstName: 'Folake', lastName: `Meanwhile${letters}`, dateOfBirth: '1994-05-06' };
  const [searched, signedUp] = [await withNin('desk', overlooked), randomUUID()];
  assert.equal(searched.status, 'pending_new_identity_approval');
  let saves = 0;
  meanwhile = async (sql) => {
    if (saves > 0 || !sql.includes('identity.registration_candidates(')) return;
    saves += 1;
    await pool.query(`insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, status, source_system)
      values ($1, $2, $3, $4, $3 || ' ' || $4, $5::date, 'active', 'hid')`,
      [signedUp, hid('RT'), 'Folakemi', overlooked.lastName, '1994-05-07']);
  };
  assert.equal((await decide('approver', searched, 409)).code, 'REGISTRATION_NEW_MATCH_FOUND');
  meanwhile = null;
  assert.equal(saves, 1);
  const searchedSeen = await open('approver', searched.caseId);
  assert.deepEqual([searchedSeen.status, searchedSeen.version, listed(searchedSeen)], ['review_required', 2, [signedUp]]);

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
  const afresh = await withNin('desk', leaves, nin);
  assert.notEqual(afresh.caseId, undecided.caseId);
  assert.equal((await decide('approver', afresh, 201)).status, 'approved_new_identity');
  //    One without a NIN is rejected instead, as before.
  const sent = await withoutNin(leaves);
  assert.equal(sent.outcome, 'sent_for_review');
  assert.equal((await close('approver', sent, 409)).code, 'REGISTRATION_CASE_HAS_NO_NIN');
  assert.equal((await link('approver', sent, elsewhere, 409)).code, 'PATIENT_NOT_A_REVIEW_CANDIDATE');

  // 9. 0182: 120 patients registered earlier share the last name and the date of birth, and one registered after them is
  //    the person. Both routes list that person first; with a NIN nobody is listed for a new person, without one the
  //    same last name and date of birth are for an approver.
  const family = { lastName: `Many${letters}`, dateOfBirth: '1968-05-07' };
  await pool.query(`insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, status, source_system, created_at)
    select gen_random_uuid(), 'HID-' || translate(upper(substr(md5($1 || n), 1, 12)), '01', 'GH'), given, $1, given || ' ' || $1, $2::date, 'active', 'hid',
      timestamptz '2024-01-01' + n * interval '1 day'
      from (select n, (array['Bola', 'Musa', 'Grace', 'Halima', 'Peter', 'Zainab'])[1 + n % 6] as given from generate_series(1, 120) n) earlier`,
    [family.lastName, family.dateOfBirth]);
  const returning = randomUUID();
  await pool.query(`insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, status, source_system)
    values ($1, $2, 'Chiamaka', $3, 'Chiamaka ' || $3, $4::date, 'active', 'hid')`,
    [returning, hid('RT'), family.lastName, family.dateOfBirth]);
  const returningWithNin = await withNin('desk', { firstName: 'Chiamaka', ...family });
  assert.deepEqual([returningWithNin.status, listed(await open('approver', returningWithNin.caseId))], ['review_required', [returning]]);
  const returningWithout = await withoutNin({ firstName: 'Chiamaka', ...family });
  assert.equal(returningWithout.outcome, 'sent_for_review');
  assert.equal((await open('approver', returningWithout.caseId)).candidates[0].patientId, returning);
  const newcomer = await withNin('desk', { firstName: 'Folasade', ...family });
  assert.deepEqual([newcomer.status, (await open('approver', newcomer.caseId)).version], ['pending_new_identity_approval', 1]);
  assert.equal((await withoutNin({ firstName: 'Folasade', ...family })).outcome, 'sent_for_review');

  // 10. 0182: section 1 for a registration without a NIN.
  //    a. One patient is listed when it is started, and that is what an approver sees.
  const visitor = { firstName: 'Amara', lastName: `Again${letters}`, dateOfBirth: '1984-09-10' };
  const cousin = randomUUID();
  await pool.query(`insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, status, source_system)
    values ($1, $2, 'Amarachi', $3, 'Amarachi ' || $3, $4::date, 'active', 'hid')`, [cousin, hid('RT'), visitor.lastName, visitor.dateOfBirth]);
  const first = await withoutNin(visitor);
  assert.equal(first.outcome, 'sent_for_review');
  const firstRead = await open('approver', first.caseId);
  assert.deepEqual([listed(firstRead), firstRead.version], [[cousin], 1]);
  //    b. Meanwhile the same person is registered again without a NIN, and another approver approves that.
  const again = await withoutNin(visitor);
  const sinceThen = (await decide('colleague', again, 201)).patient.patientId;
  //    c. The desk's own reading neither searches nor changes the first one, and shows nobody.
  assert.deepEqual([(await open('desk', first.caseId)).version, (await open('desk', first.caseId)).candidates], [1, []]);
  //    d. It is refused as a new patient, with nothing written, until it is opened again.
  for (const name of ['approver', 'colleague', 'approver']) {
    const refusal = await decide(name, firstRead, 409);
    assert.deepEqual([refusal.code, refusal.detail], ['REGISTRATION_NEW_MATCH_FOUND',
      'Someone already registered may be this person. Open this registration again to see them, then decide.']);
  }
  assert.equal(await active(visitor), 1);
  const [seenByOne, seenByOther] = await Promise.all([open('approver', first.caseId), open('colleague', first.caseId)]);
  for (const view of [seenByOne, seenByOther]) {
    assert.deepEqual([view.status, view.version, view.candidateCount, view.candidates.map(patient => patient.patientId)],
      ['review_required', 2, 2, [sinceThen, cousin]]);
  }
  assert.equal((await decide('approver', firstRead, 412)).code, 'VERSION_CONFLICT');
  assert.equal((await link('approver', seenByOne, sinceThen, 201)).patient.patientId, sinceThen);
  assert.equal(await active(visitor), 1);
  //    Registered since with a NIN counts too, and seen, it may still be another person. Two approvals of the same person
  //    at once: one is registered, and the other approver is shown them.
  const double = { firstName: 'Kehinde', lastName: `Twice${letters}`, dateOfBirth: '1990-10-11' };
  assert.equal((await withoutNin(double)).outcome, 'registered');
  const doubles = [await withoutNin(double), await withoutNin(double)];
  const answers = await Promise.all(doubles.map((registration, n) => as(['approver', 'colleague'][n], 'post', `/${registration.caseId}/approve-new`)
    .set('Idempotency-Key', `runtime-approval-${run}-${String(keys += 1).padStart(4, '0')}`)
    .send({ expectedVersion: 1, reason: 'Seen with their card at the desk', purpose: 'healthcare-operations' })));
  assert.deepEqual(answers.map(answer => answer.status).sort(), [201, 409]);
  assert.equal(answers.find(answer => answer.status === 409).body.code, 'REGISTRATION_NEW_MATCH_FOUND');
  assert.equal(await active(double), 2);
  const remaining = doubles[answers.findIndex(answer => answer.status === 409)];
  await decide('approver', await withNinSeen(double), 201);
  const remainingSeen = await open('approver', remaining.caseId);
  assert.deepEqual([remainingSeen.version, remainingSeen.candidates.length], [2, 3]);
  assert.equal((await decide('approver', remainingSeen, 201)).status, 'approved_new_identity');
  const withoutNinRefusals = (await pool.query(`select count(*)::integer as n from audit.events
    where action = 'identity.registration.without-nin.review' and facility_id = $1 and outcome = 'denied'
      and details ->> 'code' = 'REGISTRATION_NEW_MATCH_FOUND'`, [ids.facility])).rows[0].n;
  assert.equal(withoutNinRefusals, 5);

  //    One registration without a NIN sent twice at once (a double click): registered once, and both are told so. The date's lock is
  //    held until both have looked for an earlier one.
  const clicked = { firstName: 'Ifeoma', lastName: `Clicked${letters}`, dateOfBirth: '1987-12-13' };
  const holding = await pool.connect();
  await holding.query("select pg_advisory_lock(hashtextextended('no-nin-registration-dob:' || $1, 0))", [clicked.dateOfBirth]);
  const clicks = [1, 2].map(() => as('desk', 'post', '/without-nin').set('Idempotency-Key', `runtime-approval-${run}-clicked`)
    .send({ ...clicked, noNinReason: 'not_carried', phone: '08030000009', addressLine: '1 Synthetic Close, Yaba', city: 'Lagos', stateCode: 'LA',
      lga: 'Lagos Mainland', hasExistingHealthId: false, purpose: 'healthcare-operations' }).then(answer => answer));
  for (let waits = 0; waits < 2;) {
    waits = (await holding.query(`select count(*)::integer as n from pg_locks where locktype = 'advisory' and not granted
      and database = (select oid from pg_database where datname = current_database())`)).rows[0].n;
  }
  await holding.query('select pg_advisory_unlock_all()');
  holding.release();
  const clicksAnswered = await Promise.all(clicks);
  assert.deepEqual(clicksAnswered.map(({ status, body }) => [status, body.outcome, body.replayed]).sort(),
    [[201, 'registered', false], [201, 'registered', true]]);
  assert.deepEqual(clicksAnswered[0].body.patient, clicksAnswered[1].body.patient);
  assert.equal(await active(clicked), 1);

  // On record: each refusal with the case, who closed one, and who listed whom.
  const refusals = (await pool.query(`select details ->> 'code' as code, count(*)::integer as n from audit.events
    where action = 'identity.registration-case.approve-new' and facility_id = $1 and outcome = 'denied' group by 1 order by 1`,
    [ids.facility])).rows;
  assert.deepEqual(refusals, [{ code: 'REGISTRATION_NEW_MATCH_FOUND', n: 9 }, { code: 'REGISTRATION_REVIEW_SECOND_PERSON_REQUIRED', n: 1 }]);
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
    { caseId: alike.caseId, details: { withoutNin: true, newlyListed: 40, candidateCount: 60 } },
    { caseId: crowded.caseId, details: { newlyListed: 1, candidateCount: 61 } },
    { caseId: waiting.caseId, details: { newlyListed: 1, candidateCount: 1 } },
    { caseId: searched.caseId, details: { newlyListed: 1, candidateCount: 1 } },
    { caseId: waits.caseId, details: { newlyListed: 1, candidateCount: 1 } },
    { caseId: returningWithout.caseId, details: { withoutNin: true, newlyListed: 101, candidateCount: 121 } },
    { caseId: first.caseId, details: { withoutNin: true, newlyListed: 1, candidateCount: 2 } },
    { caseId: remaining.caseId, details: { withoutNin: true, newlyListed: 2, candidateCount: 3 } }]);

  // 11. 0182: two approvals of a new patient at the same moment, by two approvers, when only the search can tell that the two
  //    may be the same person: one is registered, and the other approver is shown them.
  const patient = async (person) => pool.query(`insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob,
      status, source_system) values ($1, $2, $3, $4, $3 || ' ' || $4, $5::date, 'active', 'hid')`,
    [randomUUID(), hid('RP'), person.firstName, person.lastName, person.dateOfBirth]);
  const pairs = {
    one_with_a_nin: (n) => { const same = { firstName: 'Idara', lastName: `Pair${n}${letters}`, dateOfBirth: '1979-05-16' };
      return { before: [same], start: [() => withNin('desk', same), () => withoutNin(same)] }; },
    a_day_apart: (n) => { const same = { firstName: 'Ebiere', lastName: `Near${n}${letters}`, dateOfBirth: '1977-06-17' };
      return { before: [same], start: [() => withoutNin(same), () => withoutNin({ ...same, dateOfBirth: '1977-06-18' })] }; },
    the_same_phone: (n) => { const two = [{ firstName: 'Osas', lastName: `Phone${n}${letters}`, dateOfBirth: '1975-07-18' },
      { firstName: 'Timi', lastName: `Other${n}${letters}`, dateOfBirth: '1956-02-09' }];
      const phone = `0805${String(randomInt(10 ** 7)).padStart(7, '0')}`;
      return { before: two, start: two.map(person => () => withoutNin({ ...person, phone })) }; },
  };
  for (const [kind, pair] of Object.entries(pairs)) {
    for (let n = 1; n <= 4; n += 1) {
      const { before, start } = pair('ABCD'[n - 1]);
      for (const person of before) await patient(person);
      const both = [await start[0](), await start[1]()];
      const decided = await Promise.all(both.map((registration, m) => as(['approver', 'colleague'][m], 'post', `/${registration.caseId}/approve-new`)
        .set('Idempotency-Key', `runtime-approval-${run}-${String(keys += 1).padStart(4, '0')}`)
        .send({ expectedVersion: 1, reason: 'Seen with their card at the desk', purpose: 'healthcare-operations' })));
      assert.deepEqual(decided.map(answer => answer.status).sort(), [201, 409], `${kind} ${n}: ${JSON.stringify(decided.map(answer => answer.body))}`);
      assert.equal(decided.find(answer => answer.status === 409).body.code, 'REGISTRATION_NEW_MATCH_FOUND');
      //    Opened again for whatever purpose, the other one lists them, once.
      const waiting = both[decided.findIndex(answer => answer.status === 409)].caseId;
      const known = decided.find(answer => answer.status === 201).body.patient.patientId;
      for (const purpose of ['direct-care', 'emergency']) {
        const view = await open('approver', waiting, purpose);
        assert.equal(view.version, 2);
        assert(view.candidates.some(person => person.patientId === known), `${kind} ${n}: not listed`);
      }
    }
  }

  // 10. A patient who comes back, gives their own Health ID and has only one name as it is on their record is listed.
  const record = async (firstName, lastName, dateOfBirth, status = 'active') => (await pool.query(`insert into identity.patients
      (id, hid_code, first_name, last_name, full_name, dob, status, source_system)
    values ($1, $2, $3, $4, $3 || ' ' || $4, $5::date, $6, 'hid') returning id::text, hid_code`,
    [randomUUID(), hid('ST'), firstName, lastName, dateOfBirth, status])).rows[0];
  const cameBack = { firstName: `Ngozi${letters}`, lastName: `Adeyemi${letters}`, dateOfBirth: '1991-08-19' };
  const theirRecord = {
    another_surname: await record(cameBack.firstName, `Okafor${letters}`, cameBack.dateOfBirth),
    a_baby_record: await record('Baby', cameBack.lastName, cameBack.dateOfBirth),
    one_name: await record(cameBack.lastName, cameBack.lastName, cameBack.dateOfBirth),
  };
  for (const [kind, known] of Object.entries(theirRecord)) {
    //    Without the Health ID nobody is listed; with it a second person decides, who sees them and may link.
    assert.deepEqual([(await withNin('approver', cameBack)).candidateCount], [0], kind);
    const back = await withNinAndHid('approver', cameBack, known.hid_code);
    assert.deepEqual([back.status, back.candidateCount, back.statedHealthId], ['review_required', 1, 'matches'], kind);
    assert.equal((await decide('approver', back, 403)).code, 'REGISTRATION_REVIEW_SECOND_PERSON_REQUIRED');
    const seen = await open('colleague', back.caseId);
    assert.deepEqual([listed(seen), seen.statedHealthId, seen.version], [[known.id], 'matches', 1], kind);
    //    A member who did not start it and may not approve it sees neither.
    const waiting = await open('neighbour', back.caseId);
    assert.deepEqual([waiting.status, waiting.candidates, 'statedHealthId' in waiting], ['review_required', [], false], kind);
    const linked = await link('colleague', seen, known.id, 201);
    assert.deepEqual([linked.status, linked.patient.patientId, linked.statedHealthId], ['linked_existing', known.id, 'matches'], kind);
    assert.deepEqual(await sentAgain(() => link('colleague', seen, known.id, 201)), linked, kind);
  }
  //    A Health ID that is not theirs lists nobody and the answer says so, the same whether it is anyone's or not.
  const notTheirs = { another_date: await record(cameBack.firstName, cameBack.lastName, '1951-02-03'),
    another_person: await record(`Tunde${letters}`, `Bello${letters}`, cameBack.dateOfBirth), nobody: { hid_code: hid('NB') } };
  const mistaken = {};
  for (const [kind, { hid_code }] of Object.entries(notTheirs)) {
    const given = { ...cameBack, nin: String(randomInt(10 ** 10, 10 ** 11 - 1)) };
    const answer = await withNinAndHid('desk', given, hid_code);
    assert.deepEqual([answer.status, answer.candidateCount, answer.statedHealthId], ['pending_new_identity_approval', 0, 'no_match'], kind);
    const seen = await open('approver', answer.caseId);
    assert.deepEqual([seen.status, seen.candidates, seen.statedHealthId, seen.version], ['pending_new_identity_approval', [], 'no_match', 1], kind);
    assert(!('statedHealthId' in await open('neighbour', answer.caseId)), kind);
    mistaken[kind] = { ...answer, again: ((key) => () => sentAgainAs(key, () => withNinAndHid('desk', given, hid_code)))(keys) };
  }
  //    None given: nothing is said, also when the patient says they have none.
  assert(!('statedHealthId' in await withNin('desk', cameBack)));
  const hasNone = await withNinAndHid('desk', cameBack);
  assert.deepEqual([hasNone.contactRecorded, 'statedHealthId' in hasNone], [true, false]);
  //    Someone else who matches is listed; the Health ID, which is nobody's, still does not fit.
  const theSame = { firstName: `Binta${letters}`, lastName: `Yaro${letters}`, dateOfBirth: '1994-12-25' };
  const someoneElse = await record(theSame.firstName, theSame.lastName, theSame.dateOfBirth);
  const besideAnother = await withNinAndHid('desk', theSame, hid('NC'));
  assert.deepEqual([besideAnother.status, besideAnother.candidateCount, besideAnother.statedHealthId], ['review_required', 1, 'no_match']);
  const besideSeen = await open('approver', besideAnother.caseId);
  assert.deepEqual([listed(besideSeen), besideSeen.statedHealthId], [[someoneElse.id], 'no_match']);
  //    Nor does the answer change when the one it belongs to asks for erasure, which would tell the two apart.
  const erased = (await pool.query("select stated_health_ids from identity.erase_patient_facility_contacts($1, 'account_deleted')",
    [notTheirs.another_person.id])).rows[0];
  assert.equal(Number(erased.stated_health_ids), 1);
  for (const name of ['desk', 'approver']) {
    const [theirs, nobodys] = await Promise.all([open(name, mistaken.another_person.caseId), open(name, mistaken.nobody.caseId)]);
    assert.deepEqual([theirs.statedHealthId, { ...theirs, caseId: '' }], ['no_match', { ...nobodys, caseId: '' }], name);
  }
  for (const { again, ...answer } of [mistaken.another_person, mistaken.nobody]) assert.deepEqual(await again(), answer);
  //    One who is not listed (their record was not active then) is, once an approver opens it; no new record is made first.
  const away = await record(cameBack.firstName, `Eze${letters}`, cameBack.dateOfBirth, 'inactive');
  const unseen = await withNinAndHid('desk', cameBack, away.hid_code);
  assert.deepEqual([unseen.status, unseen.statedHealthId], ['pending_new_identity_approval', 'no_match']);
  await pool.query("update identity.patients set status = 'active' where id = $1", [away.id]);
  assert.equal((await decide('approver', unseen, 409)).code, 'REGISTRATION_NEW_MATCH_FOUND');
  const shownNow = await open('approver', unseen.caseId);
  assert.deepEqual([shownNow.status, listed(shownNow), shownNow.statedHealthId, shownNow.version], ['review_required', [away.id], 'matches', 2]);
  assert.equal((await open('approver', unseen.caseId)).version, 2);
  const madeNew = await decide('colleague', shownNow, 201);
  assert.deepEqual([madeNew.status, madeNew.statedHealthId], ['approved_new_identity', 'matches']);
  assert.deepEqual(await sentAgain(() => decide('colleague', shownNow, 201)), madeNew);
  //    Listed only then, so the case's first event says no_match: the answer stays once their Health ID is erased.
  await pool.query("select identity.erase_patient_facility_contacts($1, 'account_deleted')", [away.id]);
  assert.equal((await open('approver', unseen.caseId)).statedHealthId, 'matches');
  //    With more than twenty others who match better, theirs is among the twenty listed first.
  const sameNames = { firstName: `Halima${letters}`, lastName: `Sani${letters}`, dateOfBirth: '1992-10-21' };
  for (let count = 0; count < 21; count += 1) await record(sameNames.firstName, sameNames.lastName, sameNames.dateOfBirth);
  const among = await record(sameNames.firstName, `Lawal${letters}`, sameNames.dateOfBirth);
  const beyondTwenty = await withNinAndHid('desk', sameNames, among.hid_code);
  assert.deepEqual([beyondTwenty.candidateCount, beyondTwenty.statedHealthId], [20, 'matches']);
  assert(listed(await open('desk', beyondTwenty.caseId)).includes(among.id));
  assert.equal(listed(await open('approver', beyondTwenty.caseId)).length, 22);
  //    Someone whose NIN is on their record: their own Health ID fits, another does not, and the NIN decides.
  const holder = { firstName: `Amina${letters}`, lastName: `Garba${letters}`, dateOfBirth: '1993-11-23', nin: String(randomInt(10 ** 10, 10 ** 11 - 1)) };
  const { patient: held } = await decide('approver', await withNin('desk', holder), 201);
  for (const [code, said] of [[held.hid, 'matches'], [among.hid_code, 'no_match']]) {
    const known = await withNinAndHid('desk', holder, code);
    assert.deepEqual([known.status, known.patient.patientId, known.statedHealthId], ['resolved_existing_identity', held.patientId, said]);
  }
  //    Without a NIN the desk is not told who matches (0130), so not whether the Health ID fits either.
  const noNin = await withoutNin({ firstName: cameBack.firstName, lastName: cameBack.lastName, dateOfBirth: cameBack.dateOfBirth,
    existingHealthId: theirRecord.another_surname.hid_code });
  assert(!('statedHealthId' in noNin) && !('statedHealthId' in await open('desk', noNin.caseId)));
  //    The names are compared as the database compares them, but for an initial or a title alone.
  const names = ['Amina', 'Ameenah', 'Aminat', 'Aminatu', 'Fatima', 'Fatimah', 'Fatimat', 'Aisha', 'Aishat', 'Shehu', 'Mohd', 'Muhd .', 'Muhammad',
    'Mohammed', 'Ahmad', 'Ahmadu', 'Ahmed', 'Umar', 'Umoru', 'Mary', 'Aliyu', 'Aliu', 'Ali', 'Usman', 'Uthman', 'Ngozi', 'Ngosi', 'Ngozika', 'Chidimma',
    'Chidinma', 'Olatunji', 'Olantunji', 'Baby Olatunji', 'Oluwaseun', 'Oluseun', 'Seun', 'Sani', 'Oluwa', 'Abdul', 'Abdul Rahman', 'Abdulrahman',
    'Abdurrahman', 'Abdul-Aziz', 'Abdulazeez', 'Abdulsalam', 'Abdullahi', 'John', 'Jane', 'Joe', 'Jo', 'Amaka', 'Emeka', 'Chukwuemeka', 'Chukwu Emeka',
    'Ruth', 'Rita', 'Bello', 'Bala', 'Bola', 'Ade', 'Ada', 'Adaora', 'Okafor', 'Okafro', 'Okonkwo', 'Okonkow', 'Nana', 'Nana Ama', 'Alhaji Musa', 'Musa',
    'Danladi', 'Ɗanladi', 'Adéṣinà', 'Adesina', 'O’Brien', 'OBrien', 'Al-Amin', 'Alamin', 'Philip', 'Filip', 'Yakubu', 'Yaqub', 'Zainab', 'Zaynab',
    'Alhaji Danjuma', 'Mrs Okafor', 'Mrs Bello', 'Oluwatoyin', 'Oluwatobi', 'Isa', 'Isatu', 'Khadijat', 'Kadijah', 'Bukky', 'Becky', 'Yusouf', 'Yousuf',
    'Marie', 'Mariam', 'Asabe', 'Asibi', 'Abdulhafiz', 'Abdulafis', 'Ɓaɓa', 'Baba', 'Baby', 'Nil', 'N/A', '.', 'Unknown'];
  const compared = (await pool.query(`select one, other, identity.registration_words(identity.registration_name(one)) <> '{}'
        and identity.registration_name_level(identity.registration_name(one), identity.registration_name(other), true) >= 2 as same
      from unnest($1::text[]) one cross join unnest($1::text[]) other`, [names])).rows;
  assert.equal(compared.length, names.length ** 2);
  assert.deepEqual(compared.filter(({ one, other, same }) => sameName(one, other) !== same), []);
  //    Whoever the database lists with a NIN has a name in common as Identity's question behind the locks reads them, whatever the names.
  const people = ['Bo', 'Li', 'A.', 'Dr', 'Baby', '.', 'Mrs Okafor', 'Okafro', 'Muhd', 'Mohammed Bello', 'Abdul', 'Abdulrahman'];
  const everyPair = (await pool.query(`with person as (select one, two from unnest($1::text[]) one cross join unnest($1::text[]) two)
      select a.one, a.two, b.one as three, b.two as four from person a cross join person b
       where identity.registration_match_score(a.one, a.two, date '1990-03-04', b.one, b.two, date '1990-03-04') >= 76`, [people])).rows;
  assert(everyPair.length > 500, `only ${everyPair.length} pairs`);
  assert.deepEqual(everyPair.filter(({ one, two, three, four }) => !oneNameInCommon([one, two], [three, four])), []);

  process.stdout.write(JSON.stringify({ status: 'passed', scope: 'local-synthetic-only', role: 'hid_identity_api_runtime',
    registered_since: { refused_until_opened: true, listed_once: true, older_reading_refused: true, linked: true },
    nobody_listed: { refused_until_opened: true, under_review: true, second_person: true },
    nobody_new: 'unchanged', many_listed: { all_listed: true, registered_since: 'listed first' },
    one_nin_each: { linked_at_once: true, another_refused: true, no_longer_active_refused: true, still_open: true },
    approved_at_once: { one_registered: true, the_other_listed: true }, saved_during_the_search: 'refused, then listed',
    sent_twice_at_once: 'registered once',
    many_registered_earlier: { with_nin: 'listed', without_nin: 'listed first' },
    without_nin: { refused_until_opened: true, listed_once: true, older_reading_refused: true, linked: true,
      two_at_once: 'one registered, one refused' },
    stated_health_id: { listed: Object.keys(theirRecord), no_match: Object.keys(notTheirs), listed_when_opened: true,
      after_erasure: 'no_match', among_many: 'listed first', nin_holder: true, colleague: 'not told', name_pairs: compared.length,
      people_pairs: everyPair.length },
    two_at_once: Object.fromEntries(Object.keys(pairs).map(kind => [kind, 'one registered, one refused'])),
    matches_shown_to: 'who started it and approvers', name_corrected_while_waiting: 'found',
    closed: { by_who_started_it: true, nobody_registered: true, nin_registered_again: true }, refusals, refused_links: refusedLinks.length }) + '\n');
} finally { if (app) await app.close(); await pool.end(); }
