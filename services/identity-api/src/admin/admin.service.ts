import { Injectable } from '@nestjs/common';
import type { PoolClient, QueryResultRow } from 'pg';
import { AuditService } from '../audit/audit.service';
import { requestDigest } from '../common/idempotency';
import { DomainProblem } from '../common/problem';
import type { PlatformAdminContext } from '../common/request-context';
import { DatabaseService } from '../database/database.service';
import { normalizeContactForLookup } from '../identity/contact-lookup';
import { EmergencyContactProtector } from '../patient-safety/emergency-contact-protector';
import type { AccountStatusCommandDto, EmergencyContactOptOutCommandDto, FacilityAlertPhoneCommandDto,
  FacilityStatusCommandDto, PlatformRoleCommandDto, RevokeSessionsCommandDto } from './dto/admin-command.dto';
import type { ListFacilitiesDto, ListIdentityReviewsDto,
  ListPlatformAuditDto, ListPrincipalsDto } from './dto/admin-list.dto';
import type { PlatformControlCommandDto } from './dto/admin-command.dto';
import { qaAccountIds, qaAuditMembers, qaFacilityIds } from './sealed-qa-flags';

/** The opt-out's audit reason: the recipient asked support to stop their emergency-access alerts. */
const OPT_OUT_AUDIT_REASON = 'Emergency-access alerts stopped at the recipient\'s request';

interface FacilityRow extends QueryResultRow {
  id: string; organizationId: string; organizationName: string; name: string; code: string;
  status: string; version: string; statusReason: string | null; statusChangedAt: Date | null;
  createdAt: Date; membershipCount: string;
  /** 0098: the facility belongs to the sealed demo tenant (Demo Hospital, Laboratory, Pharmacy, Outreach). */
  demo: boolean;
  alertPhoneE164?: string | null; alertPhoneUpdatedAt?: Date | null;
}

interface PrincipalRow extends QueryResultRow {
  id: string; subject: string; email: string | null; displayName: string | null;
  status: string; version: string; createdAt: Date; activeSessionCount: string;
  memberships: unknown; platformRoles: string[];
  /** 0098: the account belongs to the sealed demo tenant (the staff login and the two demo patient logins). */
  demo: boolean;
}

/** 0098: whether each listed account belongs to the sealed demo tenant (one read of the member ids a query). */
const PRINCIPAL_DEMO_COLUMN = `(account.id = any((select identity.sealed_demo_ids('account'))::uuid[])) as demo`;

interface ReviewRow extends QueryResultRow {
  id: string; facilityId: string; facilityName: string; status: string;
  maskedNin: string; provider: string; candidateCount: string; version: string;
  createdAt: Date; updatedAt: Date;
  /** 0098: the review is at a sealed demo facility. */
  demo: boolean;
}

/** The platform overview's outreachHealthIds block (0120). */
export interface OutreachHealthIdCounts {
  createdAtOutreach: number;
  createdWithEmail: number;
  createdUnclaimed: number;
  unclaimedNotYetClaimed: number;
  possibleDuplicates: number;
}

interface CommandRow extends QueryResultRow { replayed: boolean }
interface FacilityCommandRow extends CommandRow { facility_id: string; lifecycle_status: string; row_version: string }
interface AccountCommandRow extends CommandRow { account_id: string; account_status: string; row_version: string }
interface RoleCommandRow extends CommandRow { account_id: string; role_code: string; active: boolean; account_version: string }
interface SessionCommandRow extends CommandRow { account_id: string; revoked_count: number }
interface AlertPhoneCommandRow extends CommandRow { facility_id: string; phone_e164: string | null; facility_version: string }
interface OptOutCommandRow extends CommandRow { contact_count: number; patient_count: number }

@Injectable()
export class AdminService {
  constructor(private readonly database: DatabaseService, private readonly audit: AuditService,
    private readonly emergencyContacts: EmergencyContactProtector) {}

  session(context: PlatformAdminContext) {
    return {
      actor: {
        accountId: context.actor.accountId,
        subject: context.actor.subject,
        displayName: context.actor.displayName ?? null,
        email: context.actor.email ?? null,
        platformRoles: context.actor.platformRoles ?? [],
        platformPermissions: context.actor.platformPermissions ?? [],
      },
    };
  }


