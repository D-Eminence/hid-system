import type { FacilityAssignment, OrganizationKind, OrganizationProduct } from '../common/request-context';
import { staffInvitationSite } from './staff-invitation-site';

// Owner decision "1A and migrate too" (2 December 2026): a billing membership
// is admitted on ehr. (and migrate.) at a hospital or clinic, on lab. at a
// laboratory and on pharmacy. at a pharmacy; its invitation opens there.
function at(kinds: OrganizationKind[], products: OrganizationProduct[] = []): FacilityAssignment {
  return { id: '10000000-0000-4000-8000-000000000001', membershipId: '40000000-0000-4000-8000-000000000001',
    organizationId: '30000000-0000-4000-8000-000000000001', name: 'Synthetic Facility', roles: ['org_admin'],
    permissions: ['workforce.manage'], isPrimary: true,
    ...(kinds.length > 0 ? { organizationKinds: kinds } : {}),
    ...(kinds.length > 0 && products.length > 0 ? { organizationProducts: products } : {}) };
}

describe('staffInvitationSite: the site a billing role\'s invitation opens on', () => {
  it.each([
    [[], 'ehr'], [['hospital'], 'ehr'], [['clinic'], 'ehr'], [['clinic', 'laboratory'], 'ehr'],
    [['laboratory'], 'lab'], [['pharmacy'], 'pharmacy'], [['laboratory', 'pharmacy'], 'lab'],
  ] as const)('at a facility recorded as %j: %s', (kinds, site) => {
    for (const role of ['cashier', 'billing_officer']) {
      expect(staffInvitationSite(role, at([...kinds]))).toBe(site);
      // A held product changes nothing: the kind decides.
      expect(staffInvitationSite(role, at([...kinds], ['ehr', 'migrate']))).toBe(site);
    }
  });

  it('names no site for any other role, so notification-api keeps choosing by role', () => {
    for (const role of ['doctor', 'nurse', 'lab', 'pharmacist', 'receptionist', 'outreach_volunteer', 'org_admin', '']) {
      for (const kinds of [[], ['laboratory'], ['pharmacy']] as OrganizationKind[][]) {
        expect(staffInvitationSite(role, at(kinds))).toBeUndefined();
      }
    }
  });

  it('names no site without a facility', () => {
    expect(staffInvitationSite('cashier', undefined)).toBeUndefined();
  });
});
