#!/usr/bin/env node
// Open sign-up on outreach. (migrations 0115 and 0116, owner decisions of
// 11 November 2026) run through the real Identity and Outreach services
// against a disposable Postgres 16 with the migrations applied. Every
// Identity call runs as hid_identity_api_runtime and every Outreach call as
// hid_outreach_api_runtime, under the session each service sets; only the
// email delivery is a local stub that keeps the code and the link. It proves
// that each function the services call exists with the arguments and
// answers they use:
//   public sign-up (start, wrong code, resend wait, resend sent to the
//   sign-up's own email after the minute, verify, activate), an
//   email that already has a login refused, "Start an outreach group" for a
//   signed-in hospital doctor (owner decision 5) and its repeat, outreach
//   invitations (create, already invited, team list, preview, accept with a
//   password, accept signed in by the hospital doctor), support's list with
//   versions, a stale version refused, a new group's campaign going Active at
//   once (owner decision Q38: no Health ID check first), a registration with
//   consent, volunteers in the group's campaigns with nobody adding them, also
//   when an acceptance meets a new campaign or one being closed (0178), an organiser ending a
//   volunteer's access, alone and at the same moment as a new campaign, an
//   acceptance, a save and another removal, and the volunteer's return by a
//   new invitation (0179), what their phone is answered meanwhile and that what
//   waits on it arrives once afterwards, the governance read ("unverified"), support's close and appoint, the retention sweep (owner decision 3) redacting a registration
//   kept past its year, suspension, and the suspended organiser refused when
//   starting again.
//
// Usage (a loopback test cluster only; the database is copied first):
//   NODE_ENV=test HID_OUTREACH_RUNTIME_LOCAL_CLUSTER=loopback PGHOST=127.0.0.1 PGPORT=55461 \
//     PGUSER=postgres PGDATABASE=hid node services/identity-api/scripts/verify-outreach-organisers-runtime.mjs
// All values are synthetic. No network call is made.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { createHmac, randomBytes, randomUUID } from 'node:crypto';
import { join, resolve } from 'node:path';

const identityRoot = resolve(import.meta.dirname, '..');
const outreachRoot = resolve(identityRoot, '../outreach-api');
const requireIdentity = createRequire(join(identityRoot, 'package.json'));
const requireOutreach = createRequire(join(outreachRoot, 'package.json'));
const host = process.env.PGHOST ?? '';
assert(process.env.NODE_ENV === 'test' && process.env.HID_OUTREACH_RUNTIME_LOCAL_CLUSTER === 'loopback'
  && ['127.0.0.1', '::1', 'localhost'].includes(host) && /^[a-z][a-z0-9_]{0,40}$/.test(process.env.PGDATABASE ?? ''),
  'Only an explicitly named loopback test cluster is supported');
const port = Number(process.env.PGPORT ?? 5432);
const admin = process.env.PGUSER ?? 'postgres';
const source = process.env.PGDATABASE;
const isolated = `${source}_outreach_${randomUUID().replaceAll('-', '').slice(0, 12)}`;
const url = (database, role) => `postgresql://${admin}@${host === '::1' ? '[::1]' : host}:${port}/${database}`
  + (role ? `?options=${encodeURIComponent(`-c role=${role}`)}` : '');

const { Pool } = requireIdentity('pg');
const adminPool = new Pool({ connectionString: url(source) });
await adminPool.query(`create database ${isolated} template ${source}`);
const db = new Pool({ connectionString: url(isolated) });
let failures = 0;
let passed = 0;
async function step(name, work) {
  try {
    await work();
    passed += 1;
    process.stdout.write(`ok   ${name}\n`);
  } catch (error) {
    failures += 1;
    process.stdout.write(`FAIL ${name}\n     ${error?.code ?? ''} ${error?.message ?? error}\n`);
  }
}
async function refuses(promise, expected) {
  await assert.rejects(promise, (error) => {
    for (const [key, value] of Object.entries(expected)) assert.equal(error?.[key], value, `${key}: ${error?.code} ${error?.message}`);
    return true;
  });
}

