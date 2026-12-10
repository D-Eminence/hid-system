import { randomUUID } from 'node:crypto';
import { ConflictException, Inject, Injectable, Optional } from '@nestjs/common';
import type { PoolClient, QueryResultRow } from 'pg';
import { AuditService } from '../audit/audit.service';
import { DomainProblem } from '../common/problem';
import type { DataAccessContext } from '../common/request-context';
import { requestDigest, requireIdempotencyKey } from '../common/idempotency';
import { DatabaseService } from '../database/database.service';
import { CollectedFieldProtector, registrationCaseContactLabel } from './collected-field-protector';
import { HidCodeGenerator } from './hid-code-generator.service';
import { NinIdentifierProtector, type ProtectedNin } from './nin-identifier-protector';
import { assertSafeNinVerificationResult, implausibleClaimedDemographics, isNinCheckNotStarted,
  isNinCheckOwnFault, isNinCheckRefusedUnsent, isNinCheckStillRunning, isNinNotConfigured, isStoredNinAnswer,
  ninCheckNotStarted, ninCouldNotBeVerified, ninNotConfigured } from './nin-verification.provider';
import { NIN_VERIFICATION_PROVIDER, type NinCheckOutcome, type NinCheckSettlement, type NinClaimedDemographics,
  type NinSide, type NinVerificationProvider, type NinVerificationResult } from './nin.types';
import { NinProviderBreaker } from './nin-provider-breaker';
import { declareNinSide, isNinSideMismatch, logNinSideMismatch } from './nin-side';
import { ninStatusOf, patientHasVerifiedNinSql, type NinStatus } from './nin-status';
import { QOREID_PROVIDER } from './qoreid-verification.types';
import type { ApproveRegistrationCaseDto } from './dto/approve-registration-case.dto';
import type { LinkRegistrationCaseDto } from './dto/link-registration-case.dto';
import type { EnrollPatientDto } from './dto/enroll-patient.dto';
import type { ResolveNinDto } from './dto/resolve-nin.dto';
import type { ListRegistrationCasesDto, RegistrationCaseListView } from './dto/list-registration-cases.dto';

type RegistrationStatus =
  | 'pending_new_identity_approval'
  | 'review_required'
  | 'resolved_existing_identity'
  | 'linked_existing'
  | 'approved_new_identity'
  | 'rejected'
  | 'cancelled';

interface RegistrationCaseRow extends QueryResultRow {
  id: string;
  status: RegistrationStatus;
  row_version: string;
  resolved_patient_id: string | null;
  resolved_hid_code: string | null;
  candidate_count: string;
  contact_recorded?: boolean;
  /** ID-0: see CASE_NIN_VERIFIED. */
  nin_verified?: boolean;
  /** 0130: 'none' for a registration without a NIN. */
  identity_evidence?: 'nin_verified' | 'none';
  created_by_account_id?: string;
}

/**
 * D13: how the Health ID the patient stated compares with what matching found.
 * 'no_match' covers both "no such Health ID" and "someone else", so nothing
 * recorded tells staff whether a Health ID exists.
 */
type StatedHealthIdOutcome = 'none' | 'matches' | 'no_match';

export interface CandidateRow extends QueryResultRow {
  id: string;
  first_name: string;
  last_name: string;
  full_name: string;
  dob: string | null;
}

interface CaseDataRow extends RegistrationCaseRow {
  facility_id: string;
  first_name: string;
  last_name: string;
  full_name: string;
  dob: string;
  gender: string | null;
  nin_ciphertext: Buffer;
  nin_lookup_hmac: string;
  nin_last4: string;
  nin_key_version: string;
  verification_provider: string;
  verification_reference: string;
  verified_at: Date;
  review_idempotency_key: string | null;
  review_request_sha256: string | null;
  has_contact: boolean;
}

export interface RegistrationCaseResult {
  caseId: string;
  status: RegistrationStatus;
  version: number;
  candidateCount: number;
  /** 0114: the desk recorded the patient's phone and address (never returned). */
  contactRecorded: boolean;
  /** ID-0: "NIN Verified" or "NIN Not Verified" on screen; never the stored verification value. */
  ninStatus: NinStatus;
  /** 0130: 'none' when the desk registered the patient without a NIN, else 'nin' (the NIN was checked). */
  identityEvidence: 'nin' | 'none';
  candidates?: Array<{ patientId: string; fullName: string; dateOfBirth: string | null }>;
  patient?: { patientId: string; hid: string };
}

/**
 * ID-0: the case's NIN was checked, and, once the case points at a patient,
 * that patient still holds a checked NIN that has not been revoked.
 */
const CASE_NIN_VERIFIED = `case
      when registration.verified_at is null then false
      when registration.resolved_patient_id is null then true
      else ${patientHasVerifiedNinSql('registration.resolved_patient_id')}
    end as nin_verified`;

/**
 * Q110: what the record of the active patient holding a NIN verified answers:
 * that patient, the provider of their check, and the desk's match when the
 * name and date of birth are the record's.
 */
interface NinOnHealthId {
  patientId: string;
  provider: string;
  verification?: NinVerificationResult;
}

/** Q110: the active patient holding a NIN verified, with that check's evidence (never NIN digits). */
interface NinHolderRow extends QueryResultRow {
  patient_id: string;
  first_name: string | null;
  last_name: string | null;
  dob: string | null;
  gender: string | null;
  verification_provider: string | null;
  verification_reference: string | null;
  verified_at: Date | string | null;
}

/**
 * The desk's seals (QA item B1, 0219; it replaces the sealed-tenant read): for
 * the desk's facility ($1) and staff account ($2), through the helpers 0098
 * and 0123 grant Identity's runtime (security definer; the members themselves
 * are not readable) and pg_catalog:
 * - demo: the facility or the account is in the sealed demo tenant (0098 G6:
 *   its desks never cause a QoreID call);
 * - qa_facility, qa_account: the facility and the account are in the sealed
 *   QA tenant (0123; G2q keeps them equal);
 * - qa_ready: 0219's three triggers are present and fire in Identity's own
 *   sessions (enabled, 'O', or enabled always, 'A'; not disabled, 'D', and not
 *   enabled for replication only, 'R', which fires only while
 *   session_replication_role is replica), so a QA desk's patient is sealed in
 *   the statement that writes it and every lookup is stored only under its
 *   declared side.
 * False for a null id. desk-nin-holder.integration.sql and
 * qa-nin-qoreid-migration.integration.sql run it word for word.
 */
export const DESK_SEALS_SQL = `select coalesce(identity.sealed_demo_facility($1::uuid) or $2::uuid = any(identity.sealed_demo_ids('account')), false) as demo,
       coalesce(identity.sealed_qa_facility($1::uuid), false) as qa_facility,
       coalesce($2::uuid = any(identity.sealed_qa_ids('account')), false) as qa_account,
       (select count(*) = 3 from pg_catalog.pg_trigger t
         where (t.tgrelid, t.tgname) in (('identity.patients'::regclass, 'patients_sealed_qa_nin_registration'),
                                         ('identity.patient_identifiers'::regclass, 'patient_identifiers_nin_lookup_side'),
                                         ('identity.registration_cases'::regclass, 'registration_cases_nin_lookup_side'))
           and t.tgenabled in ('O', 'A')) as qa_ready`;

/**
 * QA item B1: what the desk's seals mean for a NIN check. 'demo': the sealed
 * demo tenant (no QoreID call); 'closed': a QA desk while 0219's triggers are
 * not in place (refused as before); 'open': the side the desk's NIN lookups
 * are keyed on, the QA side at a QA desk.
 */
export type DeskSeal = { kind: 'demo' } | { kind: 'closed' } | { kind: 'open'; side: NinSide };

/**
 * The seal from DESK_SEALS_SQL's row. Throws (so every caller fails closed)
 * when the row is not four booleans, or reads a QA facility with a real
 * account or the reverse (G2q makes that impossible: a fault).
 */
export function deskSealOf(row: unknown): DeskSeal {
  const value = (typeof row === 'object' && row !== null ? row : {}) as Record<string, unknown>;
  const { demo, qa_facility: qaFacility, qa_account: qaAccount, qa_ready: qaReady } = value;
  if (typeof demo !== 'boolean' || typeof qaFacility !== 'boolean' || typeof qaAccount !== 'boolean'
    || typeof qaReady !== 'boolean') {
    throw new Error('The desk seal read gave no answer');
  }
  if (demo) return { kind: 'demo' };
  if (qaFacility !== qaAccount) throw new Error('The desk seal read is inconsistent');
  if (qaFacility) return qaReady ? { kind: 'open', side: 'sealed_qa' } : { kind: 'closed' };
  return { kind: 'open', side: 'real' };
}

/**
 * The side a desk's writes declare (0219's N5 and N6): the QA side at a QA
 * facility (ready or not), the real side anywhere else (the sealed demo
 * facility included: it is not the QA tenant).
 */
export function declaredSideOf(seal: DeskSeal): NinSide {
  if (seal.kind === 'open') return seal.side;
  return seal.kind === 'closed' ? 'sealed_qa' : 'real';
}

/**
 * resolve's case (Identity's runtime, the desk's context). Its lookup is the
 * desk's side's (0219's N6 checks the declaration).
 * qa-nin-qoreid-migration.integration.sql runs it word for word.
 */
export const NIN_CASE_INSERT_SQL = `insert into identity.registration_cases (
  id, facility_id, created_by_account_id, created_by_membership_id,
  status, first_name, last_name, full_name, dob, gender,
  nin_ciphertext, nin_lookup_hmac, nin_last4, nin_key_version,
  verification_provider, verification_reference, verified_at,
  idempotency_key, request_sha256, resolved_patient_id
) values (
  $1, $2, $3, $4, $5, $6, $7, $8, $9::date, $10,
  $11, $12, $13, $14, $15, $16, $17, $18, $19, $20
) returning id::text`;

