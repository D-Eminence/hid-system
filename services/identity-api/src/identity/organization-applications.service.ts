import { Injectable } from '@nestjs/common';
import { createHmac, randomBytes } from 'node:crypto';
import { isIP } from 'node:net';
import type { QueryResultRow } from 'pg';
import { DomainProblem } from '../common/problem';
import type { PlatformAdminContext, HidRequest } from '../common/request-context';
import { getEnvironment } from '../config/environment';
import { DatabaseService } from '../database/database.service';
import { qaApplicationIds } from '../admin/sealed-qa-flags';
import { IntegrationRuntimeService } from '../integrations/integration-runtime.service';
import { QoreIdVerificationAdapter } from './qoreid-verification.adapter';
import type { QoreIdVerificationResult, VerificationFailureCategory } from './qoreid-verification.types';
import type { ApproveOrganizationApplicationDto, SubmitOrganizationApplicationDto } from './dto/organization-application.dto';

type VerificationOutcome = 'verified' | 'not_verified' | 'incomplete' | 'provider_error' | 'disabled';
const localApplicationHmacKey = randomBytes(32);
interface ApplicationRow extends QueryResultRow {
  application_id: string;
  product_code: string;
  organization_name: string | null;
  organization_type: string;
  cac_hint: string;
  administrator_name: string;
  administrator_email: string;
  application_status: string;
  verification_result: string | null;
  verified_organization_name: string | null;
  verified_entity_type: string | null;
  verified_registration_date: string | null;
  verified_address: string | null;
  verified_registry_status: string | null;
  profile_state: 'complete' | 'incomplete' | null;
  qoreid_organization_name: string | null;
  qoreid_entity_type: string | null;
  qoreid_registration_date: string | null;
  qoreid_address: string | null;
  qoreid_registry_status: string | null;
  organization_name_source: 'qoreid' | 'user_provided' | null;
  entity_type_source: 'qoreid' | 'user_provided' | null;
  registration_date_source: 'qoreid' | 'user_provided' | null;
  address_source: 'qoreid' | 'user_provided' | null;
  registry_status_source: 'qoreid' | 'user_provided' | null;
  row_version: string;
  created_at: Date;
  verified_at: Date | null;
  reviewed_at: Date | null;
  /** 0098: the application is a sealed demo facility's (Demo Laboratory, Demo Pharmacy). */
  demo: boolean | null;
}
interface ApplicationSecretRow extends QueryResultRow {
  application_id: string;
  product_code: string;
  cac_registration_number: string;
  application_status: string;
  row_version: string;
}

@Injectable()
export class OrganizationApplicationsService {
  constructor(private readonly database: DatabaseService, private readonly qoreid: QoreIdVerificationAdapter,
    private readonly integrations: IntegrationRuntimeService) {}

  async submit(input: SubmitOrganizationApplicationDto, request: HidRequest): Promise<{ accepted: true }> {
    const networkDigest = this.publicNetworkDigest(request.ip);
    try {
      await this.database.withSystemTransaction(request.correlationId, async (client) => {
        await client.query('select platform.consume_public_application_quota($1)', [networkDigest]);
        await client.query('select identity.submit_organization_application($1,$2,$3,$4,$5)', [
          input.productCode, input.organizationType, input.cacRegistrationNumber,
          input.administratorName, input.administratorEmail,
        ]);
      });
    } catch (error) {
      throw this.mapDatabaseError(error);
    }
    // No application ID, existence signal, or CAC value crosses the public boundary.
    return { accepted: true };
  }

