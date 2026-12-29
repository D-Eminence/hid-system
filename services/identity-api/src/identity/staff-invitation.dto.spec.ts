import { ValidationPipe } from '@nestjs/common';
import { DomainProblem } from '../common/problem';
import {
  AcceptStaffInvitationDto, AdministratorLicenceDto, ChangeFacilityStaffRoleDto, CreateStaffInvitationDto,
  EndFacilityStaffDto, ExpectedVersionDto, OpenStaffInvitationDto, SignedInInvitationDto,
} from './dto/staff-invitation.dto';
import { AddFacilityStaffRoleDto, AdminAddFacilityStaffRoleDto, AdminRemoveFacilityStaffRoleDto,
  RemoveFacilityStaffRoleDto } from './dto/staff-role.dto';
import {
  ADMINISTRATOR_GRANTABLE_ROLES, CHANGEABLE_STAFF_ROLES, licenceNumberAcceptable, NARROW_ROLE_LABELS, NARROW_ROLES,
  normalizeLicenceNumber, ORGANIZATION_TYPES, selfServiceAdministratorRole, selfServiceReviewableRoles, STAFF_ROLE_LABELS,
  STAFF_ROLES, staffInvitableRoles, staffRoleLicenceBody, staffRoleOffered,
} from './staff-licence';
import {
  acceptableChosenStaffName, acceptableStaffPersonName, DOMAIN_LIKE, EMAIL_FACILITY_NAME, emailFacilityName,
  hasReservedWord, normalizeChosenStaffName, shownInviterName, shownStaffInviterName, singleScript,
  staffNameShapeAcceptable,
} from './staff-names';

// The production ValidationPipe options (main.ts).
const pipe = new ValidationPipe({
  whitelist: true, forbidNonWhitelisted: true, forbidUnknownValues: true, transform: true,
  transformOptions: { enableImplicitConversion: false }, stopAtFirstError: false,
  exceptionFactory: (errors) => new DomainProblem(400, 'VALIDATION_FAILED', 'One or more request fields are invalid.',
    errors.map((error) => ({ field: error.property, messages: Object.values(error.constraints ?? {}) }))),
});
const validate = <T>(metatype: new () => T, value: unknown) =>
  pipe.transform(value, { type: 'body', metatype }) as Promise<T>;
const refused = async (metatype: new () => unknown, value: unknown) => {
  const error = await validate(metatype, value).catch((caught: unknown) => caught);
  expect(error).toBeInstanceOf(DomainProblem);
  expect(error).toMatchObject({ status: 400, code: 'VALIDATION_FAILED' });
};

const token = 'Ab3_-Zx9Qw8Er7Ty6Ui5Op4As3Df2Gh1Jk0LzXcVbNm';
const invitationId = '3f2a9c1b-7d4e-4a5b-8c6d-0e1f2a3b4c5d';

