import { DomainProblem } from '../common/problem';

/**
 * The two times a laboratory gives with a sample: when it was collected, and when it was received. The same for every
 * laboratory, and the server's clock decides, never the clock of the device that sends them.
 *
 * Pages send the time of the press, by the device's own clock, and that clock may be wrong by hours: a computer in the
 * wrong time zone whose clock was then set by hand. Such a laboratory must be able to go on. So a time that only a wrong
 * clock explains is put right, and only one that can't be true at all is refused.
 */
const MINUTE = 60_000;
const DAY = 24 * 60 * MINUTE;

/** A device's clock is often a few minutes off: up to this much its time is taken for the time of the press. */
export const CLOCK_ALLOWANCE_MS = 5 * MINUTE;

/**
 * Collected, how far ahead is put right. The laboratory page lets nobody type a time still to come, so one sent is the
 * press at a device whose clock, or time zone, is ahead. More than a day ahead is a wrong date.
 */
export const COLLECTED_AHEAD_MS = DAY;

/** How far back a time may lie, and how the refusal says it. */
export interface HowFarBack { days: number; words: string }

/**
 * Collected. The laboratory page lets staff say when a sample was really taken, up to 365 days back: a late entry from
 * paper, or a sample used again for a new request. It asks about the date from 7 days on and stops nobody. A true time
 * refused here would be left out, and the time of the press would be saved as the time of the sample. So this is one day
 * wider than the page, and only catches a year typed wrong.
 */
export const COLLECTED_BACK: HowFarBack = { days: 366, words: 'a year' };

type Step = 'collected' | 'received';

const refused = (rule: 'future' | 'too_old', detail: string) =>
  new DomainProblem(422, 'SAMPLE_TIME_NOT_ALLOWED', detail, undefined, { extensions: { rule } });

/** A date, or a date and a time, with or without a zone. */
const WRITTEN = /^(\d{4}-\d\d-\d\d)(?:[T ](\d\d:\d\d(?::\d\d(?:\.\d+)?)?)(Z|[+-]\d\d(?::?\d\d)?)?)?$/i;

/**
 * The moment a text names, read as the database read it: without a zone in UTC, and never a day that doesn't exist, of
 * which Date.parse makes another day (30 February, 2 March).
 */
function moment(step: Step, given: string): number {
  const [, day = '', time = '00:00', zone = 'Z'] = WRITTEN.exec(given) ?? [];
  const midnight = Date.parse(`${day}T00:00:00Z`);
  const offset = /^[+-]\d\d$/.test(zone) ? `${zone}:00` : zone.toUpperCase();
  const at = Date.parse(`${day}T${time}${offset}`);
  if (Number.isNaN(midnight) || Number.isNaN(at) || new Date(midnight).toISOString().slice(0, 10) !== day) {
    const field = `${step}At`;
    throw new DomainProblem(400, 'VALIDATION_FAILED', 'One or more request fields are invalid.',
      [{ field, messages: [`${field} must be a real date and time`] }]);
  }
  return at;
}

/**
 * When the sample was collected, as it is saved; or the refusal. Not given: now. `ahead`: how far ahead is put right;
 * a page that sends nothing for "now" can ask for less than a day, as every time it sends was typed.
 */
export function collectedTime(given: string | null | undefined, back: HowFarBack = COLLECTED_BACK,
  ahead: number = COLLECTED_AHEAD_MS, now: number = Date.now()): string {
  if (given === null || given === undefined) return new Date(now).toISOString();
  const at = moment('collected', given);
  if (at > now + ahead) {
    throw refused('future', 'A sample cannot be collected in the future. Check the date, and the clock of this device.');
  }
  if (at < now - back.days * DAY) {
    throw refused('too_old', `This says the sample was collected more than ${back.words} ago. Check the date, and the clock of this device.`);
  }
  return new Date(Math.min(at, now)).toISOString();
}

/**
 * When the sample was received, as it is saved: now. No page lets anyone type this time, each sends the time of the
 * press, so a time far from the server's comes from a wrong clock and isn't kept. Never before the sample was collected,
 * unless that stands in the future: saved before there were limits, and no command changes it.
 */
export function receivedTime(given: string | null | undefined, collectedAt: Date | null, now: number = Date.now()): string {
  const sent = given === null || given === undefined ? now : moment('received', given);
  const at = Math.abs(sent - now) <= CLOCK_ALLOWANCE_MS ? Math.min(sent, now) : now;
  const collected = collectedAt?.getTime() ?? at;
  return new Date(collected <= now ? Math.max(at, collected) : at).toISOString();
}