  async list(context: PlatformAdminContext, status?: string) {
    try {
      // 0098: each row says whether it is the sealed demo tenant's (in the function's order; Identity may not read
      // the applications table, so the database's marker answers). QA item 16: and whether it is the sealed QA
      // tenant's, from 0218's marker, in one read for the listed rows.
      const { result, qa } = await this.database.withPlatformTransaction(context, async (client) => {
        const listed = await client.query<ApplicationRow>(`select list.*, identity.sealed_demo_application(list.application_id) as demo
            from identity.admin_list_organization_applications($1) list`, [status ?? null]);
        return { result: listed, qa: await qaApplicationIds(client, listed.rows.map((row) => row.application_id)) };
      }, { readOnly: true });
      return { items: result.rows.map((row) => ({
        applicationId: row.application_id, productCode: row.product_code,
        organizationName: row.organization_name, organizationType: row.organization_type,
        cacHint: row.cac_hint,
        administratorName: row.administrator_name, administratorEmail: row.administrator_email,
        status: row.application_status, verificationResult: row.verification_result,
        verifiedOrganizationName: row.qoreid_organization_name,
        verifiedEntityType: row.qoreid_entity_type,
        verifiedRegistrationDate: row.qoreid_registration_date,
        verifiedAddress: row.qoreid_address,
        verifiedRegistryStatus: row.qoreid_registry_status,
        profileCompanyName: row.verified_organization_name,
        profileEntityType: row.verified_entity_type,
        profileRegistrationDate: row.verified_registration_date,
        profileAddress: row.verified_address,
        profileRegistryStatus: row.verified_registry_status,
        profileState: row.profile_state,
        fieldSources: {
          companyName: row.organization_name_source, entityType: row.entity_type_source,
          registrationDate: row.registration_date_source, address: row.address_source,
          registryStatus: row.registry_status_source,
        },
        version: Number(row.row_version), createdAt: row.created_at.toISOString(),
        verifiedAt: row.verified_at?.toISOString() ?? null,
        reviewedAt: row.reviewed_at?.toISOString() ?? null,
        demo: row.demo === true,
        qa: qa.has(row.application_id),
      })) };
    } catch (error) {
      throw this.mapDatabaseError(error);
    }
  }

