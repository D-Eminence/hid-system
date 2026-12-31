import { randomUUID } from 'node:crypto';
import { ConflictException, Inject, Injectable, Optional } from '@nestjs/common';
import type { PoolClient, QueryResultRow } from 'pg';
import { AuditService } from '../audit/audit.service';
import { DomainProblem, answeredProblem } from '../common/problem';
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
  type NinVerificationProvider, type NinVerificationResult } from './nin.types';
import { NinProviderBreaker } from './nin-provider-breaker';
import { ninStatusOf, patientHasVerifiedNinSql, type NinStatus } from './nin-status';
import { REPEATED_REQUEST_CONSTRAINT, WITHOUT_NIN_MESSAGES } from './registration-without-nin.service';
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
  /** D13: see CASE_STATED_HEALTH_ID. */
  stated_health_id?: 'matches' | 'no_match' | null;
  /** ID-0: see CASE_NIN_VERIFIED. */
  nin_verified?: boolean;
  /** 0130: 'none' for a registration without a NIN. */
  identity_evidence?: 'nin_verified' | 'none';
  created_by_account_id?: string;
}

/**
 * D13: how the Health ID the patient stated compares with what matching found.
 * 'no_match' covers both "no such Health ID" and "someone else", so neither the
 * record nor the answer tells staff whether a Health ID exists.
 */
type StatedHealthIdOutcome = 'none' | 'matches' | 'no_match';

interface CandidateRow extends QueryResultRow {
  patientId: string;
  score: number;
  reasons: string[];
}

/** The active patient whose Health ID was stated, and whether they are listed for the case already. */
interface StatedPatientRow extends QueryResultRow {
  id: string;
  first_name: string;
  last_name: string;
  dob: string | null;
  listed: boolean;
}

/** Listed for the stated Health ID, the same date of birth and one name: after a patient whose names both agree (95). */
const STATED_SCORE = 90;
/** Up to how many transactions an approval asks who was saved since its search began (savedSince). */
const MOST_TRANSACTIONS_ASKED = 500;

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
  stated_hid_code?: string | null;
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
  /**
   * D13, for a registration with a NIN whose patient gave a Health ID (else left out): 'matches' when it is the patient
   * the NIN found or one listed, 'no_match' when it is not, which does not say whether it is anyone's.
   */
  statedHealthId?: 'matches' | 'no_match';
  candidates?: Array<{ patientId: string; fullName: string; dateOfBirth: string | null }>;
  patient?: { patientId: string; hid: string };
}

/**
 * One case. While it is under review, whoever may see it in the list (the
 * member who started it, or an approver here) also gets the person it is about,
 * so an approver who opens it by its reference can compare that person with the
 * patients listed. The sex goes to approvers only: they register the patient
 * with it, and it can be the NIN record's (Q108), which the desk's answers never
 * tell. Everyone else who opens it learns that it waits, and who started it.
 */
export interface RegistrationCaseDetail extends Omit<RegistrationCaseResult, 'candidateCount' | 'candidates'> {
  /** Not for another member of the desk while it is under review. */
  candidateCount?: number;
  /** While it is under review: whether `candidates` holds the patients listed for it, or they are not shown to this caller. */
  candidatesShown?: boolean;
  /** `active` is false for a listed patient whose record is no longer active: it cannot be linked. */
  candidates: Array<{ patientId: string; fullName: string; dateOfBirth: string | null; active: boolean }>;
  fullName?: string;
  dateOfBirth?: string;
  gender?: string | null;
  createdByMe?: boolean;
  createdByMembershipId?: string;
  createdByName?: string | null;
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
 * 0098 G6 ("a demo account ... never causes a QoreID call"), 0123 G6q ("a QA
 * account consumes no QoreID quota") and 0123 D9 ("facility registration
 * needs a QoreID NIN check, refused for QA"): whether the desk's facility
 * ($1) or staff account ($2) is a member of the sealed demo or QA tenant,
 * through the helpers 0098 and 0123 grant Identity's runtime (security
 * definer; the members themselves are not readable). False for neither, and
 * for a null id. desk-nin-holder.integration.sql runs it word for word.
 */
export const SEALED_TENANT_SQL = `select coalesce(identity.sealed_demo_facility($1::uuid)
           or identity.sealed_qa_facility($1::uuid)
           or $2::uuid = any(identity.sealed_demo_ids('account'))
           or $2::uuid = any(identity.sealed_qa_ids('account')), false) as sealed`;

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
   * The name of the member who started the case, as a record shows a staff
   * member (rename B, the owner's decision of 7 December 2026): the staff
   * record's full name (the registered name), or "<display name> (registered
   * as <full name>)" when the login's display name differs from it (each
   * trimmed, compared in NFC, blank counting as unset); the display name when
   * the full name is unset; null once the login is deleted or when neither
   * is set, while a disabled or locked login is still named. So "All
   * registrations" can say who started it. A name only: no contact, account,
   * role or licence.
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

/**
 * D13: whether the Health ID the patient stated is the one of a patient listed for the case, or of the patient it
 * resolved to. Null when none is held, and for a registration without a NIN, whose desk is not told who matches (0130).
 * Each patient listed is read by id, their Health ID compared before the row rules: looked up by Health ID, which has no
 * index the rules let it use, the whole table would be read, and beyond some 40,000 patients the statement compiled each time.
 */
const CASE_STATED_HEALTH_ID = `(select case when patient.hid_code = contact.stated_hid_code
                       or exists (select 1 from identity.registration_case_candidates candidate
                                   where candidate.case_id = registration.id
                                     and (select true from identity.patients listed
                                           where listed.id = candidate.patient_id and listed.hid_code = contact.stated_hid_code))
                     then 'matches' else 'no_match' end
       from identity.registration_case_contacts contact
      where contact.registration_case_id = registration.id and contact.erased_at is null
        and contact.stated_hid_code is not null and registration.identity_evidence = 'nin_verified') as stated_health_id`;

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
    ${CASE_STATED_HEALTH_ID},
    ${CASE_NIN_VERIFIED},
    registration.identity_evidence,
    registration.created_by_account_id::text as created_by_account_id
  from identity.registration_cases registration
  left join identity.patients patient on patient.id = registration.resolved_patient_id