  async platformControls(context: PlatformAdminContext) {
    return this.database.withPlatformTransaction(context, async (client) => {
      const result = await client.query(`select * from platform.admin_list_controls()`);
      return result.rows.map((row) => ({ controlKey: row.control_key, enabled: row.enabled, reason: row.reason,
        version: Number(row.row_version), updatedAt: new Date(row.updated_at).toISOString() }));
    }, { readOnly: true });
  }

  async importedConfiguration(context: PlatformAdminContext) {
    return this.database.withPlatformTransaction(context, async client => {
      const result = await client.query('select * from platform.admin_imported_customer_configuration()');
      await this.audit.recordWithClient(client, this.auditEvent(context, 'admin.imported-configuration.read',
        'imported-configuration', null, 'Review preserved customer configuration', { count: result.rows.length }));
      return { items: result.rows };
    });
  }

  async setPlatformControl(context: PlatformAdminContext, input: PlatformControlCommandDto, expectedVersion: number) {
    return this.database.withPlatformTransaction(context, async (client) => {
      try {
        const result = await client.query(`select * from platform.admin_set_control($1,$2,$3,$4)`,
          [input.controlKey, input.enabled, expectedVersion, input.reason.trim()]);
        const row = result.rows[0];
        if (!row) throw new DomainProblem(503, 'ADMIN_CONTROL_UNAVAILABLE', 'Platform control could not be updated');
        await this.audit.recordWithClient(client, this.auditEvent(context, 'admin.platform-control.change',
          'platform-control', row.control_key, input.reason,
          { enabled: row.enabled, version: Number(row.row_version), replayed: row.replayed }));
        return { controlKey: row.control_key, enabled: row.enabled, version: Number(row.row_version), replayed: row.replayed };
      } catch (error) { throw this.commandError(error); }
    });
  }

  async overview(context: PlatformAdminContext) {
    return this.database.withPlatformTransaction(context, async (client) => {
      const result = await client.query<{
        registered_patients: string; facilities: string; verified_facilities: string;
        suspended_facilities: string; active_memberships: string; pending_identity_reviews: string;
      }>(`select registered_patients::text, facilities::text, verified_facilities::text,
        suspended_facilities::text, active_memberships::text, pending_identity_reviews::text
        from identity.admin_platform_overview()`);
      const row = result.rows[0];
      if (!row) throw new DomainProblem(503, 'ADMIN_DATA_UNAVAILABLE', 'Administration data is unavailable');
      return {
        registeredPatients: Number(row.registered_patients), facilities: Number(row.facilities),
        verifiedFacilities: Number(row.verified_facilities), suspendedFacilities: Number(row.suspended_facilities),
        activeStaffMemberships: Number(row.active_memberships), pendingIdentityReviews: Number(row.pending_identity_reviews),
        outreachHealthIds: await this.outreachHealthIdCounts(client),
      };
    }, { readOnly: true });
  }

  /**
   * Health IDs created at outreach (0120): with a verified email, with no
   * contact, of those not yet claimed, and flagged as a possible duplicate.
   * Counts only. null when the database is before 0120 (a rehearsal order
   * only), so the rest of the overview still answers.
   */
  private async outreachHealthIdCounts(client: PoolClient): Promise<OutreachHealthIdCounts | null> {
    await client.query('savepoint outreach_health_id_counts');
    try {
      const row = (await client.query<{
        created_at_outreach: string; created_with_email: string; created_unclaimed: string;
        unclaimed_not_yet_claimed: string; possible_duplicates: string;
      }>(`select created_at_outreach::text, created_with_email::text, created_unclaimed::text,
        unclaimed_not_yet_claimed::text, possible_duplicates::text from identity.outreach_health_id_counts()`)).rows[0];
      await client.query('release savepoint outreach_health_id_counts');
      if (!row) throw new DomainProblem(503, 'ADMIN_DATA_UNAVAILABLE', 'Administration data is unavailable');
      return {
        createdAtOutreach: Number(row.created_at_outreach), createdWithEmail: Number(row.created_with_email),
        createdUnclaimed: Number(row.created_unclaimed), unclaimedNotYetClaimed: Number(row.unclaimed_not_yet_claimed),
        possibleDuplicates: Number(row.possible_duplicates),
      };
    } catch (error) {
      // Only a database before 0120 (the counts function itself is missing);
      // anything missing inside it is a real failure.
      if (typeof error === 'object' && error !== null && (error as { code?: unknown }).code === '42883'
        && /outreach_health_id_counts/.test(String((error as { message?: unknown }).message ?? ''))) {
        await client.query('rollback to savepoint outreach_health_id_counts');
        return null;
      }
      throw error;
    }
  }

