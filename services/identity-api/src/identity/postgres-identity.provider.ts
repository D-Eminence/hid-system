import { Injectable } from '@nestjs/common';
import type { PoolClient } from 'pg';
import { DatabaseService } from '../database/database.service';
import type {
  AuthorizationDecision,
  AuthorizationRequest,
  ConsentStatus,
  IdentityPatient,
  IdentityProvider,
} from './identity.types';
import type { DataAccessContext, PurposeOfUse } from '../common/request-context';
import { patientHasVerifiedNinSql } from './nin-status';
import { type MergedRecords, MergedRecordsReader } from './merged-records';

interface PatientRow {
  id: string;
  hid_code: string;
  first_name: string;
  last_name: string;
  full_name: string;
  dob: string | null;
  gender: string | null;
  row_version: string;
  nin_verified?: boolean;
  record_kind?: string | null;
}

/** 0145 (ID-7): the record kind is derived, read through identity.patient_record_kind where 0145 is applied. */
export const RECORD_KIND_PRESENT_SQL = `select to_regprocedure('identity.patient_record_kind(uuid)') is not null as present`;
export const RECORD_KIND_SQL = 'select identity.patient_record_kind($1::uuid) as record_kind';

/**
 * The consent gate's answer and, in the same statement, whether the patient
 * is a merged record.
 *
 * ID-8b (0175): approve sets the source of a merge to status 'merged'. Its
 * chart is then reached only through the kept record: the link shows the
 * source's rows on the kept record's chart, under the kept record's basis.
 * So a merged record is never authorized itself, for any scope or purpose,
 * whatever grant rows name it. Approve ends every grant on the source, but a
 * grant made while approve runs (its maker read the source as active before
 * approve wrote) can survive the merge; it must not reopen the source here.
 * Undo makes the source active again and ends any such grant.
 *
 * The status is read under the session's row security, as the member at the
 * facility: the merged row is visible to a member who may read the kept
 * record (through the link) and to a member with a registration permission
 * here. Where it is not visible, the gate alone decides, and 0175's gate
 * answers a merged record on the kept record's basis, never on a grant that
 * names the merged record. Other statuses are not read here: they decide as
 * before.
 */
export const AUTHORIZATION_GATE_SQL = `select identity.has_active_consent_grant($1, $2, $3, $4, $5, $6, clock_timestamp()) as allowed,
       exists (select 1 from identity.patients patient_row
                where patient_row.id = $1 and patient_row.status = 'merged') as merged`;

interface GrantRow {
  id: string;
  scope: 'read_records' | 'write_records' | 'break_glass';
  expires_at: Date;
  break_glass: boolean;
}

@Injectable()
export class PostgresIdentityProvider implements IdentityProvider {
  /** Once 0145 is seen it stays (a migration is never undone); before that, each read asks again. */
  private recordKindPresent = false;
  /** ID-8b (0175): the header's merged-records read (asks whether the helper exists until it does). */
  private readonly mergedRecordsReader = new MergedRecordsReader();

  constructor(private readonly database: DatabaseService) {}

  /** The record kind where 0145 is applied; undefined (no field) on an older schema. */
  private async recordKind(client: PoolClient, patientId: string): Promise<string | undefined> {
    if (!this.recordKindPresent) {
      if ((await client.query<{ present: boolean }>(RECORD_KIND_PRESENT_SQL)).rows[0]?.present !== true) return undefined;
      this.recordKindPresent = true;
    }
    return (await client.query<{ record_kind: string }>(RECORD_KIND_SQL, [patientId])).rows[0]?.record_kind;
  }

  /**
   * Every Health ID is stored in capitals (patients_hid_code_check), so the
   * column is compared as it is: PostgreSQL then does that first and asks the
   * row rules about one patient. With a function around the column it asks
   * them about every patient (health-id-lookup.integration.sql).
   */
  async lookupExactHid(hid: string, context: DataAccessContext): Promise<IdentityPatient | null> {
    return this.database.withTransaction(context, async (client) => {
      const result = await client.query<PatientRow>(
        `select patient_row.id::text, patient_row.hid_code, patient_row.first_name, patient_row.last_name,
                patient_row.full_name, patient_row.dob::text, patient_row.gender, patient_row.row_version::text,
                ${patientHasVerifiedNinSql('patient_row.id')} as nin_verified
           from identity.patients patient_row
          where patient_row.hid_code = upper($1)
            and patient_row.status = 'active'
          limit 1`,
        [hid],
      );
      const row = result.rows[0];
      if (!row) return null;
      const recordKind = await this.recordKind(client, row.id);
      return this.patient(recordKind === undefined ? row : { ...row, record_kind: recordKind });
    }, { readOnly: true });
  }

  async lookupPatientId(patientId:string,context:DataAccessContext):Promise<IdentityPatient|null> {
    return this.database.withTransaction(context,async client=>{
      const row=(await client.query<PatientRow>(`select id::text,hid_code,first_name,last_name,full_name,
        dob::text,gender,row_version::text from identity.patients where id=$1 and status='active' limit 1`,[patientId])).rows[0];
      if(!row)return null;
      // 0145 (ID-7): the staff profile carries the record kind too (Ola's #302 item 10).
      const recordKind=await this.recordKind(client,row.id);
      return this.patient(recordKind===undefined?row:{...row,record_kind:recordKind});
    },{readOnly:true});
  }