  async verify(context: PlatformAdminContext, applicationId: string, expectedVersion: number) {
    let secret: ApplicationSecretRow;
    try {
      const result = await this.database.withPlatformTransaction(context, (client) =>
        client.query<ApplicationSecretRow>('select * from identity.admin_get_organization_application($1)', [applicationId]),
        { readOnly: true });
      const row = result.rows[0];
      if (!row) throw new DomainProblem(404, 'ORGANIZATION_APPLICATION_NOT_FOUND', 'Application was not found');
      if (Number(row.row_version) !== expectedVersion) {
        throw new DomainProblem(409, 'VERSION_CONFLICT', 'Application changed; reload before retrying');
      }
      if (row.application_status !== 'pending_verification' && row.application_status !== 'ready_for_review') {
        throw new DomainProblem(409, 'APPLICATION_CLOSED', 'Application is closed');
      }
      secret = row;
    } catch (error) {
      throw this.mapDatabaseError(error);
    }

    let outcome: VerificationOutcome;
    let failure: VerificationFailureCategory | null = null;
    let reference: string | null = null;
    let verifiedRegistrationNumber: string | null = null;
    let verifiedOrganizationName: string | null = null;
    let verifiedEntityType: string | null = null;
    let verifiedRegistrationDate: string | null = null;
    let verifiedAddress: string | null = null;
    let verifiedRegistryStatus: string | null = null;
    let providerVerification: 'verified' | undefined;
    let profileState: 'complete' | 'incomplete' | undefined;
    let providerError: unknown;
    try {
      if (!getEnvironment().QOREID_ENABLED) {
        throw new DomainProblem(503, 'QOREID_DISABLED', 'External verification is not enabled');
      }
      await this.integrations.assertAvailable('qoreid', 'provider_cac');
      await this.integrations.consumePlatformQuota(context, 'application_cac', applicationId);
      const result = await this.qoreid.verifyCac(secret.cac_registration_number);
      reference = result.providerReference ?? null;
      if (result.state === 'verified') {
        if (!numericProviderReference(result.providerReference)
          || result.verifiedRegistrationNumber !== secret.cac_registration_number
          || (!result.cacBinding && !result.cacIncompleteProfile)) {
          throw new DomainProblem(502, 'QOREID_PROVIDER_RESPONSE_INVALID',
            'External verification returned an invalid response');
        }
        const binding = result.cacBinding
          ? verifiedCacBinding(secret.cac_registration_number, result) : null;
        if (binding) {
          outcome = 'verified';
          providerVerification = 'verified';
          profileState = 'complete';
          verifiedRegistrationNumber = binding.registrationNumber;
          verifiedOrganizationName = binding.companyName;
          verifiedEntityType = binding.entityType;
          verifiedRegistrationDate = binding.registrationDate;
          verifiedAddress = binding.address;
          verifiedRegistryStatus = binding.registryStatus;
        } else if (result.cacIncompleteProfile
          && matchingCacIncompleteProfile(secret.cac_registration_number, result)) {
          // The provider verified the submitted identifier. Missing legal
          // fields must be completed and sourced before administrator review.
          outcome = 'verified';
          profileState = 'incomplete';
          verifiedRegistrationNumber = secret.cac_registration_number;
          const partial = result.cacIncompleteProfile;
          verifiedOrganizationName = partial.companyName ?? null;
          verifiedEntityType = partial.entityType ?? null;
          verifiedRegistrationDate = partial.registrationDate ?? null;
          verifiedAddress = partial.address ?? null;
          verifiedRegistryStatus = partial.registryStatus?.toLowerCase() ?? null;
          providerVerification = 'verified';
        } else {
          // A mismatched normalized identifier cannot be recorded as verified.
          outcome = 'not_verified';
          failure = 'not_verified';
          providerError = new DomainProblem(422, 'CAC_IDENTITY_MISMATCH',
            'The CAC result could not be bound to this organization application');
        }
      } else {
        outcome = result.state;
        failure = result.state;
      }
    } catch (error) {
      // Local availability, permission, and quota gates made no
      // provider request. Never erase a prior verified review-ready result.
      if (error instanceof DomainProblem && [
        'QOREID_DISABLED', 'INTEGRATION_PAUSED',
        'VERIFICATION_QUOTA_EXCEEDED', 'VERIFICATION_QUOTA_UNAVAILABLE',
        'PERMISSION_DENIED', 'INTEGRATION_UNAVAILABLE',
      ].includes(error.code)) throw error;
      if (secret.application_status === 'ready_for_review') throw error;
      providerError = error;
      failure = this.failureCategory(error);
      outcome = failure === 'disabled' ? 'disabled' : 'provider_error';
    }

    try {
      const recorded = await this.database.withPlatformTransaction(context, (client) =>
        client.query<{ application_status: string; row_version: string }>(
          'select * from identity.admin_record_organization_cac_result($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11)',
          [applicationId, expectedVersion, outcome, reference, failure,
            verifiedRegistrationNumber, verifiedOrganizationName, verifiedEntityType,
            verifiedRegistrationDate, verifiedAddress, verifiedRegistryStatus]),
      );
      const row = recorded.rows[0];
      if (!row) throw new DomainProblem(503, 'VERIFICATION_EVIDENCE_UNAVAILABLE', 'Verification evidence is unavailable');
      if (providerError) throw providerError;
      return { status: row.application_status, version: Number(row.row_version), state: outcome,
        ...(providerVerification ? { providerVerification } : {}),
        ...(profileState ? { profileState } : {}),
        ...(reference ? { providerReference: reference } : {}) };
    } catch (error) {
      if (providerError && error === providerError) throw error;
      throw this.mapDatabaseError(error);
    }
  }

  async approve(context: PlatformAdminContext, applicationId: string, expectedVersion: number,
    input: ApproveOrganizationApplicationDto) {
    if (Boolean(input.existingOrganizationId) !== Boolean(input.existingFacilityId)) {
      throw new DomainProblem(400, 'ORGANIZATION_LINK_INVALID', 'Both existing organization and facility IDs are required');
    }
    try {
      const result = await this.database.withPlatformTransaction(context, (client) =>
        client.query<{ organization_id: string; facility_id: string; first_admin_account_id: string;
          row_version: string; organization_reused: boolean }>(
          'select * from identity.admin_approve_organization_application($1,$2,$3,$4,$5)',
          [applicationId, expectedVersion, input.existingOrganizationId ?? null,
            input.existingFacilityId ?? null, input.reason],
        ));
      const row = result.rows[0];
      if (!row) throw new DomainProblem(503, 'ORGANIZATION_APPROVAL_UNAVAILABLE', 'Approval could not be completed');
      return { organizationId: row.organization_id, facilityId: row.facility_id,
        firstAdminAccountId: row.first_admin_account_id, version: Number(row.row_version),
        organizationReused: row.organization_reused };
    } catch (error) {
      throw this.mapDatabaseError(error);
    }
  }

