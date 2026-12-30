import 'reflect-metadata';
import { plainToInstance } from 'class-transformer';
import { validate } from 'class-validator';
import { ActivatePatientEnrollmentDto } from '../identity/dto/patient-enrollment.dto';
import { ActivateProviderEnrollmentDto } from '../identity/dto/provider-enrollment.dto';
import { AcceptStaffInvitationDto } from '../identity/dto/staff-invitation.dto';
import { AcceptOutreachInvitationDto, ActivateOutreachOrganiserDto } from '../outreach-organisers/dto/outreach-organiser.dto';
import { CompleteOtpDto } from './dto/otp.dto';
import { assertNewPassword } from './password-hash';

// Owner decision of 2026-12-29: a new password is 8 to 256 characters on every route that sets one. A signed-in staff
// member's own change answers its own code (staff-profile-changes.service.spec.ts).
describe('the length of a new password', () => {
  it.each([
    ['a reset', CompleteOtpDto, 'newPassword'],
    ['a patient sign-up', ActivatePatientEnrollmentDto, 'password'],
    ['a facility sign-up', ActivateProviderEnrollmentDto, 'password'],
    ['a staff invitation', AcceptStaffInvitationDto, 'password'],
    ['an outreach organiser sign-up', ActivateOutreachOrganiserDto, 'password'],
    ['an outreach invitation', AcceptOutreachInvitationDto, 'password'],
  ] as const)('%s takes 8 to 256 characters', async (_route, Dto, field) => {
    const refused = async (length: number) => (await validate(plainToInstance(Dto as new () => object,
      { [field]: 'x'.repeat(length) }))).some((error) => error.property === field);
    expect([await refused(7), await refused(8), await refused(256), await refused(257)]).toEqual([true, false, false, true]);
  });

  it('is checked again before hashing: 400 PASSWORD_INVALID outside 8 to 256', () => {
    const ofLength = (length: number) => 'abandoned umbrella '.repeat(14).slice(0, length);
    for (const length of [8, 256]) expect(() => assertNewPassword(ofLength(length))).not.toThrow();
    for (const length of [7, 257]) {
      expect(() => assertNewPassword(ofLength(length))).toThrow(expect.objectContaining({ status: 400,
        code: 'PASSWORD_INVALID', message: 'Password must be 8–256 characters' }));
    }
  });

  // JavaScript's length gives an emoji 2, so four would pass here and then be refused by the sign-in form.
  it('counts an emoji as one character, as the request types do', () => {
    const ofLength = (length: number) => `${'😀'.repeat(length - 1)}🚲`;
    expect(() => assertNewPassword(ofLength(7))).toThrow(expect.objectContaining({ code: 'PASSWORD_INVALID' }));
    for (const length of [8, 256]) expect(() => assertNewPassword(ofLength(length))).not.toThrow();
    expect(() => assertNewPassword(ofLength(257))).toThrow(expect.objectContaining({ code: 'PASSWORD_INVALID' }));
  });
});