/** resolve's possible duplicates. qa-nin-qoreid-migration.integration.sql runs it word for word. */
export const NIN_CASE_CANDIDATE_INSERT_SQL = `insert into identity.registration_case_candidates (case_id, patient_id, match_score, match_reasons)
values ($1, $2, $3, $4::jsonb)`;

/**
 * approveNew's patient. No RETURNING: at a QA facility 0219's N4 seals the
 * patient after its row is written, so the new row is not yet visible to the
 * desk's registration read when the insert's own checks run (a RETURNING
 * would fail closed there). qa-nin-qoreid-migration.integration.sql runs it
 * word for word.
 */
export const NIN_REGISTRATION_PATIENT_INSERT_SQL = `insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system)
values ($1, $2, $3, $4, $5, $6::date, $7, 'active', 'hid-nin-registration')`;

/**
 * approveNew's and linkExisting's NIN identifier, the case's lookup (0219's
 * N5 checks the declaration against the patient).
 * qa-nin-qoreid-migration.integration.sql runs it word for word.
 */
export const NIN_IDENTIFIER_INSERT_SQL = `insert into identity.patient_identifiers (
  id, patient_id, identifier_type, value_ciphertext, lookup_hmac,
  encryption_key_version, display_hint, verified, verified_at,
  verification_provider, verification_reference, registration_case_id
) values ($1, $2, 'nin', $3, $4, $5, $6, true, $7, $8, $9, $10)`;

/** 0219: a NIN lookup and its declared side disagree (HID's fault): nothing was written. */
function ninProtectionInconsistent(): DomainProblem {
  return new DomainProblem(503, 'NIN_PROTECTION_UNAVAILABLE', 'NIN protection lookup is inconsistent');
}

/** 0219's N4 refused a NIN registration's patient at the sealed demo facility (unreachable in production). */
function isNinRegistrationSealedFacility(error: unknown): boolean {
  return typeof error === 'object' && error !== null && 'code' in error && error.code === '42501'
    && 'message' in error && error.message === 'NIN_REGISTRATION_SEALED_FACILITY';
}

/** SX-10: one row of the registration-case list (never NIN digits). */
interface CaseListRow extends RegistrationCaseRow {
  full_name: string;
  dob: string;
  created_at: Date;
  updated_at: Date;
  created_at_cursor: string;
  created_by_me: boolean;
  created_by_membership_id: string;
  created_by_name: string | null;
}

export interface RegistrationCaseListItem extends RegistrationCaseResult {
  fullName: string;
  dateOfBirth: string;
  createdAt: string;
  updatedAt: string;
  /** This member started the case. */
  createdByMe: boolean;
  /**
   * The membership that started the case (identity.registration_cases, 0011:
   * always a membership at this facility), so a screen can say who started it.
   */
  createdByMembershipId: string;
  /**
   * The name of the member who started the case, by SX-9's rule (the login's
   * display name, else the staff record's full name, trimmed, blank counting
   * as unset; null once the login is deleted or when neither is set, while a
   * disabled or locked login is still named), so "All registrations" can say
   * who started it. A name only: no contact, account, role or licence.
   */
  createdByName: string | null;
}

/** ID-6 (0138): what the desk's check of a NIN for a registered patient found. */
export interface NinLinkCheck {
  verified: boolean;
  outcome: NinCheckOutcome;
  /** False when nothing was sent: a stored answer, Q110's record, or details no one can have. */
  providerCalled: boolean;
  stored: boolean;
  /** Q110: answered by the Health ID record that holds the NIN. */
  healthIdRecord: boolean;
  /** That record, for the caller's audit only. */
  holderPatientId?: string;
  /** The NIN service's reference for a match it made. */
  reference?: string;
}

export interface RegistrationCaseList {
  view: RegistrationCaseListView;
  cases: RegistrationCaseListItem[];
  /** Pass as `cursor` for the next page; null on the last page. */
  nextCursor: string | null;
}

const CASE_SELECT = `
  select
    registration.id::text,
    registration.status,
    registration.row_version::text,
    registration.resolved_patient_id::text,
    patient.hid_code as resolved_hid_code,
    (select count(*)::text from identity.registration_case_candidates candidate where candidate.case_id = registration.id) as candidate_count,
    exists (select 1 from identity.registration_case_contacts contact
             where contact.registration_case_id = registration.id and contact.erased_at is null) as contact_recorded,
    ${CASE_NIN_VERIFIED},
    registration.identity_evidence,
    registration.created_by_account_id::text as created_by_account_id
  from identity.registration_cases registration
  left join identity.patients patient on patient.id = registration.resolved_patient_id
`;

@Injectable()
export class NinRegistrationService {
  private readonly fieldProtector = new CollectedFieldProtector();

  constructor(
    private readonly database: DatabaseService,
    private readonly audit: AuditService,
    private readonly protector: NinIdentifierProtector,
    private readonly hidGenerator: HidCodeGenerator,
    @Inject(NIN_VERIFICATION_PROVIDER) private readonly provider: NinVerificationProvider,
    @Optional() private readonly ninBreaker: NinProviderBreaker = new NinProviderBreaker(),
  ) {}