`;

/** The name of the member who started a case, as a record shows it (see RegistrationCaseListItem.createdByName). */
const CASE_STARTER_NAME = `case when starter_account.status = 'deleted' then null
                when nullif(btrim(starter.full_name), '') is null then nullif(btrim(starter_account.display_name), '')
                when nullif(btrim(starter_account.display_name), '') is null
                  or normalize(btrim(starter_account.display_name), nfc) = normalize(btrim(starter.full_name), nfc)
                  then btrim(starter.full_name)
                else btrim(starter_account.display_name) || ' (registered as ' || btrim(starter.full_name) || ')'
           end as created_by_name`;
const CASE_STARTER_JOINS = `left join identity.staff_facility_memberships starter_membership
           on starter_membership.id = registration.created_by_membership_id
          and starter_membership.facility_id = registration.facility_id
         left join identity.staff starter
           on starter.id = starter_membership.staff_id
          and starter.account_id = starter_membership.account_id
         left join auth.accounts starter_account on starter_account.id = starter.account_id`;

/** Who a case under review is about, and who started it: the list's fields, and the sex kept on the case. */
const CASE_PERSON_SQL = `select
           registration.full_name,
           registration.dob::text as dob,
           registration.gender,
           registration.created_by_membership_id::text as created_by_membership_id,
           ${CASE_STARTER_NAME}
         from identity.registration_cases registration
         ${CASE_STARTER_JOINS}
        where registration.id = $1 and registration.facility_id = platform.current_facility_id()`;

interface CasePersonRow extends QueryResultRow {
  full_name: string;
  dob: string;
  gender: string | null;
  created_by_membership_id: string;
  created_by_name: string | null;
}

/** The states of a NIN case nobody has decided. */
const UNDECIDED: ReadonlySet<RegistrationStatus> = new Set<RegistrationStatus>(['pending_new_identity_approval', 'review_required']);

/** approveNew's refusals that are audited with the case. linkExisting's all are. */
const RECORDED_REFUSALS: ReadonlySet<string> = new Set(['REGISTRATION_REVIEW_SECOND_PERSON_REQUIRED', 'REGISTRATION_NEW_MATCH_FOUND']);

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
    let ninLookupHmac: string;
    try {
      ninLookupHmac = this.protector.lookup(input.nin);
    } catch (error) {
      await this.auditFailure(context, 'identity.nin.protect', error);
      throw error;
    }
    const requestSha256 = ninResolutionRequestDigest(input, ninLookupHmac);
    const replay = await this.database.withTransaction(context, async (client) => {
      const row = await this.findByIdempotency(client, context, idempotencyKey, requestSha256);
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

    // 0098 G6, 0123 G6q and D9: a desk of the sealed demo or QA tenant never
    // causes a QoreID call. Both seals relied on QoreID's quota refusing
    // their accounts, and the desk's QoreID check takes no quota (Q109), so
    // the desk asks the seals itself, before anything else is read or sent:
    // for a sealed facility or account NIN checks are off, as they were
    // before Q108 ("not configured"; the holder read, 0137's guard and its
    // stored answers are never reached, the breaker is not touched). A seal
    // that cannot be read fails closed: "cannot be started", nothing sent.
    if (this.provider.name === QOREID_PROVIDER) {
      let sealed: boolean;
      try {
        sealed = await this.sealedTenant(context.facilityId, context.actor.accountId);
      } catch (error) {
        await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false });
        throw ninCheckNotStarted();
      }
      if (sealed) {
        const error = ninNotConfigured();
        await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false, sealedTenant: true });
        throw error;
      }
    }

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
        details: { provider: verification.provider, ninCheck: 'match', providerCalled: false, healthIdRecord: true },
      });
    } else if (onHealthId) {
      // The desk's "does not match" from the record: nothing is sent, kept
      // or written, and the breaker is not asked.
      throw await this.ninNotVerified(context, onHealthId.provider, 'name_mismatch',
        { providerCalled: false, healthIdRecord: true });
    } else {
      verification = await this.verifyWithProvider(input, claimedDemographics, context);
    }

    const caseId = randomUUID();
    let protectedNin: ProtectedNin;
    try {
      protectedNin = this.protector.protect(input.nin, caseId);
    } catch (error) {
      await this.auditFailure(context, 'identity.nin.protect', error);
      throw error;
    }
    if (protectedNin.lookupHmac !== ninLookupHmac) {
      throw new DomainProblem(503, 'NIN_PROTECTION_UNAVAILABLE', 'NIN protection lookup is inconsistent');
    }
    const contact = deskFields ? this.protectContact(caseId, deskFields) : null;
    const statedHid = deskFields?.hasExistingHealthId && input.existingHealthId ? input.existingHealthId : null;
    try {
      return await this.database.withTransaction(context, async (client) => {
      const replay = await this.findByIdempotency(client, context, idempotencyKey, requestSha256);
      if (replay) return this.auditAndProject(client, context, replay, 'identity.nin.resolve.replay');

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
      // D13: the stated Health ID lists its patient when the date of birth and one name are theirs too, so someone whose
      // surname has changed, or whose record has one name, is seen. With another date of birth, or no name in common, it
      // lists nobody (a typing mistake would show staff someone else), and the answer says that it does not fit.
      const stated = statedHid ? await this.findStatedPatient(client, statedHid) : null;
      const candidates = existingPatient ? [] : await this.findCandidates(client, verification.demographics, stated);
      const statedOutcome: StatedHealthIdOutcome = !statedHid ? 'none'
        : stated && (stated.id === existingPatient?.patient_id || candidates.some((candidate) => candidate.patientId === stated.id))
          ? 'matches' : 'no_match';
      const status: RegistrationStatus = existingPatient
        ? 'resolved_existing_identity'
        : candidates.length > 0 ? 'review_required' : 'pending_new_identity_approval';
      const inserted = await client.query<{ id: string }>(
        `insert into identity.registration_cases (
           id, facility_id, created_by_account_id, created_by_membership_id,
           status, first_name, last_name, full_name, dob, gender,
           nin_ciphertext, nin_lookup_hmac, nin_last4, nin_key_version,
           verification_provider, verification_reference, verified_at,
           idempotency_key, request_sha256, resolved_patient_id
         ) values (
           $1, $2, $3, $4, $5, $6, $7, $8, $9::date, $10,
           $11, $12, $13, $14, $15, $16, $17, $18, $19, $20
         ) returning id::text`,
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
          `insert into identity.registration_case_candidates (case_id, patient_id, match_score, match_reasons)
           values ($1, $2, $3, $4::jsonb)`,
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
        },
      });
      const row = await this.loadCase(client, caseId);
      return this.project(row);
      });
    } catch (error) {
      if (isConstraintViolation(error, REPEATED_REQUEST_CONSTRAINT)) {
        return this.database.withTransaction(context, async (client) => {
          const concurrentReplay = await this.findByIdempotency(client, context, idempotencyKey, requestSha256);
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

  async getCase(caseId: string, context: DataAccessContext): Promise<RegistrationCaseDetail> {
    return this.database.withTransaction(context, async (client) => {
      let row = await this.loadCase(client, caseId);
      const createdByMe = row.created_by_account_id === context.actor.accountId;
      const approver = context.actor.permissions.includes('identity.registration.approve');
      // 0177: whoever may decide an undecided NIN case sees who matches it now. 0182: so does an approver who did not
      // start a registration without a NIN, whose search is the database's.
      let newlyListed = 0;
      const withoutNin = row.identity_evidence === 'none';
      if (approver && UNDECIDED.has(row.status) && !(withoutNin && createdByMe)) {
        newlyListed = withoutNin ? await this.searchAgainWithoutNin(client, caseId)
          : await this.listNewMatches(client, caseId, context);
        // Read again even when this found nobody: another approver may have listed them, or decided, meanwhile.
        row = await this.loadCase(client, caseId);
      }
      const underReview = row.status === 'review_required';
      const showsPerson = underReview && (createdByMe || approver);
      // Who might be the same person is shown, with a NIN, to the member who started the case and to approvers. Without
      // one (0130, owner Q106), only to an approver who did not start it: the desk sees the outcome only.
      const showsCandidates = showsPerson && (row.identity_evidence !== 'none' || (approver && !createdByMe));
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
        details: { status: row.status, candidatesShown: showsCandidates, personShown: showsPerson,
          ...(newlyListed > 0 ? { newlyListed } : {}) },
      });
      const candidates = showsCandidates ? (await client.query<{
        patientId: string; fullName: string; dateOfBirth: string | null; active: boolean;
      }>(`select patient.id::text as "patientId", patient.full_name as "fullName", patient.dob::text as "dateOfBirth",
                patient.status = 'active' as active
           from identity.registration_case_candidates candidate
           join identity.patients patient on patient.id = candidate.patient_id
          where candidate.case_id = $1
          order by candidate.match_score desc, patient.created_at desc, patient.id`, [caseId])).rows : [];
      const person = underReview ? (await client.query<CasePersonRow>(CASE_PERSON_SQL, [caseId])).rows[0] : undefined;
      // The stated Health ID, like the matches, is for the member who started it and approvers.
      const { candidateCount, ...known } = this.project(createdByMe || approver ? row : { ...row, stated_health_id: null });
      return {
        ...known,
        ...(underReview && !showsPerson ? {} : { candidateCount }),
        candidates,
        ...(underReview ? { candidatesShown: showsCandidates } : {}),
        ...(person ? {
          ...(showsPerson ? { fullName: person.full_name, dateOfBirth: person.dob } : {}),
          ...(approver ? { gender: person.gender } : {}),
          createdByMe,
          createdByMembershipId: person.created_by_membership_id,
          createdByName: person.created_by_name ?? null,
        } : {}),
      };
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
           ${CASE_STARTER_NAME}
         from identity.registration_cases registration
         left join identity.patients patient on patient.id = registration.resolved_patient_id
         ${CASE_STARTER_JOINS}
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
            return this.auditAndProject(client, context, await this.loadCase(client, caseId),
              'identity.registration-case.approve-new.replay');
          }
          // 0177: a case under review may be decided "a new patient" by an approver who did not start it. The database
          // holds the same rule (the case trigger and the two insert policies).
          const underReview = row.status === 'review_required';
          if (underReview && row.created_by_account_id === context.actor.accountId) {
            throw new DomainProblem(403, 'REGISTRATION_REVIEW_SECOND_PERSON_REQUIRED', WITHOUT_NIN_MESSAGES.secondPerson);
          }
          this.assertCaseVersion(row, input.expectedVersion);
          if (row.status !== 'pending_new_identity_approval' && !underReview) {
            throw new ConflictException('This registration case is not awaiting new-identity approval');
          }
          const afterReview = underReview ? { afterReview: true, candidateCount: Number(row.candidate_count) } : {};
          const existing = await client.query('select 1 from identity.patient_identifiers where identifier_type = \'nin\' and lookup_hmac = $1 and verified and revoked_at is null limit 1', [row.nin_lookup_hmac]);
          if ((existing.rowCount ?? 0) > 0) throw new ConflictException('This NIN is already linked to a canonical patient');
          // 0177: nobody is registered as new past a match they were not shown. Opening the case lists it (getCase).
          // 0182: one approval of a new patient at a time, with a NIN or without, and none beside a desk registration without a NIN
          // for the same date of birth, so each sees the patient the other made. These are the locks of
          // identity.review_patient_without_nin, in its order, after the case's own. Every facility waits for the first of
          // them, so the search comes before it, and behind them it asks who was saved since that search began, in any way.
          const newMatch = () => new DomainProblem(409, 'REGISTRATION_NEW_MATCH_FOUND', WITHOUT_NIN_MESSAGES.newMatch);
          const before = (await client.query<{ xid: string }>('select pg_snapshot_xmin(pg_current_snapshot())::text as xid')).rows[0]!.xid;
          if ((await this.findNewMatches(client, row, context)).length > 0) throw newMatch();
          await client.query("select pg_advisory_xact_lock(hashtextextended('registration-approve-new', 0))");
          await client.query("select pg_advisory_xact_lock(hashtextextended('no-nin-registration-dob:' || $1::date::text, 0))", [row.dob]);
          if (await this.savedSince(client, row, context, before)
            && (await this.findNewMatches(client, row, context)).length > 0) throw newMatch();
          const patientId = randomUUID();
          await client.query(
            `insert into identity.patients (id, hid_code, first_name, last_name, full_name, dob, gender, status, source_system)
             values ($1, $2, $3, $4, $5, $6::date, $7, 'active', 'hid-nin-registration')`,
            [patientId, candidateHid, row.first_name, row.last_name, row.full_name, row.dob, row.gender],
          );
          await client.query(
            `insert into identity.patient_identifiers (
               id, patient_id, identifier_type, value_ciphertext, lookup_hmac,
               encryption_key_version, display_hint, verified, verified_at,
               verification_provider, verification_reference, registration_case_id
             ) values ($1, $2, 'nin', $3, $4, $5, $6, true, $7, $8, $9, $10)`,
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
               facility_id, patient_id, reason, details
             ) values ($1, 'approved_new_identity', $2, $3, $4, $5, $6, $7::jsonb)`,
            [caseId, context.actor.accountId, context.membershipId, context.facilityId, patientId, input.reason,
              JSON.stringify(afterReview)],
          );
          await this.outbox(client, 'PatientRegistered', caseId, Number(row.row_version) + 1, patientId, context,
            { source: 'governed-nin-registration' });
          await this.outbox(client, 'PatientIdentifierAdded', caseId, Number(row.row_version) + 1, patientId, context,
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
            ...(underReview ? { reason: input.reason } : {}),
            details: { status: 'approved_new_identity', ...afterReview },
          });
          return this.project(await this.loadCase(client, caseId));
        });
        return { reserved: true as const, result };
      } catch (error) {
        if (isHidCollision(error)) return { reserved: false as const };
        if (isConstraintViolation(error, 'patient_identifiers_lookup_uq')) {
          throw ninAlreadyLinked();
        }
        if (error instanceof DomainProblem && RECORDED_REFUSALS.has(error.code)) {
          await this.auditRefusedDecision(context, 'identity.registration-case.approve-new', caseId, { code: error.code });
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
          return this.auditAndProject(client, context, await this.loadCase(client, caseId),
            'identity.registration-case.link-existing.replay');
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
        if ((existing.rowCount ?? 0) > 0) throw ninAlreadyLinked();
        // Two decisions that link to the same patient go one after the other.
        await client.query("select pg_advisory_xact_lock(hashtextextended('registration-link:' || $1::uuid::text, 0))", [input.patientId]);
        await client.query(
          `insert into identity.patient_identifiers (
             id, patient_id, identifier_type, value_ciphertext, lookup_hmac,
             encryption_key_version, display_hint, verified, verified_at,
             verification_provider, verification_reference, registration_case_id
           ) values ($1, $2, 'nin', $3, $4, $5, $6, true, $7, $8, $9, $10)`,
          [randomUUID(), input.patientId, row.nin_ciphertext, row.nin_lookup_hmac, row.nin_key_version, `****${row.nin_last4}`, row.verified_at, row.verification_provider, row.verification_reference, caseId],
        );
        // The patient is still active, as a registration without a NIN asks too (0130), and holds no other verified NIN, as
        // for a NIN added later (ID-6). Asked after the insert, which waits for a merge of this patient or a NIN being added
        // to them at the same moment; a refusal undoes it.
        const chosen = (await client.query<{ active: boolean; has_another_nin: boolean }>(
          `select patient.status = 'active' as active,
                  exists (select 1 from identity.patient_identifiers identifier
                           where identifier.patient_id = patient.id and identifier.identifier_type = 'nin'
                             and identifier.lookup_hmac <> $2 and identifier.verified and identifier.revoked_at is null) as has_another_nin
             from identity.patients patient where patient.id = $1`,
          [input.patientId, row.nin_lookup_hmac],
        )).rows[0];
        if (!chosen?.active) throw new DomainProblem(409, 'PATIENT_NOT_A_REVIEW_CANDIDATE', 'The selected patient was not a reviewed candidate');
        if (chosen.has_another_nin) throw new DomainProblem(409, 'PATIENT_ALREADY_HAS_NIN', 'This patient already has a verified NIN.');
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
        await this.outbox(client, 'PatientIdentifierAdded', caseId, Number(row.row_version) + 1, input.patientId, context,
          { identifierType: 'nin', verified: true });
        await this.outbox(client, 'PatientIdentityResolved', caseId, Number(row.row_version) + 1, input.patientId, context,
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
      const refusal = isConstraintViolation(error, 'patient_identifiers_lookup_uq') ? ninAlreadyLinked() : error;
      const { status, code } = answeredProblem(refusal);
      if (status === 409 || status === 412) {
        await this.auditRefusedDecision(context, 'identity.registration-case.link-existing', caseId, { code, patientId: input.patientId });
      }
      throw refusal;
    }
  }

  /**
   * An approver closes an undecided registration with a NIN, one they started too, with a written reason. No patient is
   * made or changed, and the NIN can be registered again. One without a NIN has its own answer (0130: reject).
   */
  async close(caseId: string, input: ApproveRegistrationCaseDto, idempotencyHeader: string | undefined, context: DataAccessContext): Promise<RegistrationCaseResult> {
    const idempotencyKey = requireIdempotencyKey(idempotencyHeader);
    const requestSha256 = requestDigest('identity.registration-case.close', { caseId, input });
    return this.database.withTransaction(context, async (client) => {
      const row = await this.loadCaseForUpdate(client, caseId);
      if (row.identity_evidence === 'none') throw new DomainProblem(409, 'REGISTRATION_CASE_HAS_NO_NIN', WITHOUT_NIN_MESSAGES.notWithNin);
      if (row.status === 'cancelled' && row.review_idempotency_key === idempotencyKey) {
        this.assertReviewReplay(row, idempotencyKey, requestSha256, 'cancelled');
        return this.auditAndProject(client, context, await this.loadCase(client, caseId),
          'identity.registration-case.close.replay');
      }
      if (!UNDECIDED.has(row.status)) throw new DomainProblem(409, 'REGISTRATION_CASE_ALREADY_DECIDED', WITHOUT_NIN_MESSAGES.notAwaiting);
      this.assertCaseVersion(row, input.expectedVersion);
      await client.query(
        `update identity.registration_cases
            set status = 'cancelled',
                reviewed_by_account_id = $1, reviewed_by_membership_id = $2,
                review_reason = $3, review_idempotency_key = $4, review_request_sha256 = $5,
                row_version = row_version + 1, updated_at = clock_timestamp()
          where id = $6`,
        [context.actor.accountId, context.membershipId, input.reason, idempotencyKey, requestSha256, caseId],
      );
      const details = { closedFrom: row.status, candidateCount: Number(row.candidate_count) };
      await client.query(
        `insert into identity.registration_case_events (
           case_id, event_type, actor_account_id, actor_membership_id, facility_id, reason, details
         ) values ($1, 'cancelled', $2, $3, $4, $5, $6::jsonb)`,
        [caseId, context.actor.accountId, context.membershipId, context.facilityId, input.reason, JSON.stringify(details)],
      );
      await this.audit.recordWithClient(client, {
        correlationId: context.correlationId,
        actorType: 'staff',
        actorSubject: context.actor.subject,
        actorAccountId: context.actor.accountId,
        actorMembershipId: context.membershipId,
        organizationId: context.actor.facility?.organizationId,
        facilityId: context.facilityId,
        action: 'identity.registration-case.close',
        resourceType: 'registration-case',
        resourceId: caseId,
        outcome: 'success',
        purposeOfUse: context.purposeOfUse,
        reason: input.reason,
        details: { status: 'cancelled', ...details },
      });
      return this.project(await this.loadCase(client, caseId));
    });
  }

  /** A refused decision, on record with its case as a registration without a NIN has it (its transaction has rolled back). */
  private auditRefusedDecision(context: DataAccessContext, action: string, caseId: string, details: { code: string; patientId?: string }) {
    return this.audit.record({
      correlationId: context.correlationId,
      actorType: 'staff',
      actorSubject: context.actor.subject,
      actorAccountId: context.actor.accountId,
      actorMembershipId: context.membershipId,
      organizationId: context.actor.facility?.organizationId,
      facilityId: context.facilityId,
      action,
      resourceType: 'registration-case',
      resourceId: caseId,
      outcome: 'denied',
      purposeOfUse: context.purposeOfUse,
      details,
    });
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

  /**
   * The active patient with this Health ID, if any (D13), and whether the case, if given, lists them. The table's check
   * allows capitals only, and the request is upper-cased, so they are compared as they are: with upper(hid_code) PostgreSQL
   * applies the row access rules to every active patient first.
   */
  private async findStatedPatient(client: PoolClient, hid: string, caseId: string | null = null): Promise<StatedPatientRow | null> {
    await this.withoutCompiling(client);
    const found = await client.query<StatedPatientRow>(
      `select patient.id::text, patient.first_name, patient.last_name, patient.dob::text,
              exists (select 1 from identity.registration_case_candidates candidate
                       where candidate.case_id = $2::uuid and candidate.patient_id = patient.id) as listed
         from identity.patients patient where patient.hid_code = $1 and patient.status = 'active'`, [hid, caseId]);
    return found.rows[0] ?? null;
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

  private async findCandidates(client: PoolClient, demographics: NinClaimedDemographics, stated: StatedPatientRow | null) {
    // 0182: the comparison is the database's, the same for a registration without a NIN. Below 76 only the date of
    // birth and the last name are the same: the desk lists those for a registration without a NIN, not here.
    const result = await client.query<CandidateRow>(
      `select patient_id::text as "patientId", score, reasons
         from identity.registration_candidates($1, $2, $3::date)
        where score >= 76
        order by coalesce(patient_id = $4::uuid, false) desc, score desc, patient_id limit 20`,
      [demographics.firstName, demographics.lastName, demographics.dateOfBirth, stated?.id ?? null],
    );
    // The patient of the stated Health ID first, as for a registration without a NIN, and then the best.
    return withStatedPatient(result.rows, stated, demographics).slice(0, 20);
  }

  /**
   * One search of the patients, without a purpose of use. The rule for registrations opens every patient a search reads
   * and needs none; the consent rule needs one, so it answers at once instead of reading each patient's grants.
   */
  private async searchPatients<Row extends QueryResultRow>(client: PoolClient, context: DataAccessContext, sql: string, values: unknown[]) {
    await client.query("select set_config('app.purpose_of_use', '', true)");
    const found = await client.query<Row>(sql, values);
    await client.query("select set_config('app.purpose_of_use', $1, true)", [context.purposeOfUse]);
    return found;
  }

  /**
   * 0177: the patients the search finds for an undecided NIN case now who are
   * not listed for it. The rule is findCandidates' (0182), the stated Health
   * ID's patient included, and all of them are found, however many are listed
   * already. The function asks the rule for registrations once, so the patients
   * it finds are not read here again; only the stated Health ID's patient is.
   */
  private async findNewMatches(client: PoolClient, row: CaseDataRow, context: DataAccessContext) {
    const found = await this.searchPatients<CandidateRow & { listed: boolean }>(client, context,
      `select match.patient_id::text as "patientId", match.score, match.reasons,
              exists (select 1 from identity.registration_case_candidates candidate
                       where candidate.case_id = $4 and candidate.patient_id = match.patient_id) as listed
         from identity.registration_candidates($1, $2, $3::date) match
        where match.score >= 76
        order by match.score desc, match.patient_id`,
      [row.first_name, row.last_name, row.dob, row.id],
    );
    const stated = row.stated_hid_code ? await this.findStatedPatient(client, row.stated_hid_code, row.id) : null;
    const unlisted = found.rows.filter((match) => !match.listed);
    return stated?.listed ? unlisted
      : withStatedPatient(unlisted, stated, { firstName: row.first_name, lastName: row.last_name, dateOfBirth: row.dob });
  }

  /**
   * Whether a patient who could match the case was saved by the transaction `before` or a later one: every patient a
   * search that began at `before` could not see yet is one of them. Then the case is searched again; this decides nothing.
   * Any date a year either side is near enough here, and one name like one of the case's: 0182 lists nobody without both.
   * The date and the transaction are comparisons PostgreSQL applies before the row access rules, so those run for the few
   * patients saved meanwhile, however many share the date. Each patient near the date is compared with every transaction since
   * `before`, and one that is open for long, anywhere on the server, keeps `before` old: past some hundreds of transactions
   * the search itself is the shorter way.
   */
  private async savedSince(client: PoolClient, row: CaseDataRow, context: DataAccessContext, before: string): Promise<boolean> {
    const since = await client.query<{ many: boolean }>(
      'select pg_snapshot_xmax(pg_current_snapshot())::text::bigint - $1::bigint > $2 as many', [before, MOST_TRANSACTIONS_ASKED]);
    if (since.rows[0]!.many) return true;
    await this.withoutCompiling(client);
    const saved = await this.searchPatients<{ first_name: string; last_name: string }>(client, context,
      `select patient.first_name, patient.last_name
         from identity.patients patient
        where patient.status = 'active'
          and patient.dob between make_date(extract(year from $1::date)::integer - 1, 1, 1)
                              and make_date(extract(year from $1::date)::integer + 1, 12, 31)
          and patient.xmin = any (array(select xid(number::text::xid8)
                from generate_series($2::bigint, pg_snapshot_xmax(pg_current_snapshot())::text::bigint) number))`,
      [row.dob, before]);
    return saved.rows.some((patient) => oneNameInCommon([row.first_name, row.last_name], [patient.first_name, patient.last_name]));
  }

  /**
   * 0177: lists for a case the patients findNewMatches finds, and answers how
   * many. The case is then under review (it may have had nobody listed) at its
   * next version, so an approver who read it before must read it again.
   */
  private async listNewMatches(client: PoolClient, caseId: string, context: DataAccessContext): Promise<number> {
    const row = await this.loadCaseForUpdate(client, caseId);
    // Decided while this waited for the case.
    if (!UNDECIDED.has(row.status)) return 0;
    const matches = await this.findNewMatches(client, row, context);
    if (matches.length === 0) return 0;
    let listed = 0;
    for (const match of matches) {
      // Not a patient who was merged or closed since the search: the policy asks for an active one too, and would refuse the
      // whole reading of the case.
      const written = await client.query(
        `insert into identity.registration_case_candidates (case_id, patient_id, match_score, match_reasons)
         select $1::uuid, patient.id, $3::smallint, $4::jsonb
           from identity.patients patient where patient.id = $2::uuid and patient.status = 'active'`,
        [caseId, match.patientId, match.score, JSON.stringify(match.reasons)],
      );
      listed += written.rowCount ?? 0;
    }
    if (listed === 0) return 0;
    await client.query(
      `update identity.registration_cases
          set status = 'review_required', row_version = row_version + 1, updated_at = clock_timestamp()
        where id = $1`,
      [caseId],
    );
    await client.query(
      `insert into identity.registration_case_events (
         case_id, event_type, actor_account_id, actor_membership_id, facility_id, details
       ) values ($1, 'review_required', $2, $3, $4, $5::jsonb)`,
      [caseId, context.actor.accountId, context.membershipId, context.facilityId,
        JSON.stringify({ newlyListed: listed, candidateCount: Number(row.candidate_count) + listed })],
    );
    return listed;
  }

  /** 0182: the same for a registration without a NIN, which only its own commands write. Answers how many were listed. */
  private async searchAgainWithoutNin(client: PoolClient, caseId: string): Promise<number> {
    try {
      const result = await client.query<{ listed: number }>('select identity.search_again_without_nin($1::uuid) as listed', [caseId]);
      return result.rows[0]?.listed ?? 0;
    } catch (error) {
      // The permission was withdrawn after the guard read it: the command asks again.
      if (error instanceof Error && error.message === 'NO_NIN_REVIEW_DENIED') {
        throw new DomainProblem(403, 'REGISTRATION_REVIEW_DENIED', WITHOUT_NIN_MESSAGES.reviewDenied);
      }
      throw error;
    }
  }

  /**
   * Q108: the NIN service's check of a NIN no Health ID holds verified with
   * the desk's details (QoreID through 0137's guard, or the test provider),
   * behind the breaker. Returns a match; any other answer is thrown.
   */
  private async verifyWithProvider(input: ResolveNinDto, claimedDemographics: NinClaimedDemographics,
    context: DataAccessContext): Promise<NinVerificationResult> {
    const verification = await this.checkWithProvider(input.nin, claimedDemographics, context);
    if (!verification.verified) {
      const ninCheck = verification.outcome === 'name_mismatch' ? 'name_mismatch' : 'no_match';
      throw await this.ninNotVerified(context, verification.provider, ninCheck,
        verification.stored ? { storedAnswer: true } : {});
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
        ...(verification.stored ? { storedAnswer: true } : {}) },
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
    context: DataAccessContext): Promise<NinVerificationResult> {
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
   */
  async checkNinForLink(nin: string, ninLookupHmac: string, claimed: NinClaimedDemographics,
    context: DataAccessContext): Promise<NinLinkCheck> {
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
    if (this.provider.name === QOREID_PROVIDER) {
      let sealed: boolean;
      try {
        sealed = await this.sealedTenant(context.facilityId, context.actor.accountId);
      } catch (error) {
        await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false });
        throw ninCheckNotStarted();
      }
      if (sealed) {
        const error = ninNotConfigured();
        await this.auditFailure(context, 'identity.nin.verify', error, { providerCalled: false, sealedTenant: true });
        throw error;
      }
    }
    const onHealthId = await this.ninOnHealthId(context, ninLookupHmac, claimed);
    if (onHealthId) {
      return { verified: onHealthId.verification !== undefined,
        outcome: onHealthId.verification ? 'match' : 'name_mismatch', providerCalled: false, stored: false,
        healthIdRecord: true, holderPatientId: onHealthId.patientId };
    }
    const verification = await this.checkWithProvider(nin, claimed, context);
    return { verified: verification.verified,
      outcome: verification.outcome ?? (verification.verified ? 'match' : 'no_match'),
      providerCalled: !verification.stored, stored: verification.stored === true, healthIdRecord: false,
      ...(verification.verified ? { reference: verification.reference } : {}) };
  }

  /**
   * 0098 G6, 0123 G6q and D9: true when the facility or the staff account is
   * a member of the sealed demo or QA tenant, whose desks make no QoreID
   * call (SEALED_TENANT_SQL). Throws when the seal gives no answer, so a
   * caller fails closed.
   */
  async sealedTenant(facilityId: string | undefined, accountId: string | undefined): Promise<boolean> {
    const result = await this.database.query<{ sealed: unknown }>(SEALED_TENANT_SQL,
      [facilityId ?? null, accountId ?? null]);
    const sealed = result?.rows?.[0]?.sealed;
    if (typeof sealed !== 'boolean') throw new Error('The sealed tenant read gave no answer');
    return sealed;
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
    extra: { storedAnswer?: true; providerCalled?: false; healthIdRecord?: true } = {}): Promise<DomainProblem> {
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

  private async findByIdempotency(client: PoolClient, context: DataAccessContext, key: string, digest: string) {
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
    if (digestResult.rows[0]?.request_sha256 !== digest) {
      throw new DomainProblem(409, 'IDEMPOTENCY_KEY_REUSED', 'Idempotency-Key was already used with a different request');
    }
    return this.withRecordedAnswer(client, row);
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
    return this.withRecordedAnswer(client, row);
  }

  /**
   * For a statement that reads a whole table: PostgreSQL compiles one it expects to be long, which takes longer than the
   * statement itself. Until the transaction ends.
   */
  private async withoutCompiling(client: PoolClient): Promise<void> {
    await client.query("select set_config('jit', 'off', true)");
  }

  /**
   * D13: a stated Health ID is erased when its holder asks for that, and the case's own contact stays. The case then goes
   * on saying what was recorded for it: an answer that disappeared would say that the Health ID was somebody's.
   */
  private async withRecordedAnswer(client: PoolClient, row: RegistrationCaseRow): Promise<RegistrationCaseRow> {
    if (row.stated_health_id || row.contact_recorded !== true || row.identity_evidence === 'none') return row;
    // The events have no index on the case.
    await this.withoutCompiling(client);
    const recorded = await client.query<{ said: 'matches' | 'no_match' | null }>(
      `select case when exists (select 1 from identity.registration_case_candidates candidate
                                 where candidate.case_id = $1 and candidate.match_reasons ? 'stated_hid') then 'matches'
                   else (select nullif(event.details->>'statedHealthId', 'none') from identity.registration_case_events event
                          where event.case_id = $1 and event.details ? 'statedHealthId' limit 1) end as said`, [row.id]);
    return { ...row, stated_health_id: recorded.rows[0]?.said ?? null };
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
              registration.created_by_account_id::text, registration.identity_evidence,
              exists (select 1 from identity.registration_case_contacts contact
                       where contact.registration_case_id = registration.id
                         and contact.erased_at is null) as has_contact,
              (select contact.stated_hid_code from identity.registration_case_contacts contact
                where contact.registration_case_id = registration.id and contact.erased_at is null) as stated_hid_code,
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
    expectedStatus: 'approved_new_identity' | 'linked_existing' | 'cancelled',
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
      ...(row.stated_health_id ? { statedHealthId: row.stated_health_id } : {}),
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

function ninAlreadyLinked(): DomainProblem {
  return new DomainProblem(409, 'NIN_ALREADY_LINKED', 'This verified identity is already linked to a canonical patient');
}

/**
 * The search's matches with the patient of the stated Health ID (D13): marked when the search found them, else first
 * among them when the date of birth is theirs and one name is.
 */
function withStatedPatient(matches: readonly CandidateRow[], stated: StatedPatientRow | null,
  person: Pick<NinClaimedDemographics, 'firstName' | 'lastName' | 'dateOfBirth'>): CandidateRow[] {
  if (!stated) return [...matches];
  if (matches.some((match) => match.patientId === stated.id)) {
    return matches.map((match) => match.patientId === stated.id ? { ...match, reasons: [...match.reasons, 'stated_hid'] } : match);
  }
  const agrees = (name: string) => sameName(name, person.firstName) || sameName(name, person.lastName);
  const names = [...(agrees(stated.first_name) ? ['first_name'] : []), ...(agrees(stated.last_name) ? ['last_name'] : [])];
  if (stated.dob !== person.dateOfBirth || names.length === 0) return [...matches];
  return [{ patientId: stated.id, score: STATED_SCORE, reasons: ['date_of_birth', ...names, 'stated_hid'] }, ...matches];
}

// One name written two ways, by the rules of 0182 (identity.registration_name_level at 2 or more), which the service may
// not ask about one patient. A change to those rules changes these too: the live check compares the two.

/** Words that never say who, and titles and joined openings, which are left out beside another word. */
const NO_NAMES: ReadonlySet<string> = new Set(['baby', 'boy', 'girl', 'twin', 'infant', 'newborn', 'child', 'unknown', 'nil',
  'nill', 'none', 'na', 'xxx']);
const TITLES: ReadonlySet<string> = new Set(['alhaji', 'alhaja', 'alh', 'hajiya', 'hajia', 'hajj', 'haj', 'mallam', 'malam',
  'malama', 'mall', 'mal', 'chief', 'elder', 'otunba', 'mr', 'mrs', 'miss', 'ms', 'madam', 'sir', 'dr', 'doctor', 'engr',
  'engineer', 'barr', 'barrister', 'pastor', 'evang', 'rev', 'reverend', 'prof', 'professor', 'hon']);
const OPENINGS: ReadonlySet<string> = new Set(['of', 'abdul', 'abdu', 'abd', 'al', 'el', 'oluwa', 'nana', 'ibn', 'bin', 'bint',
  'dan']);
/** Short and other everyday forms of three names. */
const EVERYDAY_FORMS: ReadonlyMap<string, string> = new Map([['mohd', 'mohammed'], ['muhd', 'mohammed'], ['md', 'mohammed'],
  ['moh', 'mohammed'], ['muh', 'mohammed'], ['ahmadu', 'ahmad'], ['amadu', 'ahmad'], ['umoru', 'umar']]);
/** Letters that decomposition leaves whole, such as the hooked letters in Hausa names. */
const PLAIN_LETTERS: Readonly<Record<string, string>> = { 'ɓ': 'b', 'ɗ': 'd', 'ƙ': 'k', 'ƴ': 'y', 'ŋ': 'n', 'ɛ': 'e', 'ɔ': 'o',
  'ə': 'e', 'ǝ': 'e', 'ı': 'i', 'ł': 'l', 'ø': 'o', 'đ': 'd' };

/** Whether two names say the same person's name: as typed without spaces, or word by word. */
export function sameName(one: string, other: string): boolean {
  const [a, b] = [readName(one), readName(other)];
  // An initial or a title alone, which 0182 compares too, is no name in common here: one name is enough.
  if (![a, b].every(({ words }) => words.some((word) => word.length > 1 && !TITLES.has(word)))) return false;
  const long = (words: string[]) => words.filter((word) => word.length >= 3);
  return alike(a.typed, b.typed) || long(a.words).some((word) => long(b.words).some((written) => alike(word, written)));
}

/**
 * Whether a name of one person is like a name of the other, whichever is written first: an initial, a title and 'Baby' count too.
 * Whoever 0182 lists for a case with a NIN has such a name (both of theirs agree, or every word of the shorter full name).
 * A name in another alphabet always counts: 0182 compares those by their marks too, and all it costs is one more search.
 */
export function oneNameInCommon(one: readonly string[], other: readonly string[]): boolean {
  if ([...one, ...other].some((name) => /(?!\p{Script=Latin})\p{L}/u.test(name))) return true;
  const theirs = other.map(readName);
  return one.map(readName).some((a) => theirs.some((b) => alike(a.typed, b.typed)
    || a.words.some((word) => b.words.some((written) => alike(word, written)))));
}

/** A name without capitals, marks and apostrophes: as typed without its spaces, and the words of it that say who. */
function readName(name: string): { typed: string; words: string[] } {
  // 'N/A' is no name; the initials N. A. are.
  if (/^\s*n\s*\/\s*a[\s.]*$/i.test(name)) return { typed: '', words: [] };
  const all = name.normalize('NFKD').toLowerCase().replace(/\p{M}/gu, '').replace(/[ɓɗƙƴŋɛɔəǝıłøđ]/g, (letter) => PLAIN_LETTERS[letter]!)
    .replace(/['`’‘ʼʻ]/g, '').split(/[^\p{L}\p{N}]+/u).filter(Boolean);
  const said = all.filter((word) => !NO_NAMES.has(word));
  const own = said.filter((word) => !TITLES.has(word) && !OPENINGS.has(word));
  return { typed: all.join(''), words: (own.length > 0 ? own : said).map((word) => EVERYDAY_FORMS.get(word) ?? word) };
}

/** 0182's identity.registration_word_level, at 2 (close) or 3 (the same). */
function alike(one: string, other: string): boolean {
  if (one === other) return one !== '';
  if (Math.min(one.length, other.length) < 3) return false;
  const heard = [one, other].map(asHeard) as [string, string];
  const [shorter, longer] = heard[0].length <= heard[1].length ? heard : [heard[1], heard[0]];
  // The same, the same with another ending, or a short form inside the long one. Ahmad is not short for Muhammad.
  if (shorter.length >= 3 && ['', 'a', 'e', 'i', 'u', 't', 'at', 'tu', 'atu'].some((ending) => longer === shorter + ending)) return true;
  if (shorter.length >= 4 && longer.includes(shorter)
    && !(['amad', 'amed', 'amadu'].includes(shorter) && longer.startsWith('m'))) return true;
  // One letter different (two in a long word), as typed or as heard; an 'abdul' they share is not counted.
  const bothAbdul = (pair: readonly string[]) => pair.every((word) => /^abdul./.test(word));
  for (const pair of [[one, other], heard]) {
    const [a, b] = (bothAbdul(pair) ? pair.map((word) => word.slice(5)) : pair) as [string, string];
    const least = Math.min(a.length, b.length);
    if (least >= 3 && !(a.length === 3 && b.length === 3) && slips(a, b) <= (least >= 8 ? 2 : 1)) return true;
  }
  // The same consonants, at least three of them, in names that differ in their vowels.
  if (shorter.length < 4) return false;
  const [a, b] = (bothAbdul(heard) ? heard.map((word) => word.replace(/z/g, 's').replace(/h/g, '')) : heard).map(consonants) as [string, string];
  return a === b && a.replace(/^\*+/, '').length >= 3;
}

/** One spelling for letters and pairs that are written more than one way. */
function asHeard(word: string): string {
  return word.replace(/ph/g, 'f').replace(/kh/g, 'k').replace(/th/g, 't').replace(/ck/g, 'k').replace(/q/g, 'k').replace(/ou/g, 'u')
    .replace(/oo/g, 'u').replace(/ee/g, 'i').replace(/y/g, 'i').replace(/(.)h(?![aeiou])/g, '$1').replace(/(.)\1+/g, '$1')
    .replace(/ie$/, 'i').replace(/^oluwa/, 'olu');
}

function consonants(word: string): string {
  const stem = word.replace(/(atu|at|a|u)$/, '').replace(/^[aeiou]+/, '*');
  return (stem.slice(0, 1) + stem.slice(1).replace(/[aeiou]/g, '')).replace(/(.)\1+/g, '$1');
}

/** Letters added, left out or changed, and neighbours swapped, between two words. */
function slips(one: string, other: string): number {
  const rows = [Array.from({ length: other.length + 1 }, (_, j) => j)];
  for (let i = 1; i <= one.length; i += 1) {
    const row = [i];
    for (let j = 1; j <= other.length; j += 1) {
      const swapped = i > 1 && j > 1 && one[i - 1] === other[j - 2] && one[i - 2] === other[j - 1];
      row.push(Math.min(rows[i - 1]![j]! + 1, row[j - 1]! + 1, rows[i - 1]![j - 1]! + (one[i - 1] === other[j - 1] ? 0 : 1),
        swapped ? rows[i - 2]![j - 2]! + 1 : Infinity));
    }
    rows.push(row);
  }
  return rows[one.length]![other.length]!;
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
