import { createHash, createHmac, hkdfSync } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { createNinLookupHmac, protectNin, protectPatientNinLink, protectPatientSelfNin, protectPatientSelfNinProfile,
  sealedQaNinLookupKey } from './nin-identifier-protector';

describe('protectNin', () => {
  const config = {
    lookupKey: Buffer.alloc(32, 1),
    encryptionKey: Buffer.alloc(32, 2),
    keyVersion: 'test-v1',
  };

  it('uses a keyed lookup digest and authenticated encrypted storage', () => {
    const first = protectNin('12345678901', 'f3e6c2a8-5fbf-4f14-a036-8dc6ef9ac2a0', config, 'real');
    const second = protectNin('12345678901', 'f3e6c2a8-5fbf-4f14-a036-8dc6ef9ac2a0', config, 'real');

    expect(first.lookupHmac).toHaveLength(64);
    expect(first.lookupHmac).toBe(second.lookupHmac);
    expect(first.last4).toBe('8901');
    expect(first.keyVersion).toBe('test-v1');
    expect(first.ciphertext).not.toEqual(second.ciphertext);
    expect(first.ciphertext.includes(Buffer.from('12345678901', 'utf8'))).toBe(false);
    expect(first.lookupHmac).not.toBe(
      createHash('sha256').update('12345678901', 'utf8').digest('hex'),
    );
  });

  it('encrypts authoritative demographics with evidence-specific associated data', () => {
    const profile = { firstName: 'Amina', lastName: 'Okafor', dateOfBirth: '1990-01-02' };
    const first = protectPatientSelfNinProfile(profile,
      'f3e6c2a8-5fbf-4f14-a036-8dc6ef9ac2a0', config);
    const second = protectPatientSelfNinProfile(profile,
      'f3e6c2a8-5fbf-4f14-a036-8dc6ef9ac2a0', config);
    expect(first.ciphertext).not.toEqual(second.ciphertext);
    expect(first.ciphertext.includes(Buffer.from('Amina'))).toBe(false);
    expect(first.sha256).toBe(createHash('sha256').update(first.ciphertext).digest('hex'));
    expect(first.keyVersion).toBe('test-v1');
  });
});

/**
 * QA item B1 (0219): the sealed QA tenant's NIN lookups are keyed with a sub-key
 * derived from the lookup key with HKDF, so each stored NIN answer, holder and
 * link stays on its own side. Golden vectors under the fixed test key
 * Buffer.alloc(32, 1) and the fictional NIN 12345678901.
 */
describe('NIN lookups per side', () => {
  const key = Buffer.alloc(32, 1);
  const nin = '12345678901';
  const realGolden = 'b38917f52468ce1cd082ccd11e52bf57d32830b90af4b2431b55a242af4dddbd';
  const qaGolden = '78574eb193818ec23d54749c66a7aced0b18079404f3a2d3b0dfddbda220d82c';
  const config = { lookupKey: key, encryptionKey: Buffer.alloc(32, 2), keyVersion: 'test-v1' };

  it('keeps the real lookup byte for byte: the golden vector and the legacy crosswalk import\'s HMAC', () => {
    expect(createNinLookupHmac(nin, key, 'real')).toBe(realGolden);
    // import-legacy-nin-crosswalk.mjs computes exactly this for an exact source NIN, so the crosswalk stays
    // matchable on the real side.
    expect(createNinLookupHmac(nin, key, 'real')).toBe(createHmac('sha256', key).update(nin, 'utf8').digest('hex'));
  });

  it('keys the QA lookup with its own sub-key: deterministic, 64 hex, not the real one, its golden vector', () => {
    const qa = createNinLookupHmac(nin, key, 'sealed_qa');
    expect(qa).toMatch(/^[0-9a-f]{64}$/);
    expect(createNinLookupHmac(nin, key, 'sealed_qa')).toBe(qa);
    expect(qa).not.toBe(createNinLookupHmac(nin, key, 'real'));
    expect(qa).toBe(qaGolden);
    expect(createNinLookupHmac('98765432109', key, 'sealed_qa')).not.toBe(qa);
  });

  it('derives the QA sub-key with HKDF-SHA256, never as the real lookup of a label', () => {
    const derived = Buffer.from(hkdfSync('sha256', key, 'hid-nin-lookup-subkey', 'sealed-qa:v1', 32));
    expect(sealedQaNinLookupKey(key).equals(derived)).toBe(true);
    expect(createNinLookupHmac(nin, key, 'sealed_qa')).toBe(createHmac('sha256', derived).update(nin, 'utf8').digest('hex'));
    // Not HMAC(K, label), which is the real-side lookup of that label.
    for (const label of ['hid:identity:sealed-qa:nin-lookup:v1', 'sealed-qa:v1', 'hid-nin-lookup-subkey']) {
      expect(sealedQaNinLookupKey(key).toString('hex')).not.toBe(createNinLookupHmac(label, key, 'real'));
    }
    // Another lookup key derives another sub-key (the cache follows the key).
    expect(sealedQaNinLookupKey(Buffer.alloc(32, 7)).equals(derived)).toBe(false);
    expect(sealedQaNinLookupKey(key).equals(derived)).toBe(true);
  });

  it('refuses a key that is not 32 bytes and a side it does not know', () => {
    expect(() => createNinLookupHmac(nin, Buffer.alloc(16, 1), 'real')).toThrow('NIN protection keys are unavailable');
    expect(() => createNinLookupHmac(nin, Buffer.alloc(16, 1), 'sealed_qa')).toThrow('NIN protection keys are unavailable');
    expect(() => createNinLookupHmac(nin, key, 'other' as never)).toThrow('NIN protection keys are unavailable');
  });

  it('holds the database suite\'s lookups of X and Y on each side to these (qa-nin-qoreid-migration.integration.sql)', () => {
    // The suite's cross-side cases run on these four constants, so they must be Identity's own lookups.
    const suite = readFileSync(join(__dirname, '../../../ehr-api/test/database/qa-nin-qoreid-migration.integration.sql'),
      'utf8');
    const constant = (label: string) => new RegExp(`when '${label}' then '([0-9a-f]{64})'`).exec(suite)?.[1];
    expect(constant('X/real')).toBe(createNinLookupHmac(nin, key, 'real'));
    expect(constant('X/sealed_qa')).toBe(createNinLookupHmac(nin, key, 'sealed_qa'));
    expect(constant('Y/real')).toBe(createNinLookupHmac('98765432109', key, 'real'));
    expect(constant('Y/sealed_qa')).toBe(createNinLookupHmac('98765432109', key, 'sealed_qa'));
  });

  it('protects on the side asked: each protected lookup is that side\'s lookup', () => {
    for (const side of ['real', 'sealed_qa'] as const) {
      const lookup = createNinLookupHmac(nin, key, side);
      expect(protectNin(nin, 'f3e6c2a8-5fbf-4f14-a036-8dc6ef9ac2a0', config, side).lookupHmac).toBe(lookup);
      expect(protectPatientSelfNin(nin, 'f3e6c2a8-5fbf-4f14-a036-8dc6ef9ac2a1', config, side).lookupHmac).toBe(lookup);
      expect(protectPatientNinLink(nin, 'f3e6c2a8-5fbf-4f14-a036-8dc6ef9ac2a2', config, side).lookupHmac).toBe(lookup);
    }
  });
});