  async resolve(input: ResolveNinDto, idempotencyHeader: string | undefined, context: DataAccessContext): Promise<RegistrationCaseResult> {
    const idempotencyKey = requireIdempotencyKey(idempotencyHeader);
    if (this.provider.name === 'deferred') {
      const error = new DomainProblem(503, 'NIN_PROVIDER_DEFERRED', 'NIN verification is deferred for this staging environment');
      await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false });
      throw error;
    }
    // 0114: the desk's phone and address are stored encrypted; without the
    // key nothing is verified (charged) or written. A body in the old shape
    // (no desk fields, contract 43.0) needs no key.
    const deskFields = deskFieldsOf(input);
    if (deskFields) this.fieldProtector.assertConfigured();
    // QA item B1 (0219): the NIN's lookup on each side, and the request's digest on each. A replay is this
    // facility's own case started by this account, so its stored digest is its side's and the two cannot be
    // equal: the replay needs no seal read, and a real desk answers exactly as before whatever the seals say.
    let realLookup: string;
    let qaLookup: string;
    try {
      realLookup = this.protector.lookup(input.nin, 'real');
      qaLookup = this.protector.lookup(input.nin, 'sealed_qa');
    } catch (error) {
      await this.auditFailure(context, 'identity.nin.protect', error);
      throw error;
    }
    // Both digests bind to a keyed lookup HMAC, never to the raw NIN (apps/web's identity contract check).
    const digests = [realLookup, qaLookup].map((ninLookupHmac) => ninResolutionRequestDigest(input, ninLookupHmac));
    const replay = await this.database.withTransaction(context, async (client) => {
      const row = await this.findByIdempotency(client, context, idempotencyKey, digests);
      return row ? this.auditAndProject(client, context, row, 'identity.nin.resolve.replay') : null;
    });
    if (replay) return replay;
    const claimedDemographics: NinClaimedDemographics = {
      firstName: input.firstName,
      lastName: input.lastName,
      dateOfBirth: input.dateOfBirth,
      ...(input.gender ? { gender: input.gender } : {}),
    };

    // Q108: details that cannot be anyone's (a date of birth in the future
    // or before 1900, a name with a control character) are refused before
    // anything is sent, with 400 NIN_DETAILS_INVALID: the request body
    // checks only their shape, so this answers the website too. Otherwise a
    // (charged) check would be made, and its answer read as a bad provider
    // answer that trips the breaker.
    if (implausibleClaimedDemographics(claimedDemographics)) {
      const error = new DomainProblem(400, 'NIN_DETAILS_INVALID',
        'Check the name and the date of birth. The date of birth cannot be in the future or before 1900.');
      await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false });
      throw error;
    }

    // Q108: a live provider (QoreID) asks its switch for every check: the
    // admin control and its settings, never a cached answer.
    let switchedOn = this.provider.name !== 'unavailable';
    if (switchedOn && this.provider.isEnabled) {
      try {
        switchedOn = await this.provider.isEnabled();
      } catch (error) {
        // The switch could not be read: nothing was sent, the breaker is not
        // touched (this is not the NIN service failing).
        await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false });
        throw ninCheckNotStarted();
      }
    }
    if (!switchedOn) {
      // ID-0: NIN checks are switched off here (NIN_PROVIDER_MODE=unavailable,
      // or, Q108, QoreID's switch is off). That is a setting, not an outage:
      // the breaker is not touched, nothing is logged as a failure, and the
      // desk keeps the true message ("NIN verification is not configured").
      // Nothing is sent anywhere.
      const error = ninNotConfigured();
      await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false });
      throw error;
    }

    // 0098 G6 and QA item B1 (0219): the desk's seals, read here for every
    // check (where the demo and QA refusal was read before). The desk's QoreID
    // check takes no quota (Q109), so the desk asks the seals itself, before
    // anything else is read or sent. A desk of the sealed demo tenant never
    // causes a QoreID call: "not configured" (the holder read, 0137's guard
    // and its stored answers are never reached, the breaker is not touched);
    // the test provider, which sends nothing, goes on there as before. A QA
    // desk checks like a real desk, on the QA side (owner, 7 December 2026:
    // "QA NIN B"), once 0219's triggers are in place, and is "not configured"
    // while they are not. A seal that cannot be read, or reads a QA facility
    // with a real account, fails closed: "cannot be started", nothing sent.
    let seal: DeskSeal;
    try {
      seal = await this.deskSeal(context.facilityId, context.actor.accountId);
    } catch (error) {
      await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false });
      throw ninCheckNotStarted();
    }
    if (seal.kind === 'closed' || (seal.kind === 'demo' && this.provider.name === QOREID_PROVIDER)) {
      const error = ninNotConfigured();
      await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false, sealedTenant: true });
      throw error;
    }
    const side: NinSide = seal.kind === 'open' ? seal.side : 'real';
    const ninLookupHmac = side === 'sealed_qa' ? qaLookup : realLookup;
    const requestSha256 = side === 'sealed_qa' ? digests[1] : digests[0];
    // The QA side's audit rows say so; a real desk's keep exactly their keys.
    const sideDetails = side === 'sealed_qa' ? { sealedQa: true as const } : {};

    // Q110: a NIN on a Health ID keeps its checked answer with the record,
    // and the record is the answer. A NIN an active patient holds verified
    // (not revoked) is never sent to the NIN service from the desk (QoreID is
    // not paid again, however long ago it was checked): the name and date of
    // birth on that patient's record match, or the desk is told they do not.
    // Any other NIN is checked by the NIN service.
    const onHealthId = await this.ninOnHealthId(context, ninLookupHmac, claimedDemographics);
    let verification: NinVerificationResult;
    if (onHealthId?.verification) {
      verification = onHealthId.verification;
      await this.audit.record({
        correlationId: context.correlationId,
        actorType: 'staff',
        actorSubject: context.actor.subject,
        actorAccountId: context.actor.accountId,
        actorMembershipId: context.membershipId,
        organizationId: context.actor.facility?.organizationId,
        facilityId: context.facilityId,
        action: 'identity.nin.verify',
        resourceType: 'registration-case',
        outcome: 'success',
        purposeOfUse: context.purposeOfUse,
        details: { provider: verification.provider, ninCheck: 'match', providerCalled: false, healthIdRecord: true,
          ...sideDetails },
      });
    } else if (onHealthId) {
      // The desk's "does not match" from the record: nothing is sent, kept
      // or written, and the breaker is not asked.
      throw await this.ninNotVerified(context, onHealthId.provider, 'name_mismatch',
        { providerCalled: false, healthIdRecord: true, ...sideDetails });
    } else {
      verification = await this.verifyWithProvider(input, claimedDemographics, context, side);
    }

    const caseId = randomUUID();
    let protectedNin: ProtectedNin;
    try {
      protectedNin = this.protector.protect(input.nin, caseId, side);
    } catch (error) {
      await this.auditFailure(context, 'identity.nin.protect', error);
      throw error;
    }
    // Also a side slip: the case's lookup is the one the check and the holder read used.
    if (protectedNin.lookupHmac !== ninLookupHmac) {
      throw ninProtectionInconsistent();
    }
    const contact = deskFields ? this.protectContact(caseId, deskFields) : null;
    const statedHid = deskFields?.hasExistingHealthId && input.existingHealthId ? input.existingHealthId : null;
    try {
      return await this.database.withTransaction(context, async (client) => {
      const replay = await this.findByIdempotency(client, context, idempotencyKey, digests);
      if (replay) return this.auditAndProject(client, context, replay, 'identity.nin.resolve.replay');
      // 0219's N6: the case's lookup is stored under the side it was keyed on.
      await declareNinSide(client, side);

      const existing = await client.query<{
        patient_id: string;
        hid_code: string;
      }>(
        `select patient.id::text as patient_id, patient.hid_code
           from identity.patient_identifiers identifier
           join identity.patients patient on patient.id = identifier.patient_id
          where identifier.identifier_type = 'nin'
            and identifier.lookup_hmac = $1
            and identifier.verified
            and identifier.revoked_at is null
            and patient.status = 'active'
          limit 1`,
        [protectedNin.lookupHmac],
      );
      const existingPatient = existing.rows[0];
      if (onHealthId && existingPatient?.patient_id !== onHealthId.patientId) {
        // The patient or the NIN changed between the read and this write: the
        // match above no longer stands. Nothing is written; a retry decides
        // again.
        throw ninHolderChanged();
      }
      const candidates = existingPatient ? [] : await this.findCandidates(client, verification.demographics);
      // D13: the stated Health ID is a hint only. It never adds a candidate
      // (that would show staff a patient who gave this facility no consent,
      // and make a typo linkable): it only marks a patient who is already a
      // candidate by name and date of birth, or the verified NIN match.
      let statedOutcome: StatedHealthIdOutcome = 'none';
      if (statedHid) {
        const stated = await this.findStatedPatient(client, statedHid);
        const listed = stated ? candidates.find((candidate) => candidate.patientId === stated) : undefined;
        if (listed) listed.reasons = [...listed.reasons, 'stated_hid'];
        statedOutcome = stated && (listed || stated === existingPatient?.patient_id) ? 'matches' : 'no_match';
      }
      const status: RegistrationStatus = existingPatient
        ? 'resolved_existing_identity'
        : candidates.length > 0 ? 'review_required' : 'pending_new_identity_approval';
      const inserted = await client.query<{ id: string }>(
        NIN_CASE_INSERT_SQL,
        [
          caseId,
          context.facilityId,
          context.actor.accountId,
          context.membershipId,
          status,
          verification.demographics.firstName,
          verification.demographics.lastName,
          `${verification.demographics.firstName} ${verification.demographics.lastName}`.trim(),
          verification.demographics.dateOfBirth,
          verification.demographics.gender ?? null,
          protectedNin.ciphertext,
          protectedNin.lookupHmac,
          protectedNin.last4,
          protectedNin.keyVersion,
          verification.provider,
          verification.reference,
          verification.verifiedAt,
          idempotencyKey,
          requestSha256,
          existingPatient?.patient_id ?? null,
        ],
      );
      if (!inserted.rows[0]) throw new DomainProblem(503, 'REGISTRATION_CASE_NOT_CREATED', 'The registration case could not be created');
      if (contact) {
        await client.query(
          `insert into identity.registration_case_contacts (
             registration_case_id, facility_id, phone_ciphertext, address_ciphertext, key_version,
             stated_hid_code, created_by_account_id, created_by_membership_id
           ) values ($1, $2, $3, $4, $5, $6, $7, $8)`,
          [caseId, context.facilityId, contact.phone, contact.address, contact.keyVersion, statedHid,
            context.actor.accountId, context.membershipId],
        );
      }
      for (const candidate of candidates) {
        await client.query(
          NIN_CASE_CANDIDATE_INSERT_SQL,
          [caseId, candidate.patientId, candidate.score, JSON.stringify(candidate.reasons)],
        );
      }
      await client.query(
        `insert into identity.registration_case_events (
           case_id, event_type, actor_account_id, actor_membership_id,
           facility_id, patient_id, details
         ) values ($1, $2, $3, $4, $5, $6, $7::jsonb)`,
        [
          caseId,
          existingPatient ? 'verified_existing' : status,
          context.actor.accountId,
          context.membershipId,
          context.facilityId,
          existingPatient?.patient_id ?? null,
          JSON.stringify({ provider: verification.provider, candidateCount: candidates.length,
            contactRecorded: Boolean(contact), statedHealthId: statedOutcome }),
        ],
      );
      if (existingPatient) {
        if (contact) await this.copyContact(client, caseId, existingPatient.patient_id, context);
        await this.outbox(client, 'PatientIdentityResolved', caseId, 1,
          existingPatient.patient_id, context, { resolution: 'verified-existing' });
      }
      await this.audit.recordWithClient(client, {
        correlationId: context.correlationId,
        actorType: 'staff',
        actorSubject: context.actor.subject,
        actorAccountId: context.actor.accountId,
        actorMembershipId: context.membershipId,
        organizationId: context.actor.facility?.organizationId,
        facilityId: context.facilityId,
        patientId: existingPatient?.patient_id,
        action: 'identity.nin.resolve',
        resourceType: 'registration-case',
        resourceId: caseId,
        outcome: 'success',
        purposeOfUse: context.purposeOfUse,
        details: {
          provider: verification.provider,
          ninCheck: 'match',
          status,
          candidateCount: candidates.length,
          matchedExistingIdentity: Boolean(existingPatient),
          contactRecorded: Boolean(contact),
          statedHealthId: statedOutcome,
          ...sideDetails,
        },
      });
      const row = await this.loadCase(client, caseId);
      return this.project(row);
      });
    } catch (error) {
      if (isNinSideMismatch(error)) {
        logNinSideMismatch('resolve', context.correlationId);
        throw ninProtectionInconsistent();
      }
      if (isConstraintViolation(error, 'registration_cases_facility_id_created_by_account_id_idempotency_key_key')) {
        return this.database.withTransaction(context, async (client) => {
          const concurrentReplay = await this.findByIdempotency(client, context, idempotencyKey, digests);
          if (!concurrentReplay) throw error;
          return this.auditAndProject(client, context, concurrentReplay, 'identity.nin.resolve.replay');
        });
      }
      if (isConstraintViolation(error, 'registration_cases_active_nin_uq')) {
        throw new DomainProblem(409, 'NIN_REGISTRATION_IN_PROGRESS', 'This verified identity is already in a governed registration workflow');
      }
      throw error;
    }
  }

  async getCase(caseId: string, context: DataAccessContext): Promise<RegistrationCaseResult> {
    return this.database.withTransaction(context, async (client) => {
      const row = await this.loadCase(client, caseId);
      await this.audit.recordWithClient(client, {
        correlationId: context.correlationId,
        actorType: 'staff',
        actorSubject: context.actor.subject,
        actorAccountId: context.actor.accountId,
        actorMembershipId: context.membershipId,
        organizationId: context.actor.facility?.organizationId,
        facilityId: context.facilityId,
        action: 'identity.registration-case.read',
        resourceType: 'registration-case',
        resourceId: caseId,
        outcome: 'success',
        purposeOfUse: context.purposeOfUse,
        details: { status: row.status, candidatesShown: row.status === 'review_required'
          && (row.identity_evidence !== 'none' || (context.actor.permissions.includes('identity.registration.approve')
            && row.created_by_account_id !== context.actor.accountId)) },
      });
      // 0130 (owner Q106): for a registration without a NIN, only an approver
      // who did not start the case sees who might be the same person; the
      // desk sees the outcome only.
      const showsCandidates = row.status === 'review_required'
        && (row.identity_evidence !== 'none'
          || (context.actor.permissions.includes('identity.registration.approve')
            && row.created_by_account_id !== context.actor.accountId));
      const candidates = showsCandidates ? (await client.query<{
        patientId: string; fullName: string; dateOfBirth: string | null;
      }>(`select patient.id::text as "patientId", patient.full_name as "fullName", patient.dob::text as "dateOfBirth"
           from identity.registration_case_candidates candidate
           join identity.patients patient on patient.id = candidate.patient_id
          where candidate.case_id = $1 order by candidate.match_score desc, patient.id limit 50`, [caseId])).rows : [];
      return { ...this.project(row), candidates };
    });
  }

  /**
   * SX-10: the registration cases of this facility, newest first. 'mine' is
   * the cases this member started; 'facility' is every case here and needs
   * identity.registration.approve. No NIN digits are read or returned. The
   * read is audited with the cases and patients shown.
   */
  async listCases(input: ListRegistrationCasesDto, context: DataAccessContext): Promise<RegistrationCaseList> {
    const view: RegistrationCaseListView = input.view ?? 'mine';
    const limit = input.limit ?? 50;
    const auditBase = {
      correlationId: context.correlationId,
      actorType: 'staff' as const,
      actorSubject: context.actor.subject,
      actorAccountId: context.actor.accountId,
      actorMembershipId: context.membershipId,
      organizationId: context.actor.facility?.organizationId,
      facilityId: context.facilityId,
      action: 'identity.registration-case.list',
      resourceType: 'registration-case',
      purposeOfUse: context.purposeOfUse,
    };
    if (view === 'facility' && !context.actor.permissions.includes('identity.registration.approve')) {
      await this.audit.record({ ...auditBase, outcome: 'denied', details: { view } });
      throw new DomainProblem(403, 'REGISTRATION_CASE_LIST_DENIED',
        'Only staff who approve registrations can see every case at this facility.');
    }
    const cursor = input.cursor === undefined ? null : decodeCaseCursor(input.cursor);
    return this.database.withTransaction(context, async (client) => {
      const result = await client.query<CaseListRow>(
        `select
           registration.id::text,
           registration.status,
           registration.row_version::text,
           registration.resolved_patient_id::text,
           patient.hid_code as resolved_hid_code,
           (select count(*)::text from identity.registration_case_candidates candidate
             where candidate.case_id = registration.id) as candidate_count,
           exists (select 1 from identity.registration_case_contacts contact
                    where contact.registration_case_id = registration.id and contact.erased_at is null) as contact_recorded,
           ${CASE_NIN_VERIFIED},
           registration.identity_evidence,
           registration.full_name,
           registration.dob::text as dob,
           registration.created_at,
           registration.updated_at,
           registration.created_at::text as created_at_cursor,
           (registration.created_by_account_id = $2::uuid) as created_by_me,
           registration.created_by_membership_id::text as created_by_membership_id,
           case when starter_account.status = 'deleted' then null
                else coalesce(nullif(btrim(starter_account.display_name), ''),
                              nullif(btrim(starter.full_name), '')) end as created_by_name
         from identity.registration_cases registration
         left join identity.patients patient on patient.id = registration.resolved_patient_id
         left join identity.staff_facility_memberships starter_membership
           on starter_membership.id = registration.created_by_membership_id
          and starter_membership.facility_id = registration.facility_id
         left join identity.staff starter
           on starter.id = starter_membership.staff_id
          and starter.account_id = starter_membership.account_id
         left join auth.accounts starter_account on starter_account.id = starter.account_id
        where registration.facility_id = platform.current_facility_id()
          and ($1::text = 'facility' or registration.created_by_account_id = $2::uuid)
          and ($3::text is null or registration.status = $3::text)
          and ($4::timestamptz is null or (registration.created_at, registration.id) < ($4::timestamptz, $5::uuid))
          and ($7::text is null or registration.identity_evidence = $7::text)
        order by registration.created_at desc, registration.id desc
        limit $6`,
        [view, context.actor.accountId, input.status ?? null, cursor?.createdAt ?? null, cursor?.caseId ?? null, limit + 1,
          input.evidence === undefined ? null : input.evidence === 'none' ? 'none' : 'nin_verified'],
      );
      const rows = result.rows.slice(0, limit);
      const last = rows[rows.length - 1];
      const nextCursor = result.rows.length > limit && last ? encodeCaseCursor(last.created_at_cursor, last.id) : null;
      const cases = rows.map((row): RegistrationCaseListItem => ({
        ...this.project(row),
        fullName: row.full_name,
        dateOfBirth: row.dob,
        createdAt: new Date(row.created_at).toISOString(),
        updatedAt: new Date(row.updated_at).toISOString(),
        createdByMe: row.created_by_me === true,
        createdByMembershipId: row.created_by_membership_id,
        createdByName: row.created_by_name ?? null,
      }));
      await this.audit.recordWithClient(client, {
        ...auditBase,
        outcome: 'success',
        details: {
          view,
          status: input.status ?? null,
          ...(input.evidence ? { evidence: input.evidence } : {}),
          page: cursor ? 'next' : 'first',
          count: cases.length,
          caseIds: cases.map((item) => item.caseId),
          patientIds: [...new Set(cases.flatMap((item) => item.patient ? [item.patient.patientId] : []))],
        },
      });
      return { view, cases, nextCursor };
    });
  }

  async approveNew(caseId: string, input: ApproveRegistrationCaseDto, idempotencyHeader: string | undefined, context: DataAccessContext): Promise<RegistrationCaseResult> {
    const idempotencyKey = requireIdempotencyKey(idempotencyHeader);
    const requestSha256 = requestDigest('identity.registration-case.approve-new', { caseId, input });
    return this.hidGenerator.reserve<RegistrationCaseResult>(async (candidateHid) => {
      try {
        const result: RegistrationCaseResult = await this.database.withTransaction(context, async (client) => {
          const row = await this.loadCaseForUpdate(client, caseId);
          if (row.status === 'approved_new_identity') {
            this.assertReviewReplay(row, idempotencyKey, requestSha256, 'approved_new_identity');
            return this.auditAndProject(client, context, row, 'identity.registration-case.approve-new.replay');
          }
          this.assertCaseVersion(row, input.expectedVersion);
          if (row.status !== 'pending_new_identity_approval') {
            throw new ConflictException('This registration case is not awaiting new-identity approval');
          }
          const existing = await client.query('select 1 from identity.patient_identifiers where identifier_type = \'nin\' and lookup_hmac = $1 and verified and revoked_at is null limit 1', [row.nin_lookup_hmac]);
          if ((existing.rowCount ?? 0) > 0) throw new ConflictException('This NIN is already linked to a canonical patient');
          // QA item B1 (0219): the desk's seals, read in this transaction. At a QA facility 0219's N4 makes the
          // patient below a sealed QA patient in its own insert statement (no RETURNING: see the statement); the
          // identifier is stored under the case's side, declared first (N5).
          const side = declaredSideOf(deskSealOf((await client.query(DESK_SEALS_SQL,
            [context.facilityId ?? null, context.actor.accountId ?? null])).rows[0]));
          const patientId = randomUUID();
          await client.query(
            NIN_REGISTRATION_PATIENT_INSERT_SQL,
            [patientId, candidateHid, row.first_name, row.last_name, row.full_name, row.dob, row.gender],
          );
          await declareNinSide(client, side);
          await client.query(
            NIN_IDENTIFIER_INSERT_SQL,
            [randomUUID(), patientId, row.nin_ciphertext, row.nin_lookup_hmac, row.nin_key_version, `****${row.nin_last4}`, row.verified_at, row.verification_provider, row.verification_reference, caseId],
          );
          await client.query(
            `update identity.registration_cases
                set status = 'approved_new_identity', resolved_patient_id = $1,
                    reviewed_by_account_id = $2, reviewed_by_membership_id = $3,
                    review_reason = $4, review_idempotency_key = $5, review_request_sha256 = $6,
                    row_version = row_version + 1, updated_at = clock_timestamp()
              where id = $7`,
            [patientId, context.actor.accountId, context.membershipId, input.reason, idempotencyKey, requestSha256, caseId],
          );
          if (row.has_contact) await this.copyContact(client, caseId, patientId, context);
          await client.query(
            `insert into identity.registration_case_events (
               case_id, event_type, actor_account_id, actor_membership_id,
               facility_id, patient_id, reason
             ) values ($1, 'approved_new_identity', $2, $3, $4, $5, $6)`,
            [caseId, context.actor.accountId, context.membershipId, context.facilityId, patientId, input.reason],
          );
          await this.outbox(client, 'PatientRegistered', caseId, 2, patientId, context,
            { source: 'governed-nin-registration' });
          await this.outbox(client, 'PatientIdentifierAdded', caseId, 2, patientId, context,
            { identifierType: 'nin', verified: true });
          await this.audit.recordWithClient(client, {
            correlationId: context.correlationId,
            actorType: 'staff',
            actorSubject: context.actor.subject,
            actorAccountId: context.actor.accountId,
            actorMembershipId: context.membershipId,
            organizationId: context.actor.facility?.organizationId,
            facilityId: context.facilityId,
            patientId,
            action: 'identity.registration-case.approve-new',
            resourceType: 'registration-case',
            resourceId: caseId,
            outcome: 'success',
            purposeOfUse: context.purposeOfUse,
            details: { status: 'approved_new_identity' },
          });
          return this.project(await this.loadCase(client, caseId));
        });
        return { reserved: true as const, result };
      } catch (error) {
        if (isHidCollision(error)) return { reserved: false as const };
        if (isConstraintViolation(error, 'patient_identifiers_lookup_uq')) {
          throw new DomainProblem(409, 'NIN_ALREADY_LINKED', 'This verified identity is already linked to a canonical patient');
        }
        if (isNinSideMismatch(error)) {
          logNinSideMismatch('approve-new', context.correlationId);
          throw ninProtectionInconsistent();
        }
        if (isNinRegistrationSealedFacility(error)) {
          throw new DomainProblem(403, 'NIN_REGISTRATION_NOT_AVAILABLE', 'NIN registration is off at this facility.');
        }
        throw error;
      }
    });
  }

  async enroll(caseId: string, input: EnrollPatientDto, header: string | undefined, context: DataAccessContext) {
    const key = requireIdempotencyKey(header);
    const digest = requestDigest('identity.patient.enroll', { caseId, input });
    try {
      return await this.database.withTransaction(context, async (client) => {
        const row = (await client.query<{ patient_id: string; hid: string; account_id: string; replayed: boolean }>(
          'select * from identity.enroll_registered_patient($1::uuid, $2::bigint, $3, $4, $5, $6::char(64))',
          [caseId, input.expectedVersion, input.email, input.reason, key, digest],
        )).rows[0];
        if (!row) throw new DomainProblem(503, 'PATIENT_ENROLLMENT_UNAVAILABLE', 'Patient enrollment is unavailable');
        return { patientId: row.patient_id, hid: row.hid, contactVerificationRequired: true, replayed: row.replayed };
      });
    } catch (error) {
      const code = error && typeof error === 'object' && 'code' in error ? error.code : null;
      if (code === '23505' || code === '23514' || code === '40001') {
        throw new DomainProblem(409, 'PATIENT_ENROLLMENT_CONFLICT', 'Registration or account state changed; review this case before retrying');
      }
      // QA item B1 (0219's N3): no app login at a QA facility's desk, nor for a QA patient at any desk.
      if (code === '42501' && error && typeof error === 'object' && 'message' in error
        && error.message === 'PATIENT_ENROLLMENT_SEALED_FACILITY') {
        throw new DomainProblem(403, 'PATIENT_ENROLLMENT_NOT_AVAILABLE',
          'QA test patients can\'t be given an app login at the desk.');
      }
      if (code === '42501') throw new DomainProblem(403, 'PATIENT_ENROLLMENT_DENIED', 'Patient enrollment is not authorized');
      if (code === 'P0002') throw new DomainProblem(404, 'REGISTRATION_CASE_NOT_FOUND', 'Registration case was not found');
      throw error;
    }
  }

  async linkExisting(caseId: string, input: LinkRegistrationCaseDto, idempotencyHeader: string | undefined, context: DataAccessContext): Promise<RegistrationCaseResult> {
    const idempotencyKey = requireIdempotencyKey(idempotencyHeader);
    const requestSha256 = requestDigest('identity.registration-case.link-existing', { caseId, input });
    try {
      return await this.database.withTransaction(context, async (client) => {
        const row = await this.loadCaseForUpdate(client, caseId);
        if (row.status === 'linked_existing') {
          this.assertReviewReplay(row, idempotencyKey, requestSha256, 'linked_existing');
          return this.auditAndProject(client, context, row, 'identity.registration-case.link-existing.replay');
        }
        this.assertCaseVersion(row, input.expectedVersion);
        if (row.status !== 'review_required') throw new ConflictException('This registration case is not awaiting duplicate review');
        // A candidate whose only reason is the stated Health ID never passed
        // the name and date-of-birth match, so it is not linkable (D13).
        const candidate = await client.query(
          `select 1 from identity.registration_case_candidates
            where case_id = $1 and patient_id = $2
              and match_reasons <> '["stated_hid"]'::jsonb
            limit 1`,
          [caseId, input.patientId],
        );
        if ((candidate.rowCount ?? 0) === 0) throw new DomainProblem(409, 'PATIENT_NOT_A_REVIEW_CANDIDATE', 'The selected patient was not a reviewed candidate');
        const existing = await client.query('select 1 from identity.patient_identifiers where identifier_type = \'nin\' and lookup_hmac = $1 and verified and revoked_at is null limit 1', [row.nin_lookup_hmac]);
        if ((existing.rowCount ?? 0) > 0) throw new ConflictException('This NIN is already linked to a canonical patient');
        // QA item B1 (0219's N5): the identifier is stored under the case's side, declared in this transaction.
        await declareNinSide(client, declaredSideOf(deskSealOf((await client.query(DESK_SEALS_SQL,
          [context.facilityId ?? null, context.actor.accountId ?? null])).rows[0])));
        await client.query(
          NIN_IDENTIFIER_INSERT_SQL,
          [randomUUID(), input.patientId, row.nin_ciphertext, row.nin_lookup_hmac, row.nin_key_version, `****${row.nin_last4}`, row.verified_at, row.verification_provider, row.verification_reference, caseId],
        );
        await client.query(
          `update identity.registration_cases
              set status = 'linked_existing', resolved_patient_id = $1,
                  reviewed_by_account_id = $2, reviewed_by_membership_id = $3,
                  review_reason = $4, review_idempotency_key = $5, review_request_sha256 = $6,
                  row_version = row_version + 1, updated_at = clock_timestamp()
            where id = $7`,
          [input.patientId, context.actor.accountId, context.membershipId, input.reason, idempotencyKey, requestSha256, caseId],
        );
        if (row.has_contact) await this.copyContact(client, caseId, input.patientId, context);
        await client.query(
          `insert into identity.registration_case_events (
             case_id, event_type, actor_account_id, actor_membership_id,
             facility_id, patient_id, reason
           ) values ($1, 'linked_existing', $2, $3, $4, $5, $6)`,
          [caseId, context.actor.accountId, context.membershipId, context.facilityId, input.patientId, input.reason],
        );
        await this.outbox(client, 'PatientIdentifierAdded', caseId, 2, input.patientId, context,
          { identifierType: 'nin', verified: true });
        await this.outbox(client, 'PatientIdentityResolved', caseId, 2, input.patientId, context,
          { resolution: 'reviewed-existing' });
        await this.audit.recordWithClient(client, {
          correlationId: context.correlationId,
          actorType: 'staff',
          actorSubject: context.actor.subject,
          actorAccountId: context.actor.accountId,
          actorMembershipId: context.membershipId,
          organizationId: context.actor.facility?.organizationId,
          facilityId: context.facilityId,
          patientId: input.patientId,
          action: 'identity.registration-case.link-existing',
          resourceType: 'registration-case',
          resourceId: caseId,
          outcome: 'success',
          purposeOfUse: context.purposeOfUse,
          details: { status: 'linked_existing' },
        });
        return this.project(await this.loadCase(client, caseId));
      });
    } catch (error) {
      if (isConstraintViolation(error, 'patient_identifiers_lookup_uq')) {
        throw new DomainProblem(409, 'NIN_ALREADY_LINKED', 'This verified identity is already linked to a canonical patient');
      }
      if (isNinSideMismatch(error)) {
        logNinSideMismatch('link-existing', context.correlationId);
        throw ninProtectionInconsistent();
      }
      throw error;
    }
  }

  private outbox(
    client: PoolClient,
    eventType: 'PatientRegistered' | 'PatientIdentifierAdded' | 'PatientIdentityResolved',
    aggregateId: string,
    aggregateVersion: number,
    patientId: string,
    context: DataAccessContext,
    payload: Readonly<Record<string, unknown>>,
  ) {
    return client.query(
      `insert into identity.outbox_events (
         event_type, aggregate_id, aggregate_version, facility_id,
         patient_id, correlation_id, payload
       ) values ($1, $2, $3, $4, $5, $6, $7::jsonb)`,
      [eventType, aggregateId, aggregateVersion, context.facilityId,
        patientId, context.correlationId, JSON.stringify(payload)],
    );
  }

  /**
   * 0114 (D10): the phone and the address (addressLine, city, stateCode, lga
   * as JSON) encrypted for this case. Only ciphertext leaves this method; no
   * value goes to an event, the outbox or the audit.
   */
  private protectContact(caseId: string, input: DeskFields) {
    return {
      phone: this.fieldProtector.encrypt(registrationCaseContactLabel(caseId, 'phone'), input.phone),
      address: this.fieldProtector.encrypt(registrationCaseContactLabel(caseId, 'address'), JSON.stringify({
        addressLine: input.addressLine, city: input.city, stateCode: input.stateCode, lga: input.lga,
      })),
      keyVersion: this.fieldProtector.keyVersion,
    };
  }

  /** The active patient with this Health ID, if any (D13). */
  private async findStatedPatient(client: PoolClient, hid: string): Promise<string | null> {
    const found = await client.query<{ id: string }>(
      `select id::text from identity.patients where upper(hid_code) = $1 and status = 'active' limit 1`, [hid]);
    return found.rows[0]?.id ?? null;
  }

  /**
   * 0114: the facility-held, unverified copy of the case's phone and address
   * for the patient the case resolved to (the database checks it is the
   * case's own ciphertext, patient and facility). Same transaction as the
   * resolution.
   */
  private copyContact(client: PoolClient, caseId: string, patientId: string, context: DataAccessContext) {
    return client.query(
      `insert into identity.patient_facility_contacts (
         patient_id, facility_id, registration_case_id, phone_ciphertext, address_ciphertext, key_version,
         created_by_account_id, created_by_membership_id)
       select $1::uuid, contact.facility_id, contact.registration_case_id, contact.phone_ciphertext,
              contact.address_ciphertext, contact.key_version, $3::uuid, $4::uuid
         from identity.registration_case_contacts contact
        where contact.registration_case_id = $2::uuid and contact.erased_at is null`,
      [patientId, caseId, context.actor.accountId, context.membershipId],
    );
  }

  private async findCandidates(client: PoolClient, demographics: NinClaimedDemographics) {
    const result = await client.query<CandidateRow>(
      `select id::text, first_name, last_name, full_name, dob::text
         from identity.patients
        where status = 'active'
          and (dob = $1::date or lower(first_name) = lower($2) or lower(last_name) = lower($3))
        order by created_at asc
        limit 100`,
      [demographics.dateOfBirth, demographics.firstName, demographics.lastName],
    );
    return rankCandidates(result.rows, demographics);
  }

  /**
   * Q108: the NIN service's check of a NIN no Health ID holds verified with
   * the desk's details (QoreID through 0137's guard, or the test provider),
   * behind the breaker. Returns a match; any other answer is thrown.
   */
  private async verifyWithProvider(input: ResolveNinDto, claimedDemographics: NinClaimedDemographics,
    context: DataAccessContext, side: NinSide): Promise<NinVerificationResult> {
    const verification = await this.checkWithProvider(input.nin, claimedDemographics, context, side);
    const sideDetails = side === 'sealed_qa' ? { sealedQa: true as const } : {};
    if (!verification.verified) {
      const ninCheck = verification.outcome === 'name_mismatch' ? 'name_mismatch' : 'no_match';
      throw await this.ninNotVerified(context, verification.provider, ninCheck,
        { ...(verification.stored ? { storedAnswer: true as const } : {}), ...sideDetails });
    }
    // Q108: every NIN check is audited on its own, before the case is
    // written, so a charged check that matched is on record even when the
    // case then cannot be created (for example, already in a workflow).
    await this.audit.record({
      correlationId: context.correlationId,
      actorType: 'staff',
      actorSubject: context.actor.subject,
      actorAccountId: context.actor.accountId,
      actorMembershipId: context.membershipId,
      organizationId: context.actor.facility?.organizationId,
      facilityId: context.facilityId,
      action: 'identity.nin.verify',
      resourceType: 'registration-case',
      outcome: 'success',
      purposeOfUse: context.purposeOfUse,
      details: { provider: verification.provider, ninCheck: 'match',
        ...(verification.stored ? { storedAnswer: true } : {}), ...sideDetails },
    });
    return verification;
  }

  /**
   * Q108: the NIN service's check of a NIN (QoreID through 0137's guard, or
   * the test provider) with the given name and date of birth, behind the
   * breaker. Answers the result, matched or not; the NIN service's failures
   * and the guard's refusals are thrown, each counted (or not) by the
   * breaker as D4 says. resolve's and ID-6's (checkNinForLink) checks.
   */
  private async checkWithProvider(nin: string, claimedDemographics: NinClaimedDemographics,
    context: DataAccessContext, side: NinSide): Promise<NinVerificationResult> {
    let verification: NinVerificationResult;
    try {
      // ID-0: while the NIN service breaker is tripped, no check is sent.
      this.ninBreaker.assertAvailable();
    } catch (error) {
      // The NIN was not sent to the NIN service; the audit row says so.
      await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false, breaker: 'open' });
      throw error;
    }
    // Q108/Q109: each live check is charged. QoreID's check (the only live
    // one) is 0137's once-per-NIN guard, so a resend of this request, another
    // desk's request and any other path's check of the same NIN make one
    // QoreID call while its answer is kept, but for 0137's exceptions (the
    // contract's "One QoreID check per NIN": a sign-up after a profile
    // check's incomplete record; a desk check or a sign-up after a profile
    // check's "no record" or unusable answer, kept for the profile's question
    // only; a key version change); a match is answered by the case it created
    // (resolve finds it first). No limit per staff account, per facility or
    // across Health ID.
    //
    // D4: the breaker counts only what the NIN service did for this request.
    // onSettled says how this request's own check ended; `late.then` says
    // what to do with an ending that comes after this request has answered:
    // nothing yet ('hold' it for the code below), count it ('count'), or
    // record only an answer, the wait having been counted ('answer_only').
    const late: { then: 'hold' | 'count' | 'answer_only'; settlement?: NinCheckSettlement } = { then: 'hold' };
    const onSettled = (settlement: NinCheckSettlement) => {
      if (late.then === 'count') this.countSettled(settlement, context.correlationId);
      else if (late.then === 'answer_only') { if (settlement.answered) this.ninBreaker.recordSuccess(); }
      else late.settlement = settlement;
    };
    try {
      verification = await this.provider.verify({
        nin,
        side,
        claimedDemographics,
        correlationId: context.correlationId,
        onSettled,
      });
      assertSafeNinVerificationResult(verification, this.provider.name, nin);
    } catch (error) {
      if (isNinNotConfigured(error) || isNinCheckNotStarted(error) || isNinCheckRefusedUnsent(error)) {
        // Q108: switched off, or the switch could not be read, between the
        // switch check and the check; 0137: the once-per-NIN guard refused
        // it (this NIN is being checked or is held, or the guard's store or
        // keys are unavailable). Nothing was sent for this request: not an
        // outage, and the breaker's retry place is freed. The request may be
        // sent again; the guard decides whether QoreID is asked.
        this.ninBreaker.release();
        await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false });
        throw error;
      }
      if (isStoredNinAnswer(error)) {
        // 0137: the NIN service's earlier answer, kept (an answer HID cannot
        // use), given again. Nothing was sent for this request: not counted,
        // and the retry place is freed.
        this.ninBreaker.release();
        await this.auditFailure(context, 'identity.nin.verify', error,
          { providerCalled: true, ninCheck: 'provider_error', storedAnswer: true });
        throw error;
      }
      if (isNinCheckStillRunning(error)) {
        // 0137: this request's wait ended; the check goes on and its answer
        // is kept for the retry. D4: the wait running out counts as one
        // failure (504), as any timeout of the NIN service, so checks it
        // never answers open the breaker after the usual number of waits.
        // When the check then answers, that answer is recorded as a success;
        // when it fails, it is not counted a second time.
        this.ninBreaker.recordFailure(error, { correlationId: context.correlationId, provider: this.provider.name });
        if (late.settlement?.answered) this.ninBreaker.recordSuccess();
        else if (!late.settlement) late.then = 'answer_only';
        await this.auditFailure(context, 'identity.nin.verify', error,
          { providerCalled: true, ninCheck: 'provider_error' });
        throw error;
      }
      if (isNinCheckOwnFault(error)) {
        // D4: raised by HID's own code or database (the guard's audit write
        // or store), not by the NIN service: never counted. What the NIN
        // service did for this request, if it was asked, is counted instead,
        // now or when it ends; until then the retry place is freed.
        if (late.settlement) this.countSettled(late.settlement, context.correlationId);
        else {
          this.ninBreaker.release();
          late.then = 'count';
        }
        await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: true });
        throw error;
      }
      this.ninBreaker.recordFailure(error, { correlationId: context.correlationId, provider: this.provider.name });
      await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: true, ninCheck: 'provider_error' });
      throw error;
    }
    // A stored answer is not the NIN service answering now: it neither
    // clears the failures nor closes a breaker that is letting one check
    // through; it only frees that place.
    if (verification.stored) this.ninBreaker.release();
    else this.ninBreaker.recordSuccess();
    return verification;
  }

  /**
   * ID-6 (0138): the desk's check of a NIN for a patient already registered
   * at this facility, with the name and date of birth on the patient's own
   * record, through every gate resolve's check passes: NIN checks deferred
   * or switched off (Q108), a desk of the sealed demo or QA tenant (0098 G6,
   * 0123 G6q: nothing is sent), Q110 (a NIN a Health ID holds is answered
   * by that record, never sent), then the NIN service behind the breaker and
   * 0137's guard (checkWithProvider). Answers whether the details matched;
   * the NIN service's failures and the guard's refusals are thrown as for
   * resolve. Details that cannot be anyone's are answered "not matched"
   * without a (charged) check. `holderPatientId` is the record that holds
   * the NIN under Q110, for the caller's audit only.
   *
   * QA item B1 (0219): `seal` is the desk's seals, which the link read in
   * its precheck's transaction (the precheck's answers depend on the side,
   * so it is read first); `ninLookupHmac` is the seal's side's lookup. The
   * sealed demo tenant's desk (QoreID) and a QA desk before 0219 are "not
   * configured"; a QA desk with 0219 checks on the QA side.
   */
  async checkNinForLink(nin: string, ninLookupHmac: string, claimed: NinClaimedDemographics,
    context: DataAccessContext, seal: DeskSeal): Promise<NinLinkCheck> {
    if (this.provider.name === 'deferred') {
      const error = new DomainProblem(503, 'NIN_PROVIDER_DEFERRED', 'NIN verification is deferred for this staging environment');
      await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false });
      throw error;
    }
    if (implausibleClaimedDemographics(claimed)) {
      return { verified: false, outcome: 'no_match', providerCalled: false, stored: false, healthIdRecord: false };
    }
    let switchedOn = this.provider.name !== 'unavailable';
    if (switchedOn && this.provider.isEnabled) {
      try {
        switchedOn = await this.provider.isEnabled();
      } catch (error) {
        await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false });
        throw ninCheckNotStarted();
      }
    }
    if (!switchedOn) {
      const error = ninNotConfigured();
      await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false });
      throw error;
    }
    // 0098 G6: no QoreID call from the sealed demo tenant's desk (the test provider, which sends nothing, goes on
    // there as before); a QA desk before 0219 is refused as before.
    if (seal.kind === 'closed' || (seal.kind === 'demo' && this.provider.name === QOREID_PROVIDER)) {
      const error = ninNotConfigured();
      await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false, sealedTenant: true });
      throw error;
    }
    const side: NinSide = seal.kind === 'open' ? seal.side : 'real';
    const onHealthId = await this.ninOnHealthId(context, ninLookupHmac, claimed);
    if (onHealthId) {
      return { verified: onHealthId.verification !== undefined,
        outcome: onHealthId.verification ? 'match' : 'name_mismatch', providerCalled: false, stored: false,
        healthIdRecord: true, holderPatientId: onHealthId.patientId };
    }
    const verification = await this.checkWithProvider(nin, claimed, context, side);
    return { verified: verification.verified,
      outcome: verification.outcome ?? (verification.verified ? 'match' : 'no_match'),
      providerCalled: !verification.stored, stored: verification.stored === true, healthIdRecord: false,
      ...(verification.verified ? { reference: verification.reference } : {}) };
  }

  /**
   * 0098 G6 and QA item B1 (0219): the desk's seals (DESK_SEALS_SQL), read
   * outside any transaction. Throws when the read gives no usable answer, so
   * a caller fails closed.
   */
  async deskSeal(facilityId: string | undefined, accountId: string | undefined): Promise<DeskSeal> {
    const result = await this.database.query<QueryResultRow>(DESK_SEALS_SQL, [facilityId ?? null, accountId ?? null]);
    return deskSealOf(result?.rows?.[0]);
  }

  /** The active patient who holds this NIN verified and not revoked, with that check's evidence. */
  private readNinHolder(context: DataAccessContext, ninLookupHmac: string): Promise<NinHolderRow | undefined> {
    return this.database.withTransaction(context, async (client) => {
      const result = await client.query<NinHolderRow>(
        `select patient.id::text as patient_id, patient.first_name, patient.last_name, patient.dob::text as dob,
                patient.gender, identifier.verification_provider, identifier.verification_reference,
                identifier.verified_at
           from identity.patient_identifiers identifier
           join identity.patients patient on patient.id = identifier.patient_id
          where identifier.identifier_type = 'nin'
            and identifier.lookup_hmac = $1
            and identifier.verified
            and identifier.revoked_at is null
            and patient.status = 'active'
          limit 1`,
        [ninLookupHmac],
      );
      return result.rows[0];
    });
  }

  /**
   * Q110: the active patient who holds this NIN verified (not revoked), and
   * whether the name and date of birth the desk entered are the ones on that
   * patient's record (letter case and spacing ignored, first and last name
   * in that order; a record without a date of birth matches none): when they
   * are, a match from HID's own checked answer, with that answer's provider,
   * reference and time. Null when no active patient holds the NIN verified:
   * only then does the NIN service decide.
   */
  private async ninOnHealthId(context: DataAccessContext, ninLookupHmac: string,
    claimed: NinClaimedDemographics): Promise<NinOnHealthId | null> {
    let row: NinHolderRow | undefined;
    try {
      row = await this.readNinHolder(context, ninLookupHmac);
    } catch (error) {
      // Nothing was compared or sent: "cannot be started", the breaker untouched.
      await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false });
      throw ninCheckNotStarted();
    }
    if (!row) return null;
    const verifiedAt = row.verified_at ? new Date(row.verified_at) : undefined;
    if (typeof row.verification_provider !== 'string' || row.verification_provider.length < 1
      || typeof row.verification_reference !== 'string' || row.verification_reference.length < 1
      || !verifiedAt || !Number.isFinite(verifiedAt.getTime())) {
      // 0011 requires a verified NIN's evidence, so a row without it cannot
      // be read as the record's answer; the NIN is not sent either.
      const error = ninCheckNotStarted();
      await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false });
      throw error;
    }
    const provider = row.verification_provider;
    if (typeof row.first_name !== 'string' || typeof row.last_name !== 'string'
      || normalizedPersonName(row.first_name) !== normalizedPersonName(claimed.firstName)
      || normalizedPersonName(row.last_name) !== normalizedPersonName(claimed.lastName)
      || row.dob !== claimed.dateOfBirth) return { patientId: row.patient_id, provider };
    const gender = claimed.gender
      ?? (row.gender && CASE_GENDERS.has(row.gender) && row.gender !== 'unknown' ? row.gender : undefined);
    return {
      patientId: row.patient_id,
      provider,
      verification: {
        verified: true,
        outcome: 'match',
        provider,
        reference: row.verification_reference,
        verifiedAt: verifiedAt.toISOString(),
        // The desk's spelling, as for a NIN service match.
        demographics: { firstName: claimed.firstName, lastName: claimed.lastName, dateOfBirth: claimed.dateOfBirth,
          ...(gender ? { gender } : {}) },
      },
    };
  }

  /** D4: how this request's own check of the NIN service ended, counted: an answer as a success. */
  private countSettled(settlement: NinCheckSettlement, correlationId: string): void {
    if (settlement.answered) this.ninBreaker.recordSuccess();
    else this.ninBreaker.recordFailure(settlement.error, { correlationId, provider: this.provider.name });
  }

  /**
   * Audits a NIN that was not verified (denied) and returns the desk's 422:
   * no record of the NIN (Q117: QoreID's "no record" or its 404, the one
   * NIN_NOT_VERIFIED answer the desk, sign-up and the profile give), or a
   * record whose name or date of birth is not the desk's.
   */
  private async ninNotVerified(context: DataAccessContext, provider: string, ninCheck: 'no_match' | 'name_mismatch',
    extra: { storedAnswer?: true; providerCalled?: false; healthIdRecord?: true; sealedQa?: true } = {}): Promise<DomainProblem> {
    await this.audit.record({
      correlationId: context.correlationId,
      actorType: 'staff',
      actorSubject: context.actor.subject,
      actorAccountId: context.actor.accountId,
      actorMembershipId: context.membershipId,
      organizationId: context.actor.facility?.organizationId,
      facilityId: context.facilityId,
      action: 'identity.nin.verify',
      resourceType: 'registration-case',
      outcome: 'denied',
      purposeOfUse: context.purposeOfUse,
      details: { provider, ninCheck, ...extra },
    });
    return ninCheck === 'name_mismatch' ? new DomainProblem(422, 'NIN_VERIFICATION_FAILED',
      'The name or date of birth does not match the NIN record. Check the spelling and the date of birth.')
      : ninCouldNotBeVerified();
  }

  /** The case this facility's account started under the key; its stored digest must be one of `digests`. */
  private async findByIdempotency(client: PoolClient, context: DataAccessContext, key: string, digests: string[]) {
    const result = await client.query<RegistrationCaseRow>(
      `${CASE_SELECT}
       where registration.facility_id = $1
         and registration.created_by_account_id = $2
         and registration.idempotency_key = $3
       limit 1`,
      [context.facilityId, context.actor.accountId, key],
    );
    const row = result.rows[0];
    if (!row) return null;
    const digestResult = await client.query<{ request_sha256: string }>(
      `select request_sha256 from identity.registration_cases where id = $1`,
      [row.id],
    );
    const stored = digestResult.rows[0]?.request_sha256;
    if (typeof stored !== 'string' || !digests.includes(stored)) {
      throw new DomainProblem(409, 'IDEMPOTENCY_KEY_REUSED', 'Idempotency-Key was already used with a different request');
    }
    return row;
  }

  private async loadCase(client: PoolClient, caseId: string): Promise<RegistrationCaseRow> {
    const result = await client.query<RegistrationCaseRow>(
      `${CASE_SELECT}
       where registration.id = $1 and registration.facility_id = platform.current_facility_id()
       limit 1`,
      [caseId],
    );
    const row = result.rows[0];
    if (!row) throw new DomainProblem(404, 'REGISTRATION_CASE_NOT_FOUND', 'The registration case was not found');
    return row;
  }

  /**
   * Locks the case row, then reads it. PostgreSQL refuses FOR UPDATE on the
   * nullable side of the patient join, and the patient row is not changed
   * here, so only the case is locked. The read is a separate statement: under
   * READ COMMITTED it sees a review that committed while this one waited for
   * the lock, including the patient that review created.
   */
  private async loadCaseForUpdate(client: PoolClient, caseId: string): Promise<CaseDataRow> {
    const locked = await client.query(
      `select registration.id from identity.registration_cases registration
        where registration.id = $1 and registration.facility_id = platform.current_facility_id()
        for update`,
      [caseId],
    );
    if (!locked.rows[0]) throw new DomainProblem(404, 'REGISTRATION_CASE_NOT_FOUND', 'The registration case was not found');
    const result = await client.query<CaseDataRow>(
      `select registration.id::text, registration.status, registration.row_version::text,
              registration.resolved_patient_id::text, patient.hid_code as resolved_hid_code,
              registration.facility_id::text, registration.first_name, registration.last_name,
              registration.full_name, registration.dob::text, registration.gender,
              registration.nin_ciphertext, registration.nin_lookup_hmac, registration.nin_last4,
              registration.nin_key_version, registration.verification_provider,
              registration.verification_reference, registration.verified_at,
              registration.review_idempotency_key, registration.review_request_sha256,
              exists (select 1 from identity.registration_case_contacts contact
                       where contact.registration_case_id = registration.id
                         and contact.erased_at is null) as has_contact,
              ${CASE_NIN_VERIFIED},
              (select count(*)::text from identity.registration_case_candidates candidate where candidate.case_id = registration.id) as candidate_count
         from identity.registration_cases registration
         left join identity.patients patient on patient.id = registration.resolved_patient_id
        where registration.id = $1 and registration.facility_id = platform.current_facility_id()`,
      [caseId],
    );
    const row = result.rows[0];
    if (!row) throw new DomainProblem(404, 'REGISTRATION_CASE_NOT_FOUND', 'The registration case was not found');
    return row;
  }

  private assertCaseVersion(row: CaseDataRow, expectedVersion: number) {
    if (Number(row.row_version) !== expectedVersion) {
      throw new DomainProblem(412, 'VERSION_CONFLICT', 'The registration case has changed; reload before reviewing it');
    }
  }

  private assertReviewReplay(
    row: CaseDataRow,
    idempotencyKey: string,
    requestSha256: string,
    expectedStatus: 'approved_new_identity' | 'linked_existing',
  ) {
    if (row.status !== expectedStatus) {
      throw new ConflictException('This registration case has already completed a different transition');
    }
    if (row.review_idempotency_key !== idempotencyKey) {
      throw new ConflictException('This registration case has already completed; use a new workflow');
    }
    if (row.review_request_sha256 !== requestSha256) {
      throw new DomainProblem(409, 'IDEMPOTENCY_KEY_REUSED', 'Idempotency-Key was already used with a different request');
    }
  }

  private project(row: RegistrationCaseRow): RegistrationCaseResult {
    return {
      caseId: row.id,
      status: row.status,
      version: Number(row.row_version),
      candidateCount: Number(row.candidate_count),
      contactRecorded: row.contact_recorded === true,
      ninStatus: ninStatusOf(row.nin_verified),
      identityEvidence: row.identity_evidence === 'none' ? 'none' : 'nin',
      ...(row.resolved_patient_id && row.resolved_hid_code
        ? { patient: { patientId: row.resolved_patient_id, hid: row.resolved_hid_code } }
        : {}),
    };
  }

  private auditAndProject(client: PoolClient, context: DataAccessContext, row: RegistrationCaseRow, action: string) {
    return this.audit.recordWithClient(client, {
      correlationId: context.correlationId,
      actorType: 'staff',
      actorSubject: context.actor.subject,
      actorAccountId: context.actor.accountId,
      actorMembershipId: context.membershipId,
      organizationId: context.actor.facility?.organizationId,
      facilityId: context.facilityId,
      patientId: row.resolved_patient_id ?? undefined,
      action,
      resourceType: 'registration-case',
      resourceId: row.id,
      outcome: 'success',
      purposeOfUse: context.purposeOfUse,
      details: { status: row.status, candidateCount: Number(row.candidate_count) },
    }).then(() => this.project(row));
  }

  /**
   * `extra.providerCalled` (identity.nin.verify only) answers "was this NIN
   * sent to the NIN service?": false for a refusal before any check was sent
   * (deferred, switched off, or the breaker is tripped), true when the
   * service was asked and the check failed.
   */
  private async auditFailure(context: DataAccessContext, action: string, error: unknown,
    extra: { providerCalled?: boolean; breaker?: 'open'; ninCheck?: 'provider_error'; storedAnswer?: true;
      sealedTenant?: true } = {}) {
    await this.audit.record({
      correlationId: context.correlationId,
      actorType: 'staff',
      actorSubject: context.actor.subject,
      actorAccountId: context.actor.accountId,
      actorMembershipId: context.membershipId,
      organizationId: context.actor.facility?.organizationId,
      facilityId: context.facilityId,
      action,
      resourceType: 'registration-case',
      outcome: 'failure',
      purposeOfUse: context.purposeOfUse,
      details: {
        provider: this.provider.name,
        errorType: error instanceof Error ? error.constructor.name : 'UnknownError',
        ...(error instanceof DomainProblem ? { code: error.code } : {}),
        ...extra,
      },
    });
  }
}

