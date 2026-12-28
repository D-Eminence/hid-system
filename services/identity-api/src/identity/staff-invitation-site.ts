import { organisationIsHospital } from '../auth/product-gate';
import type { FacilityAssignment } from '../common/request-context';

/** The staff sites a cashier's or billing officer's invitation may open on (notification-api's `site`). */
export type StaffInvitationSite = 'ehr' | 'lab' | 'pharmacy';

/** The billing roles (0157, BILL-5): their site depends on the facility, not on the role. */
const BILLING_ROLES: ReadonlySet<string> = new Set(['cashier', 'billing_officer']);

/**
 * The staff site a billing role's invitation opens on, from the inviting
 * administrator's own facility (an invitation is always for the facility the
 * administrator works at): the site the product gate admits a billing
 * membership on there (owner decision "1A and migrate too", 2 December 2026).
 * - ehr. at a hospital or clinic, also when no kind is recorded (Q91 A);
 * - lab. at a laboratory (also one recorded as a pharmacy too);
 * - pharmacy. at a pharmacy.
 * Undefined for every other role, whose link notification-api still opens
 * where the role works (staffSiteForRole), so their request is unchanged; and
 * undefined without a facility.
 */
export function staffInvitationSite(roleCode: string, facility: FacilityAssignment | undefined):
  StaffInvitationSite | undefined {
  if (!BILLING_ROLES.has(roleCode) || !facility) return undefined;
  if (organisationIsHospital(facility)) return 'ehr';
  const kinds = facility.organizationKinds ?? [];
  return kinds.includes('laboratory') ? 'lab' : kinds.includes('pharmacy') ? 'pharmacy' : 'ehr';
}