  async reject(context: PlatformAdminContext, applicationId: string, expectedVersion: number, reason: string) {
    try {
      const result = await this.database.withPlatformTransaction(context, (client) =>
        client.query<{ application_status: string; row_version: string }>(
          'select * from identity.admin_reject_organization_application($1,$2,$3)',
          [applicationId, expectedVersion, reason]));
      const row = result.rows[0];
      if (!row) throw new DomainProblem(503, 'ORGANIZATION_REVIEW_UNAVAILABLE', 'Review could not be completed');
      return { status: row.application_status, version: Number(row.row_version) };
    } catch (error) {
      throw this.mapDatabaseError(error);
    }
  }

  private failureCategory(error: unknown): VerificationFailureCategory {
    if (!(error instanceof DomainProblem)) return 'unexpected_response';
    switch (error.code) {
      case 'QOREID_DISABLED': return 'disabled';
      case 'INTEGRATION_PAUSED': return 'disabled';
      case 'QOREID_AUTHENTICATION_FAILED': return 'provider_authentication';
      case 'QOREID_PROVIDER_UNAVAILABLE': return 'provider_unavailable';
      case 'QOREID_TIMEOUT': return 'timeout';
      case 'QOREID_NETWORK_UNAVAILABLE': return 'network';
      case 'QOREID_PROVIDER_RESPONSE_INVALID': return 'malformed_response';
      default: return 'unexpected_response';
    }
  }

  private mapDatabaseError(error: unknown): DomainProblem {
    if (error instanceof DomainProblem) return error;
    const code = typeof error === 'object' && error !== null && 'code' in error ? error.code : undefined;
    if (code === 'P4290') return new DomainProblem(429, 'APPLICATION_RATE_LIMITED',
      'Application request limit reached; try again later');
    if (code === '42501') return new DomainProblem(403, 'PERMISSION_DENIED', 'Organization review is not permitted');
    if (code === 'P0002') return new DomainProblem(404, 'ORGANIZATION_APPLICATION_NOT_FOUND', 'Application was not found');
    if (code === '40001') return new DomainProblem(409, 'VERSION_CONFLICT', 'Application changed; reload before retrying');
    if (code === '23505' || code === '23514') return new DomainProblem(409, 'ORGANIZATION_REVIEW_REQUIRED',
      'This application needs separate administrator resolution');
    if (code === '22023') return new DomainProblem(400, 'ORGANIZATION_APPLICATION_INVALID', 'Application command is invalid');
    return new DomainProblem(503, 'ORGANIZATION_APPLICATION_UNAVAILABLE', 'Organization application is unavailable');
  }

  private publicNetworkDigest(remoteIp: string | undefined): string {
    const environment = getEnvironment();
    if (!remoteIp || isIP(remoteIp) === 0
      || (environment.NODE_ENV === 'production' && !environment.OTP_HMAC_KEY_B64)) {
      throw new DomainProblem(503, 'APPLICATION_RATE_LIMIT_UNAVAILABLE',
        'Organization application intake is temporarily unavailable');
    }
    const key = environment.OTP_HMAC_KEY_B64
      ? Buffer.from(environment.OTP_HMAC_KEY_B64, 'base64') : localApplicationHmacKey;
    return createHmac('sha256', key)
      .update('public-organization-application-ip\0', 'utf8')
      .update(remoteIp, 'utf8').digest('hex');
  }
}

