jest.mock('jose', () => ({ createRemoteJWKSet: jest.fn(), jwtVerify: jest.fn() }));

import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { Logger } from '@nestjs/common';
import type { GoogleAuthenticationService } from './google-authentication.service';
import { isCommonPassword } from './common-passwords';
import type { NotificationOtpClient } from './notification-otp.client';
import { OtpService } from './otp.service';
import { assertNewPassword } from './password-hash';
import { resetEnvironmentForTests } from '../config/environment';
import type { DatabaseService } from '../database/database.service';
import { OrganizationProfileCompletionService } from '../identity/organization-profile-completion.service';
import { PatientEnrollmentService } from '../identity/patient-enrollment.service';
import { StaffInvitationsService } from '../identity/staff-invitations.service';
import { OutreachInvitationsService } from '../outreach-organisers/outreach-invitations.service';
import { OutreachOrganiserService } from '../outreach-organisers/outreach-organiser.service';

const PLAIN_PHRASE = 'yellow kettle by the window';
const REFUSAL = { status: 400, code: 'PASSWORD_TOO_COMMON', message: 'This password is too easy to guess. Choose another one.' };

// Owner decision of 2026-12-30: a very common password is refused where a new one is set; nothing is asked about capitals,
// digits or signs. A signed-in staff member's own change is in staff-profile-changes.service.spec.ts.
describe('a very common password', () => {
  it('the list ships with its licence: 10,000 passwords of 8 characters or more, in lower case, once each', () => {
    const list = readFileSync(join(__dirname, 'common-passwords.txt'), 'utf8').trimEnd().split('\n');
    expect(list).toHaveLength(10_000);
    expect(new Set(list).size).toBe(10_000);
    expect(list.filter((entry) => entry.length < 8 || entry !== entry.trim().toLowerCase())).toEqual([]);
    expect(list.slice(0, 3)).toEqual(['123456789', 'password', '12345678']);
    const assets = (JSON.parse(readFileSync(join(__dirname, '../../nest-cli.json'), 'utf8')) as
      { compilerOptions: { assets: string[] } }).compilerOptions.assets;
    expect(assets).toEqual(['auth/common-passwords.txt', 'auth/common-passwords.LICENSE.txt']);
    expect(readFileSync(join(__dirname, 'common-passwords.LICENSE.txt'), 'utf8')).toContain('MIT License');
  });

  it.each([
    ['on the list', ['password', 'iloveyou', 'football', 'sunshine', 'godisgood', 'jesus123', 'qwerty123', 'p@ssw0rd']],
    ['the same whatever the case, or with spaces at the ends', ['PassWord', 'IloveYou1', '  sunshine ', 'FOOTBALL']],
    ['one character repeated', ['aaaaaaaa', '00000000', 'ZZZZZZZZZZZZ', '        ', '😀'.repeat(8)]],
    ['a plain run, forwards or backwards', ['12345678', '01234567', '87654321', '56789012', 'abcdefgh', 'STUVWXYZ', 'hgfedcba',
      'qwertyui', 'asdfghjkl', 'poiuytrewq', 'qwertyuiopasdfghjkl', '123456  ']],
    ['our own words with a simple ending', ['healthid', 'Health ID', 'health-id-2026', 'HealthID123', 'myhealthid1', 'healthidentity',
      'hospital', 'Hospital@123', 'nigeria1', 'Nigeria2026!', 'nigeria 1960', 'naija1234', 'Lagos@2026', 'Doctor123!',
      'Welcome2026', 'changeme123', 'Change me 1', 'Qwerty@123', 'Qwerty123!', 'Abcd@1234']],
    ['"password", doubled, spelled with signs or followed by any digits', ['passwordpassword', 'P@ssword1', 'P@ssw0rd1', 'Passw0rd!',
      'pa$$word', 'password@2026', 'mypassword1', 'password12345678']],
  ])('%s', (_what, passwords) => {
    expect(passwords.filter((password) => !isCommonPassword(password))).toEqual([]);
    for (const password of passwords) expect(() => assertNewPassword(password)).toThrow(expect.objectContaining(REFUSAL));
  });

  it('no rule about capitals, digits or signs: words nobody else has picked are enough', () => {
    const accepted = [PLAIN_PHRASE, 'kettlewindow', 'mangotreebehindthehouse', 'nigeria my home', 'hospital near the bridge',
      'abcdefgh kettle', 'aaaaaaab', '12345678 kettle', 'zobo and suya', '84920174', 'KETTLE BY THE DOOR',
      'password kettle', 'the password is mango', 'qwerty and the kettle', 'abcd mango tree', 'change me not today'];
    expect(accepted.filter(isCommonPassword)).toEqual([]);
    for (const password of accepted) expect(() => assertNewPassword(password)).not.toThrow();
  });

  it('answers quickly for the longest password', () => {
    const started = process.hrtime.bigint();
    for (let round = 0; round < 100; round += 1) {
      for (const start of ['nigeria', 'password', 'password'.repeat(15)]) isCommonPassword(`${start}${' .'.repeat(68)}x`);
    }
    expect(Number(process.hrtime.bigint() - started) / 1e6).toBeLessThan(1_000);
  });
});

