import { inspect } from 'node:util';
import { plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import { Logger } from '@nestjs/common';
import { requestDigest } from '../common/idempotency';
import type { DataAccessContext } from '../common/request-context';
import { CreateRegistrationCaseDto, normalizeOutreachPhone } from './dto/create-registration-case.dto';
import { OutreachService } from './outreach.service';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { holdsCommunityHealthWorker, isOutreachTenant, OUTREACH_TENANT_RULE_CODES, outreachRuleProblem }
  from './outreach-tenant';

// Fictional test data only.
const ids = {
  facility: '223e4567-e89b-42d3-a456-426614174001',
  account: '223e4567-e89b-42d3-a456-426614174002',
  membership: '223e4567-e89b-42d3-a456-426614174003',
  case: '223e4567-e89b-42d3-a456-426614174004',
  patient: '223e4567-e89b-42d3-a456-426614174005',
  command: '223e4567-e89b-42d3-a456-426614174006',
  campaign: '223e4567-e89b-42d3-a456-426614174008',
};

function contextWithRoles(roles: string[]): DataAccessContext {
  return {
    correlationId: 'correlation-tenant-1', facilityId: ids.facility, membershipId: ids.membership,
    purposeOfUse: 'direct-care', actor: {
      id: 'staff:volunteer', subject: 'staff:volunteer', accountId: ids.account, authenticationMethod: 'local',
      roles, permissions: ['outreach.registration.write'], facilityIds: [ids.facility], facilities: [],
      facility: { id: ids.facility, membershipId: ids.membership, organizationId: ids.facility,
        name: 'Synthetic Community Volunteers', roles, permissions: ['outreach.registration.write'], isPrimary: true },
    },
  };
}
/**
 * A membership as identity-api answers it after SX-4 added a role (CHW-1):
 * `roles` from the two role columns, which the add leaves alone, the
 * permissions of every active grant, and the grants' role codes in
 * `grantedRoles`. This is the shape the database gives a cashier who was
 * given community_health_worker (facility-staff-roles' member 6, release J
 * order): roles ['cashier'], billing and outreach codes.
 */
function contextWithGrants(roles: string[], grantedRoles: string[], permissions: string[]): DataAccessContext {
  const context = contextWithRoles(roles);
  const facility = { ...context.actor.facility!, permissions, grantedRoles };
  return { ...context, actor: { ...context.actor, permissions, facility, facilities: [facility] } };
}
const OUTREACH_CODES = ['outreach.campaign.read', 'outreach.registration.read', 'outreach.registration.write'];
const cashierGivenWorker = contextWithGrants(['cashier'], ['cashier', 'community_health_worker'],
  ['billing.bill.create', 'billing.bill.read', 'billing.catalogue.read', 'billing.payment.record', 'billing.shift.own',
    ...OUTREACH_CODES]);
const billingOfficerGivenWorker = contextWithGrants(['billing_officer'], ['billing_officer', 'community_health_worker'],
  ['billing.bill.read', 'billing.payment.record', ...OUTREACH_CODES]);
const tenant = contextWithRoles(['outreach_volunteer']);
const hospital = contextWithRoles(['nurse']);
const consent = { textVersion: 'outreach-notice-2026-11-01', language: 'yo' as const, method: 'verbal_read_aloud' as const };
const input = { localCommandId: ids.command, temporaryPatientId: 'tmp_223e4567-e89b-42d3-a456-426614174007',
  fullName: 'Ada Fictional', sex: 'female' as const, ageYears: 32, campaignId: ids.campaign };
const row = { id: ids.case, facility_id: ids.facility, campaign_id: ids.campaign, local_command_id: ids.command,
  temporary_patient_id: input.temporaryPatientId, status: 'identity_resolution_pending' as const,
  full_name: input.fullName, sex: input.sex, age_years: 32, phone: '+2348012345678', operational_notes: null,
  resolved_patient_id: null, resolution_kind: null, row_version: '1', created_at: new Date(), updated_at: new Date() };
const activeCampaign = { status: 'active', services: ['registration'], starts_at: new Date(Date.now() - 60_000),
  ends_at: new Date(Date.now() + 60_000) };

describe('Outreach group rules (open sign-up on outreach.)', () => {
  const audit = { recordWithClient: jest.fn() };
  const identity = { authorizeExistingPatient: jest.fn() };
  beforeEach(() => jest.clearAllMocks());

  it('reads an outreach group from its membership roles only', () => {
    expect(isOutreachTenant(tenant)).toBe(true);
    expect(isOutreachTenant(contextWithRoles(['outreach_organiser']))).toBe(true);
    expect(isOutreachTenant(hospital)).toBe(false);
    // CHW-1 (0176): the community health worker is a hospital role, not an
    // outreach group's, alone or beside another hospital role. Its
    // registrations take the hospital path (campaign optional, the hospital's
    // notes limit, no group refusal of a Health ID link) plus the volunteer's
    // consent safeguards (owner, 7 December 2026: "safeguards yes"; see below).
    expect(isOutreachTenant(contextWithRoles(['community_health_worker']))).toBe(false);
    expect(isOutreachTenant(contextWithRoles(['community_health_worker', 'nurse']))).toBe(false);
    expect(holdsCommunityHealthWorker(contextWithRoles(['community_health_worker']))).toBe(true);
    expect(holdsCommunityHealthWorker(contextWithRoles(['nurse', 'community_health_worker']))).toBe(true);
    // Given the role beside another through SX-4 (or support's add): roles keep the old role, and the grant is
    // in grantedRoles.
    expect(holdsCommunityHealthWorker(cashierGivenWorker)).toBe(true);
    expect(holdsCommunityHealthWorker(billingOfficerGivenWorker)).toBe(true);
    expect(holdsCommunityHealthWorker(contextWithGrants(['nurse'], ['community_health_worker', 'nurse'],
      ['ehr.encounter.write', ...OUTREACH_CODES]))).toBe(true);
    expect(isOutreachTenant(cashierGivenWorker)).toBe(false);
    expect(holdsCommunityHealthWorker(hospital)).toBe(false);
    expect(holdsCommunityHealthWorker(tenant)).toBe(false);
    // Grants without the role, or the role named only in the actor's top-level roles, do not count.
    expect(holdsCommunityHealthWorker(contextWithGrants(['nurse'], ['nurse', 'receptionist'],
      ['ehr.encounter.write', ...OUTREACH_CODES]))).toBe(false);
    const elsewhere = contextWithRoles(['nurse']);
    expect(holdsCommunityHealthWorker({ ...elsewhere, actor: { ...elsewhere.actor, roles: ['community_health_worker'] } }))
      .toBe(false);
    expect(holdsCommunityHealthWorker({ ...elsewhere, actor: { ...elsewhere.actor, facility: undefined } })).toBe(false);
  });

  it.each([
    [{ ...input, campaignId: undefined, consent }, 'OUTREACH_CAMPAIGN_REQUIRED'],
    [{ ...input }, 'OUTREACH_CONSENT_REQUIRED'],
    [{ ...input, ageYears: 15, consent }, 'OUTREACH_CONSENT_GUARDIAN_REQUIRED'],
    [{ ...input, consent, operationalNotes: 'x'.repeat(1001) }, 'OUTREACH_NOTES_TOO_LONG'],
  ])('refuses an outreach group registration before writing anything (%#: %s)', async (body, code) => {
    const database = { withTransaction: jest.fn() };
    await expect(new OutreachService(database as never, audit as never, identity as never)
      .create(body as never, 'tenant-key-0001', tenant)).rejects.toMatchObject({ status: 422, code });
    expect(database.withTransaction).not.toHaveBeenCalled();
  });

  it('writes the consent row in the same transaction, and asks for the duplicate hint after it', async () => {
    const query = jest.fn().mockResolvedValueOnce({ rows: [] }).mockResolvedValueOnce({ rows: [activeCampaign] })
      .mockResolvedValueOnce({ rows: [row] }).mockResolvedValueOnce({ rows: [] }).mockResolvedValueOnce({ rows: [] })
      .mockResolvedValueOnce({ rows: [] }).mockResolvedValueOnce({ rows: [] })
      .mockResolvedValueOnce({ rows: [{ found: true }] });
    const asked: number[] = [];
    const database = { withTransaction: jest.fn(async (_context, operation, _options?) => {
      const value = await operation({ query });
      asked.push(query.mock.calls.length);
      return value;
    }) };
    const minor = { ...input, ageYears: 12, consent: { ...consent, method: 'guardian' as const, guardianName: 'Bisi Fictional' } };
    await expect(new OutreachService(database as never, audit as never, identity as never)
      .create(minor, 'tenant-key-0002', tenant)).resolves.toMatchObject({ id: ids.case, possibleDuplicate: true });
    // Saving is SERIALIZABLE and reads nobody else's registration: otherwise a campaign's registrations cancel each other.
    expect(database.withTransaction.mock.calls.map(([, , options]) => options)).toEqual([{ isolationLevel: 'SERIALIZABLE' }, undefined]);
    expect(query.mock.calls.map(([sql]) => String(sql).includes('outreach.registration_cases other')).indexOf(true)).toBe(asked[0]);
    const consentCall = query.mock.calls.find(([sql]) => String(sql).includes('outreach.registration_consents'));
    // 0115's columns: registration_case_id, the facility, and the capturer as the request's own account.
    expect(String(consentCall?.[0])).toMatch(/registration_case_id,facility_id,consent_text_version,language,method,guardian_name,\s*captured_by_account_id,captured_by_membership_id/);
    expect(String(consentCall?.[0])).toContain('platform.current_account_id()');
    expect(consentCall?.[1]).toEqual([ids.case, ids.facility, consent.textVersion, 'yo', 'guardian', 'Bisi Fictional',
      ids.membership]);
    const hint = query.mock.calls.at(-1);
    expect(String(hint?.[0])).toContain('other.campaign_id=$1');
    expect(hint?.[1]).toEqual([ids.campaign, ids.facility, ids.case, '+2348012345678', 'Ada Fictional', 32]);
  });

  it.each([[17, null], [18, '+2348012345678']])('at %i, compares the phone %p for the duplicate hint: under 18 it is usually the parent\'s', async (age, phone) => {
    const query = jest.fn().mockResolvedValueOnce({ rows: [] }).mockResolvedValueOnce({ rows: [activeCampaign] })
      .mockResolvedValueOnce({ rows: [{ ...row, age_years: age }] }).mockResolvedValue({ rows: [{ found: false }] });
    const database = { withTransaction: jest.fn(async (_context, operation) => operation({ query })) };
    await expect(new OutreachService(database as never, audit as never, identity as never)
      .create({ ...input, ageYears: age, consent: { ...consent, guardianName: 'Bisi Fictional' } }, 'tenant-key-0003', tenant))
      .resolves.toMatchObject({ possibleDuplicate: false });
    expect(query.mock.calls.at(-1)?.[1]).toEqual([ids.campaign, ids.facility, ids.case, phone, 'Ada Fictional', age]);
  });

  describe('the duplicate hint', () => {
    const saved = { ...row, campaign_id: ids.campaign };
    const service = (hint: () => Promise<unknown>, earlier: Record<string, unknown> | null = null) => {
      const sent: string[] = [];
      const withTransaction = jest.fn(async (_context, operation, options?) => operation({ query: jest.fn(async (sql: string, values: unknown[]) => {
        if (!options) return hint();
        sent.push(sql);
        if (sql.includes('command_idempotency') && sql.startsWith('select')) {
          return { rows: earlier ? [{ request_sha256: requestDigest('outreach.registration-case.create', normalizedInput), registration_case_id: values && ids.case }] : [] };
        }
        if (sql.includes('from outreach.campaigns')) return { rows: [activeCampaign] };
        if (sql.startsWith('insert into outreach.registration_cases (')) return { rows: [saved] };
        if (sql.includes('from outreach.registration_cases where id=$1')) return { rows: [earlier] };
        return { rows: [] };
      }) }));
      return { sent, withTransaction, outreach: new OutreachService({ withTransaction } as never, audit as never, identity as never) };
    };
    const body = { ...input, consent };
    const normalizedInput = { ...body, phone: null, operationalNotes: null };

    it('isn\'t asked for a request sent again: it is answered as it was saved', async () => {
      const hint = jest.fn(async () => ({ rows: [{ found: true }] }));
      const again = service(hint, saved);
      const answer = await again.outreach.create(body, 'tenant-key-0004', tenant);
      expect(answer).toMatchObject({ id: ids.case });
      expect(answer).not.toHaveProperty('possibleDuplicate');
      expect(hint).not.toHaveBeenCalled();
      expect(again.sent.filter((sql) => sql.startsWith('insert'))).toEqual([]);
    });

    it('isn\'t asked when the same request was saved meanwhile and the cancelled attempt is made again', async () => {
      const hint = jest.fn(async () => ({ rows: [{ found: true }] }));
      const first = service(hint);
      const second = service(hint, saved);
      const withTransaction = jest.fn(async (context, operation, options?) => {
        await first.withTransaction(context, operation, options);
        return second.withTransaction(context, operation, options);
      });
      const answer = await new OutreachService({ withTransaction } as never, audit as never, identity as never)
        .create(body, 'tenant-key-0006', tenant);
      expect(answer).not.toHaveProperty('possibleDuplicate');
      expect(hint).not.toHaveBeenCalled();
    });

    it('is left out when it can\'t be read: the registration stands', async () => {
      const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
      const broken = service(async () => { throw new Error('Ada Fictional +2348012345678'); });
      const answer = await broken.outreach.create(body, 'tenant-key-0005', tenant);
      expect(answer).toMatchObject({ id: ids.case });
      expect(answer).not.toHaveProperty('possibleDuplicate');
      expect(warn).toHaveBeenCalledTimes(1);
      // inspect, not JSON.stringify: that writes an Error as {} and would let its text through.
      expect(inspect(warn.mock.calls, { depth: null })).not.toMatch(/Ada|2348012345678/);
      warn.mockRestore();
    });

    it('is waited for 2 seconds at most: a database that stops answering doesn\'t hold up a saved registration', async () => {
      const warn = jest.spyOn(Logger.prototype, 'warn').mockImplementation(() => undefined);
      jest.useFakeTimers();
      try {
        const silent = service(() => new Promise(() => undefined));
        const answered = jest.fn();
        const answer = silent.outreach.create(body, 'tenant-key-0007', tenant).then((value) => { answered(); return value; });
        await jest.advanceTimersByTimeAsync(1_990);
        expect(answered).not.toHaveBeenCalled();
        await jest.advanceTimersByTimeAsync(20);
        expect(answered).toHaveBeenCalledTimes(1);
        await expect(answer).resolves.not.toHaveProperty('possibleDuplicate');
        expect(warn.mock.calls).toEqual([[expect.objectContaining({ exceptionType: 'ReadBudgetExceeded' })]]);
      } finally {
        jest.useRealTimers();
        warn.mockRestore();
      }
    });
  });

  it('keeps a hospital registration without consent working as before', async () => {
    const query = jest.fn().mockResolvedValueOnce({ rows: [] }).mockResolvedValueOnce({ rows: [{ ...row, campaign_id: null }] })
      .mockResolvedValue({ rows: [] });
    const database = { withTransaction: jest.fn(async (_context, operation) => operation({ query })) };
    const { campaignId: _campaign, ...withoutCampaign } = input;
    await expect(new OutreachService(database as never, audit as never, identity as never)
      .create(withoutCampaign, 'hospital-key-0001', hospital)).resolves.toMatchObject({ id: ids.case });
    expect(query.mock.calls.some(([sql]) => String(sql).includes('registration_consents'))).toBe(false);
    // And no duplicate hint: that is a campaign's.
    expect(database.withTransaction).toHaveBeenCalledTimes(1);
  });

  // CHW-1 safeguards (owner's answer of 7 December 2026, "CHW defaults yes + safeguards yes"): any membership
  // holding community_health_worker takes the outreach volunteer's consent checks on every registration, and
  // nothing else of an outreach group's rules.
  describe('a community health worker\'s registration (CHW-1 safeguards)', () => {
    const worker = contextWithRoles(['community_health_worker']);
    const nurseAndWorker = contextWithRoles(['nurse', 'community_health_worker']);
    const { campaignId: _campaign, ...withoutCampaign } = input;

    it.each([
      ['alone', worker, { ...input }, 'OUTREACH_CONSENT_REQUIRED'],
      ['alone, without a campaign', worker, { ...withoutCampaign }, 'OUTREACH_CONSENT_REQUIRED'],
      ['alone, a child with no guardian named', worker, { ...input, ageYears: 15, consent }, 'OUTREACH_CONSENT_GUARDIAN_REQUIRED'],
      ['alone, a 17-year-old agreeing as a guardian with no name', worker,
        { ...input, ageYears: 17, consent: { ...consent, method: 'guardian' as const } }, 'OUTREACH_CONSENT_GUARDIAN_REQUIRED'],
      ['beside a nurse', nurseAndWorker, { ...input }, 'OUTREACH_CONSENT_REQUIRED'],
      ['beside a nurse, a child with no guardian named', nurseAndWorker, { ...input, ageYears: 0, consent },
        'OUTREACH_CONSENT_GUARDIAN_REQUIRED'],
      // The database's shape for a cashier or billing officer given the role through SX-4.
      ['a cashier given the role', cashierGivenWorker, { ...input }, 'OUTREACH_CONSENT_REQUIRED'],
      ['a cashier given the role, without a campaign', cashierGivenWorker, { ...withoutCampaign, ageYears: 9 },
        'OUTREACH_CONSENT_REQUIRED'],
      ['a cashier given the role, a child with no guardian named', cashierGivenWorker, { ...input, ageYears: 9, consent },
        'OUTREACH_CONSENT_GUARDIAN_REQUIRED'],
      ['a billing officer given the role', billingOfficerGivenWorker, { ...input }, 'OUTREACH_CONSENT_REQUIRED'],
      ['a billing officer given the role, a child with no guardian named', billingOfficerGivenWorker,
        { ...input, ageYears: 17, consent }, 'OUTREACH_CONSENT_GUARDIAN_REQUIRED'],
    ])('refuses before writing anything (%s): %#', async (_label, context, body, code) => {
      const database = { withTransaction: jest.fn() };
      await expect(new OutreachService(database as never, audit as never, identity as never)
        .create(body as never, 'worker-key-0001', context)).rejects.toMatchObject({ status: 422, code });
      expect(database.withTransaction).not.toHaveBeenCalled();
    });

    it('keeps a hospital\'s rules otherwise: no campaign needed, the hospital\'s notes limit, and the consent row written', async () => {
      const query = jest.fn().mockResolvedValueOnce({ rows: [] })
        .mockResolvedValueOnce({ rows: [{ ...row, campaign_id: null, age_years: 18 }] }).mockResolvedValue({ rows: [] });
      const database = { withTransaction: jest.fn(async (_context, operation) => operation({ query })) };
      const adult = { ...withoutCampaign, ageYears: 18, consent, operationalNotes: 'x'.repeat(1500) };
      await expect(new OutreachService(database as never, audit as never, identity as never)
        .create(adult, 'worker-key-0002', worker)).resolves.toMatchObject({ id: ids.case });
      const consentCall = query.mock.calls.find(([sql]) => String(sql).includes('outreach.registration_consents'));
      expect(consentCall?.[1]).toEqual([ids.case, ids.facility, consent.textVersion, 'yo', 'verbal_read_aloud', null,
        ids.membership]);
      // No campaign is read: the hospital path.
      expect(query.mock.calls.some(([sql]) => String(sql).includes('outreach.campaigns'))).toBe(false);
    });

    it('writes a child\'s registration with the guardian\'s name', async () => {
      const query = jest.fn().mockResolvedValueOnce({ rows: [] }).mockResolvedValueOnce({ rows: [activeCampaign] })
        .mockResolvedValueOnce({ rows: [{ ...row, age_years: 9 }] }).mockResolvedValue({ rows: [] });
      const database = { withTransaction: jest.fn(async (_context, operation) => operation({ query })) };
      const minor = { ...input, ageYears: 9, consent: { ...consent, method: 'guardian' as const, guardianName: 'Bisi Fictional' } };
      await expect(new OutreachService(database as never, audit as never, identity as never)
        .create(minor, 'worker-key-0003', worker)).resolves.toMatchObject({ id: ids.case });
      const consentCall = query.mock.calls.find(([sql]) => String(sql).includes('outreach.registration_consents'));
      expect(consentCall?.[1]).toEqual([ids.case, ids.facility, consent.textVersion, 'yo', 'guardian', 'Bisi Fictional',
        ids.membership]);
    });

    it('is not an outreach group otherwise: Identity decides a Health ID link, and there is no group governance', async () => {
      const refusal = new Error('stop after the identity check');
      identity.authorizeExistingPatient.mockRejectedValueOnce(refusal);
      const database = { withTransaction: jest.fn() };
      const service = new OutreachService(database as never, audit as never, identity as never);
      await expect(service.linkExisting(ids.case, { canonicalPatientId: ids.patient, expectedVersion: 1,
        reason: 'Matched at the desk' }, 'worker-key-0004', worker)).rejects.toBe(refusal);
      expect(identity.authorizeExistingPatient).toHaveBeenCalledTimes(1);
      await expect(service.campaignGovernance(worker))
        .resolves.toEqual({ rule: 'campaign_admins', organiserStatus: 'not_outreach_group' });
      expect(database.withTransaction).not.toHaveBeenCalled();
    });

    it('writes a cashier-given-the-role\'s registration with its consent row', async () => {
      const query = jest.fn().mockResolvedValueOnce({ rows: [] })
        .mockResolvedValueOnce({ rows: [{ ...row, campaign_id: null, age_years: 9 }] }).mockResolvedValue({ rows: [] });
      const database = { withTransaction: jest.fn(async (_context, operation) => operation({ query })) };
      const minor = { ...withoutCampaign, ageYears: 9,
        consent: { ...consent, method: 'guardian' as const, guardianName: 'Bisi Fictional' } };
      await expect(new OutreachService(database as never, audit as never, identity as never)
        .create(minor, 'worker-key-0005', cashierGivenWorker)).resolves.toMatchObject({ id: ids.case });
      const consentCall = query.mock.calls.find(([sql]) => String(sql).includes('outreach.registration_consents'));
      expect(consentCall?.[1]).toEqual([ids.case, ids.facility, consent.textVersion, 'yo', 'guardian', 'Bisi Fictional',
        ids.membership]);
    });

    it('leaves every other hospital membership as before (no consent needed)', async () => {
      const others: [string, DataAccessContext][] = [
        ...[['nurse'], ['receptionist'], ['admin'], ['cashier']].map((roles): [string, DataAccessContext] =>
          [roles[0]!, contextWithRoles(roles)]),
        // Grants beyond the role columns, none of them the community health worker.
        ['nurse given receptionist', contextWithGrants(['nurse'], ['nurse', 'receptionist'],
          ['ehr.encounter.write', ...OUTREACH_CODES])],
      ];
      for (const [label, context] of others) {
        const query = jest.fn().mockResolvedValueOnce({ rows: [] })
          .mockResolvedValueOnce({ rows: [{ ...row, campaign_id: null }] }).mockResolvedValue({ rows: [] });
        const database = { withTransaction: jest.fn(async (_context, operation) => operation({ query })) };
        await expect(new OutreachService(database as never, audit as never, identity as never)
          .create({ ...withoutCampaign, ageYears: 12 }, `hospital-key-${label.replace(/ /g, '-')}`, context))
          .resolves.toMatchObject({ id: ids.case });
        expect(query.mock.calls.some(([sql]) => String(sql).includes('registration_consents'))).toBe(false);
      }
    });
  });

  it('maps the database rules to plain problems', async () => {
    const query = jest.fn().mockResolvedValueOnce({ rows: [] }).mockResolvedValueOnce({ rows: [activeCampaign] })
      .mockRejectedValueOnce(Object.assign(new Error('OUTREACH_CONSENT_REQUIRED'), { code: '23514' }));
    const database = { withTransaction: jest.fn(async (_context, operation) => operation({ query })) };
    await expect(new OutreachService(database as never, audit as never, identity as never)
      .create({ ...input, consent }, 'tenant-key-0003', tenant)).rejects.toMatchObject({ status: 422, code: 'OUTREACH_CONSENT_REQUIRED' });
    // Owner decision Q38: no check before a campaign goes live, so no refusal waits for one.
    expect(outreachRuleProblem({ code: 'P0001', message: 'OUTREACH_ORGANISER_AWAITING_REVIEW' })).toBeUndefined();
    expect(outreachRuleProblem({ code: '42501', message: 'OUTREACH_ORGANISER_SUSPENDED' }))
      .toMatchObject({ status: 423, code: 'OUTREACH_ORGANISER_SUSPENDED' });
    expect(outreachRuleProblem({ code: '42501', message: 'OUTREACH_TENANT_NO_HEALTH_ID_LINK' }))
      .toMatchObject({ status: 403, code: 'OUTREACH_TENANT_NO_HEALTH_ID_LINK' });
    expect(outreachRuleProblem({ code: '23505', message: 'duplicate key' })).toBeUndefined();
  });

  it('lets a new outreach group set its campaign Active at once (owner decision Q38: no check first)', async () => {
    const now = new Date();
    const query = jest.fn().mockResolvedValueOnce({ rows: [{ id: ids.campaign, status: 'draft', row_version: 1,
      starts_at: new Date(Date.now() - 60_000) }] }).mockResolvedValueOnce({ rows: [{ role: 'admin' }] })
      .mockResolvedValueOnce({ rows: [{ id: ids.campaign, facility_id: tenant.facilityId, name: 'Synthetic market day',
        services: ['registration'], status: 'active', starts_at: now, ends_at: null, row_version: 2, created_at: now,
        updated_at: now }] })
      .mockResolvedValue({ rows: [] });
    const database = { withTransaction: jest.fn(async (_context, operation) => operation({ query })) };
    await expect(new OutreachService(database as never, audit as never, identity as never)
      .updateCampaignStatus(ids.campaign, { status: 'active', reason: 'Starting the event' } as never, 1,
        contextWithRoles(['outreach_organiser'])))
      .resolves.toMatchObject({ status: 'active', rowVersion: 2 });
    expect(query.mock.calls.some(([sql]) => /organiser_status|review/i.test(String(sql)))).toBe(false);
  });

  it('answers 423 OUTREACH_ORGANISER_SUSPENDED when a paused group sets a campaign Active', async () => {
    const query = jest.fn().mockResolvedValueOnce({ rows: [{ id: ids.campaign, status: 'draft', row_version: 1,
      starts_at: new Date(Date.now() - 60_000) }] }).mockResolvedValueOnce({ rows: [{ role: 'admin' }] })
      .mockRejectedValueOnce(Object.assign(new Error('OUTREACH_ORGANISER_SUSPENDED'), { code: '42501' }));
    const database = { withTransaction: jest.fn(async (_context, operation) => operation({ query })) };
    await expect(new OutreachService(database as never, audit as never, identity as never)
      .updateCampaignStatus(ids.campaign, { status: 'active', reason: 'Starting the event' } as never, 1,
        contextWithRoles(['outreach_organiser'])))
      .rejects.toMatchObject({ status: 423, code: 'OUTREACH_ORGANISER_SUSPENDED' });
  });

  it('refuses linking to a Health ID at an outreach group before asking Identity', async () => {
    const database = { withTransaction: jest.fn() };
    await expect(new OutreachService(database as never, audit as never, identity as never)
      .linkExisting(ids.case, { canonicalPatientId: ids.patient, expectedVersion: 1, reason: 'Matched at the desk' },
        'tenant-key-0004', tenant)).rejects.toMatchObject({ status: 403, code: 'OUTREACH_TENANT_NO_HEALTH_ID_LINK' });
    expect(identity.authorizeExistingPatient).not.toHaveBeenCalled();
    expect(database.withTransaction).not.toHaveBeenCalled();
  });

  it('reports the organiser status on the governance endpoint, failing soft', async () => {
    const service = (state: string | null | Error) => new OutreachService({ withTransaction: jest.fn(async (_c, operation, options) => {
      expect(options).toEqual({ readOnly: true });
      return operation({ query: jest.fn(async (sql: string) => {
        if (state instanceof Error) throw state;
        expect(sql).toBe('select outreach.organiser_status() as organiser_status');
        return { rows: [{ organiser_status: state }] };
      }) });
    }) } as never, audit as never, identity as never);
    // Health ID never verifies a group: any state but suspended reads 'unverified' (owner decision Q38).
    for (const state of ['active', 'pending', 'reviewed']) {
      await expect(service(state).campaignGovernance(tenant)).resolves.toEqual({ rule: 'campaign_admins', organiserStatus: 'unverified' });
    }
    await expect(service(null).campaignGovernance(tenant)).resolves.toEqual({ rule: 'campaign_admins', organiserStatus: 'unknown' });
    await expect(service('suspended').campaignGovernance(tenant)).resolves.toEqual({ rule: 'campaign_admins', organiserStatus: 'suspended' });
    await expect(service(new Error('function does not exist')).campaignGovernance(tenant))
      .resolves.toEqual({ rule: 'campaign_admins', organiserStatus: 'unknown' });
    const untouched = { withTransaction: jest.fn() };
    await expect(new OutreachService(untouched as never, audit as never, identity as never).campaignGovernance(hospital))
      .resolves.toEqual({ rule: 'campaign_admins', organiserStatus: 'not_outreach_group' });
    expect(untouched.withTransaction).not.toHaveBeenCalled();
  });
});

describe('Registration DTO: consent and E.164 phones', () => {
  const base = { localCommandId: ids.command, temporaryPatientId: input.temporaryPatientId,
    fullName: 'Ada Fictional', sex: 'female', ageYears: 32 };

  it.each([
    ['08012345678', '+2348012345678'],
    ['0801 234 5678', '+2348012345678'],
    ['+234 0801 234 5678', '+2348012345678'],
    ['2348012345678', '+2348012345678'],
    ['+44 7700 900123', '+447700900123'],
  ])('normalises %s to %s', async (raw, expected) => {
    const dto = plainToInstance(CreateRegistrationCaseDto, { ...base, phone: raw });
    expect(await validate(dto)).toEqual([]);
    expect(dto.phone).toBe(expected);
  });

  it('refuses a phone that is not a number and treats an empty one as absent', async () => {
    expect((await validate(plainToInstance(CreateRegistrationCaseDto, { ...base, phone: 'call me' })))
      .some((error) => error.property === 'phone')).toBe(true);
    expect(normalizeOutreachPhone('  ')).toBeUndefined();
  });

  it('validates the consent object', async () => {
    expect(await validate(plainToInstance(CreateRegistrationCaseDto, { ...base, consent }))).toEqual([]);
    const bad = plainToInstance(CreateRegistrationCaseDto, { ...base, consent: { ...consent, language: 'fr', method: 'nod' } });
    const errors = await validate(bad);
    expect(errors.find((error) => error.property === 'consent')?.children?.map((child) => child.property).sort())
      .toEqual(['language', 'method']);
  });
});

describe('The refusal codes match migration 0115', () => {
  // 0115's raise messages for the rules outreach-api answers (the db branch,
  // services/ehr-api/database/migrations/0115_outreach_organisers.sql). When
  // the migration is in this tree, the list is read from it too.
  const RAISED_BY_0115 = ['OUTREACH_CAMPAIGN_REQUIRED', 'OUTREACH_CONSENT_CASE_INVALID',
    'OUTREACH_CONSENT_GUARDIAN_REQUIRED', 'OUTREACH_CONSENT_REQUIRED', 'OUTREACH_NOTES_TOO_LONG',
    'OUTREACH_ORGANISER_SUSPENDED', 'OUTREACH_TENANT_NO_HEALTH_ID_LINK'];

  it('matches only codes 0115 raises, and every rule of an outreach group\'s data', () => {
    expect([...OUTREACH_TENANT_RULE_CODES].sort()).toEqual([...RAISED_BY_0115].sort());
    for (const code of OUTREACH_TENANT_RULE_CODES) {
      expect(outreachRuleProblem({ code: 'P0001', message: code })).toBeDefined();
    }
  });

  const migration = join(__dirname, '../../../ehr-api/database/migrations/0115_outreach_organisers.sql');
  (existsSync(migration) ? it : it.skip)('every code matched is raised by the migration in this tree', () => {
    const raised = new Set([...readFileSync(migration, 'utf8').matchAll(/message\s*=\s*'([A-Z_]+)'/g)].map((m) => m[1]));
    for (const code of OUTREACH_TENANT_RULE_CODES) expect(raised.has(code)).toBe(true);
    expect(raised.has('OUTREACH_ORGANISER_AWAITING_REVIEW')).toBe(false);
  });
});