/** Accept only the complete provider-confirmed active legal-entity identity. */
export function verifiedCacBinding(
  submittedRegistrationNumber: string,
  result: QoreIdVerificationResult,
): { registrationNumber: string; companyName: string; entityType: string;
  registrationDate: string; address: string; registryStatus: 'active' } | null {
  if (result.state !== 'verified' || !result.cacBinding
    || !numericProviderReference(result.providerReference)) return null;
  const { registrationNumber, providerRegistrationNumber, companyName, entityType,
    registrationDate, address, registryStatus } = result.cacBinding;
  if (typeof registrationNumber !== 'string'
    || typeof companyName !== 'string'
    || typeof entityType !== 'string' || typeof registrationDate !== 'string'
    || typeof address !== 'string' || typeof registryStatus !== 'string') return null;
  if (/[\x00-\x1f\x7f]/.test(companyName + entityType + address)) return null;
  // The provider adapter must supply a canonical, explicitly mapped binding.
  // Do not infer a registration-number transformation at this domain boundary.
  const normalizedNumber = registrationNumber;
  const legalName = companyName.replace(/\s+/g, ' ').trim();
  const legalEntityType = entityType.replace(/\s+/g, ' ').trim();
  const registeredAddress = address.replace(/\s+/g, ' ').trim();
  const parsedRegistrationDate = /^\d{4}-\d{2}-\d{2}$/.test(registrationDate)
    ? new Date(`${registrationDate}T00:00:00.000Z`) : null;
  const providerPrefix = typeof providerRegistrationNumber === 'string'
    ? /^(RC|BN|IT)/.exec(providerRegistrationNumber)?.[1] : undefined;
  const providerDigits = typeof providerRegistrationNumber === 'string'
    ? providerPrefix ? providerRegistrationNumber.slice(2) : providerRegistrationNumber : undefined;
  if (!/^(?:RC|BN|IT)[0-9]{4,20}$/.test(normalizedNumber)
    || normalizedNumber !== submittedRegistrationNumber
    || result.verifiedRegistrationNumber !== normalizedNumber
    || (providerRegistrationNumber !== undefined
      && (!/^(?:(?:RC|BN|IT))?[0-9]{4,20}$/.test(providerRegistrationNumber)
        || (providerPrefix && providerPrefix !== normalizedNumber.slice(0, 2))
        || providerDigits !== normalizedNumber.slice(2)))
    || legalName.length < 2 || legalName.length > 200
    || legalEntityType.length < 2 || legalEntityType.length > 120
    || registeredAddress.length < 5 || registeredAddress.length > 1000
    || !parsedRegistrationDate || Number.isNaN(parsedRegistrationDate.getTime())
    || parsedRegistrationDate.toISOString().slice(0, 10) !== registrationDate
    || registrationDate > new Date().toISOString().slice(0, 10)
    || registryStatus.trim().toLowerCase() !== 'active') return null;
  return { registrationNumber: normalizedNumber, companyName: legalName,
    entityType: legalEntityType, registrationDate, address: registeredAddress, registryStatus: 'active' };
}

/** Check a verified lookup with a partial provider profile and the confirmed submitted identifier. */
export function matchingCacIncompleteProfile(
  submittedRegistrationNumber: string,
  result: QoreIdVerificationResult,
): boolean {
  const profile = result.cacIncompleteProfile;
  if (result.state !== 'verified' || !numericProviderReference(result.providerReference)
    || !profile || profile.submittedRegistrationNumber !== submittedRegistrationNumber
    || result.verifiedRegistrationNumber !== submittedRegistrationNumber
    || !/^(?:RC|BN|IT)[0-9]{4,20}$/.test(submittedRegistrationNumber)) return false;
  const returned = profile.providerRegistrationNumber;
  if (returned !== undefined) {
    if (!/^(?:RC|BN|IT)?[0-9]{4,20}$/.test(returned)) return false;
    const prefix = /^(RC|BN|IT)/.exec(returned)?.[1];
    if (prefix && prefix !== submittedRegistrationNumber.slice(0, 2)) return false;
    if ((prefix ? returned.slice(2) : returned) !== submittedRegistrationNumber.slice(2)) return false;
  }
  // A complete active profile must be carried as a validated cacBinding.
  return !(returned && profile.companyName && profile.entityType && profile.registrationDate
    && profile.address && profile.registryStatus?.toLowerCase() === 'active');
}

function numericProviderReference(reference: unknown): reference is string {
  return typeof reference === 'string' && /^(?:0|[1-9][0-9]*)$/.test(reference)
    && Number.isSafeInteger(Number(reference));
}
