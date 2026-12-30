import { deskCollectedFields } from '../../test/collected-fields.fixtures';
import { NinRegistrationService, ninResolutionRequestDigest, scoreRegistrationCandidate, similarity } from './nin-registration.service';

describe('NIN duplicate candidate matching', () => {
  it('gives an exact demographic match the maximum score', () => {
    expect(scoreRegistrationCandidate({
      id: 'patient-1',
      first_name: 'Amina',
      last_name: 'Okafor',
      full_name: 'Amina Okafor',
      dob: '1990-01-02',
    }, {
      firstName: 'Amina',
      lastName: 'Okafor',
      dateOfBirth: '1990-01-02',
    })).toEqual({
      patientId: 'patient-1',
      score: 100,
      reasons: ['date_of_birth', 'first_name', 'last_name'],
    });
  });

  it('uses bounded fuzzy name similarity without treating it as identity proof', () => {
    expect(similarity('mohammed', 'muhammad')).toBeGreaterThan(0.4);
    expect(scoreRegistrationCandidate({
      id: 'patient-2',
      first_name: 'Muhammad',
      last_name: 'Okafor',
      full_name: 'Muhammad Okafor',
      dob: '1990-01-02',
    }, {
      firstName: 'Mohammed',
      lastName: 'Okafor',
      dateOfBirth: '1990-01-02',
    }).score).toBeLessThan(100);
  });

  it('lists nobody with another date of birth, even with both names equal', () => {
    expect(scoreRegistrationCandidate({
      id: 'patient-3',
      first_name: 'Amina',
      last_name: 'Okafor',
      full_name: 'Amina Okafor',
      dob: '1990-01-03',
    }, {
      firstName: 'Amina',
      lastName: 'Okafor',
      dateOfBirth: '1990-01-02',
    }).score).toBeLessThan(65);
  });

  it('asks for everybody with the date of birth, not only the first hundred', async () => {
    const row = (index: number, lastName: string) => ({ id: `patient-${index}`, first_name: 'Amina', last_name: lastName,
      full_name: `Amina ${lastName}`, dob: '1990-01-02' });
    const query = jest.fn(async (_sql: string, _values?: unknown[]) => ({
      rows: [...Array.from({ length: 150 }, (_, index) => row(index, 'Zzzz')), row(150, 'Okafor')] }));
    const registrations = new NinRegistrationService({} as never, {} as never, {} as never, {} as never, {} as never);
    const found = await registrations['findCandidates']({ query } as never,
      { firstName: 'Amina', lastName: 'Okafor', dateOfBirth: '1990-01-02' }, { purposeOfUse: 'healthcare-operations' } as never);
    expect(found[0]).toMatchObject({ patientId: 'patient-150', score: 100 });
    expect(found).toHaveLength(20);
    // Asked without a purpose of use, which is set again for whatever follows.
    expect([query.mock.calls[0], query.mock.calls[2]]).toEqual([["select set_config('app.purpose_of_use', '', true)"],
      ["select set_config('app.purpose_of_use', $1, true)", ['healthcare-operations']]]);
    const [sql, values] = query.mock.calls[1]!;
    expect(sql.replace(/\s+/g, ' ')).toContain("where status = 'active' and dob = $1::date order by");
    expect(sql).not.toMatch(/\bor\b|\blimit\b/i);
    expect(values).toEqual(['1990-01-02']);
  });

  it('binds idempotency to the keyed NIN lookup without hashing raw NIN into the stored digest', () => {
    const request = {
      nin: '12345678901',
      firstName: 'Amina',
      lastName: 'Okafor',
      dateOfBirth: '1990-01-02',
      purpose: 'healthcare-operations' as const,
      ...deskCollectedFields(),
    };
    const lookupHmac = 'a'.repeat(64);

    expect(ninResolutionRequestDigest(request, lookupHmac)).toBe(
      ninResolutionRequestDigest({ ...request, nin: '10987654321' }, lookupHmac),
    );
    expect(ninResolutionRequestDigest(request, lookupHmac)).not.toBe(
      ninResolutionRequestDigest(request, 'b'.repeat(64)),
    );
  });
});
