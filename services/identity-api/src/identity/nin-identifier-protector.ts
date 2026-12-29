import { createCipheriv, createHash, createHmac, hkdfSync, randomBytes } from 'node:crypto';
import { Injectable } from '@nestjs/common';
import { DomainProblem } from '../common/problem';
import { getEnvironment } from '../config/environment';
import type { NinSide } from './nin.types';

export interface NinProtectionConfig {
  lookupKey: Buffer;
  encryptionKey: Buffer;
  keyVersion: string;
}

export interface ProtectedNin {
  ciphertext: Buffer;
  lookupHmac: string;
  last4: string;
  keyVersion: string;
}

export interface ProtectedPatientNinProfile {
  ciphertext: Buffer;
  sha256: string;
  keyVersion: string;
}

/**
 * QA item B1 (0219): the sealed QA tenant's NIN lookups are keyed with their
 * own sub-key, derived from NIN_LOOKUP_HMAC_KEY with HKDF-SHA256 (salt
 * "hid-nin-lookup-subkey", info "sealed-qa:v1", 32 bytes): HKDF keys its HMAC
 * with the salt, never with the lookup key itself, so no real-side lookup of
 * any text equals this key. Derived, not configured.
 */
export const NIN_QA_LOOKUP_SUBKEY_SALT = 'hid-nin-lookup-subkey';
export const NIN_QA_LOOKUP_SUBKEY_INFO = 'sealed-qa:v1';

let derivedQaKey: { lookupKey: Buffer; qaKey: Buffer } | undefined;

/** The QA side's lookup key for this lookup key (derived once per key). */
export function sealedQaNinLookupKey(lookupKey: Buffer): Buffer {
  if (lookupKey.length !== 32) {
    throw new DomainProblem(503, 'NIN_PROTECTION_UNAVAILABLE', 'NIN protection keys are unavailable');
  }
  if (!derivedQaKey || !derivedQaKey.lookupKey.equals(lookupKey)) {
    derivedQaKey = { lookupKey: Buffer.from(lookupKey),
      qaKey: Buffer.from(hkdfSync('sha256', lookupKey, NIN_QA_LOOKUP_SUBKEY_SALT, NIN_QA_LOOKUP_SUBKEY_INFO, 32)) };
  }
  return derivedQaKey.qaKey;
}

/**
 * A NIN's lookup HMAC on a side (QA item B1, 0219): the real side is exactly
 * HMAC-SHA256(NIN_LOOKUP_HMAC_KEY, nin), as every stored real lookup and the
 * legacy crosswalk import (import-legacy-nin-crosswalk.mjs) compute it; the
 * sealed QA side is HMAC-SHA256 under the derived QA sub-key, so a NIN checked
 * at QA never matches a real record, answer or case, and the reverse. No
 * default: every caller says which side it keys.
 */
export function createNinLookupHmac(nin: string, lookupKey: Buffer, side: NinSide): string {
  if (lookupKey.length !== 32) {
    throw new DomainProblem(503, 'NIN_PROTECTION_UNAVAILABLE', 'NIN protection keys are unavailable');
  }
  if (side !== 'real' && side !== 'sealed_qa') {
    throw new DomainProblem(503, 'NIN_PROTECTION_UNAVAILABLE', 'NIN protection keys are unavailable');
  }
  const key = side === 'sealed_qa' ? sealedQaNinLookupKey(lookupKey) : lookupKey;
  return createHmac('sha256', key).update(nin, 'utf8').digest('hex');
}

export function protectNin(
  nin: string,
  caseId: string,
  config: NinProtectionConfig,
  side: NinSide,
): ProtectedNin {
  return protectNinWithContext(nin, `identity:registration-case:${caseId}:nin`, config, side);
}

export function protectPatientSelfNin(
  nin: string,
  evidenceId: string,
  config: NinProtectionConfig,
  side: NinSide,
): ProtectedNin {
  return protectNinWithContext(nin, `identity:patient-self-nin:${evidenceId}:nin`, config, side);
}

/** ID-6 (0138): a NIN linked at a desk, bound to its link (identity.patient_nin_links). */
export function protectPatientNinLink(
  nin: string,
  linkId: string,
  config: NinProtectionConfig,
  side: NinSide,
): ProtectedNin {
  return protectNinWithContext(nin, `identity:patient-nin-link:${linkId}:nin`, config, side);
}

export function protectPatientSelfNinProfile(
  profile: { firstName: string; lastName: string; dateOfBirth: string },
  evidenceId: string,
  config: NinProtectionConfig,
): ProtectedPatientNinProfile {
  if (config.encryptionKey.length !== 32) {
    throw new DomainProblem(503, 'NIN_PROTECTION_UNAVAILABLE', 'NIN protection keys are unavailable');
  }
  const json = JSON.stringify(profile);
  const nonce = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', config.encryptionKey, nonce);
  cipher.setAAD(Buffer.from(`identity:patient-self-nin-profile:${evidenceId}`, 'utf8'));
  const encrypted = Buffer.concat([cipher.update(json, 'utf8'), cipher.final()]);
  const ciphertext = Buffer.concat([Buffer.from([1]), nonce, cipher.getAuthTag(), encrypted]);
  return { ciphertext,
    sha256: createHash('sha256').update(ciphertext).digest('hex'), keyVersion: config.keyVersion };
}