  async listFacilities(context: PlatformAdminContext, query: ListFacilitiesDto) {
    const offset = (query.page - 1) * query.pageSize;
    const term = query.query ? `%${this.escapeLike(query.query.trim())}%` : null;
    return this.database.withPlatformTransaction(context, async (client) => {
      const [items, total, qa] = await Promise.all([
        client.query<FacilityRow>(`select facility.id::text, facility.organization_id::text as "organizationId",
          organization.name as "organizationName", facility.name, facility.code,
          facility.lifecycle_status as status, facility.row_version::text as version,
          facility.status_reason as "statusReason", facility.status_changed_at as "statusChangedAt",
          facility.created_at as "createdAt",
          (select count(*) from identity.staff_facility_memberships membership
            where membership.facility_id = facility.id and membership.active)::text as "membershipCount",
          identity.sealed_demo_facility(facility.id) as demo
        from identity.facilities facility
        join identity.organizations organization on organization.id = facility.organization_id
        where ($1::text is null or facility.lifecycle_status = $1)
          and ($2::text is null or facility.name ilike $2 escape '\\' or facility.code ilike $2 escape '\\')
        order by facility.updated_at desc, facility.id
        limit $3 offset $4`, [query.status ?? null, term, query.pageSize, offset]),
        client.query<{ count: string }>(`select count(*)::text from identity.facilities facility
          where ($1::text is null or facility.lifecycle_status = $1)
            and ($2::text is null or facility.name ilike $2 escape '\\' or facility.code ilike $2 escape '\\')`,
        [query.status ?? null, term]),
        // QA item 16: the sealed QA tenant's facilities, one read per page.
        qaFacilityIds(client),
      ]);
      return { items: items.rows.map((row) => ({ ...row, version: Number(row.version), membershipCount: Number(row.membershipCount),
          demo: row.demo === true, qa: qa.has(row.id) })),
        page: query.page, pageSize: query.pageSize, total: Number(total.rows[0]?.count ?? 0) };
    }, { readOnly: true });
  }

  async facility(context: PlatformAdminContext, facilityId: string) {
    return this.database.withPlatformTransaction(context, async (client) => {
      const result = await client.query<FacilityRow>(`select facility.id::text,
        facility.organization_id::text as "organizationId", organization.name as "organizationName",
        facility.name, facility.code, facility.lifecycle_status as status,
        facility.row_version::text as version, facility.status_reason as "statusReason",
        facility.status_changed_at as "statusChangedAt", facility.created_at as "createdAt",
        (select count(*) from identity.staff_facility_memberships membership
          where membership.facility_id = facility.id and membership.active)::text as "membershipCount",
        identity.sealed_demo_facility(facility.id) as demo,
        alert_phone.phone_e164 as "alertPhoneE164", alert_phone.updated_at as "alertPhoneUpdatedAt"
      from identity.facilities facility
      join identity.organizations organization on organization.id = facility.organization_id
      left join identity.facility_alert_phones alert_phone on alert_phone.facility_id = facility.id
      where facility.id = $1`, [facilityId]);
      const row = result.rows[0];
      if (!row) throw new DomainProblem(404, 'ADMIN_FACILITY_NOT_FOUND', 'Facility was not found');
      // QA item 16: whether it is a sealed QA tenant's facility.
      const qa = await qaFacilityIds(client);
      return { ...row, version: Number(row.version), membershipCount: Number(row.membershipCount), demo: row.demo === true,
        qa: qa.has(row.id), alertPhoneE164: row.alertPhoneE164 ?? null, alertPhoneUpdatedAt: row.alertPhoneUpdatedAt ?? null };
    }, { readOnly: true });
  }

