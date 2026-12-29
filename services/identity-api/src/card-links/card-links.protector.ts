import { createCipheriv, createDecipheriv, createHash, createHmac, randomBytes, randomInt, timingSafeEqual } from 'node:crypto';
import { isIP } from 'node:net';
import { Injectable } from '@nestjs/common';
import { DomainProblem } from '../common/problem';
import { getEnvironment } from '../config/environment';

const CIPHERTEXT_VERSION = 1;
const LINK_TOKEN = /^[A-Za-z0-9_-]{43}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
/** A stop token holds 16 bytes of the mailbox's key, then a 16-byte tag. */
const STOP_HALF = 16;
/**
 * A plain address: ASCII, one local part of the usual characters, a domain
 * name. No display name, comment, quotes, list or brackets, so nothing typed
 * here can be read by a mail provider as anything but one address.
 */
const EMAIL = /^[a-z0-9!#$%&'*+/=?^_`{|}~-]+(?:\.[a-z0-9!#$%&'*+/=?^_`{|}~-]+)*@(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+(?:[a-z]{2,63}|xn--[a-z0-9-]{1,59})$/;
/** Providers so common that naming one says nothing about the person. */
const COMMON_PROVIDERS = new Set(['gmail.com', 'googlemail.com', 'yahoo.com', 'yahoo.co.uk', 'ymail.com', 'outlook.com',
  'hotmail.com', 'live.com', 'icloud.com', 'me.com', 'aol.com', 'proton.me', 'protonmail.com']);

export interface CardRecipient {
  email: string;
  /** The patient's private label ("Who is this?"), never emailed. */
  label: string | null;
}

/** A link token: 32 random bytes, base64url without padding. */
export function isLinkToken(value: unknown): value is string {
  return typeof value === 'string' && LINK_TOKEN.test(value);
}

/** The address as stored and sent to: trimmed and lower case, or null when it is not a plain one. */
export function normalizeCardEmail(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const email = value.trim().toLowerCase();
  return email.length >= 6 && email.length <= 254 && email.indexOf('@') <= 64 && EMAIL.test(email) ? email : null;
}

/**
 * The mailbox an address reaches, the common form that is keyed and compared
 * (the limits, "Stop these emails", the earlier link, the patient's own
 * address): without a +tag, and for Gmail without dots and under one domain.
 * The email itself always goes to the address as typed.
 */
export function cardMailbox(email: string): string {
  const at = email.lastIndexOf('@');
  const typed = email.slice(0, at);
  const domain = email.slice(at + 1);
  const local = typed.split('+')[0] || typed;
  if (domain !== 'gmail.com' && domain !== 'googlemail.com') return `${local}@${domain}`;
  return `${local.replace(/\./g, '') || local}@gmail.com`;
}

/**
 * What the patient's list, the receiver's page and Activity show of an
 * address: the first character and a mask, then a common provider's domain,
 * or another domain's first character and last label (a workplace domain is
 * not exposed to whoever holds the link).
 */
export function cardRecipientHint(email: string): string {
  const at = email.lastIndexOf('@');
  const local = email.slice(0, at);
  const domain = email.slice(at + 1);
  const shownDomain = COMMON_PROVIDERS.has(domain) ? domain : `${domain.slice(0, 1)}•••.${domain.split('.').at(-1)}`;
  return `${Array.from(local)[0] ?? ''}•••@${shownDomain}`;
}

/** A masked address as cardRecipientHint writes it, and nothing that could be more of an address. */
export function isCardRecipientHint(value: unknown): value is string {
  if (typeof value !== 'string' || Array.from(value).length > 120) return false;
  const [, domain] = /^[^\s@\p{Cc}\p{Cf}]•••@([^\s@\p{Cc}\p{Cf}]+)$/u.exec(value) ?? [];
  return domain !== undefined && (COMMON_PROVIDERS.has(domain) || /^[^.•]•••\.[^.•]+$/u.test(domain));
}

/** The network a request came from: its /24 (IPv4) or /48 (IPv6), or null. */
export function networkPrefix(ip: string | undefined): string | null {
  if (!ip) return null;
  const mapped = /^::ffff:(\d+\.\d+\.\d+\.\d+)$/i.exec(ip);
  const address = mapped ? mapped[1]! : ip;
  if (isIP(address) === 4) return `${address.split('.').slice(0, 3).join('.')}.0/24`;
  if (isIP(address) !== 6) return null;
  const [head = '', tail = ''] = address.split('::');
  const left = head ? head.split(':') : [];
  const right = tail ? tail.split(':') : [];
  const groups = address.includes('::') ? [...left, ...Array(8 - left.length - right.length).fill('0'), ...right] : left;
  return `${groups.slice(0, 3).map((group) => parseInt(group, 16).toString(16)).join(':')}::/48`;
}

export function sha256Hex(value: string): string {
  return createHash('sha256').update(value).digest('hex');
}

/**
 * Card links' secrets (0186). The address and private label are encrypted
 * with the emergency contacts' convention (AES-256-GCM under
 * NIN_ENCRYPTION_KEY_B64 and NIN_KEY_VERSION, a version byte, a 12-byte nonce
 * and the tag) with associated data naming the link, so a ciphertext cannot
 * move to another row. The address, the request, the link token, the code,
 * the network and the stop link are keyed with the OTP key under distinct
 * labels; the database holds only those keyed values, never a token or a
 * code, and never a plain hash of an address or a label.
 */
@Injectable()
export class CardLinksProtector {
  private readonly environment = getEnvironment();

  /** The version of the key that encrypts the address and label (stored with a link). */
  get keyVersion(): string {
    return this.environment.NIN_KEY_VERSION;
  }

  /** The version of the OTP key, which makes codeVerifier (stored with a code). */
  get verifierKeyVersion(): string {
    return this.environment.OTP_HMAC_KEY_VERSION;
  }

  /** The mailbox's key: one for every way of writing the address (cardMailbox). */
  recipientHmac(email: string): string {
    return this.hmac('card-share', 'address', cardMailbox(email));
  }

  /**
   * What tells a repeated send from another one under the same Idempotency-Key. The request holds the address and the
   * private label, so its digest is keyed: a plain one could be tried against guesses.
   */
  requestHmac(digest: string): string {
    return this.hmac('card-share', 'request', digest);
  }

  tokenHmac(token: string): string {
    return this.hmac('card-share', 'link', token);
  }

  codeVerifier(tokenHmac: string, code: string): string {
    return this.hmac('card-share', 'code', tokenHmac, code);
  }

  networkHmac(ip: string | undefined): string | null {
    const prefix = networkPrefix(ip);
    return prefix ? this.hmac('card-share', 'network', prefix) : null;
  }

  /**
   * "Stop these emails": the link id, then the first half of the mailbox's key and a keyed tag over both (it cannot
   * open the card). The email itself brings the mailbox, so its stop link works for good, also once the link's own
   * data is erased (the sender's login deleted, or 12 months past).
   */
  stopToken(shareId: string, email: string): string {
    const mailbox = Buffer.from(this.recipientHmac(email), 'hex').subarray(0, STOP_HALF);
    return `${shareId}.${Buffer.concat([mailbox, this.stopTag(shareId, mailbox)]).toString('base64url')}`;
  }

  /** The link id and mailbox (32 hex digits, the first half of recipientHmac) of a genuine stop token, or null. */
  stopTarget(stopToken: string): { shareId: string; mailbox: string } | null {
    const [shareId = '', proof = ''] = stopToken.split('.');
    if (!UUID.test(shareId) || !LINK_TOKEN.test(proof)) return null;
    const given = Buffer.from(proof, 'base64url');
    const mailbox = given.subarray(0, STOP_HALF);
    const tag = given.subarray(STOP_HALF);
    return tag.length === STOP_HALF && timingSafeEqual(tag, this.stopTag(shareId, mailbox))
      ? { shareId, mailbox: mailbox.toString('hex') } : null;
  }

  newLinkToken(): string {
    return randomBytes(32).toString('base64url');
  }

  newSecret(): string {
    return randomBytes(32).toString('base64url');
  }

  newCode(): string {
    return randomInt(0, 1_000_000).toString().padStart(6, '0');
  }

  encrypt(shareId: string, recipient: CardRecipient): Buffer {
    const nonce = randomBytes(12);
    const cipher = createCipheriv('aes-256-gcm', this.encryptionKey(), nonce);
    cipher.setAAD(associatedData(shareId));
    return Buffer.concat([Buffer.from([CIPHERTEXT_VERSION]), nonce,
      cipher.update(JSON.stringify({ email: recipient.email, label: recipient.label }), 'utf8'), cipher.final(),
      cipher.getAuthTag()]);
  }

  decrypt(shareId: string, keyVersion: string, value: Buffer): CardRecipient {
    if (keyVersion !== this.environment.NIN_KEY_VERSION || value.length < 30 || value[0] !== CIPHERTEXT_VERSION) {
      throw unavailable();
    }
    try {
      const decipher = createDecipheriv('aes-256-gcm', this.encryptionKey(), value.subarray(1, 13));
      decipher.setAAD(associatedData(shareId));
      decipher.setAuthTag(value.subarray(value.length - 16));
      const parsed = JSON.parse(Buffer.concat([decipher.update(value.subarray(13, value.length - 16)), decipher.final()])
        .toString('utf8')) as Partial<CardRecipient>;
      if (typeof parsed.email !== 'string' || (parsed.label !== null && typeof parsed.label !== 'string')) {
        throw new Error('shape');
      }
      return { email: parsed.email, label: parsed.label ?? null };
    } catch {
      throw unavailable();
    }
  }

  private stopTag(shareId: string, mailbox: Buffer): Buffer {
    return Buffer.from(this.hmac('card-share', 'stop', shareId, mailbox.toString('hex')), 'hex').subarray(0, STOP_HALF);
  }

  private hmac(...parts: string[]): string {
    return createHmac('sha256', this.otpKey()).update(parts.join('\0')).digest('hex');
  }

  private encryptionKey(): Buffer {
    const encoded = this.environment.NIN_ENCRYPTION_KEY_B64;
    const key = encoded ? Buffer.from(encoded, 'base64') : undefined;
    if (!key || key.length !== 32) throw unavailable();
    return key;
  }

  private otpKey(): Buffer {
    const encoded = this.environment.OTP_HMAC_KEY_B64;
    const key = encoded ? Buffer.from(encoded, 'base64') : undefined;
    if (!key || key.length !== 32) throw unavailable();
    return key;
  }
}

function associatedData(shareId: string): Buffer {
  return Buffer.from(`identity:card-share:${shareId}:recipient`, 'utf8');
}

/** 503 CARD_SHARE_UNAVAILABLE: never a key's or a driver's message. */
export function cardLinksUnavailable(): DomainProblem {
  return new DomainProblem(503, 'CARD_SHARE_UNAVAILABLE', 'Card links are not available right now. Try again later.');
}

function unavailable(): DomainProblem {
  return cardLinksUnavailable();
}
