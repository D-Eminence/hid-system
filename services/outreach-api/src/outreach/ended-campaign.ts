import type { PoolClient } from 'pg';
import { DomainProblem } from '../common/problem';
import type { DataAccessContext } from '../common/request-context';
import type { SaveSensitiveTestDto } from './dto/registration-sensitive-tests.dto';
import { registrationScreening, type ScreeningFields, type ScreeningMedicine,
  type ScreeningRow } from './registration-screening';
import { sensitiveTestEntry, type SensitiveTestFields, type SensitiveTestRow } from './registration-sensitive-tests';

/**
 * Results after a campaign's end (INTERFACE_CONTRACT §48.9). The owner's decision of 30 December 2026: "volunteers
 * should not be able to change old result except the current running campaign. immediately its close, no change".
 * A campaign has ended when it is closed or past its end date; a registration without a campaign has no end. In a
 * running campaign nothing here applies.
 */

/**
 * Whether a value nobody has saved yet may still be added after the end (a phone that sends late): field by field in
 * the health checks, and a first result per sensitive test. "Not done" is the lack of a result, so a result over it is
 * a late first one too (givesWayToResult, and NOT_DONE in the health checks). No limit in days: the owner's decision of
 * 30 December 2026. This one constant turns all of it on or off.
 */
export const LATE_FIRST_VALUES_ACCEPTED = true;

/**
 * Whether a holder of outreach.campaign.write may still correct results after the end, as in a running campaign:
 * the owner's decision of 30 December 2026. This one constant turns it on or off (off: everybody follows the rule for
 * after the end).
 */
export const CAMPAIGN_WRITERS_MAY_CORRECT = true;

export interface EndedCampaignRules { readonly lateFirstValues: boolean; readonly campaignWritersCorrect: boolean }
export const ENDED_CAMPAIGN_RULES: EndedCampaignRules = Object.freeze({
  lateFirstValues: LATE_FIRST_VALUES_ACCEPTED, campaignWritersCorrect: CAMPAIGN_WRITERS_MAY_CORRECT });

/** Why a campaign has ended: somebody closed it, or its end date has passed. Null while it runs. */
export type CampaignEnd = 'closed' | 'past-end' | null;

/**
 * Share-locks a registration's campaign until the save commits, and answers whether it has ended. Closing locks the
 * campaign FOR UPDATE, so a save and a closing at the same moment have one order: the save commits whole first, or it
 * reads the campaign as closed (a SERIALIZABLE save that waited is run again from the start). The end date is compared
 * with the database's clock after the lock is held, so every instance of this service judges by the same clock.
 *
 * The lock needs one of the campaign's UPDATE policies: 0038's for a holder of outreach.campaign.write, 0115's
 * outreach_campaigns_member_lock for a member of the campaign with outreach.registration.write. A registration of a
 * campaign is visible to its members only (0045), so everybody who can save a result can take it. No row is never
 * "still running": the save is refused.
 */
export async function lockCampaignEnd(client: PoolClient, campaignId: string | null | undefined,
  context: DataAccessContext): Promise<CampaignEnd> {
  if (campaignId === null || campaignId === undefined) return null;
  const campaign = (await client.query<{ status: string; past_end: boolean }>(`with locked as materialized (
      select campaign.status,campaign.ends_at from outreach.campaigns campaign
       where campaign.id=$1 and campaign.facility_id=$2 for share of campaign)
    select locked.status,coalesce(locked.ends_at<=clock_timestamp(),false) as past_end from locked`,
  [campaignId, context.facilityId])).rows[0];
  if (!campaign) throw new DomainProblem(403, 'OUTREACH_CAMPAIGN_ACCESS_DENIED',
    'Exact membership in this Outreach campaign is required');
  if (campaign.status === 'closed') return 'closed';
  return campaign.past_end ? 'past-end' : null;
}

/** Whether this save follows the rule for after the end: the campaign has ended and the caller may not correct. */
export function savedResultsKept(end: CampaignEnd, context: DataAccessContext, rules: EndedCampaignRules): end is
Exclude<CampaignEnd, null> {
  return end !== null
    && !(rules.campaignWritersCorrect && context.actor.permissions.includes('outreach.campaign.write'));
}

/**
 * 409 OUTREACH_CAMPAIGN_ENDED: nothing of the save is written. The code is its own on purpose: a page that does not
 * know it stops sending and keeps what was typed, where a code it knows could make it send again for ever or say
 * something else (§48.9). details name the field (and the test), never a value.
 */