  async transitionFacility(context: PlatformAdminContext, facilityId: string, expectedVersion: number,
    input: FacilityStatusCommandDto, idempotencyKey: string) {
    const digest = this.digest({ facilityId, expectedVersion, ...input });
    return this.database.withPlatformTransaction(context, async (client) => {
      try {
        const result = await client.query<FacilityCommandRow>(
          `select * from identity.admin_transition_facility($1, $2, $3, $4, $5, $6)`,
          [facilityId, expectedVersion, input.status, input.reason.trim(), idempotencyKey, digest],
        );
        const row = result.rows[0];
        if (!row) throw new DomainProblem(503, 'ADMIN_COMMAND_UNAVAILABLE', 'Facility command is unavailable');
        if (!row.replayed) await this.audit.recordWithClient(client, this.auditEvent(context,
          `admin.facility.${input.status}`, 'facility', facilityId, input.reason,
          { status: input.status, version: Number(row.row_version) }));
        return { facilityId: row.facility_id, status: row.lifecycle_status,
          version: Number(row.row_version), replayed: row.replayed };
      } catch (error) { throw this.commandError(error); }
    });
  }

  /**
   * The phone an emergency-contact alert gives for this facility. It bumps the
   * facility version like a status change; the audit row records whether the
   * phone was cleared, never its digits.
   */
  async setFacilityAlertPhone(context: PlatformAdminContext, facilityId: string, expectedVersion: number,
    input: FacilityAlertPhoneCommandDto, idempotencyKey: string) {
    const phone = input.phone === null ? null : facilityAlertPhone(input.phone);
    const digest = this.digest({ facilityId, expectedVersion, phone, reason: input.reason });
    return this.database.withPlatformTransaction(context, async (client) => {
      try {
        const result = await client.query<AlertPhoneCommandRow>(
          `select * from identity.admin_set_facility_alert_phone($1, $2, $3, $4, $5, $6)`,
          [facilityId, expectedVersion, phone, input.reason.trim(), idempotencyKey, digest],
        );
        const row = result.rows[0];
        if (!row) throw new DomainProblem(503, 'ADMIN_COMMAND_UNAVAILABLE', 'Facility command is unavailable');
        if (!row.replayed) await this.audit.recordWithClient(client, this.auditEvent(context,
          'admin.facility.alert-phone.change', 'facility', facilityId, input.reason,
          { version: Number(row.facility_version), cleared: row.phone_e164 === null }));
        return { facilityId: row.facility_id, alertPhoneE164: row.phone_e164,
          version: Number(row.facility_version), replayed: row.replayed };
      } catch (error) { throw this.commandError(error); }
    });
  }

  /**
   * Support removes, across every patient, the emergency contacts at a
   * destination whose holder asked to stop receiving alerts. The destination
   * is normalized and keyed with the contacts' own destination HMAC; neither
   * it nor a plain digest of it reaches the database, a log or the audit row,
   * and support learns only how many contacts and patients were affected.
   */
  async optOutEmergencyContact(context: PlatformAdminContext, input: EmergencyContactOptOutCommandDto,
    idempotencyKey: string) {
    const destinationHmac = this.emergencyContacts.destinationHmac(input.channel,
      this.emergencyContacts.normalizeDestination(input.channel, input.destination));
    const digest = this.digest({ channel: input.channel, destinationHmac, reason: input.reason });
    return this.database.withPlatformTransaction(context, async (client) => {
      try {
        const result = await client.query<OptOutCommandRow>(
          `select * from identity.admin_opt_out_emergency_contact($1, $2, $3, $4, $5)`,
          [input.channel, destinationHmac, input.reason.trim(), idempotencyKey, digest],
        );
        const row = result.rows[0];
        if (!row) throw new DomainProblem(503, 'ADMIN_COMMAND_UNAVAILABLE', 'Emergency-contact command is unavailable');
        // The typed reason may quote the destination, which no audit row may hold: the row carries a fixed one.
        if (!row.replayed) await this.audit.recordWithClient(client, this.auditEvent(context,
          'admin.emergency-contact.opt-out', 'emergency-contact', null, OPT_OUT_AUDIT_REASON,
          { channel: input.channel, contacts: row.contact_count, patients: row.patient_count }));
        return { contacts: row.contact_count, patients: row.patient_count, replayed: row.replayed };
      } catch (error) { throw this.commandError(error); }
    });
  }