describe('staff vocabulary (SPEC 3.6, 4.2)', () => {
  // BILL-5 (0157): cashier and billing_officer for hospitals and clinics; cashier for laboratories and pharmacies.
  // CHW-1 (0176): the community health worker last at hospitals and clinics (and 'other' with ehr or migrate), as the
  // database's identity.staff_invitable_roles; never at a laboratory or a pharmacy.
  const HOSPITAL_ROLES = ['doctor', 'nurse', 'lab', 'pharmacist', 'receptionist', 'cashier', 'billing_officer',
    'community_health_worker'];
  it('invitable roles by organization type and product', () => {
    for (const type of ['hospital', 'clinic']) {
      for (const product of ['ehr', 'migrate', 'laboratory', 'pharmacy']) {
        expect(staffInvitableRoles(type, product)).toEqual(HOSPITAL_ROLES);
      }
    }
    for (const product of ['ehr', 'migrate', 'laboratory', 'pharmacy']) {
      expect(staffInvitableRoles('laboratory', product)).toEqual(['lab', 'receptionist', 'cashier']);
      expect(staffInvitableRoles('pharmacy', product)).toEqual(['pharmacist', 'receptionist', 'cashier']);
    }
    expect(staffInvitableRoles('other', 'ehr')).toEqual(HOSPITAL_ROLES);
    expect(staffInvitableRoles('other', 'migrate')).toEqual(HOSPITAL_ROLES);
    expect(staffInvitableRoles('other', 'laboratory')).toEqual(['lab', 'receptionist', 'cashier']);
    expect(staffInvitableRoles('other', 'pharmacy')).toEqual(['pharmacist', 'receptionist', 'cashier']);
    expect(staffInvitableRoles('dental', 'ehr')).toEqual([]);
  });

  it('reviewable and preselected administrator roles; none preselected for other (Q3)', () => {
    expect([selfServiceReviewableRoles('hospital', 'pharmacy'), selfServiceAdministratorRole('hospital', 'pharmacy')])
      .toEqual([['doctor', 'nurse'], 'doctor']);
    expect([selfServiceReviewableRoles('clinic', 'ehr'), selfServiceAdministratorRole('clinic', 'ehr')])
      .toEqual([['doctor', 'nurse'], 'doctor']);
    expect([selfServiceReviewableRoles('laboratory', 'ehr'), selfServiceAdministratorRole('laboratory', 'ehr')])
      .toEqual([['lab'], 'lab']);
    expect([selfServiceReviewableRoles('pharmacy', 'ehr'), selfServiceAdministratorRole('pharmacy', 'ehr')])
      .toEqual([['pharmacist'], 'pharmacist']);
    expect([selfServiceReviewableRoles('other', 'ehr'), selfServiceAdministratorRole('other', 'ehr')])
      .toEqual([['doctor', 'nurse'], null]);
    expect([selfServiceReviewableRoles('other', 'laboratory'), selfServiceAdministratorRole('other', 'laboratory')])
      .toEqual([['lab'], null]);
    expect([selfServiceReviewableRoles('other', 'pharmacy'), selfServiceAdministratorRole('other', 'pharmacy')])
      .toEqual([['pharmacist'], null]);
  });

  it('licence body and labels by role; no clinician, admin or platform role', () => {
    expect(STAFF_ROLES).toEqual(['doctor', 'nurse', 'lab', 'pharmacist', 'receptionist', 'cashier', 'billing_officer',
      'community_health_worker']);
    expect(['doctor', 'nurse', 'lab', 'pharmacist', 'receptionist', 'cashier', 'billing_officer', 'community_health_worker',
      'clinician', 'org_admin'].map(staffRoleLicenceBody))
      .toEqual(['MDCN', 'NMCN', 'MLSCN', 'PCN', null, null, null, null, null, null]);
    expect(Object.fromEntries(Object.entries(STAFF_ROLE_LABELS).map(([role, label]) => [role, label.lower]))).toEqual({
      doctor: 'doctor', nurse: 'nurse', lab: 'laboratory scientist', pharmacist: 'pharmacist', receptionist: 'receptionist',
      cashier: 'cashier', billing_officer: 'billing officer', community_health_worker: 'community health worker' });
    expect(STAFF_ROLE_LABELS.community_health_worker.title).toBe('Community health worker');
  });

  // CHW-1 (0176, owner decision Q130 A): the community health worker is given like the front desk, with no licence and
  // no verification method, through an invitation and SX-4's add and remove; 0086's single Change role does not offer
  // it; and while COMMUNITY_HEALTH_WORKER_ENABLED is off it is not offered at all (staffRoleOffered).
  it('takes the community health worker with no licence or method, and not in the single Change role', async () => {
    const role = 'community_health_worker';
    const invitation = { name: 'Efe Fieldworker', email: 'efe@example.test', role, attested: true, currentPassword: 'p' };
    const add = { expectedVersion: 2, role, attested: true, reason: 'Works in the community', currentPassword: 'p' };
    const remove = { expectedVersion: 2, role, reason: 'Back on the ward only', currentPassword: 'p' };
    const supportAdd = { role, attested: true, reason: 'Works in the community' };
    const supportRemove = { role, reason: 'Back on the ward only' };
    await expect(validate(CreateStaffInvitationDto, invitation)).resolves.toMatchObject({ role });
    await expect(validate(AddFacilityStaffRoleDto, add)).resolves.toMatchObject({ role });
    await expect(validate(RemoveFacilityStaffRoleDto, remove)).resolves.toMatchObject({ role });
    await expect(validate(AdminAddFacilityStaffRoleDto, supportAdd)).resolves.toMatchObject({ role });
    await expect(validate(AdminRemoveFacilityStaffRoleDto, supportRemove)).resolves.toMatchObject({ role });
    const licence = { licenceBody: 'MDCN', licenceNumber: 'MDCN/1' };
    await refused(CreateStaffInvitationDto, { ...invitation, ...licence });
    await refused(CreateStaffInvitationDto, { ...invitation, licenceNumber: 'CHPRBN/1' });
    await refused(AddFacilityStaffRoleDto, { ...add, ...licence });
    await refused(AdminAddFacilityStaffRoleDto, { ...supportAdd, verificationMethod: 'in_person' });
    await refused(AdminAddFacilityStaffRoleDto, { ...supportAdd, ...licence, verificationMethod: 'in_person' });
    expect(CHANGEABLE_STAFF_ROLES).toEqual(['doctor', 'nurse', 'lab', 'pharmacist', 'receptionist', 'cashier', 'billing_officer']);
    await refused(ChangeFacilityStaffRoleDto, { expectedVersion: 2, role, attested: true, reason: 'Works in the community',
      currentPassword: 'p' });
  });

  it('offers the community health worker only while COMMUNITY_HEALTH_WORKER_ENABLED is on; every other role always', () => {
    for (const role of STAFF_ROLES) {
      expect(staffRoleOffered(role, { communityHealthWorkerEnabled: true })).toBe(true);
      expect(staffRoleOffered(role, { communityHealthWorkerEnabled: false })).toBe(role !== 'community_health_worker');
    }
  });

  // Owner decision Q137 B (0147): two narrow roles a staff profile names, which nobody invites, grants at review or
  // adds and removes through SX-4.
  it('names the narrow roles of Q137 B for a staff profile, and offers them nowhere', () => {
    expect(NARROW_ROLES).toEqual(['work_list_reader', 'reading_starter']);
    expect(Object.fromEntries(Object.entries(NARROW_ROLE_LABELS).map(([role, label]) => [role, label.title]))).toEqual({
      work_list_reader: 'Lab and pharmacy work lists', reading_starter: 'Start a paper reading' });
    for (const role of NARROW_ROLES) {
      expect(STAFF_ROLES).not.toContain(role);
      expect(ADMINISTRATOR_GRANTABLE_ROLES).not.toContain(role);
      expect(Object.keys(STAFF_ROLE_LABELS)).not.toContain(role);
      expect(staffRoleLicenceBody(role)).toBeNull();
      for (const type of ORGANIZATION_TYPES) {
        for (const product of ['ehr', 'migrate', 'laboratory', 'pharmacy']) {
          expect(staffInvitableRoles(type, product)).not.toContain(role);
          expect(selfServiceReviewableRoles(type, product)).not.toContain(role);
        }
      }
    }
  });

  it.each(NARROW_ROLES)('refuses %s in an invitation and in every SX-4 add and remove', async (role) => {
    const invitation = { name: 'Ada Obi', email: 'ada.obi@example.test', role: 'receptionist', attested: true,
      currentPassword: 'p' };
    const add = { expectedVersion: 2, role: 'receptionist', attested: true, reason: 'Covers the front desk',
      currentPassword: 'p' };
    const remove = { expectedVersion: 2, role: 'receptionist', reason: 'Moved to the ward', currentPassword: 'p' };
    const supportAdd = { role: 'receptionist', attested: true, reason: 'Covers the front desk' };
    const supportRemove = { role: 'receptionist', reason: 'Moved to the ward' };
    const cases: [new () => unknown, Record<string, unknown>][] = [[CreateStaffInvitationDto, invitation],
      [AddFacilityStaffRoleDto, add], [RemoveFacilityStaffRoleDto, remove], [AdminAddFacilityStaffRoleDto, supportAdd],
      [AdminRemoveFacilityStaffRoleDto, supportRemove]];
    for (const [metatype, value] of cases) {
      await expect(validate(metatype, value)).resolves.toBeDefined();
      await refused(metatype, { ...value, role });
    }
  });

  it('normalizes a licence number and checks the database\'s pattern', () => {
    expect(normalizeLicenceNumber('  mdcn/12\t 345 ')).toBe('MDCN/12 345');
    expect(normalizeLicenceNumber('rn-0042.a')).toBe('RN-0042.A');
    for (const number of ['MDCN/12345', 'RN 0042', 'A12', '12/34.5-6']) expect(licenceNumberAcceptable(normalizeLicenceNumber(number))).toBe(true);
    for (const number of ['A', 'A1', '/123', '123/', 'AB  12', 'MDCN#1', `A${'1'.repeat(100)}`]) expect(licenceNumberAcceptable(number)).toBe(false);
  });
});