function refused(end: Exclude<CampaignEnd, null>, what: 'saved' | 'new' | 'age', details: Record<string, string>): DomainProblem {
  const ended = end === 'closed' ? 'This campaign is closed' : 'This campaign has ended';
  return new DomainProblem(409, 'OUTREACH_CAMPAIGN_ENDED', what === 'new'
    ? `${ended}, so a new result cannot be added.`
    : `${ended}, so the saved ${what === 'age' ? 'age' : 'result'} was not changed.`,
  undefined, { details });
}

/** A correction of the registration's age after the end (0180): the saved age stays, under the same rule as a result. */
export function savedAgeKept(end: Exclude<CampaignEnd, null>): DomainProblem {
  return refused(end, 'age', { field: 'ageYears' });
}

/** Follow-up in the health checks: may be filled in and corrected after the end, not emptied or turned from yes to no. */
const FOLLOW_UP_ANSWERS = Object.freeze(['seenByClinician', 'referred'] as const);
const FOLLOW_UP_TEXTS = Object.freeze(['clinicianName', 'referredTo'] as const);
type FollowUpKey = typeof FOLLOW_UP_ANSWERS[number] | typeof FOLLOW_UP_TEXTS[number];
type ValueKey = Exclude<keyof ScreeningFields, FollowUpKey | 'medicinesGiven'>;
/** Every other field is a value, its unit, timing and meter limit included. A Record, so a new field must be placed. */
const VALUES: Readonly<Record<ValueKey, true>> = Object.freeze({ bpSystolic: true, bpDiastolic: true, pulseBpm: true,
  temperatureC: true, weightKg: true, heightCm: true, glucoseValue: true, glucoseUnit: true, glucoseTiming: true,
  malariaRdt: true, hearingLeft: true, hearingRight: true, mainComplaint: true, outcome: true, respiratoryRate: true,
  spo2Percent: true, haemoglobinGDl: true, haemoglobinMeterLimit: true, pcvPercent: true, urineProtein: true,
  urineGlucose: true, cholesterolValue: true, cholesterolUnit: true, cholesterolMeterLimit: true,
  glucoseMeterLimit: true });
const VALUE_KEYS = Object.keys(VALUES) as ValueKey[];
/** The checks with a "not done" answer. A Record of exactly those, so a new one must be placed. */
type NotDoneKey = { [Key in ValueKey]: string extends ScreeningFields[Key] ? never
  : 'not_done' extends ScreeningFields[Key] ? Key : never }[ValueKey];
const NOT_DONE: Readonly<Partial<Record<ValueKey, true>>> = Object.freeze({ malariaRdt: true, hearingLeft: true,
  hearingRight: true, urineProtein: true, urineGlucose: true } satisfies Record<NotDoneKey, true>);
/** Each unit with its meter limit: the page sends its preselected unit beside a limit by itself. */
const UNIT_OF_LIMIT: Partial<Record<ValueKey, ValueKey>> = Object.freeze({ glucoseUnit: 'glucoseMeterLimit',
  cholesterolUnit: 'cholesterolMeterLimit' });

const tidy = (value: string | null): string | null => value?.trim().replace(/\s+/g, ' ') || null;

/** The blood groups as the website writes them at the start of the outcome text; its minus is the sign U+2212. */
const BLOOD_GROUPS = Object.freeze(['A+', 'A\u2212', 'B+', 'B\u2212', 'AB+', 'AB\u2212', 'O+', 'O\u2212', 'Not known']);
/** A blood group in a saved text, also one typed by hand: "Blood group O+", "bloodgroup: o+", "Blood type", "Group O+". */
const HAS_BLOOD_GROUP = /\bblood\s*(?:group|type)|\bgroup\s*:?\s*(?:ab|a|b|o)\s*(?:[+\u2212-]|positive|negative)/i;

/** The outcome text in its parts: a genotype the website wrote first before 0171, the blood group, and the words after. */
const OUTCOME_PARTS = new RegExp(`^(Genotype: (?:AA|AS|AC|SS|SC|CC|Not known)\\.(?= |$) ?)?`
  + `(?:Blood group: (${BLOOD_GROUPS.map((group) => group.replace('+', '\\+')).join('|')})\\.(?= |$) ?)?(.*)$`);
const partsOf = (text: string): { genotype: string; group: string; words: string } => {
  const [, genotype = '', group = '', words = ''] = OUTCOME_PARTS.exec(text) ?? [];
  return { genotype: genotype.trim(), group, words };
};
/** The saved words, still there in full, alone or with a space and more after them; a full stop, comma or semicolon may
 * come directly after them. */