  async exportPrincipals(context: PlatformAdminContext, query: import('./dto/admin-list.dto').ExportPrincipalsDto): Promise<string> {
    const term = query.query ? `%${this.escapeLike(query.query.trim())}%` : null;
    return this.database.withPlatformTransaction(context, async (client) => {
      const result = await client.query<PrincipalRow>(`select account.id::text, account.subject, account.email,
          account.display_name as "displayName", account.status, account.row_version::text as version,
          account.created_at as "createdAt",
          (select count(*) from auth.sessions session where session.account_id = account.id
            and session.revoked_at is null and session.expires_at > clock_timestamp())::text as "activeSessionCount",
          coalesce((select jsonb_agg(jsonb_build_object('id', membership.id, 'facilityId', membership.facility_id,
            'facilityName', facility.name, 'role', membership.membership_role, 'appRole', membership.app_role,
            'active', membership.active, 'version', membership.row_version) order by facility.name)
            from identity.staff_facility_memberships membership
            join identity.facilities facility on facility.id = membership.facility_id
            where membership.account_id = account.id), '[]'::jsonb) as memberships,
          coalesce((select array_agg(assignment.role_code order by assignment.role_code)
            from auth.account_roles assignment where assignment.account_id = account.id
              and assignment.scope_type = 'platform' and assignment.revoked_at is null), array[]::text[]) as "platformRoles",
          ${PRINCIPAL_DEMO_COLUMN}
        from auth.accounts account
        where ($1::text is null or account.email ilike $1 escape '\\' or account.display_name ilike $1 escape '\\'
          or account.subject ilike $1 escape '\\')
          and ($2::text is null or account.status = $2)
        order by account.updated_at desc, account.id
        limit 10000`, [term, query.status ?? null]);
      // QA item 16: the sealed QA tenant's logins, one read; the qa column comes after demo.
      const qa = await qaAccountIds(client);

      const header = ['account_id', 'subject', 'email', 'display_name', 'status', 'version',
        'created_at', 'active_sessions', 'platform_roles', 'facility_memberships', 'demo', 'qa'];
      const rows = result.rows.map((row) => [
        row.id, row.subject, row.email ?? '', row.displayName ?? '', row.status, Number(row.version),
        new Date(row.createdAt).toISOString(), Number(row.activeSessionCount),
        (row.platformRoles ?? []).join('|'), JSON.stringify(row.memberships ?? []), row.demo === true, qa.has(row.id),
      ]);
      await this.audit.recordWithClient(client, this.auditEvent(context, 'admin.principals.export',
        'authentication-account-collection', null, 'Administrative principal export',
        { returnedCount: rows.length, status: query.status ?? null, filtered: Boolean(query.query) }));
      return [header, ...rows].map((row) => row.map((value) => this.csv(value)).join(',')).join('\\n') + '\\n';
    });
  }

  async listPrincipals(context: PlatformAdminContext, query: ListPrincipalsDto) {
    const offset = (query.page - 1) * query.pageSize;
    const term = `%${this.escapeLike(query.query.trim())}%`;
    return this.database.withPlatformTransaction(context, async (client) => {
      const [items, total, qa] = await Promise.all([
        client.query<PrincipalRow>(`select account.id::text, account.subject, account.email,
          account.display_name as "displayName", account.status, account.row_version::text as version,
          account.created_at as "createdAt",
          (select count(*) from auth.sessions session where session.account_id = account.id
            and session.revoked_at is null and session.expires_at > clock_timestamp())::text as "activeSessionCount",
          coalesce((select jsonb_agg(jsonb_build_object('id', membership.id, 'facilityId', membership.facility_id,
            'facilityName', facility.name, 'role', membership.membership_role, 'appRole', membership.app_role,
            'active', membership.active, 'version', membership.row_version) order by facility.name)
            from identity.staff_facility_memberships membership
            join identity.facilities facility on facility.id = membership.facility_id
            where membership.account_id = account.id), '[]'::jsonb) as memberships,
          coalesce((select array_agg(assignment.role_code order by assignment.role_code)
            from auth.account_roles assignment where assignment.account_id = account.id
              and assignment.scope_type = 'platform' and assignment.revoked_at is null), array[]::text[]) as "platformRoles",
          ${PRINCIPAL_DEMO_COLUMN}
        from auth.accounts account
        where (account.email ilike $1 escape '\\' or account.display_name ilike $1 escape '\\'
          or account.subject ilike $1 escape '\\')
          and ($2::text is null or account.status = $2)
        order by account.updated_at desc, account.id limit $3 offset $4`,
        [term, query.status ?? null, query.pageSize, offset]),
        client.query<{ count: string }>(`select count(*)::text from auth.accounts account
          where (account.email ilike $1 escape '\\' or account.display_name ilike $1 escape '\\'
            or account.subject ilike $1 escape '\\') and ($2::text is null or account.status = $2)`,
        [term, query.status ?? null]),
        // QA item 16: the sealed QA tenant's logins, one read per page.
        qaAccountIds(client),
      ]);
      return { items: items.rows.map((row) => ({ ...row, version: Number(row.version),
          activeSessionCount: Number(row.activeSessionCount), demo: row.demo === true, qa: qa.has(row.id) })), page: query.page,
        pageSize: query.pageSize, total: Number(total.rows[0]?.count ?? 0) };
    }, { readOnly: true });
  }

