import { isCardRecipientHint } from '../card-links/card-links.protector';
import { DomainProblem } from '../common/problem';

/**
 * GET /api/v1/identity/me/access-log (0093's identity.patient_self_access_log;
 * owner decision of 2026-10-28): who viewed or changed the patient's record
 * and when, newest first. The cursor is opaque to the browser: base64url of
 * the keyset (occurred_at with microseconds, sequence_id) the database
 * answered, checked here before it reaches SQL.
 */
/**
 * found_in_emergency_search (0132, owner Q104 of 18 November 2026): an
 * emergency search by name and date of birth found the patient; the screen
 * says "Found in an emergency search at <facility>".
 */
/**
 * nin_added (0138, ID-6): a facility's desk linked a NIN to the patient's
 * record; the screen says "NIN added at <facility>".
 */
/**
 * records_merged_in and records_merge_undone (0175, ID-8b): an approver at a
 * facility merged another record into this one (the screen says "Records from
 * <facility> were added to your Health ID"), or undid that merge. Only the
 * kept record's log has them; the linked rows themselves are never shown in
 * the patient's own portal (Q3).
 */
/**
 * card_shared, card_opened, card_ended (0186): the patient's card links. The
 * masked address the link went to is `recipientHint`; the database answers it
 * as the event's name, whoever acted, so `actorName` keeps it only for an open
 * (by card_recipient: whoever used the link sent there) and is null for the
 * patient and the system. `reason` is why a link ended, or not_sent for a card
 * that was never emailed. No other event carries either key.
 */
/**
 * result_discussed and result_discussion_withdrawn (0180's marks, in the log
 * since 0186): a clinician marked a test result as discussed with the patient
 * (the screen says "<clinician> at <facility> marked a test result as
 * discussed with you"), or took that mark back. Never which test, nor why.
 */
export const ACCESS_LOG_ACTIONS = ['viewed', 'changed', 'access_granted', 'access_ended', 'emergency_access',
  'found_in_emergency_search', 'nin_added', 'records_merged_in', 'records_merge_undone',
  'card_shared', 'card_opened', 'card_ended', 'result_discussed', 'result_discussion_withdrawn'] as const;
export const ACCESS_LOG_ACTOR_KINDS = ['clinician', 'facility', 'patient', 'support', 'system', 'card_recipient'] as const;
export const CARD_ENDED_REASONS = ['patient_ended', 'replaced', 'expired', 'account_deleted', 'patient_inactive',
  'address_blocked', 'too_many_wrong_codes'] as const;
/** Who can do each card event (0186). */
const CARD_EVENT_ACTORS: Partial<Record<string, readonly string[]>> = {
  card_shared: ['patient'], card_opened: ['card_recipient'], card_ended: ['patient', 'system'],
};

export interface AccessLogEvent {
  id: string;
  at: string;
  action: typeof ACCESS_LOG_ACTIONS[number];
  actorKind: typeof ACCESS_LOG_ACTOR_KINDS[number];
  actorName: string | null;
  facilityName: string | null;
  /** Card events only, while it is kept: the masked address the link went to (d•••@gmail.com), never a full one. */
  recipientHint?: string;
  /** Card events only: not_sent for a card that was not emailed, or why the link ended. */
  reason?: 'not_sent' | typeof CARD_ENDED_REASONS[number];
}

export interface AccessLogPage {
  events: AccessLogEvent[];
  nextBefore: string | null;
}

export interface AccessLogCursor {
  occurredAt: string;
  sequenceId: string;
}

const CURSOR_TIME = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{6}Z$/;
const CURSOR_SEQUENCE = /^[1-9]\d{0,18}$/;
const EVENT_TIME = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function invalidCursor(): DomainProblem {
  return new DomainProblem(400, 'INVALID_ACCESS_LOG_CURSOR', 'The access log cursor is invalid');
}

export function encodeAccessLogCursor(cursor: AccessLogCursor): string {
  return Buffer.from(JSON.stringify({ t: cursor.occurredAt, s: cursor.sequenceId }), 'utf8').toString('base64url');
}

