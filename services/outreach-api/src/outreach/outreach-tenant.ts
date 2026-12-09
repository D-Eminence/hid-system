import { DomainProblem } from '../common/problem';
import type { DataAccessContext } from '../common/request-context';

/**
 * The roles that exist only at an outreach group's own facility (open sign-up
 * on outreach.; the database's fence on auth.account_roles keeps them there
 * and keeps every clinical role out). Identity reports them as the
 * membership's roles.
 */
export const OUTREACH_TENANT_ROLES: ReadonlySet<string> = new Set(['outreach_organiser', 'outreach_volunteer']);

/** The longest operational note at an outreach group's facility (plan PR-1; 1000 since 0118, was 280). */
export const OUTREACH_NOTES_LIMIT = 1000;

/** Whether the request works at an outreach group's facility (not a hospital's). */
export function isOutreachTenant(context: DataAccessContext): boolean {
  return context.actor.facility?.roles.some((role) => OUTREACH_TENANT_ROLES.has(role)) === true;
}

/**
 * The community health worker (CHW-1, migration 0174): a field role at a
 * hospital or clinic, modelled on the outreach volunteer. It is not an
 * outreach group's role, so isOutreachTenant stays false for it.
 */
export const COMMUNITY_HEALTH_WORKER_ROLE = 'community_health_worker';

/**
 * Whether the request's membership holds the community health worker role,
 * alone or beside other roles. The owner's answer of 7 December 2026 ("CHW
 * defaults yes + safeguards yes"): such a membership takes the outreach
 * volunteer's consent safeguards on every registration (a consent record,
 * and a parent's or guardian's name for anyone under 18). Nothing else of an
 * outreach group's rules applies to it: campaigns stay optional at a
 * hospital, the hospital's notes limit stays, and the group's refusal of a
 * Health ID link does not apply (Identity's patient authorization decides).
 *
 * The role is held through an active grant. Identity's `roles` come from the
 * membership's two role columns, which SX-4's add (and support's) leaves
 * alone, so a cashier or nurse given the role keeps its old `roles`.
 * Identity then answers the grants in `grantedRoles`, and either list naming
 * the role counts.
 */
export function holdsCommunityHealthWorker(context: DataAccessContext): boolean {
  const facility = context.actor.facility;
  if (!facility) return false;
  return facility.roles.includes(COMMUNITY_HEALTH_WORKER_ROLE)
    || facility.grantedRoles?.includes(COMMUNITY_HEALTH_WORKER_ROLE) === true;
}

export function tenantNoHealthIdLink(): DomainProblem {
  return new DomainProblem(403, 'OUTREACH_TENANT_NO_HEALTH_ID_LINK',
    'Outreach groups cannot link people to a Health ID. The person can link their own Health ID later from their account.');
}

/** The codes outreachRuleProblem matches, each raised by 0115 (OUTREACH_ORGANISER_SUSPENDED also by 0118's screening check). */
export const OUTREACH_TENANT_RULE_CODES = ['OUTREACH_ORGANISER_SUSPENDED',
  'OUTREACH_TENANT_NO_HEALTH_ID_LINK', 'OUTREACH_CONSENT_GUARDIAN_REQUIRED', 'OUTREACH_CONSENT_CASE_INVALID',
  'OUTREACH_CONSENT_REQUIRED', 'OUTREACH_CAMPAIGN_REQUIRED', 'OUTREACH_NOTES_TOO_LONG'] as const;

/**
 * The outreach group rules the database enforces (plan PR-1, migration
 * 0115), answered in plain English. The refusal code is matched in the
 * error's message, so any SQLSTATE works. Undefined for any other error.
 * OUTREACH_TENANT_RULE_CODES lists every code matched; a test compares it
 * with 0115's raise messages. There is no check before a campaign goes live
 * (owner decision Q38, 11 Nov 2026); a paused group is refused everything.
 */
export function outreachRuleProblem(error: unknown): DomainProblem | undefined {
  if (typeof error !== 'object' || error === null) return undefined;
  const message = String((error as { message?: unknown }).message ?? '');
  const has = (code: string) => message === code || message.includes(code);
  if (has('OUTREACH_ORGANISER_SUSPENDED')) {
    return new DomainProblem(423, 'OUTREACH_ORGANISER_SUSPENDED',
      'This outreach group has been paused by Health ID. Contact Health ID support.');
  }
  if (has('OUTREACH_TENANT_NO_HEALTH_ID_LINK')) return tenantNoHealthIdLink();
  if (has('OUTREACH_CONSENT_GUARDIAN_REQUIRED')) {
    return new DomainProblem(422, 'OUTREACH_CONSENT_GUARDIAN_REQUIRED',
      'This person is under 18. Enter the name of the parent or guardian who agreed.');
  }
  if (has('OUTREACH_CONSENT_CASE_INVALID')) {
    return new DomainProblem(422, 'OUTREACH_CONSENT_REQUIRED',
      'Read the notice to the person and record how they agreed before registering them.');
  }
  if (has('OUTREACH_CONSENT_REQUIRED')) {
    return new DomainProblem(422, 'OUTREACH_CONSENT_REQUIRED',
      'Read the notice to the person and record how they agreed before registering them.');
  }
  if (has('OUTREACH_CAMPAIGN_REQUIRED')) {
    return new DomainProblem(422, 'OUTREACH_CAMPAIGN_REQUIRED', 'Choose the campaign this person is being registered in.');
  }
  if (has('OUTREACH_NOTES_TOO_LONG')) {
    return new DomainProblem(422, 'OUTREACH_NOTES_TOO_LONG',
      `Keep notes to ${OUTREACH_NOTES_LIMIT} characters, and do not write diagnoses.`);
  }
  return undefined;
}