  async transitionAccount(context: PlatformAdminContext, accountId: string, expectedVersion: number,
    input: AccountStatusCommandDto, idempotencyKey: string) {
    return this.accountCommand(context, 'status', accountId, input.reason, idempotencyKey,
      { accountId, expectedVersion, ...input }, async (client, digest) => {
        const result = await client.query<AccountCommandRow>(
          `select * from auth.admin_transition_account($1, $2, $3, $4, $5, $6)`,
          [accountId, expectedVersion, input.status, input.reason.trim(), idempotencyKey, digest]);
        const row = result.rows[0];
        if (!row) throw new DomainProblem(503, 'ADMIN_COMMAND_UNAVAILABLE', 'Account command is unavailable');
        return { row, response: { accountId: row.account_id, status: row.account_status,
          version: Number(row.row_version), replayed: row.replayed },
        action: `admin.account.${input.status}`, details: { status: input.status, version: Number(row.row_version) } };
      });
  }

  async changePlatformRole(context: PlatformAdminContext, accountId: string, expectedVersion: number,
    input: PlatformRoleCommandDto, idempotencyKey: string) {
    return this.accountCommand(context, 'role', accountId, input.reason, idempotencyKey,
      { accountId, expectedVersion, ...input }, async (client, digest) => {
        const result = await client.query<RoleCommandRow>(
          `select * from auth.admin_change_platform_role($1, $2, $3, $4, $5, $6, $7)`,
          [accountId, expectedVersion, input.roleCode, input.action, input.reason.trim(), idempotencyKey, digest]);
        const row = result.rows[0];
        if (!row) throw new DomainProblem(503, 'ADMIN_COMMAND_UNAVAILABLE', 'Role command is unavailable');
        return { row, response: { accountId: row.account_id, roleCode: row.role_code,
          active: row.active, version: Number(row.account_version), replayed: row.replayed },
        action: `admin.platform-role.${input.action}`, details: { roleCode: row.role_code, active: row.active } };
      });
  }

  async revokeSessions(context: PlatformAdminContext, accountId: string, input: RevokeSessionsCommandDto,
    idempotencyKey: string) {
    return this.accountCommand(context, 'sessions', accountId, input.reason, idempotencyKey,
      { accountId, ...input }, async (client, digest) => {
        const result = await client.query<SessionCommandRow>(
          `select * from auth.admin_revoke_account_sessions($1, $2, $3, $4)`,
          [accountId, input.reason.trim(), idempotencyKey, digest]);
        const row = result.rows[0];
        if (!row) throw new DomainProblem(503, 'ADMIN_COMMAND_UNAVAILABLE', 'Session command is unavailable');
        return { row, response: { accountId: row.account_id, revokedCount: row.revoked_count, replayed: row.replayed },
          action: 'admin.account.sessions-revoked', details: { revokedCount: row.revoked_count } };
      });
  }