function rankCandidates(rows: readonly CandidateRow[], demographics: NinClaimedDemographics) {
  return rows.map((row) => scoreRegistrationCandidate(row, demographics))
    .filter((candidate) => candidate.score >= 65)
    .sort((left, right) => right.score - left.score)
    .slice(0, 20);
}

export function scoreRegistrationCandidate(row: CandidateRow, demographics: NinClaimedDemographics) {
    const first = similarity(normalizeName(row.first_name), normalizeName(demographics.firstName));
    const last = similarity(normalizeName(row.last_name), normalizeName(demographics.lastName));
    const dob = row.dob === demographics.dateOfBirth;
    const score = Math.round(first * 25 + last * 35 + (dob ? 40 : 0));
    const reasons = [
      ...(dob ? ['date_of_birth'] : []),
      ...(first >= 0.8 ? ['first_name'] : []),
      ...(last >= 0.8 ? ['last_name'] : []),
    ];
    return { patientId: row.id, score, reasons };
}

export function normalizeName(value: string): string {
  return value.normalize('NFKD').replace(/\p{Diacritic}/gu, '').toLowerCase().replace(/[^\p{L}\p{N}]+/gu, ' ').trim();
}

export function ninResolutionRequestDigest(input: ResolveNinDto, ninLookupHmac: string): string {
  return requestDigest('identity.nin.resolve', {
    ninLookupHmac,
    firstName: input.firstName,
    lastName: input.lastName,
    dateOfBirth: input.dateOfBirth,
    gender: input.gender ?? null,
    purpose: input.purpose,
    // 0114: the desk's fields, so a retry with other values is a new request.
    // Only when sent, so an old-shape body keeps its digest (contract 43.0).
    ...(deskFieldsOf(input) ? {
      phone: input.phone,
      addressLine: input.addressLine,
      city: input.city,
      stateCode: input.stateCode,
      lga: input.lga,
      hasExistingHealthId: input.hasExistingHealthId,
      existingHealthId: input.hasExistingHealthId ? input.existingHealthId ?? null : null,
    } : {}),
  });
}