describe('every public route that sets a password', () => {
  const saved = { ...process.env };
  const token = 'A'.repeat(43);
  const id = '4b0b8f8e-3c56-4e1a-9d6b-1f2a3b4c5d6e';
  // The first read or write after the password was let through.
  const reached = new Error('the database was reached');
  const called = jest.fn();
  const database = new Proxy({}, { get: () => async () => { called(); throw reached; } }) as DatabaseService;
  const notification = {} as NotificationOtpClient;
  let routes: Record<string, (password: string) => Promise<unknown>>;

  beforeAll(() => {
    Object.assign(process.env, { NODE_ENV: 'test', DATABASE_URL: 'postgresql://test:test@localhost/hid',
      CORS_ORIGINS: 'https://outreach.healthidentitydirectory.com', AUTH_MODE: 'local',
      AUTH_SIGNING_SECRET: '01234567890123456789012345678901', AUTH_LOGIN_PEPPER: 'abcdefghijklmnopqrstuvwxyz123456',
      OTP_HMAC_KEY_B64: Buffer.alloc(32, 7).toString('base64'), CONTACT_LOOKUP_HMAC_KEY_B64: Buffer.alloc(32, 9).toString('base64') });
    resetEnvironmentForTests();
    const completion = new OrganizationProfileCompletionService(database, notification);
    const organisers = new OutreachOrganiserService(database, notification, completion);
    jest.spyOn(organisers, 'assertOpen').mockResolvedValue(undefined);
    const patients = new PatientEnrollmentService(database, {} as never, {} as never, notification, {} as never,
      {} as GoogleAuthenticationService);
    const staff = new StaffInvitationsService(database, notification, {} as never);
    const helpers = new OutreachInvitationsService(database, notification);
    const otp = new OtpService(database, notification);
    routes = {
      'a reset': (newPassword) => otp.complete({ challengeId: id, purpose: 'PASSWORD_RESET',
        verificationToken: token, newPassword, correlationId: 'new-password' }),
      'a patient sign-up': (password) => patients.activate(`${id}.${token}`, password, 'new-password'),
      'a facility sign-up': (password) => completion.activate(token, password, 'new-password'),
      'a staff invitation': (password) => staff.accept(token, password, 'new-password'),
      'an outreach organiser sign-up': (password) => organisers.activate(`${id}.${token}`,
        { termsVersion: '2026-11-01', acceptTerms: true, password }, 'new-password'),
      'an outreach invitation': (password) => helpers.acceptWithPassword({ invitationId: id, token, password,
        turnstileAction: 'outreach-invitation' }, '192.0.2.10', 'new-password'),
    };
  });
  beforeEach(() => called.mockClear());
  afterAll(() => { process.env = saved; resetEnvironmentForTests(); jest.restoreAllMocks(); });

  it.each(['a reset', 'a patient sign-up', 'a facility sign-up', 'a staff invitation', 'an outreach organiser sign-up',
    'an outreach invitation'])('%s: a common one is refused before the code, link or invitation is touched, a phrase goes on', async (route) => {
    const logged = (['log', 'warn', 'error', 'debug', 'verbose'] as const).map((method) =>
      jest.spyOn(Logger.prototype, method).mockImplementation(() => undefined));
    for (const password of ['Password1', '12345678', 'Nigeria@2026']) {
      await expect(routes[route]!(password)).rejects.toMatchObject(REFUSAL);
    }
    expect(called).not.toHaveBeenCalled();
    const failure: unknown = await routes[route]!(PLAIN_PHRASE).then(() => undefined, (error: unknown) => error);
    expect(failure).not.toMatchObject({ code: 'PASSWORD_TOO_COMMON' });
    expect(called).toHaveBeenCalled();
    expect(JSON.stringify(logged.map((spy) => spy.mock.calls))).not.toMatch(/Password1|12345678|Nigeria|kettle/);
  });
});