  async listIdentityReviews(context: PlatformAdminContext, query: ListIdentityReviewsDto) {
    const offset = (query.page - 1) * query.pageSize;
    return this.database.withPlatformTransaction(context, async (client) => {
      const [items, total, qa] = await Promise.all([
        client.query<ReviewRow>(`select registration.id::text, registration.facility_id::text as "facilityId",
          facility.name as "facilityName", registration.status,
          -- 0130: a case registered without a NIN has no NIN to mask.
          case when registration.identity_evidence = 'none' then 'NIN Not Verified'
               else concat('NIN-****', registration.nin_last4) end as "maskedNin",
          coalesce(registration.verification_provider, '') as provider,
          (select count(*) from identity.registration_case_candidates candidate
            where candidate.case_id = registration.id)::text as "candidateCount",
          registration.row_version::text as version, registration.created_at as "createdAt",
          registration.updated_at as "updatedAt", identity.sealed_demo_facility(registration.facility_id) as demo
        from identity.registration_cases registration
        join identity.facilities facility on facility.id = registration.facility_id
        where ($1::text is null or registration.status = $1)
        order by registration.updated_at desc, registration.id limit $2 offset $3`,
        [query.status ?? null, query.pageSize, offset]),
        client.query<{ count: string }>(`select count(*)::text from identity.registration_cases
          where ($1::text is null or status = $1)`, [query.status ?? null]),
        // QA item 16: a case at a sealed QA tenant's facility (one read per page).
        qaFacilityIds(client),
      ]);
      return { items: items.rows.map((row) => ({ ...row, candidateCount: Number(row.candidateCount), version: Number(row.version),
          demo: row.demo === true, qa: qa.has(row.facilityId) })),
        page: query.page, pageSize: query.pageSize, total: Number(total.rows[0]?.count ?? 0) };
    }, { readOnly: true });
  }

  async listAudit(context: PlatformAdminContext, query: ListPlatformAuditDto) {
    return this.database.withPlatformTransaction(context, async (client) => {
      const result = await client.query<Record<string, unknown> & QueryResultRow>(
        `select sequence_id::text as "sequenceId", event_id::text as "eventId",
          occurred_at as "occurredAt", correlation_id as "correlationId", actor_type as "actorType",
          actor_subject as "actorSubject", facility_id::text as "facilityId",
          action, outcome, resource_type as "resourceType", resource_id as "resourceId",
          purpose_of_use as "purposeOfUse", reason, source_system as "sourceSystem"
        from audit.list_platform_events($1, $2::bigint, $3, $4::uuid, $5, $6, $7, $8, $9)`,
        [query.limit, query.beforeSequenceId ?? null, query.actor ?? null, query.facilityId ?? null,
          query.action ?? null, query.correlationId ?? null, query.outcome ?? null,
          query.from ?? null, query.to ?? null]);
      // 0098: an event at a demo facility or by a demo login is the sealed demo tenant's (one read per page).
      const sealed = await client.query<{ facilities: string[] | null; subjects: string[] | null }>(
        `select identity.sealed_demo_ids('facility')::text[] as facilities,
          array(select account.subject from auth.accounts account
                 where account.id = any((select identity.sealed_demo_ids('account'))::uuid[])) as subjects`);
      const demoFacilities = new Set(sealed.rows[0]?.facilities ?? []);
      const demoSubjects = new Set(sealed.rows[0]?.subjects ?? []);
      // QA item 16: an event at a QA facility or by a QA login is the sealed QA tenant's (one read per page).
      const qa = await qaAuditMembers(client);
      await this.audit.recordWithClient(client, this.auditEvent(context, 'admin.audit.list',
        'audit-event-collection', null, 'Platform audit review', { returnedCount: result.rows.length }));
      const tail = result.rows.at(-1) as { sequenceId?: string } | undefined;
      return { items: result.rows.map((row): Record<string, unknown> => ({ ...row,
          demo: demoFacilities.has(String(row.facilityId)) || demoSubjects.has(String(row.actorSubject)),
          qa: qa.facilities.has(String(row.facilityId)) || qa.subjects.has(String(row.actorSubject)) })),
        nextBeforeSequenceId: result.rows.length === query.limit ? tail?.sequenceId ?? null : null };
    });
  }