export function similarity(left: string, right: string): number {
  if (!left || !right) return 0;
  if (left === right) return 1;
  const leftBigrams = new Set<string>();
  for (let index = 0; index < left.length - 1; index += 1) leftBigrams.add(left.slice(index, index + 2));
  const rightBigrams = new Set<string>();
  for (let index = 0; index < right.length - 1; index += 1) rightBigrams.add(right.slice(index, index + 2));
  let intersection = 0;
  for (const value of leftBigrams) if (rightBigrams.has(value)) intersection += 1;
  return (2 * intersection) / (leftBigrams.size + rightBigrams.size || 1);
}

function isHidCollision(error: unknown): boolean {
  return typeof error === 'object'
    && error !== null
    && (error as { code?: unknown }).code === '23505'
    && (error as { constraint?: unknown }).constraint === 'patients_hid_code_ci_uq';
}

/**
 * Q110: the NIN's holder changed between the holder read and the case being
 * written (the NIN was revoked or the patient made inactive), so the answer
 * from the record no longer stands. No NIN check is running: the code is
 * 0137's NIN_CHECK_IN_PROGRESS only because the website already does what
 * this needs with it (wait retryAfterSeconds, then retry with the same
 * Idempotency-Key, and the retry decides again); the text says what happened.
 */