try {
  // Fixtures (superuser, triggers off): hospital H with doctor D; support S
  // with platform_admin. The sign-up control and the Outreach portal on.
  const ids = { org: randomUUID(), hospital: randomUUID(), doctor: randomUUID(), doctorStaff: randomUUID(),
    doctorMembership: randomUUID(), support: randomUUID() };
  const fixture = await db.connect();
  try {
    await fixture.query('begin');
    // As in production (scripts/rehearse-outreach-open-signup.mjs): an ordinary owner reads its own controls.
    await fixture.query('alter table platform.control_settings no force row level security');
    await fixture.query('set local session_replication_role = replica');
    await fixture.query(`insert into identity.organizations (id, name, slug) values ($1, 'Verifier Hospital Group', 'verifier-hospital-group')`, [ids.org]);
    await fixture.query(`insert into identity.facilities (id, organization_id, name, code, timezone, active, lifecycle_status)
      values ($1, $2, 'Verifier Hospital', 'VERIFIER-H', 'Africa/Lagos', true, 'verified')`, [ids.hospital, ids.org]);
    await fixture.query(`insert into auth.accounts (id, subject, email, display_name, status) values
      ($1, 'synthetic:verifier-doctor', 'verifier-doctor@example.test', 'Ada Doctor', 'active'),
      ($2, 'synthetic:verifier-support', 'verifier-support@example.test', 'Chidi Support', 'active')`, [ids.doctor, ids.support]);
    await fixture.query(`insert into identity.staff (id, account_id, full_name, email, verification_status, default_role, active)
      values ($1, $2, 'Ada Doctor', 'verifier-doctor@example.test', 'verified', 'doctor', true)`, [ids.doctorStaff, ids.doctor]);
    await fixture.query(`insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
      membership_role, app_role, is_primary, active) values ($1, $2, $3, $4, $5, 'doctor', 'doctor', true, true)`,
    [ids.doctorMembership, ids.doctorStaff, ids.doctor, ids.org, ids.hospital]);
    await fixture.query(`insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason) values
      (gen_random_uuid(), $1, 'doctor', 'facility', $2, $3, 'Verifier role'),
      (gen_random_uuid(), $4, 'platform_admin', 'platform', null, null, 'Verifier support role')`,
    [ids.doctor, ids.doctorMembership, ids.hospital, ids.support]);
    await fixture.query(`update platform.control_settings set enabled = (control_key <> 'maintenance_mode')
      where control_key in ('outreach_organiser_signup_enabled', 'outreach_portal_enabled', 'maintenance_mode')`);
    await fixture.query('commit');
  } finally { fixture.release(); }

  // Identity, as its runtime role.
  Object.assign(process.env, { DATABASE_URL: url(isolated, 'hid_identity_api_runtime'), DATABASE_SSL: 'false',
    CORS_ORIGINS: 'https://outreach.healthidentitydirectory.com', AUTH_MODE: 'local',
    AUTH_SIGNING_SECRET: randomBytes(32).toString('base64url'), AUTH_LOGIN_PEPPER: randomBytes(32).toString('base64url'),
    OTP_HMAC_KEY_B64: Buffer.alloc(32, 7).toString('base64'), CONTACT_LOOKUP_HMAC_KEY_B64: Buffer.alloc(32, 9).toString('base64'),
    IDENTITY_SERVICE_IDENTITY_MODE: 'local-secret', IDENTITY_EHR_INTERNAL_SERVICE_TOKEN: randomBytes(32).toString('base64url') });
  requireIdentity('ts-node').register({ project: join(identityRoot, 'tsconfig.json'), transpileOnly: true });
  requireIdentity('reflect-metadata');
  const loadIdentity = (path) => requireIdentity(join(identityRoot, 'src', path));
  const { DatabaseService } = loadIdentity('database/database.service.ts');
  const { OutreachOrganiserService } = loadIdentity('outreach-organisers/outreach-organiser.service.ts');
  const { OutreachInvitationsService } = loadIdentity('outreach-organisers/outreach-invitations.service.ts');
  const { OutreachOrganisersAdminService } = loadIdentity('outreach-organisers/outreach-organisers-admin.ts');
  const { CurrentStaffContextService } = loadIdentity('auth/current-staff-context.service.ts');
  const { SecurityGuard } = loadIdentity('auth/security.guard.ts');
  const { IdentityController } = loadIdentity('identity/identity.controller.ts');
  const { AuditService: IdentityAudit } = loadIdentity('audit/audit.service.ts');
  const { Reflector } = requireIdentity('@nestjs/core');
  const { OutreachRetentionSweeper } = loadIdentity('outreach-organisers/outreach-retention.sweeper.ts');
  const identityDatabase = new DatabaseService();
  const sent = { codes: [], invitations: [] };
  const notification = {
    deliver: async (input) => { sent.codes.push(input); return { outcome: 'accepted' }; },
    deliverStaffInvitation: async (input) => { sent.invitations.push(input); return { outcome: 'accepted' }; },
  };
  const completion = { publicApplicationNetworkDigest: (network) =>
    createHmac('sha256', 'verifier-network').update(network).digest('hex') };
  const organisers = new OutreachOrganiserService(identityDatabase, notification, completion);
  const invitations = new OutreachInvitationsService(identityDatabase, notification);
  const support = new OutreachOrganisersAdminService(identityDatabase);
  const sweeper = new OutreachRetentionSweeper(identityDatabase);
  const correlationId = () => `outreach-verifier-${randomUUID()}`;
  const staffContext = (subject, accountId, facility, roles) => ({ correlationId: correlationId(),
    facilityId: facility?.facilityId ?? '', membershipId: facility?.membershipId ?? '', purposeOfUse: 'healthcare-operations',
    actor: { kind: 'staff', id: subject, subject, accountId, roles, permissions: [], facilityIds: [], facilities: [],
      authenticationMethod: 'local', ...(facility ? { facility: { id: facility.facilityId, membershipId: facility.membershipId,
        organizationId: facility.organizationId, name: facility.name, roles, permissions: [], isPrimary: true } } : {}) } });
  const supportContext = () => ({ correlationId: correlationId(), purposeOfUse: 'healthcare-operations',
    actor: { kind: 'staff', id: 'synthetic:verifier-support', subject: 'synthetic:verifier-support', accountId: ids.support,
      roles: [], permissions: [], platformPermissions: ['platform.admin.access', 'platform.facility.read',
        'platform.facility.manage', 'platform.facility.unlock'], facilityIds: [], facilities: [], authenticationMethod: 'local' } });
  const details = { phone: '0801 234 5678', kind: 'group', termsVersion: '2026-11-01', acceptTerms: true };

  await step('Identity runs as hid_identity_api_runtime', async () => {
    assert.equal(await identityDatabase.withSystemTransaction(correlationId(), async (client) =>
      (await client.query('select current_user as role')).rows[0].role), 'hid_identity_api_runtime');
  });

  // 1. Public sign-up.
  let cookie;
  let organiser;
  await step('start: 12 arguments, text answer, code emailed', async () => {
    const started = await organisers.start({ ...details, organiserName: 'Bola Organiser', email: 'bola.organiser@example.test',
      groupName: 'Verifier Community Volunteers', turnstileAction: 'outreach-organiser-signup' }, '203.0.113.10', correlationId());
    cookie = started.cookie;
    assert.equal(started.body.accepted, true);
    assert.equal(sent.codes.length, 1);
  });
  await step('verify: a wrong code is counted and refused plainly', () =>
    refuses(organisers.verify(cookie, sent.codes[0].code === '000000' ? '111111' : '000000', correlationId()), { code: 'OTP_INVALID' }));
  await step('resend: too soon after the first code', () =>
    refuses(organisers.resend(cookie, correlationId()), { status: 429, code: 'OTP_RESEND_COOLDOWN' }));
  await step('resend: after the minute, sent to the sign-up\'s own email (the command answers it)', async () => {
    // The minute is moved back as the superuser; Identity itself has no read or write of the sign-up table.
    await db.query(`update identity.outreach_organiser_signups set code_last_sent_at = clock_timestamp() - interval '61 seconds'
      where email = 'bola.organiser@example.test' and status = 'pending'`);
    const resent = await organisers.resend(cookie, correlationId());
    assert.equal(resent.sent, true);
    assert.equal(sent.codes.length, 2);
    assert.equal(sent.codes.at(-1).recipient, 'bola.organiser@example.test');
  });
  await step('verify: the right code (3 arguments)', async () => {
    assert.deepEqual(await organisers.verify(cookie, sent.codes.at(-1).code, correlationId()), { verified: true });
  });
  await step('activate: a very common password is refused and the sign-up stays good', () =>
    refuses(organisers.activate(cookie, { termsVersion: '2026-11-01', acceptTerms: true, password: 'Password1' }, correlationId()),
      { status: 400, code: 'PASSWORD_TOO_COMMON' }));
  await step('activate: account, group and the login\'s email', async () => {
    organiser = await organisers.activate(cookie, { termsVersion: '2026-11-01', acceptTerms: true,
      password: 'a-long-fictional-password' }, correlationId());
    assert.equal(organiser.email, 'bola.organiser@example.test');
    assert.equal(organiser.replayed, false);
  });
  await step('start: an email that already has a login is told to sign in and use "Start an outreach group"', () =>
    refuses(organisers.start({ ...details, organiserName: 'Ada Doctor', email: 'verifier-doctor@example.test',
      groupName: 'Another Group', turnstileAction: 'outreach-organiser-signup' }, '203.0.113.11', correlationId()),
    { status: 409, code: 'OUTREACH_ORGANISER_EMAIL_REGISTERED' }));

  // 2. "Start an outreach group" for the signed-in hospital doctor (owner decision 5).
  const doctorAccount = staffContext('synthetic:verifier-doctor', ids.doctor, null, []);
  let doctorGroup;
  await step('for-my-account: 7 arguments, started, hospital role kept', async () => {
    doctorGroup = await organisers.startForAccount(doctorAccount, { ...details, kind: 'individual', groupName: 'Ada Street Health' });
    assert.equal(doctorGroup.started, true);
    const roles = await db.query(`select role_code, facility_id from auth.account_roles where account_id = $1 and revoked_at is null
      order by role_code`, [ids.doctor]);
    assert.deepEqual(roles.rows.map((row) => [row.role_code, row.facility_id]),
      [['doctor', ids.hospital], ['outreach_organiser', doctorGroup.facilityId]]);
  });
  await step('for-my-account: a second group is refused (already_organiser is not a success)', () =>
    refuses(organisers.startForAccount(doctorAccount, { ...details, groupName: 'Ada Second Group' }),
      { status: 409, code: 'OUTREACH_ORGANISER_ALREADY_RUNNING' }));

  // 3. Invitations.
  const organiserFacility = { facilityId: organiser.facilityId, membershipId: organiser.membershipId,
    organizationId: organiser.organizationId, name: 'Verifier Community Volunteers' };
  const organiserContext = () => staffContext(`outreach-organiser:${organiser.accountId}`, organiser.accountId,
    organiserFacility, ['outreach_organiser']);
  let helperInvitation;
  await step('invite: 4 arguments, created, link emailed', async () => {
    helperInvitation = await invitations.create(organiserContext(), { name: 'Chika Helper', email: 'chika.helper@example.test' });
    assert.equal(helperInvitation.deliveryOutcome, 'accepted');
    assert.equal(sent.invitations.at(-1).invitationId, helperInvitation.invitationId);
    const recorded = await db.query('select dispatched, delivery_outcome from identity.outreach_invitations where id = $1',
      [helperInvitation.invitationId]);
    assert.deepEqual(recorded.rows[0], { dispatched: true, delivery_outcome: 'accepted' });
  });
  await step('invite: the same person again is "already invited" (409)', () =>
    refuses(invitations.create(organiserContext(), { name: 'Chika Helper', email: 'chika.helper@example.test' }),
      { status: 409, code: 'OUTREACH_INVITATION_ALREADY_SENT' }));
  await step('team: list_outreach_team answers members and invitations', async () => {
    const team = await invitations.list(organiserContext());
    assert.equal(team.members.length, 1);
    assert.equal(team.members[0].roleCode, 'outreach_organiser');
    assert.deepEqual(team.invitations.map((row) => row.email), ['chika.helper@example.test']);
  });
  await step('preview: the link shows the group and "new"', async () => {
    const preview = await invitations.preview({ invitationId: helperInvitation.invitationId, token: sent.invitations.at(-1).token },
      '203.0.113.20', correlationId());
    assert.equal(preview.groupName, 'Verifier Community Volunteers');
    assert.equal(preview.accountCase, 'new');
  });
  await step('accept: a very common password is refused and the invitation stays good', () =>
    refuses(invitations.acceptWithPassword({ invitationId: helperInvitation.invitationId, token: sent.invitations.at(-1).token,
      password: 'Password1', turnstileAction: 'outreach-invitation' }, '203.0.113.20', correlationId()),
    { status: 400, code: 'PASSWORD_TOO_COMMON' }));
  await step('accept with a password: 3 arguments, the new login\'s email', async () => {
    const accepted = await invitations.acceptWithPassword({ invitationId: helperInvitation.invitationId,
      token: sent.invitations.at(-1).token, password: 'another-long-fictional-password', turnstileAction: 'outreach-invitation' },
    '203.0.113.20', correlationId());
    assert.equal(accepted.email, 'chika.helper@example.test');
    assert.equal(accepted.facilityId, organiser.facilityId);
  });
  await step('accept signed in: the hospital doctor helps the group with the same login', async () => {
    const invited = await invitations.create(organiserContext(), { name: 'Ada Doctor', email: 'verifier-doctor@example.test' });
    const link = sent.invitations.at(-1);
    const accepted = await invitations.acceptForAccount(doctorAccount, { invitationId: invited.invitationId, token: link.token });
    assert.equal(accepted.facilityId, organiser.facilityId);
  });

  // 4. Support: the list with versions, a stale version, suspension (no check before going live, owner decision Q38).
  let queue;
  await step('list: active groups with their versions and "Unverified organiser" (not a read-only transaction)', async () => {
    queue = (await support.list(supportContext(), 'active')).organisers;
    const names = queue.map((row) => row.displayName).sort();
    assert.deepEqual(names, ['Ada Street Health', 'Verifier Community Volunteers']);
    for (const row of queue) {
      assert(Number.isSafeInteger(row.version) && row.version >= 1);
      assert.equal(row.status, 'active');
      assert.equal(row.label, 'Unverified organiser');
    }
    assert.equal(queue.find((row) => row.organizationId === organiser.organizationId)?.phone, '+2348012345678');
  });
  await step('support: no review command is left (owner decision Q38)', async () => {
    assert.equal(typeof support.review, 'undefined');
    const leftover = await db.query(`select count(*)::int as count from pg_proc procedure
      join pg_namespace namespace on namespace.oid = procedure.pronamespace
      where namespace.nspname = 'identity' and procedure.proname = 'admin_review_outreach_organiser'`);
    assert.equal(leftover.rows[0].count, 0);
  });
  const organiserCampaign = { id: null, version: null };
  // Outreach, as its runtime role.
  Object.assign(process.env, { DATABASE_URL: url(isolated, 'hid_outreach_api_runtime'),
    OUTREACH_IDENTITY_INTERNAL_SERVICE_TOKEN: randomBytes(32).toString('base64url') });
  const loadOutreach = (path) => requireOutreach(join(outreachRoot, 'src', path));
  const { DatabaseService: OutreachDatabase } = loadOutreach('database/database.service.ts');
  const { AuditService } = loadOutreach('audit/audit.service.ts');
  const { OutreachService } = loadOutreach('outreach/outreach.service.ts');
  const { SensitiveTestsService } = loadOutreach('outreach/sensitive-tests.service.ts');
  const outreachDatabase = new OutreachDatabase();
  const outreach = new OutreachService(outreachDatabase, new AuditService(), {
    authorizeExistingPatient: async () => { throw new Error('not used'); } });
  const sensitiveTests = new SensitiveTestsService(outreachDatabase, new AuditService());
  await step('Outreach runs as hid_outreach_api_runtime', async () => {
    const context = { correlationId: correlationId(), facilityId: organiser.facilityId, membershipId: organiser.membershipId,
      purposeOfUse: 'direct-care', actor: { subject: `outreach-organiser:${organiser.accountId}` } };
    assert.equal(await outreachDatabase.withTransaction(context, async (client) =>
      (await client.query('select current_user as role')).rows[0].role), 'hid_outreach_api_runtime');
  });
  const outreachContext = (subject, accountId, facility, roles) => ({ correlationId: correlationId(),
    facilityId: facility.facilityId, membershipId: facility.membershipId, purposeOfUse: 'direct-care',
    actor: { id: subject, subject, accountId, roles, permissions: [], facilityIds: [facility.facilityId], facilities: [],
      authenticationMethod: 'local', facility: { id: facility.facilityId, membershipId: facility.membershipId,
        organizationId: facility.organizationId, name: facility.name, roles, permissions: [], isPrimary: true } } });
  const atOrganiserGroup = () => outreachContext(`outreach-organiser:${organiser.accountId}`, organiser.accountId,
    organiserFacility, ['outreach_organiser']);
  const doctorFacility = { facilityId: doctorGroup.facilityId, membershipId: doctorGroup.membershipId,
    organizationId: doctorGroup.organizationId, name: 'Ada Street Health' };

  await step('campaign: a new group sets its campaign Active at once (owner decision Q38)', async () => {
    const context = () => outreachContext('synthetic:verifier-doctor', ids.doctor, doctorFacility, ['outreach_organiser']);
    const campaign = await outreach.createCampaign({ name: 'Ada Street Day', services: ['registration'],
      startsAt: new Date(Date.now() - 60_000).toISOString() }, context());
    const active = await outreach.updateCampaignStatus(campaign.id, { status: 'active', reason: 'Starting the street day' },
      campaign.rowVersion, context());
    assert.equal(active.status, 'active');
  });
  await step('governance: a group Health ID has not verified reads "unverified" (scalar organiser_status)', async () => {
    assert.equal((await outreach.campaignGovernance(atOrganiserGroup())).organiserStatus, 'unverified');
  });
  await step('suspend: a stale version answers 409', async () => {
    const row = queue.find((entry) => entry.organizationId === organiser.organizationId);
    await refuses(support.suspend(supportContext(), organiser.organizationId, row.version + 5, 'Stale version on purpose'),
      { status: 409, code: 'OUTREACH_ORGANISER_VERSION_CONFLICT' });
  });
  let registrationId;
  await step('registration with consent at a new group (0115\'s consent columns)', async () => {
    const campaign = await outreach.createCampaign({ name: 'Verifier Health Day', services: ['registration'],
      startsAt: new Date(Date.now() - 60_000).toISOString() }, atOrganiserGroup());
    const active = await outreach.updateCampaignStatus(campaign.id, { status: 'active', reason: 'Starting the health day' },
      campaign.rowVersion, atOrganiserGroup());
    organiserCampaign.id = campaign.id;
    organiserCampaign.version = active.rowVersion;
    const registration = await outreach.create({ localCommandId: randomUUID(), temporaryPatientId: `tmp_${randomUUID()}`,
      fullName: 'Dayo Fictional', sex: 'female', ageYears: 12, phone: '+2348098765432', campaignId: campaign.id,
      consent: { textVersion: 'outreach-notice-2026-11-01', language: 'yo', method: 'guardian', guardianName: 'Efe Fictional' } },
    `verifier-${randomUUID()}`, atOrganiserGroup());
    registrationId = registration.id;
    const consent = await db.query(`select facility_id, captured_by_account_id, captured_by_membership_id, guardian_name
      from outreach.registration_consents where registration_case_id = $1`, [registrationId]);
    assert.deepEqual(consent.rows[0], { facility_id: organiser.facilityId, captured_by_account_id: organiser.accountId,
      captured_by_membership_id: organiser.membershipId, guardian_name: 'Efe Fictional' });
  });
  const memberOf = async (campaignId, membershipId) => (await db.query(`select member.role from outreach.campaign_members member
    where member.campaign_id = $1 and member.membership_id = $2`, [campaignId, membershipId])).rows.map((row) => row.role);
  await step('volunteers: a new campaign has everyone who accepted, and adding one by hand answers 409 (0178)', async () => {
    const team = (await db.query(`select member.role, count(*)::int as count from outreach.campaign_members member
      where member.campaign_id = $1 group by member.role order by member.role`, [organiserCampaign.id])).rows;
    assert.deepEqual(team, [{ role: 'admin', count: 1 }, { role: 'enumerator', count: 2 }]);
    const helper = (await db.query(`select member.membership_id from outreach.campaign_members member
      where member.campaign_id = $1 and member.role = 'enumerator' limit 1`, [organiserCampaign.id])).rows[0].membership_id;
    await refuses(outreach.addCampaignMember(organiserCampaign.id, { membershipId: helper, role: 'health_worker' }, atOrganiserGroup()),
      { status: 409, code: 'OUTREACH_CAMPAIGN_MEMBER_EXISTS' });
  });
  const invitedLink = async (n) => {
    const invited = await invitations.create(organiserContext(), { name: `Race Helper ${n}`, email: `race.helper.${n}@example.test` });
    return { invitationId: invited.invitationId, token: sent.invitations.at(-1).token,
      password: 'another-long-fictional-password', turnstileAction: 'outreach-invitation' };
  };
  const newCampaign = (name) => outreach.createCampaign({ name, services: ['registration'],
    startsAt: new Date(Date.now() - 60_000).toISOString() }, atOrganiserGroup());
  await step('volunteers: a campaign created while an acceptance is not committed waits for it and has the volunteer (0178)', async () => {
    const link = await invitedLink('held');
    const hash = `$argon2id$v=19$m=65536,t=3,p=1$c3ludGhldGljc2FsdA$${'A'.repeat(43)}`;
    const accepting = await db.connect();
    let creating;
    let membershipId;
    try {
      await accepting.query('begin');
      // As the link's own command does it, with the token's stored digest read by the superuser.
      await accepting.query(`select set_config('app.actor_subject', 'system:auth', true), set_config('app.correlation_id', $1, true)`,
        [correlationId()]);
      membershipId = (await accepting.query(`select membership_id from identity.accept_outreach_invitation_with_password($1,
        (select link_token_hmac from identity.outreach_invitations where id = $1), $2)`, [link.invitationId, hash])).rows[0].membership_id;
      let settled = false;
      creating = newCampaign('Held Health Day').finally(() => { settled = true; });
      creating.catch(() => undefined);
      await new Promise((settle) => { setTimeout(settle, 400); });
      assert.equal(settled, false, 'the campaign did not wait for the acceptance');
      await accepting.query('commit');
    } finally {
      await accepting.query('rollback').catch(() => undefined);
      accepting.release();
    }
    assert.deepEqual(await memberOf((await creating).id, membershipId), ['enumerator']);
  });
  await step('volunteers: 8 acceptances and 8 new campaigns at the same moment, and nobody is left out of any (0178)', async () => {
    const links = [];
    for (let n = 0; n < 8; n += 1) links.push(await invitedLink(n));
    const results = await Promise.all(links.flatMap((link, n) => [
      invitations.acceptWithPassword(link, `203.0.113.${30 + n}`, correlationId()), newCampaign(`Race Health Day ${n}`)]));
    const joined = results.filter((_, index) => index % 2 === 0);
    const campaigns = results.filter((_, index) => index % 2 === 1);
    for (const campaign of campaigns) {
      for (const volunteer of joined) assert.deepEqual(await memberOf(campaign.id, volunteer.membershipId), ['enumerator']);
    }
    const failures = await db.query(`select count(*)::int as count from audit.events
      where action = 'outreach.campaign.member-added' and outcome = 'failure'`);
    assert.equal(failures.rows[0].count, 0);
  });
  // A campaign is closed but not committed while a volunteer accepts: the acceptance waits for it and stays out of it.
  const acceptWhileClosing = async (n, database, context, close) => {
    const closing = await newCampaign(`Closing Health Day ${n}`);
    const staying = await newCampaign(`Staying Health Day ${n}`);
    const link = await invitedLink(`closing${n}`);
    let accepting;
    await database.withTransaction(context, async (client) => {
      await close(client, closing);
      accepting = invitations.acceptWithPassword(link, `203.0.113.${50 + n}`, correlationId());
      accepting.catch(() => undefined);
      let waiting = 0;
      for (let attempt = 0; attempt < 100 && waiting === 0; attempt += 1) {
        await new Promise((settle) => { setTimeout(settle, 50); });
        waiting = (await db.query(`select count(*)::int as count from pg_stat_activity
          where datname = current_database() and wait_event_type = 'Lock'
            and query like '%accept_outreach_invitation_with_password%'`)).rows[0].count;
      }
      assert.equal(waiting, 1, 'the acceptance did not wait for the campaign being closed');
    });
    const { membershipId } = await accepting;
    assert.equal((await db.query('select status from outreach.campaigns where id = $1', [closing.id])).rows[0].status, 'closed');
    assert.deepEqual(await memberOf(closing.id, membershipId), []);
    assert.deepEqual(await memberOf(staying.id, membershipId), ['enumerator']);
    const written = await db.query(`select
        (select count(*)::int from outreach.campaign_events where campaign_id = $1 and details ->> 'membershipId' = $3::text) as events,
        (select count(*)::int from audit.events where resource_id = $1::text and details ->> 'membershipId' = $3::text) as audited,
        (select count(*)::int from audit.events where action = 'outreach.campaign.member-added' and outcome = 'failure'
           and facility_id = $2) as failures`, [closing.id, organiser.facilityId, membershipId]);
    assert.deepEqual(written.rows[0], { events: 0, audited: 0, failures: 0 });
  };
  await step('volunteers: accepting while the organiser closes a campaign adds them to the open ones only (0178)', () =>
    acceptWhileClosing(1, outreachDatabase, atOrganiserGroup(), async (client, campaign) => {
      // As updateCampaignStatus does it.
      await client.query('select * from outreach.campaigns where id = $1 for update', [campaign.id]);
      await client.query(`update outreach.campaigns set status = 'closed', row_version = row_version + 1 where id = $1`, [campaign.id]);
    }));
  await step('volunteers: accepting while support closes a campaign adds them to the open ones only (0178)', () =>
    acceptWhileClosing(2, identityDatabase, supportContext(), async (client, campaign) => {
      assert.equal((await client.query('select identity.admin_close_outreach_campaign($1, $2, $3) as result',
        [campaign.id, campaign.rowVersion, 'The health day is over'])).rows[0].result, 'closed');
    }));
  // 0179: the organiser ends a volunteer's access.
  const volunteer = async (n) => {
    const { rows: [row] } = await db.query(`select account.id as account_id, account.subject, membership.id as membership_id,
        membership.active, membership.updated_at from auth.accounts account
      join identity.staff_facility_memberships membership on membership.account_id = account.id and membership.facility_id = $2
      where account.email = $1`, [`race.helper.${n}@example.test`, organiser.facilityId]);
    const facility = { ...organiserFacility, membershipId: row.membership_id };
    return { ...row, outreach: () => outreachContext(row.subject, row.account_id, facility, ['outreach_volunteer']),
      signedIn: () => staffContext(row.subject, row.account_id, undefined, []) };
  };
  const remove = (person, reason) => invitations.removeMember(organiserContext(), person.membership_id, reason);
  // The volunteer opens a new link signed in with the login they have.
  const invitedAgain = async (n) => {
    const link = await invitedLink(n);
    return { invitationId: link.invitationId, token: link.token };
  };
  const registerAs = (person, campaignId, name = 'Musa Fictional') => outreach.create({ localCommandId: randomUUID(),
    temporaryPatientId: `tmp_${randomUUID()}`, fullName: name, sex: 'male', ageYears: 41, phone: '+2348098765433', campaignId,
    consent: { textVersion: 'outreach-notice-2026-11-01', language: 'yo', method: 'self_ticked' } }, `verifier-${randomUUID()}`,
  person.outreach());
  const held = async (work, meanwhile, begin = 'begin') => {
    // work() runs in a transaction kept open while meanwhile() starts; answers whether that waited, and both results.
    const client = await db.connect();
    try {
      await client.query(begin);
      const first = await work(client);
      let settled = false;
      const second = meanwhile().finally(() => { settled = true; });
      second.catch(() => undefined);
      await new Promise((settle) => { setTimeout(settle, 400); });
      const waited = !settled;
      await client.query('commit');
      return { first, waited, second: await second };
    } finally {
      await client.query('rollback').catch(() => undefined);
      client.release();
    }
  };
  const asSession = (client, subject, facilityId, membershipId) => client.query(`select set_config('app.actor_subject', $1, true),
    set_config('app.facility_id', $2, true), set_config('app.membership_id', $3, true), set_config('app.correlation_id', $4, true),
    set_config('app.purpose_of_use', 'healthcare-operations', true)`, [subject, facilityId, membershipId, correlationId()]);
  const staffContexts = new CurrentStaffContextService(identityDatabase);
  let openCampaign;
  await step('remove: a volunteer who was registering people reaches nothing at the next request; the record stays (0179)', async () => {
    const campaign = await newCampaign('Removal Health Day');
    openCampaign = (await outreach.updateCampaignStatus(campaign.id, { status: 'active', reason: 'Starting the health day' },
      campaign.rowVersion, atOrganiserGroup())).id;
    const person = await volunteer(0);
    const registered = await registerAs(person, openCampaign);
    const seen = async () => (await outreach.list(person.outreach(), { campaignId: openCampaign })).length;
    assert.equal(await seen(), 1);
    const first = await remove(person, 'Moved to another town');
    assert.deepEqual({ ...first, endedAt: typeof first.endedAt }, { membershipId: person.membership_id, status: 'ended',
      endedAt: 'string', campaignsHandedOver: 0 });
    assert.deepEqual(await remove(person), first);
    // Identity, which Outreach asks on every request: a login with no place of work, so no group and no permission.
    const context = await staffContexts.resolve(person.subject, 'local', undefined, undefined, { product: 'outreach' });
    assert.equal(context.accountOnly, true);
    assert.deepEqual([context.facilities, context.permissions], [[], []]);
    // And the database, were Outreach to run the request all the same.
    await assert.rejects(registerAs(person, openCampaign), (error) => {
      assert.equal(error.status, 403, `${error?.code} ${error?.message}`); return true;
    });
    assert.equal(await seen(), 0);
    assert.deepEqual(await outreach.listCampaigns(person.outreach()), []);
    await refuses(outreach.get(registered.id, person.outreach()), { status: 404 });
    const kept = (await db.query('select created_by_membership_id from outreach.registration_cases where id = $1', [registered.id])).rows;
    assert.deepEqual(kept, [{ created_by_membership_id: person.membership_id }]);
    const team = await invitations.list(organiserContext());
    assert.equal(team.members.find((member) => member.membershipId === person.membership_id).status, 'ended');
  });
  await step('remove: the person themself, an organiser and someone else\'s member are refused (0179)', async () => {
    await refuses(remove({ membership_id: organiser.membershipId }), { status: 409, code: 'OUTREACH_TEAM_MEMBER_ORGANISER' });
    await refuses(remove({ membership_id: doctorGroup.membershipId }), { status: 404, code: 'OUTREACH_TEAM_MEMBER_NOT_FOUND' });
  });
  await step('return: the used link stays closed, the password way asks to sign in, and signed in they are back (0179)', async () => {
    const person = await volunteer(0);
    const link = await invitedLink(0);
    await refuses(invitations.acceptWithPassword(link, '203.0.113.60', correlationId()),
      { status: 409, code: 'OUTREACH_INVITATION_SIGN_IN_REQUIRED' });
    const accepted = await invitations.acceptForAccount(person.signedIn(), { invitationId: link.invitationId, token: link.token });
    assert.equal(accepted.membershipId, person.membership_id);
    await registerAs(await volunteer(0), openCampaign, 'Amina Fictional');
    await remove(person);
    await refuses(invitations.acceptForAccount(person.signedIn(), { invitationId: link.invitationId, token: link.token }),
      { status: 409, code: 'OUTREACH_INVITATION_ALREADY_ACCEPTED' });
    assert.equal((await volunteer(0)).active, false);
  });
  await step('remove: a campaign created while a removal is not committed waits for it and leaves the person out (0179)', async () => {
    const person = await volunteer(1);
    const { waited, second } = await held(async (client) => {
      await asSession(client, `outreach-organiser:${organiser.accountId}`, organiser.facilityId, organiser.membershipId);
      await client.query('select * from identity.end_outreach_team_membership($1, null)', [person.membership_id]);
    }, () => newCampaign('Held Removal Day'));
    assert.equal(waited, true, 'the campaign did not wait for the removal');
    assert.deepEqual(await memberOf(second.id, person.membership_id), []);
  });
  await step('remove: sent while the person\'s acceptance is not committed, it waits and still ends it (0179)', async () => {
    const person = await volunteer(1);
    const link = await invitedAgain(1);
    const { waited, second } = await held(async (client) => {
      await asSession(client, person.subject, '', '');
      const { rows: [row] } = await client.query(`select result from identity.accept_outreach_invitation_for_account($1,
        (select link_token_hmac from identity.outreach_invitations where id = $1))`, [link.invitationId]);
      assert.equal(row.result, 'ready');
    }, () => remove(person));
    assert.equal(waited, true, 'the removal did not wait for the acceptance');
    assert.equal(second.status, 'ended');
    const after = await volunteer(1);
    assert.equal(after.active, false);
    assert(after.updated_at > person.updated_at, 'the removal answered the earlier end');
  });
  await step('remove: twice at the same moment ends it once (0179)', async () => {
    const person = await volunteer(2);
    const answers = await Promise.all([remove(person), remove(person), remove(person)]);
    assert.equal(new Set(answers.map((answer) => answer.endedAt)).size, 1);
    const rows = await db.query(`select count(*)::int as count from audit.events where action = 'identity.outreach-team.end'
      and resource_id = $1`, [person.membership_id]);
    assert.equal(rows.rows[0].count, 1);
  });
  await step('remove: the two only admins of a campaign at the same moment, and the organiser is its admin, a closed one\'s too (0179)', async () => {
    const campaign = await newCampaign('Two Admins Day');
    const pair = [await volunteer(3), await volunteer(4)];
    for (const person of pair) {
      await support.appointCampaignAdmin(supportContext(), campaign.id,
        { membershipId: person.membership_id, reason: 'Fictional appointment for the check' });
    }
    await db.query('delete from outreach.campaign_members where campaign_id = $1 and membership_id = $2', [campaign.id, organiser.membershipId]);
    // A closed one too, which only the first of them runs.
    const over = await newCampaign('Closed Admin Day');
    await support.appointCampaignAdmin(supportContext(), over.id,
      { membershipId: pair[0].membership_id, reason: 'Fictional appointment for the check' });
    await support.closeCampaign(supportContext(), over.id, Number((await db.query('select row_version from outreach.campaigns where id = $1',
      [over.id])).rows[0].row_version), 'The health day is over');
    await db.query('delete from outreach.campaign_members where campaign_id = $1 and membership_id = $2', [over.id, organiser.membershipId]);
    const answers = await Promise.all(pair.map((person) => remove(person)));
    assert.deepEqual(await memberOf(over.id, organiser.membershipId), ['admin']);
    assert.equal(answers.reduce((sum, answer) => sum + answer.campaignsHandedOver, 0), 2);
    assert.deepEqual(await memberOf(campaign.id, organiser.membershipId), ['admin']);
    for (const person of pair) assert.deepEqual(await memberOf(campaign.id, person.membership_id), ['enumerator']);
  });
  await step('remove: while the person is saving, each save is stored or refused, and none is stored later (0179)', async () => {
    const person = await volunteer(5);
    const saves = Array.from({ length: 10 }, (_, n) => new Promise((settle) => { setTimeout(settle, n * 12); })
      .then(() => registerAs(person, openCampaign, `Saver ${n}`)).then(() => 'stored', (error) => `${error?.status} ${error?.code}`));
    const removal = new Promise((settle) => { setTimeout(settle, 60); }).then(() => remove(person));
    const outcomes = await Promise.all(saves);
    await removal;
    const stored = outcomes.filter((outcome) => outcome === 'stored').length;
    assert(outcomes.every((outcome) => outcome === 'stored' || outcome.startsWith('403 ')), JSON.stringify(outcomes));
    const rows = await db.query('select count(*)::int as count from outreach.registration_cases where created_by_membership_id = $1',
      [person.membership_id]);
    assert.equal(rows.rows[0].count, stored);
    await assert.rejects(registerAs(person, openCampaign), (error) => error.status === 403);
  });
  await step('remove: a save already under way when the removal commits is stored whole, and the next is refused (0179)', async () => {
    const person = await volunteer(6);
    // SERIALIZABLE, as Outreach saves: the save sees the group as it was when it started.
    const { first, waited } = await held(async (client) => {
      await client.query('set local role hid_outreach_api_runtime');
      await asSession(client, person.subject, organiser.facilityId, person.membership_id);
      await client.query(`select set_config('app.purpose_of_use', 'direct-care', true)`);
      const id = randomUUID();
      await client.query(`insert into outreach.registration_cases (id, facility_id, created_by_account_id, created_by_membership_id,
        local_command_id, temporary_patient_id, full_name, sex, age_years, phone, campaign_id)
        values ($1, $2, $3, $4, gen_random_uuid(), 'tmp_' || gen_random_uuid(), 'Held Fictional', 'female', 33, '+2348098765434', $5)`,
      [id, organiser.facilityId, person.account_id, person.membership_id, openCampaign]);
      await client.query(`insert into outreach.registration_consents (registration_case_id, facility_id, consent_text_version,
        language, method, captured_by_account_id, captured_by_membership_id) values ($1, $2, 'outreach-notice-2026-11-01', 'yo',
        'self_ticked', $3, $4)`, [id, organiser.facilityId, person.account_id, person.membership_id]);
      return id;
    }, () => remove(person), 'begin isolation level serializable');
    assert.equal(waited, false, 'the removal waited for the save');
    const kept = await db.query('select created_by_membership_id from outreach.registration_cases where id = $1', [first]);
    assert.deepEqual(kept.rows, [{ created_by_membership_id: person.membership_id }]);
    assert.equal((await db.query('select count(*)::int as count from outreach.registration_consents where registration_case_id = $1',
      [first])).rows[0].count, 1);
    await assert.rejects(registerAs(person, openCampaign), (error) => error.status === 403);
  });
  // What Identity answers a person's phone: its real guard, on the route Outreach asks for every request, with the
  // person's standing read from the database as it is at that moment.
  const answersPhone = async (person, facilityId, route = 'authorizeOutreach') => {
    const tokens = { verify: async () => ({ claims: {},
      actor: await staffContexts.resolve(person.subject, 'local', randomUUID(), undefined, { product: 'outreach' }) }) };
    const guard = new SecurityGuard(new Reflector(), tokens, new IdentityAudit(identityDatabase), identityDatabase);
    const headers = { authorization: 'Bearer synthetic', 'x-facility-id': facilityId };
    const request = { method: 'POST', correlationId: correlationId(), ip: '203.0.113.61', route: { path: '/verifier' }, cookies: {},
      header: (name) => headers[name.toLowerCase()] };
    return guard.canActivate({ switchToHttp: () => ({ getRequest: () => request }), getClass: () => IdentityController,
      getHandler: () => IdentityController.prototype[route] }).then(() => 'allowed', (error) => `${error.status} ${error.code}`);
  };
  const ENDED = '401 OUTREACH_MEMBERSHIP_ENDED';
  await step('phone: a removed person who works nowhere else gets 401 at that group, and 403 anywhere else (0179)', async () => {
    const person = await volunteer(6);
    assert.equal(person.active, false);
    assert.equal(await answersPhone(person, organiser.facilityId), ENDED);
    assert.equal(await answersPhone(person, doctorGroup.facilityId), '403 NO_ACTIVE_FACILITY_MEMBERSHIP');
    assert.equal(await answersPhone(person, ids.hospital), '403 NO_ACTIVE_FACILITY_MEMBERSHIP');
    assert.equal(await answersPhone(person, organiser.facilityId, 'authorizeOutreachPatient'), '403 NO_ACTIVE_FACILITY_MEMBERSHIP');
    const denied = await db.query(`select count(*)::int as count from audit.events where action = 'auth.authorization.denied'
      and actor_account_id = $1 and outcome = 'denied'`, [person.account_id]);
    assert.equal(denied.rows[0].count, 4);
  });
  await step('phone: a removed person who helps a second group gets 401 at the first and works on at the second (0179)', async () => {
    const person = await volunteer(7);
    const invited = await invitations.create(staffContext('synthetic:verifier-doctor', ids.doctor, doctorFacility, ['outreach_organiser']),
      { name: 'Race Helper 7', email: 'race.helper.7@example.test' });
    await invitations.acceptForAccount(person.signedIn(), { invitationId: invited.invitationId, token: sent.invitations.at(-1).token });
    assert.equal(await answersPhone(person, organiser.facilityId), 'allowed');
    await remove(person);
    assert.equal(await answersPhone(person, organiser.facilityId), ENDED);
    assert.equal(await answersPhone(person, doctorGroup.facilityId), 'allowed');
    assert.equal(await answersPhone(person, ids.hospital), '403 FACILITY_ACCESS_DENIED');
  });
  await step('phone: a removed person who works at a hospital gets 401 at the group and keeps the hospital (0179)', async () => {
    const person = await volunteer('held');
    // An administrator there, whose sign-in opens outreach. too (a doctor's does not, so Identity ends it with 401 already).
    const hospitalMembership = randomUUID();
    const hiring = await db.connect();
    try {
      await hiring.query('begin');
      await hiring.query('set local session_replication_role = replica');
      await hiring.query(`insert into identity.staff_facility_memberships (id, staff_id, account_id, organization_id, facility_id,
        membership_role, app_role, is_primary, active) select $1, staff.id, staff.account_id, $2, $3, 'org_admin', 'org_admin', false, true
          from identity.staff staff where staff.account_id = $4`, [hospitalMembership, ids.org, ids.hospital, person.account_id]);
      await hiring.query(`insert into auth.account_roles (id, account_id, role_code, scope_type, membership_id, facility_id, grant_reason)
        values (gen_random_uuid(), $1, 'org_admin', 'facility', $2, $3, 'Verifier role')`, [person.account_id, hospitalMembership, ids.hospital]);
      await hiring.query('commit');
    } finally { hiring.release(); }
    assert.equal(await answersPhone(person, organiser.facilityId), 'allowed');
    await remove(person);
    assert.equal(await answersPhone(person, organiser.facilityId), ENDED);
    assert.equal(await answersPhone(person, ids.hospital), 'allowed');
    assert.equal(await answersPhone(person, doctorGroup.facilityId), '403 FACILITY_ACCESS_DENIED');
  });
  // An entry as the phone keeps it: one body and one key, sent again unchanged until it is answered.
  const onPhone = (person, name) => {
    const body = { localCommandId: randomUUID(), temporaryPatientId: `tmp_${randomUUID()}`, fullName: name, sex: 'female', ageYears: 29,
      phone: '+2348098765435', campaignId: openCampaign,
      consent: { textVersion: 'outreach-notice-2026-11-01', language: 'yo', method: 'self_ticked' } };
    const key = `phone-${randomUUID()}`;
    return { body, send: () => outreach.create(body, key, person.outreach()) };
  };
  const comesBack = async (n) => {
    await invitations.acceptForAccount((await volunteer(n)).signedIn(), await invitedAgain(n));
    assert.equal(await answersPhone(await volunteer(n), organiser.facilityId), 'allowed');
  };
  await step('phone: removed with entries waiting and invited again, each arrives once with the same "Recorded by" (0179)', async () => {
    const person = await volunteer('closing1');
    const [arrived, waiting, another] = ['Arrived', 'Waiting', 'Another'].map((name) => onPhone(person, `${name} Fictional`));
    // The first arrived, but the phone did not get the answer, so it is still waiting there with the two others.
    const first = await arrived.send();
    await remove(person);
    assert.equal(await answersPhone(person, organiser.facilityId), ENDED);
    for (const entry of [arrived, waiting, another]) await assert.rejects(entry.send(), (error) => [403, 404].includes(error.status));
    await comesBack('closing1');
    const sent = [];
    for (const entry of [arrived, waiting, another]) sent.push(await entry.send());
    assert.equal(sent[0].id, first.id);
    assert.equal((await waiting.send()).id, sent[1].id);
    const rows = await db.query(`select local_command_id, created_by_account_id, created_by_membership_id from outreach.registration_cases
      where local_command_id = any($1::uuid[])`, [[arrived, waiting, another].map((entry) => entry.body.localCommandId)]);
    assert.equal(rows.rows.length, 3);
    assert.equal(new Set(rows.rows.map((row) => row.local_command_id)).size, 3);
    for (const row of rows.rows) {
      assert.deepEqual([row.created_by_account_id, row.created_by_membership_id], [person.account_id, person.membership_id]);
    }
    const names = (await outreach.listCampaignStaff(openCampaign, atOrganiserGroup())).people
      .filter((entry) => entry.membershipId === person.membership_id).map((entry) => entry.name);
    assert.deepEqual(names, ['Race Helper closing1']);
  });
  await step('phone: removed between a registration and its sensitive results, which wait and arrive later (0179)', async () => {
    const person = await volunteer('closing2');
    const registered = await onPhone(person, 'Between Fictional').send();
    const key = `phone-${randomUUID()}`;
    const results = () => sensitiveTests.save(registered.id, { tests: [{ test: 'syphilis', result: 'reactive', consented: true }] },
      undefined, key, person.outreach());
    const stored = async () => (await db.query(`select test, result, version::int, recorded_by_membership_id
      from outreach.registration_sensitive_tests where registration_case_id = $1`, [registered.id])).rows;
    await remove(person);
    assert.equal(await answersPhone(person, organiser.facilityId), ENDED);
    await refuses(results(), { status: 404, code: 'OUTREACH_REGISTRATION_NOT_FOUND' });
    // The organiser sees the person, without results.
    assert.equal((await outreach.get(registered.id, atOrganiserGroup())).fullName, 'Between Fictional');
    assert.deepEqual(await stored(), []);
    await comesBack('closing2');
    assert.equal((await results()).status, 201);
    assert.equal((await results()).status, 200);
    assert.deepEqual(await stored(), [{ test: 'syphilis', result: 'reactive', version: 1, recorded_by_membership_id: person.membership_id }]);
  });
  await step('return and remove: 6 returns, 6 removals and 6 new campaigns at the same moment (0179)', async () => {
    const back = [];
    for (let n = 0; n < 6; n += 1) back.push({ person: await volunteer(n), link: await invitedAgain(n) });
    const campaigns = [];
    await Promise.all(back.flatMap(({ person, link }, n) => [
      invitations.acceptForAccount(person.signedIn(), link), remove(person),
      newCampaign(`Return Health Day ${n}`).then((campaign) => campaigns.push(campaign.id))]));
    // Whoever ended up in the group is in every campaign made after they came back; whoever is out works in none.
    for (let n = 0; n < 6; n += 1) {
      const person = await volunteer(n);
      if (person.active) {
        for (const id of campaigns) assert.deepEqual(await memberOf(id, person.membership_id), ['enumerator']);
      } else {
        assert.deepEqual(await outreach.listCampaigns(person.outreach()), []);
        await assert.rejects(registerAs(person, openCampaign), (error) => error.status === 403);
      }
    }
    const { rows: [{ count }] } = await db.query(`select count(*)::int as count from identity.staff_facility_memberships membership
      where membership.facility_id = $1 and membership.active is distinct from exists (select 1 from auth.account_roles assignment
        where assignment.membership_id = membership.id and assignment.revoked_at is null)`, [organiser.facilityId]);
    assert.equal(count, 0, 'a membership and its role disagree');
    const { rows: [{ deadlocks }] } = await db.query('select deadlocks::int from pg_stat_database where datname = current_database()');
    assert.equal(deadlocks, 0);
  });
  await step('support: appoint and close a campaign (identity.admin_* answering text)', async () => {
    const helper = await db.query(`select membership.id from identity.staff_facility_memberships membership
      join auth.accounts account on account.id = membership.account_id
      where account.email = 'chika.helper@example.test' and membership.facility_id = $1`, [organiser.facilityId]);
    const appointed = await support.appointCampaignAdmin(supportContext(), organiserCampaign.id,
      { membershipId: helper.rows[0].id, reason: 'The only admin cannot come' });
    assert.equal(appointed.alreadyAdmin, false);
    const version = Number((await db.query('select row_version from outreach.campaigns where id = $1', [organiserCampaign.id]))
      .rows[0].row_version);
    const closed = await support.closeCampaign(supportContext(), organiserCampaign.id, version, 'The health day has ended');
    assert.equal(closed.alreadyClosed, false);
  });
  await step('retention: a registration kept past its year is redacted by the identity-api sweeper', async () => {
    const backdate = await db.connect();
    try {
      await backdate.query('begin');
      await backdate.query('set local session_replication_role = replica');
      await backdate.query(`update outreach.campaigns set closed_at = clock_timestamp() - interval '366 days' where id = $1`,
        [organiserCampaign.id]);
      await backdate.query('commit');
    } finally { backdate.release(); }
    assert.equal(await sweeper.runOnce(), 1);
    const row = (await db.query('select full_name, phone from outreach.registration_cases where id = $1', [registrationId])).rows[0];
    assert.deepEqual(row, { full_name: '[redacted]', phone: null });
    assert.equal(await sweeper.runOnce(), 0);
  });
  await step('suspend: the doctor\'s group with its version; its outreach role ends, the hospital role stays', async () => {
    const row = (await support.list(supportContext(), 'active')).organisers
      .find((entry) => entry.organizationId === doctorGroup.organizationId);
    const suspended = await support.suspend(supportContext(), doctorGroup.organizationId, row.version, 'Reported for a fictional reason');
    assert.equal(suspended.status, 'suspended');
    assert.equal(suspended.label, 'Paused');
    const paused = (await support.list(supportContext(), 'suspended')).organisers.map((entry) => entry.organizationId);
    assert.deepEqual(paused, [doctorGroup.organizationId]);
    assert.equal((await support.list(supportContext(), 'active')).organisers
      .some((entry) => entry.organizationId === doctorGroup.organizationId), false);
    const roles = await db.query(`select role_code from auth.account_roles where account_id = $1 and revoked_at is null
      order by role_code`, [ids.doctor]);
    assert.deepEqual(roles.rows.map((entry) => entry.role_code), ['doctor', 'outreach_volunteer']);
  });
  await step('for-my-account: the suspended organiser cannot start a new group (403)', () =>
    refuses(organisers.startForAccount(doctorAccount, { ...details, phone: '0809 876 5432', groupName: 'Ada Fresh Start' }),
      { status: 403, code: 'OUTREACH_ORGANISER_SUSPENDED' }));
  await identityDatabase.onApplicationShutdown?.();
  await outreachDatabase.onApplicationShutdown?.();
} finally {
  await db.end();
  // The services' pools close their sockets after end() resolves; wait for them (up to 5 s) so the forced drop does
  // not terminate a closing connection, which pg reports as an unhandled error.
  for (let attempt = 0; attempt < 50; attempt += 1) {
    const open = await adminPool.query('select count(*)::int as count from pg_stat_activity where datname = $1', [isolated]);
    if (open.rows[0].count === 0) break;
    await new Promise((settle) => { setTimeout(settle, 100); });
  }
  await adminPool.query(`drop database if exists ${isolated} with (force)`).catch(() => undefined);
  await adminPool.end();
}
process.stdout.write(`\n${passed} passed, ${failures} failed\n`);
process.exit(failures === 0 ? 0 : 1);
