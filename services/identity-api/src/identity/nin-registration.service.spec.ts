import { deskCollectedFields } from '../../test/collected-fields.fixtures';
import { ninResolutionRequestDigest } from './nin-registration.service';

describe('NIN registration requests', () => {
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