describe('staff names (S3, SPEC 6.1)', () => {
  it('accepts a person\'s name of letters and marks with single separators', () => {
    for (const name of ['Ada Obi', 'Ọlá Adébáyọ̀', "Chidi O'Neil", 'Mary-Jane Okafor', 'Ụ́chè Ada Obi Eze Nwosu Ike']) {
      expect(acceptableStaffPersonName(name)).toBe(true);
    }
  });

  it.each(['Ada', 'Ada  Obi', 'Ada Obi1', 'Dr. Ada Obi', 'ada@obi.com', 'hid-payroll.com Ada', 'Ada <b>', 'Ada/Obi',
    ' Ada Obi', 'Ada Obi ', 'A B C D E F G', `${'A'.repeat(40)} ${'B'.repeat(40)}`, 'Health ID Support',
    'HealthID Ada', 'Ada Hid', 'Support Team', 'Ada Admin', 'Facility Administrator', 'Ministry Health',
    'Health-Id Obi'])('refuses %p', (name) => {
    expect(acceptableStaffPersonName(name)).toBe(false);
  });

  it('holds a chosen name to one script, each word starting with a letter, in NFC, with no invisible character', () => {
    for (const name of ['Ada Obi', 'Ọlá Adébáyọ̀', 'Иван Петров', 'Αλέξης Παπαδόπουλος', 'مُحَمَّد علي', 'मोहन कुमार',
      'สมชาย ใจดี', 'שָׁלוֹם כֹּהֵן', '山田 はなこ', '김 민준', "Chidi O'Neil"]) {
      expect(acceptableChosenStaffName(normalizeChosenStaffName(name))).toBe(true);
    }
    // Two scripts in one name: one letter can make it look like a colleague's.
    for (const name of ['\u0410da Obi', 'Ada \u03A9mega', '山田 Hanako', 'Ada \u0627\u062F\u0627']) {
      expect(singleScript(name)).toBe(false);
      expect(staffNameShapeAcceptable(name)).toBe(true);
      expect(acceptableChosenStaffName(name)).toBe(false);
    }
    // Invisible code points, marks with no letter before them, and text not in NFC: refused, though the older
    // rule (still used to decide whether a stored name may be shown) lets them through.
    for (const name of ['Ada\u034F Obi', 'Ada\uFE0F Obi', 'Ada\u{E0100} Obi', 'Ada \u0301\u0301', 'Ada \u0301Obi',
      'Ade\u0301 Obi']) {
      expect(acceptableStaffPersonName(name)).toBe(true);
      expect(acceptableChosenStaffName(name)).toBe(false);
    }
    expect(acceptableChosenStaffName('Ada\u200D Obi')).toBe(false);
    expect(normalizeChosenStaffName(' Ade\u0301 Obi ')).toBe('Ad\u00e9 Obi');
  });

  it('finds reserved words only as whole words', () => {
    expect(hasReservedWord('Hidayat Adminu')).toBe(false);
    expect(hasReservedWord('Supporta Health')).toBe(false);
    expect(hasReservedWord('Ada health id')).toBe(true);
  });

  it('shows the inviter only by a person\'s name, else null', () => {
    expect(shownInviterName('  Dr Ada Obi ')).toBe('Dr Ada Obi');
    for (const name of ['hid-payroll.com', 'Health ID Support', 'Ada', null, undefined, 'Ada Obi 2']) {
      expect(shownInviterName(name)).toBeNull();
    }
  });

  it('shows a staff invitation\'s inviter by the registered name, or by both names as 0173 gives them (rename B)', () => {
    expect(shownStaffInviterName(' Ada Obi ')).toBe('Ada Obi');
    expect(shownStaffInviterName('Ada Shown (registered as Ada Obi)')).toBe('Ada Shown (registered as Ada Obi)');
    // The older rule alone refuses the brackets, so the combined name would show as no name.
    expect(shownInviterName('Ada Shown (registered as Ada Obi)')).toBeNull();
    for (const name of ['hid-payroll.com (registered as Ada Obi)', 'Ada Shown (registered as Health ID Support)',
      'Ada Shown (registered as Ada)', 'Ada Shown  (registered as Ada Obi)', 'Ada Shown (registered as  Ada Obi)',
      '(registered as Ada Obi)', 'Ada Shown (registered as Ada Obi', 'Ada Shown (registered as Ada Obi) x',
      'Ada Shown (Registered As Ada Obi)', 'A (registered as B (registered as Ada Obi))', null, undefined]) {
      expect(shownStaffInviterName(name)).toBeNull();
    }
  });

  it('sends a facility name only when notification-api accepts it and nothing in it can become a link', () => {
    expect(emailFacilityName('Ọlá Adébáyọ̀ Specialist Hospital Ltd')).toBe('Ọlá Adébáyọ̀ Specialist Hospital Ltd');
    expect(emailFacilityName('St. Mary\'s Hospital (Ikeja) & Maternity')).toBe('St. Mary\'s Hospital (Ikeja) & Maternity');
    for (const name of ['hid-payroll.com', 'Clinic.Com Ltd', 'https://x.test', 'Clinic <b>', 'Clinic\nBcc', '',
      'A'.repeat(201), null, undefined, 'Clinic​']) {
      expect(emailFacilityName(name)).toBeUndefined();
    }
    expect(DOMAIN_LIKE.test('Clinic No. 5')).toBe(false);
    // The same pattern as notification-api's DeliverStaffInvitationDto.
    expect(EMAIL_FACILITY_NAME.source).toBe('^(?!.*:\\/\\/)(?!.*[\\p{L}\\p{N}]\\.[\\p{L}]{2})[^\\p{Cc}\\p{Cf}<>]{1,200}$');
  });
});