  /**
   * ID-8b (0175): read as the member at the facility with the request's
   * purpose (identity.patient_record_ids checks the same gate the decision
   * did); before 0175, nothing merged in.
   */
  async mergedRecords(patientId: string, context: DataAccessContext): Promise<MergedRecords> {
    return this.database.withTransaction(context, (client) => this.mergedRecordsReader.read(client, patientId),
      { readOnly: true });
  }

  async authorize(request: AuthorizationRequest): Promise<AuthorizationDecision> {
    return this.database.withTransaction(request.context, async (client) => {
      const policyResult = await client.query<{ allowed: boolean; merged: boolean | null }>(
        AUTHORIZATION_GATE_SQL,
        [
          request.patientId,
          request.context.actor.subject,
          request.context.membershipId,
          request.context.facilityId,
          request.scope,
          request.purpose,
        ],
      );
      // ID-8b (0175): a merged record (the source of a live link) is refused
      // here, with no grant read: see AUTHORIZATION_GATE_SQL.
      if (policyResult.rows[0]?.merged === true) return this.refused(request);
      const allowed = policyResult.rows[0]?.allowed === true;
      const grants = await client.query<GrantRow>(
        `select grant_row.id::text, grant_row.scope, grant_row.expires_at, grant_row.break_glass
           from identity.consent_grants grant_row
          where grant_row.patient_id = $1
            and grant_row.membership_id = $2
            and grant_row.facility_id = $3
            and grant_row.account_id = $4
            and grant_row.status = 'active'
            and grant_row.migration_hold_reason is null
            and grant_row.purpose_of_use = $6
            and grant_row.starts_at <= clock_timestamp()
            and grant_row.expires_at > clock_timestamp()
            and (
              grant_row.scope = 'break_glass'
              or grant_row.scope = $5
              or ($5 = 'read_records' and grant_row.scope = 'write_records')
            )
          order by grant_row.break_glass asc, grant_row.expires_at desc
          limit 1`,
        [
          request.patientId,
          request.context.membershipId,
          request.context.facilityId,
          request.context.actor.accountId,
          request.scope,
          request.purpose,
        ],
      );
      let grant = allowed ? grants.rows[0] : undefined;
      if (allowed && !grant && request.purpose === 'healthcare-operations') {
        // 0104 (owner decision 34(1)) and 0108 (D-a, D-b): records processing
        // may be covered by the patient's approval of a direct-care access
        // request, by the Access PIN or by an active patient share, for as
        // long as that grant lasts. The decision names that direct-care grant
        // and the cover's end (covered_until, the grant's expires_at);
        // has_active_consent_grant above already allowed it.
        const cover = await client.query<{ id: string; covered_until: Date }>(
          `select cover.consent_grant_id::text as id, cover.covered_until
             from identity.records_processing_direct_care_cover($1, $2, $3, $4, $5, clock_timestamp()) cover`,
          [
            request.patientId,
            request.context.actor.subject,
            request.context.membershipId,
            request.context.facilityId,
            request.scope,
          ],
        );
        const covering = cover.rows[0];
        if (covering) {
          grant = { id: covering.id, scope: request.scope, expires_at: covering.covered_until, break_glass: false };
        }
      }
      const effectiveAllowed = allowed && Boolean(grant);
      return {
        allowed: effectiveAllowed,
        patientId: request.patientId,
        facilityId: request.context.facilityId,
        membershipId: request.context.membershipId,
        scope: request.scope,
        purpose: request.purpose,
        ...(grant ? { consentGrantId: grant.id, expiresAt: grant.expires_at.toISOString() } : {}),
        breakGlass: grant?.break_glass ?? false,
      };
    }, { readOnly: true, isolationLevel: 'REPEATABLE READ' });
  }

  /** A refusal: the same answer authorize gives when the gate refuses (no grant, no expiry, not break-glass). */
  private refused(request: AuthorizationRequest): AuthorizationDecision {
    return {
      allowed: false,
      patientId: request.patientId,
      facilityId: request.context.facilityId,
      membershipId: request.context.membershipId,
      scope: request.scope,
      purpose: request.purpose,
      breakGlass: false,
    };
  }

  async consentStatus(patientId: string, purpose: PurposeOfUse, context: DataAccessContext): Promise<ConsentStatus> {
    const read = await this.authorize({ patientId, scope: 'read_records', purpose, context });
    const write = await this.authorize({ patientId, scope: 'write_records', purpose, context });
    const expirations = [read.expiresAt, write.expiresAt].filter((value): value is string => Boolean(value)).sort();
    return {
      patientId,
      facilityId: context.facilityId,
      purpose,
      readAllowed: read.allowed,
      writeAllowed: write.allowed,
      ...(expirations[0] ? { expiresAt: expirations[0] } : {}),
    };
  }

  private patient(row: PatientRow): IdentityPatient {
    return {
      id: row.id,
      hidCode: row.hid_code,
      firstName: row.first_name,
      lastName: row.last_name,
      fullName: row.full_name,
      dateOfBirth: row.dob,
      gender: row.gender,
      rowVersion: Number(row.row_version),
      ...(row.nin_verified === undefined ? {} : { ninVerified: row.nin_verified === true }),
      ...(row.record_kind === undefined ? {} : { recordKind: row.record_kind === 'unknown' ? 'unknown' as const : 'standard' as const }),
    };
  }
}