const wordsKept = (saved: string, sent: string): boolean => saved === '' || sent === saved
  || (sent.startsWith(saved) && /^[.,;]? \S/.test(sent.slice(saved.length)));

/**
 * Whether the outcome text sent is the saved one with something added. The website writes the blood group before the
 * words, so two stations can each save a part of it: neither changes the other's. Added is
 *   - more after the saved text (wordsKept);
 *   - the blood group in its place, over none or over "Not known", with the same genotype and the saved words kept.
 * One typed by hand counts as a blood group: none is written beside it. Both texts are tidied. Anything else is another
 * text (the clinical lead's rules of 30 December 2026).
 */
function outcomeAddedTo(saved: string | null, sent: string | null): boolean {
  if (saved === null || sent === null) return false;
  if (wordsKept(saved, sent)) return true;
  const [before, after] = [partsOf(saved), partsOf(sent)];
  return (before.group === '' || before.group === 'Not known') && after.group !== '' && after.group !== before.group
    && before.genotype === after.genotype && !HAS_BLOOD_GROUP.test(before.words) && !HAS_BLOOD_GROUP.test(after.words)
    && wordsKept(before.words, after.words);
}

/** A screening save after the end: what the row holds afterwards, and whether anything is different. */
export interface EndedScreeningSave { fields: ScreeningFields; changed: boolean }

/**
 * The health checks a save leaves after the end, or 409 OUTREACH_CAMPAIGN_ENDED. `merged` is the screening the save
 * would leave in a running campaign (mergeScreening): a 0170 check the body leaves out is there as stored, and a 0118
 * field it leaves out is empty, which over a saved value is refused like an explicit null (§48.2: the save replaces
 * the whole screening). A stored "not done" is no value yet: it gives way to one, but is not emptied. Something added to
 * the outcome text is a value nobody has saved yet (outcomeAddedTo). Values are compared, never the raw row. One refused
 * field refuses the save.
 */
export function screeningAfterEnd(end: Exclude<CampaignEnd, null>, merged: ScreeningFields,
  current: ScreeningRow | undefined, rules: EndedCampaignRules): EndedScreeningSave {
  if (!current) {
    const added = [...VALUE_KEYS.filter((key) => merged[key] !== null),
      ...(merged.medicinesGiven.length > 0 ? ['medicinesGiven'] : [])];
    if (added[0] && !rules.lateFirstValues) throw refused(end, 'new', { field: added[0] });
    return { fields: merged, changed: true };
  }
  const { caseId: _case, version: _version, recordedAt: _recorded, recordedByMembershipId: _by, updatedAt: _updated,
    ...stored } = registrationScreening(current);
  const fields: ScreeningFields = { ...stored };
  let changed = false;
  const set = <Key extends keyof ScreeningFields>(key: Key, value: ScreeningFields[Key]) => {
    fields[key] = value;
    changed = true;
  };
  const same = (key: ValueKey | FollowUpKey) => {
    const before = stored[key];
    return merged[key] === (typeof before === 'string' ? tidy(before) : before);
  };
  for (const key of VALUE_KEYS) {
    if (same(key)) continue;
    const lateValue = stored[key] === null || (NOT_DONE[key] && stored[key] === 'not_done' && merged[key] !== null)
      || (key === 'outcome' && outcomeAddedTo(tidy(stored.outcome), merged.outcome));
    if (!lateValue) throw refused(end, 'saved', { field: key });
    if (!rules.lateFirstValues) {
      const limit = UNIT_OF_LIMIT[key];
      if (limit && stored[limit] !== null) continue;
      throw refused(end, 'new', { field: key });
    }
    set(key, merged[key]);
  }
  const medicines = medicinesAfterEnd(end, stored.medicinesGiven, merged.medicinesGiven, rules);
  if (medicines) set('medicinesGiven', medicines);
  for (const key of FOLLOW_UP_ANSWERS) {
    if (same(key)) continue;
    if (stored[key] !== null && merged[key] !== true) throw refused(end, 'saved', { field: key });
    set(key, merged[key]);
  }
  for (const key of FOLLOW_UP_TEXTS) {
    if (same(key)) continue;
    if (merged[key] === null) throw refused(end, 'saved', { field: key });
    set(key, merged[key]);
  }
  return { fields, changed };
}

/**
 * The medicines after the end, or null when they stay the same. Every saved medicine must still be listed with its
 * dose, in any order; one more, or the dose of one saved without a dose, is a value nobody has saved yet.
 */