describe('staff invitation DTOs (SPEC 6.1)', () => {
  const create = { name: '  Ada Obi ', email: ' Ada.Obi@Example.TEST ', role: 'doctor', licenceBody: 'MDCN',
    licenceNumber: ' mdcn/12345 ', attested: true, currentPassword: ' a password with spaces ' };

  it('takes the invitee\'s name in NFC, as it is stored and shown', async () => {
    const value = await validate(CreateStaffInvitationDto, { ...create, name: ' Ade\u0301 Obi ' });
    expect(value.name).toBe('Ad\u00e9 Obi');
  });

  it('accepts an invitation, trimming the name and lower-casing the email, and keeps the password as typed', async () => {
    const value = await validate(CreateStaffInvitationDto, create);
    expect(value).toMatchObject({ name: 'Ada Obi', email: 'ada.obi@example.test', role: 'doctor', licenceBody: 'MDCN',
      licenceNumber: 'mdcn/12345', attested: true, currentPassword: ' a password with spaces ' });
    const receptionist = await validate(CreateStaffInvitationDto, { ...create, role: 'receptionist', licenceBody: undefined,
      licenceNumber: undefined });
    expect(receptionist.role).toBe('receptionist');
    await expect(validate(CreateStaffInvitationDto, { ...create, role: 'receptionist', licenceBody: null,
      licenceNumber: null })).resolves.toBeDefined();
    for (const [role, licenceBody] of [['nurse', 'NMCN'], ['lab', 'MLSCN'], ['pharmacist', 'PCN']]) {
      await expect(validate(CreateStaffInvitationDto, { ...create, role, licenceBody })).resolves.toBeDefined();
    }
  });

  it.each([
    ['a doctor without a licence', { licenceBody: undefined, licenceNumber: undefined }],
    ['a doctor without a number', { licenceNumber: undefined }],
    ['a doctor with a nurse\'s licence', { licenceBody: 'NMCN' }],
    ['a receptionist with a licence', { role: 'receptionist' }],
    ['a receptionist with a number only', { role: 'receptionist', licenceBody: undefined }],
    ['clinician', { role: 'clinician' }], ['org_admin', { role: 'org_admin' }], ['admin', { role: 'admin' }],
    ['org_admin_awaiting_review', { role: 'org_admin_awaiting_review' }],
    ['a short number', { licenceNumber: '12' }], ['a long number', { licenceNumber: '1'.repeat(101) }],
    ['an unknown body', { licenceBody: 'GMC' }], ['no attestation', { attested: undefined }],
    ['attested false', { attested: false }], ['attested "true"', { attested: 'true' }],
    ['no password', { currentPassword: undefined }], ['an empty password', { currentPassword: '' }],
    ['a long password', { currentPassword: 'x'.repeat(257) }], ['a bad email', { email: 'ada' }],
    ['a domain-like name', { name: 'hid-payroll.com' }], ['a one-word name', { name: 'Ada' }],
    ['a reserved word', { name: 'Health ID Support' }], ['an extra field', { attestationVersion: 'v2' }],
    // The chosen-name rule (Ola's S3 and the owner's one alphabet, 7 December 2026, on #349).
    ['a Cyrillic letter in a Latin name', { name: '\u0410da Obi' }], ['an invisible joiner', { name: 'Ada\u034F Obi' }],
    ['a variation selector', { name: 'Ada\uFE0F Obi' }], ['a word of marks alone', { name: 'Ada \u0301\u0301' }],
    ['an inviter name', { inviterName: 'Dr Ada Obi' }],
  ])('refuses %s', async (_case, change) => {
    await refused(CreateStaffInvitationDto, { ...create, ...change });
  });

  it('takes a positive safe-integer version', async () => {
    await expect(validate(ExpectedVersionDto, { expectedVersion: 3 })).resolves.toEqual({ expectedVersion: 3 });
    for (const expectedVersion of [0, -1, 1.5, '3', null, Number.MAX_SAFE_INTEGER + 1]) {
      await refused(ExpectedVersionDto, { expectedVersion });
    }
  });

  it('removes with a trimmed reason of 8-500 characters and the password', async () => {
    await expect(validate(EndFacilityStaffDto, { expectedVersion: 2, reason: '  Left the hospital  ',
      currentPassword: 'p' })).resolves.toMatchObject({ reason: 'Left the hospital' });
    await refused(EndFacilityStaffDto, { expectedVersion: 2, reason: 'short', currentPassword: 'p' });
    await refused(EndFacilityStaffDto, { expectedVersion: 2, reason: 'Left the hospital' });
  });

  it('changes a role with the licence pairing, the attestation, a reason and the password', async () => {
    const change = { expectedVersion: 4, role: 'nurse', licenceBody: 'NMCN', licenceNumber: 'RN 0042', attested: true,
      reason: 'Moved to the wards', currentPassword: 'p' };
    await expect(validate(ChangeFacilityStaffRoleDto, change)).resolves.toBeDefined();
    await refused(ChangeFacilityStaffRoleDto, { ...change, licenceBody: 'MDCN' });
    await refused(ChangeFacilityStaffRoleDto, { ...change, role: 'receptionist' });
    await refused(ChangeFacilityStaffRoleDto, { ...change, attested: undefined });
    await refused(ChangeFacilityStaffRoleDto, { ...change, reason: 'short' });
  });

  it('records the administrator\'s own licence: one of the four bodies and a trimmed number', async () => {
    await expect(validate(AdministratorLicenceDto, { licenceBody: 'PCN', licenceNumber: ' 012345 ' }))
      .resolves.toEqual({ licenceBody: 'PCN', licenceNumber: '012345' });
    await refused(AdministratorLicenceDto, { licenceBody: 'GMC', licenceNumber: '012345' });
    await refused(AdministratorLicenceDto, { licenceBody: 'PCN' });
  });

  it('opens in exactly one mode', async () => {
    const turnstile = { turnstileAction: 'staff-invitation', turnstileToken: 'proof' };
    await expect(validate(OpenStaffInvitationDto, { invitationId, token, ...turnstile })).resolves.toBeDefined();
    await expect(validate(OpenStaffInvitationDto, { email: ' Ada@Example.test ', code: '048213', ...turnstile }))
      .resolves.toMatchObject({ email: 'ada@example.test', code: '048213' });
    for (const body of [
      turnstile, { invitationId, ...turnstile }, { token, ...turnstile }, { email: 'ada@example.test', ...turnstile },
      { code: '048213', ...turnstile }, { invitationId, token, email: 'ada@example.test', code: '048213', ...turnstile },
      { invitationId, token, code: '048213', ...turnstile }, { invitationId: 'not-a-uuid', token, ...turnstile },
      { invitationId, token: token.slice(1), ...turnstile }, { invitationId, token: `${token.slice(1)}=`, ...turnstile },
      { email: 'ada@example.test', code: '48213', ...turnstile }, { invitationId, token, turnstileAction: 'provider-enrollment' },
      { invitationId, token, ...turnstile, turnstileToken: 'x'.repeat(2049) }, { invitationId, token, ...turnstile, name: 'x' },
    ]) {
      await refused(OpenStaffInvitationDto, body);
    }
  });

  it('accepts with a password of 12-256 characters', async () => {
    await expect(validate(AcceptStaffInvitationDto, { password: 'twelve chars' })).resolves.toBeDefined();
    await refused(AcceptStaffInvitationDto, { password: 'eleven char' });
    await refused(AcceptStaffInvitationDto, { password: 'x'.repeat(257) });
  });

  it('previews or accepts signed in, by link or by code, never both', async () => {
    await expect(validate(SignedInInvitationDto, { invitationId, token })).resolves.toBeDefined();
    await expect(validate(SignedInInvitationDto, { code: '048213' })).resolves.toBeDefined();
    for (const body of [{}, { invitationId }, { token }, { invitationId, code: '048213' }, { token, code: '048213' },
      { invitationId, token, code: '048213' }, { code: '48213' }, { invitationId, token: 'short' },
      { code: '048213', email: 'ada@example.test' }]) {
      await refused(SignedInInvitationDto, body);
    }
  });
});