  private async accountCommand<T>(context: PlatformAdminContext, _kind: string, accountId: string,
    reason: string, _key: string, request: unknown,
    run: (client: import('pg').PoolClient, digest: string) => Promise<{
      row: CommandRow; response: T; action: string; details: Record<string, unknown>;
    }>): Promise<T> {
    return this.database.withPlatformTransaction(context, async (client) => {
      try {
        const result = await run(client, this.digest(request));
        if (!result.row.replayed) await this.audit.recordWithClient(client,
          this.auditEvent(context, result.action, 'authentication-account', accountId, reason, result.details));
        return result.response;
      } catch (error) { throw this.commandError(error); }
    });
  }

  private auditEvent(context: PlatformAdminContext, action: string, resourceType: string,
    resourceId: string | null, reason: string, details: Record<string, unknown>) {
    return { correlationId: context.correlationId, actorType: (context.facilityId ? 'staff' : 'platform') as 'staff' | 'platform',
      actorSubject: context.actor.subject, actorAccountId: context.actor.accountId,
      actorMembershipId: context.membershipId, organizationId: context.actor.facility?.organizationId,
      facilityId: context.facilityId, action, resourceType, resourceId: resourceId ?? undefined,
      outcome: 'success' as const, purposeOfUse: 'healthcare-operations', reason: reason.trim(), details };
  }

  private digest(value: unknown): string {
    return requestDigest('platform.admin.command', value);
  }

  private escapeLike(value: string): string { return value.replace(/[\\%_]/g, (match) => `\\${match}`); }

  private csv(value: unknown): string {
    const text = value == null ? '' : String(value);
    return /[",\\n\\r]/.test(text) ? `"${text.replace(/"/g, '""')}"` : text;
  }

  private commandError(error: unknown): Error {
    if (error instanceof DomainProblem) return error;
    const message = typeof error === 'object' && error && 'message' in error ? String(error.message) : '';
    // 0123 G3q: a QA test login never holds a platform role (trigger account_roles_sealed_qa on auth.account_roles).
    if (message.includes('SEALED_QA_PLATFORM_ROLE_REFUSED')) {
      return new DomainProblem(409, 'SEALED_QA_PLATFORM_ROLE_REFUSED', "A QA test login can't hold a platform role");
    }
    if (message.includes('ADMIN_PERMISSION_DENIED')) return new DomainProblem(403, 'PERMISSION_DENIED', 'Administrative permission is missing');
    if (message.includes('ADMIN_VERSION_CONFLICT')) return new DomainProblem(409, 'VERSION_CONFLICT', 'The resource changed; reload before retrying');
    if (message.includes('ADMIN_IDEMPOTENCY_CONFLICT')) return new DomainProblem(409, 'IDEMPOTENCY_CONFLICT', 'The idempotency key was used for a different command');
    if (message.includes('ADMIN_LAST_SUPER_ADMIN')) return new DomainProblem(409, 'LAST_SUPER_ADMIN', 'At least one active platform Super Admin must remain');
    if (message.includes('NOT_FOUND') || message.includes('NOT_ACTIVE')) return new DomainProblem(404, 'ADMIN_RESOURCE_NOT_FOUND', 'The requested administration resource was not found');
    if (message.includes('ALREADY_ACTIVE') || message.includes('NO_STATE_CHANGE')) return new DomainProblem(409, 'ADMIN_STATE_CONFLICT', 'The requested state is already active');
    if (message.includes('ADMIN_INVALID_FACILITY_PHONE')) return invalidFacilityPhone();
    if (message.includes('ADMIN_INVALID') || message.includes('ADMIN_REASON_REQUIRED')) return new DomainProblem(400, 'ADMIN_COMMAND_INVALID', 'The administration command is invalid');
    return new DomainProblem(503, 'ADMIN_COMMAND_UNAVAILABLE', 'The administration command could not be completed');
  }
}

function invalidFacilityPhone(): DomainProblem {
  return new DomainProblem(400, 'ADMIN_INVALID_FACILITY_PHONE',
    'Enter the facility phone in international format (+234...) or as an 11-digit number starting with 0');
}

/** National `0…` or E.164, separators removed; anything else is the facility phone's own refusal. */
function facilityAlertPhone(raw: string): string {
  try {
    return normalizeContactForLookup('phone', raw.replace(/[\s().-]/g, ''));
  } catch {
    throw invalidFacilityPhone();
  }
}