export function ninHolderChanged(): DomainProblem {
  return new DomainProblem(409, 'NIN_CHECK_IN_PROGRESS',
    'The record for this NIN changed while it was being checked. Please wait a minute, then try again.', undefined,
    { extensions: { retryAfterSeconds: 60 } });
}

function isConstraintViolation(error: unknown, constraint: string): boolean {
  return typeof error === 'object'
    && error !== null
    && (error as { code?: unknown }).code === '23505'
    && (error as { constraint?: unknown }).constraint === constraint;
}

const CURSOR_CREATED_AT = /^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}(\.\d{1,6})?[+-]\d{2}(:\d{2})?$/;
const CURSOR_CASE_ID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

/** SX-10: the list position after a case, opaque to callers. */
export function encodeCaseCursor(createdAt: string, caseId: string): string {
  return Buffer.from(JSON.stringify([createdAt, caseId]), 'utf8').toString('base64url');
}

export function decodeCaseCursor(cursor: string): { createdAt: string; caseId: string } {
  const invalid = () => new DomainProblem(400, 'REGISTRATION_CASE_CURSOR_INVALID',
    'This page link is not valid. Start again from the first page.');
  let decoded: unknown;
  try {
    decoded = JSON.parse(Buffer.from(cursor, 'base64url').toString('utf8'));
  } catch {
    throw invalid();
  }
  if (!Array.isArray(decoded) || decoded.length !== 2) throw invalid();
  const [createdAt, caseId] = decoded as unknown[];
  if (typeof createdAt !== 'string' || !CURSOR_CREATED_AT.test(createdAt)
    || typeof caseId !== 'string' || !CURSOR_CASE_ID.test(caseId)) throw invalid();
  return { createdAt, caseId };
}

/** 0114: the desk fields, all present (the DTO refuses a partial set), or null for an old-shape body. */
interface DeskFields {
  phone: string;
  addressLine: string;
  city: string;
  stateCode: string;
  lga: string;
  hasExistingHealthId: boolean;
}

function deskFieldsOf(input: ResolveNinDto): DeskFields | null {
  const { phone, addressLine, city, stateCode, lga, hasExistingHealthId } = input;
  if (phone == null || addressLine == null || city == null || stateCode == null
    || lga == null || hasExistingHealthId == null) return null;
  return { phone, addressLine, city, stateCode, lga, hasExistingHealthId };
}

/** The sexes a registration case keeps (0011). */
const CASE_GENDERS = new Set(['female', 'male', 'intersex', 'other', 'unknown']);

/** A name as the desk's NIN checks compare it: letter case and spacing ignored. */
function normalizedPersonName(value: string): string {
  return value.trim().replace(/\s+/g, ' ').toLocaleUpperCase('en-NG');
}