function protectNinWithContext(nin: string, associatedData: string, config: NinProtectionConfig,
  side: NinSide): ProtectedNin {
  if (config.lookupKey.length !== 32 || config.encryptionKey.length !== 32) {
    throw new DomainProblem(503, 'NIN_PROTECTION_UNAVAILABLE', 'NIN protection keys are unavailable');
  }
  const nonce = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', config.encryptionKey, nonce);
  cipher.setAAD(Buffer.from(associatedData, 'utf8'));
  const ciphertext = Buffer.concat([cipher.update(nin, 'utf8'), cipher.final()]);
  const tag = cipher.getAuthTag();
  return {
    ciphertext: Buffer.concat([Buffer.from([1]), nonce, tag, ciphertext]),
    lookupHmac: createNinLookupHmac(nin, config.lookupKey, side),
    last4: nin.slice(-4),
    keyVersion: config.keyVersion,
  };
}

@Injectable()
export class NinIdentifierProtector {
  /** The NIN's lookup HMAC on the given side (QA item B1: the sealed QA tenant has its own). */
  lookup(nin: string, side: NinSide): string {
    const environment = getEnvironment();
    if (!environment.NIN_LOOKUP_HMAC_KEY_B64) {
      throw new DomainProblem(503, 'NIN_PROTECTION_UNAVAILABLE', 'NIN protection keys are unavailable');
    }
    return createNinLookupHmac(nin, Buffer.from(environment.NIN_LOOKUP_HMAC_KEY_B64, 'base64'), side);
  }

  protect(nin: string, caseId: string, side: NinSide): ProtectedNin {
    const environment = getEnvironment();
    if (!environment.NIN_LOOKUP_HMAC_KEY_B64 || !environment.NIN_ENCRYPTION_KEY_B64) {
      throw new DomainProblem(503, 'NIN_PROTECTION_UNAVAILABLE', 'NIN protection keys are unavailable');
    }
    return protectNin(nin, caseId, {
      lookupKey: Buffer.from(environment.NIN_LOOKUP_HMAC_KEY_B64, 'base64'),
      encryptionKey: Buffer.from(environment.NIN_ENCRYPTION_KEY_B64, 'base64'),
      keyVersion: environment.NIN_KEY_VERSION,
    }, side);
  }

  protectPatientSelf(nin: string, evidenceId: string, side: NinSide): ProtectedNin {
    const environment = getEnvironment();
    if (!environment.NIN_LOOKUP_HMAC_KEY_B64 || !environment.NIN_ENCRYPTION_KEY_B64) {
      throw new DomainProblem(503, 'NIN_PROTECTION_UNAVAILABLE', 'NIN protection keys are unavailable');
    }
    return protectPatientSelfNin(nin, evidenceId, {
      lookupKey: Buffer.from(environment.NIN_LOOKUP_HMAC_KEY_B64, 'base64'),
      encryptionKey: Buffer.from(environment.NIN_ENCRYPTION_KEY_B64, 'base64'),
      keyVersion: environment.NIN_KEY_VERSION,
    }, side);
  }

  /** ID-6 (0138): the NIN of a desk link, bound to the link's id. */
  protectLink(nin: string, linkId: string, side: NinSide): ProtectedNin {
    const environment = getEnvironment();
    if (!environment.NIN_LOOKUP_HMAC_KEY_B64 || !environment.NIN_ENCRYPTION_KEY_B64) {
      throw new DomainProblem(503, 'NIN_PROTECTION_UNAVAILABLE', 'NIN protection keys are unavailable');
    }
    return protectPatientNinLink(nin, linkId, {
      lookupKey: Buffer.from(environment.NIN_LOOKUP_HMAC_KEY_B64, 'base64'),
      encryptionKey: Buffer.from(environment.NIN_ENCRYPTION_KEY_B64, 'base64'),
      keyVersion: environment.NIN_KEY_VERSION,
    }, side);
  }

  protectPatientSelfProfile(
    profile: { firstName: string; lastName: string; dateOfBirth: string }, evidenceId: string,
  ): ProtectedPatientNinProfile {
    const environment = getEnvironment();
    if (!environment.NIN_LOOKUP_HMAC_KEY_B64 || !environment.NIN_ENCRYPTION_KEY_B64) {
      throw new DomainProblem(503, 'NIN_PROTECTION_UNAVAILABLE', 'NIN protection keys are unavailable');
    }
    return protectPatientSelfNinProfile(profile, evidenceId, {
      lookupKey: Buffer.from(environment.NIN_LOOKUP_HMAC_KEY_B64, 'base64'),
      encryptionKey: Buffer.from(environment.NIN_ENCRYPTION_KEY_B64, 'base64'),
      keyVersion: environment.NIN_KEY_VERSION,
    });
  }
}