export function decodeAccessLogCursor(value: string): AccessLogCursor {
  if (value.length < 1 || value.length > 200 || !/^[A-Za-z0-9_-]+$/.test(value)) throw invalidCursor();
  let parsed: unknown;
  try {
    parsed = JSON.parse(Buffer.from(value, 'base64url').toString('utf8'));
  } catch {
    throw invalidCursor();
  }
  if (typeof parsed !== 'object' || parsed === null || Array.isArray(parsed)) throw invalidCursor();
  const { t, s, ...rest } = parsed as Record<string, unknown>;
  if (Object.keys(rest).length > 0 || typeof t !== 'string' || typeof s !== 'string'
    || !CURSOR_TIME.test(t) || Number.isNaN(Date.parse(t)) || !CURSOR_SEQUENCE.test(s)) {
    throw invalidCursor();
  }
  return { occurredAt: t, sequenceId: s };
}

/** A name as the patient's page shows it: text without control characters, at most 200 characters, or null. */
function shownName(value: unknown): string | null {
  if (typeof value !== 'string') return null;
  const name = value.replace(/[\p{Cc}\p{Cf}]/gu, ' ').replace(/\s+/g, ' ').trim();
  return name ? name.slice(0, 200) : null;
}

/** A card event's own part, or null when it is not one 0186 writes: left out rather than shown wrongly. */
function cardEvent(row: Record<string, unknown>): Pick<AccessLogEvent, 'actorName' | 'recipientHint' | 'reason'> | null {
  if (!CARD_EVENT_ACTORS[row.action as string]?.includes(row.actorKind as string)) return null;
  // A send with a reason this service does not know may be one that never went out.
  if (row.action === 'card_shared' && (row.reason ?? 'not_sent') !== 'not_sent') return null;
  const reason = row.action === 'card_shared' ? (row.reason === 'not_sent' ? row.reason : undefined)
    : row.action === 'card_ended' ? CARD_ENDED_REASONS.find((known) => known === row.reason) : undefined;
  const recipientHint = isCardRecipientHint(row.actorName) ? row.actorName : undefined;
  return { actorName: row.action === 'card_opened' ? recipientHint ?? null : null,
    ...(recipientHint ? { recipientHint } : {}), ...(reason ? { reason } : {}) };
}

/** The database's answer as the route publishes it; anything unexpected is dropped, never passed through. */
export function publishAccessLog(value: unknown): AccessLogPage {
  const answer = (typeof value === 'object' && value !== null ? value : {}) as { events?: unknown; next?: unknown };
  const events = (Array.isArray(answer.events) ? answer.events : []).flatMap((entry: unknown): AccessLogEvent[] => {
    if (typeof entry !== 'object' || entry === null) return [];
    const row = entry as Record<string, unknown>;
    if (typeof row.id !== 'string' || !UUID.test(row.id) || typeof row.at !== 'string' || !EVENT_TIME.test(row.at)
      || !ACCESS_LOG_ACTIONS.includes(row.action as AccessLogEvent['action'])
      || !ACCESS_LOG_ACTOR_KINDS.includes(row.actorKind as AccessLogEvent['actorKind'])) return [];
    const shown = { id: row.id, at: row.at, action: row.action as AccessLogEvent['action'],
      actorKind: row.actorKind as AccessLogEvent['actorKind'],
      actorName: shownName(row.actorName), facilityName: shownName(row.facilityName) };
    if (!(shown.action in CARD_EVENT_ACTORS)) return shown.actorKind === 'card_recipient' ? [] : [shown];
    const card = cardEvent(row);
    return card ? [{ ...shown, facilityName: null, ...card }] : [];
  });
  const next = answer.next as { occurredAt?: unknown; sequenceId?: unknown } | null | undefined;
  const occurredAt = typeof next?.occurredAt === 'string' ? next.occurredAt : undefined;
  const sequenceId = typeof next?.sequenceId === 'number' || typeof next?.sequenceId === 'string'
    ? String(next.sequenceId) : undefined;
  const nextBefore = occurredAt && sequenceId && CURSOR_TIME.test(occurredAt) && CURSOR_SEQUENCE.test(sequenceId)
    ? encodeAccessLogCursor({ occurredAt, sequenceId }) : null;
  return { events, nextBefore };
}