function medicinesAfterEnd(end: Exclude<CampaignEnd, null>, stored: readonly ScreeningMedicine[],
  sent: readonly ScreeningMedicine[], rules: EndedCampaignRules): ScreeningMedicine[] | null {
  const kept = stored.map((medicine) => ({ ...medicine, listed: false }));
  const listed = (wanted: ScreeningMedicine, dose: string | null) => kept.find((medicine) => !medicine.listed
    && tidy(medicine.name) === wanted.name && tidy(medicine.dose) === dose);
  // The same name and dose first, so a dose is never filled into one that is listed as it was.
  const others = sent.filter((medicine) => {
    const same = listed(medicine, medicine.dose);
    if (same) same.listed = true;
    return !same;
  });
  const added: ScreeningMedicine[] = [];
  for (const medicine of others) {
    const withoutDose = listed(medicine, null);
    if (withoutDose) Object.assign(withoutDose, { dose: medicine.dose, listed: true });
    else added.push(medicine);
  }
  if (kept.some((medicine) => !medicine.listed)) throw refused(end, 'saved', { field: 'medicinesGiven' });
  if (others.length === 0) return null;
  if (!rules.lateFirstValues) throw refused(end, 'new', { field: 'medicinesGiven' });
  return [...kept.map(({ name, dose }) => ({ name, dose })), ...added];
}

type DetailKey = Exclude<keyof SensitiveTestFields, 'test' | 'result'>;
/** What each detail of a saved sensitive result may still become. A Record, so a new field must be placed. */
const DETAILS: Readonly<Record<DetailKey, 'follow-up' | 'detail'>> = Object.freeze({ consented: 'detail',
  consentMethod: 'detail', guardianName: 'detail', consentNoticeVersion: 'detail', hivPretestCounselled: 'detail',
  repeatedAfterInvalid: 'detail', testerName: 'detail', testerTrained: 'detail', resultGivenInPerson: 'follow-up',
  posttestCounselled: 'follow-up', referredTo: 'follow-up', counsellorName: 'follow-up' });

/**
 * Whether a stored entry gives way to the result sent: a "not done" or "invalid" nobody has ever changed says nothing
 * about the person yet. Every change of a row raises its version, so version 1 is "never changed"; above it the entry
 * may be a wrong result somebody withdrew as "not done" (§48.8), which a late phone must not bring back. "Not done"
 * never replaces "invalid".
 */
function givesWayToResult(current: SensitiveTestRow, result: SensitiveTestFields['result']): boolean {
  return Number(current.version) === 1 && result !== 'not_done'
    && (current.result === 'not_done' || (current.result === 'invalid' && result !== 'invalid'));
}

/**
 * One sensitive test's entry after the end, or 409 OUTREACH_CAMPAIGN_ENDED. A first result is a value nobody has saved
 * yet, and so is one over an entry that gives way to it (givesWayToResult): that entry is taken whole, with its own
 * tester and agreement, as a first save. Over any other saved one the result stays, the follow-up may be filled in and
 * its texts corrected, and any other detail (the agreement, who tested) may be filled in where it is empty, whatever
 * lateFirstValues says: it adds no result. A detail the body leaves out keeps its stored value (a page from
 * before a detail existed never sends it); a tick that was never made reads the same as "no" or left out.
 */
export function sensitiveTestAfterEnd(end: Exclude<CampaignEnd, null>, input: SaveSensitiveTestDto,
  sent: SensitiveTestFields, current: SensitiveTestRow | undefined, rules: EndedCampaignRules): SensitiveTestFields {
  const { test } = sent;
  if (!current || givesWayToResult(current, sent.result)) {
    if (!rules.lateFirstValues) throw refused(end, 'new', { test, field: 'result' });
    return sent;
  }
  const stored = sensitiveTestEntry(current);
  if (sent.result !== stored.result) throw refused(end, 'saved', { test, field: 'result' });
  const kept: Record<string, unknown> = {};
  for (const key of Object.keys(DETAILS) as DetailKey[]) {
    const before = stored[key];
    const after = input[key] === undefined ? before : sent[key];
    const saved = before !== null && before !== false;
    if (after === before || (typeof before === 'string' && after === tidy(before))) kept[key] = before;
    else if (!saved) kept[key] = after === null || after === false ? before : after;
    else if (DETAILS[key] === 'follow-up' && typeof before === 'string' && after !== null) kept[key] = after;
    else throw refused(end, 'saved', { test, field: key });
  }
  return { ...sent, ...kept };
}
