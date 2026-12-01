import type { DataAccessContext, PurposeOfUse } from '../common/request-context';
import type { MergedRecords } from './merged-records';

export type RecordAccessScope = 'read_records' | 'write_records';

export interface IdentityPatient {
  id: string;
  hidCode: string;
  firstName: string;
  lastName: string;
  fullName: string;
  dateOfBirth: string | null;
  gender: string | null;
  rowVersion: number;
  /** ID-0: the patient holds a checked NIN that has not been revoked. */
  ninVerified?: boolean;
  /** 0145 (ID-7): an unknown patient record (placeholder names; show fullName, never first and last). */
  recordKind?: 'standard' | 'unknown';
}

export interface AuthorizationRequest {
  patientId: string;
  scope: RecordAccessScope;
  purpose: PurposeOfUse;
  context: DataAccessContext;
}

export interface AuthorizationDecision {
  allowed: boolean;
  patientId: string;
  facilityId: string;
  membershipId: string;
  scope: RecordAccessScope;
  purpose: PurposeOfUse;
  consentGrantId?: string;
  expiresAt?: string;
  breakGlass: boolean;
}

/** A precheck answer: whether the authorization would be allowed, never the grant behind it. */
export type AuthorizationPrecheck = Omit<AuthorizationDecision, 'consentGrantId' | 'expiresAt'>;

export interface ConsentStatus {
  patientId: string;
  facilityId: string;
  purpose: PurposeOfUse;
  readAllowed: boolean;
  writeAllowed: boolean;
  expiresAt?: string;
}

export interface IdentityProvider {
  lookupPatientId?(patientId:string,context:DataAccessContext):Promise<IdentityPatient|null>;
  /**
   * ID-8b (0208): records merged into this patient's chart that the session
   * may read with it, for the header. Asked only after the decision allows.
   */
  mergedRecords?(patientId: string, context: DataAccessContext): Promise<MergedRecords>;
  lookupExactHid(hid: string, context: DataAccessContext): Promise<IdentityPatient | null>;
  authorize(request: AuthorizationRequest): Promise<AuthorizationDecision>;
  consentStatus(patientId: string, purpose: PurposeOfUse, context: DataAccessContext): Promise<ConsentStatus>;
}

export const IDENTITY_PROVIDER = Symbol('IDENTITY_PROVIDER');
