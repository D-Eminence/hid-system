import type { PharmacyOwnProgress } from '../../integrations/work-item-progress.service';
import { lagosCalendarDate } from '../encounters/lagos-day';
import { completedElsewhere, type OrderRouteSummary, type RouteReturn } from '../order-routes/order-route.mapping';

/** The units a prescription's length is stored in (0125). */
export type DurationUnit = 'day' | 'week' | 'month';
const DURATION_UNITS: ReadonlySet<unknown> = new Set<DurationUnit>(['day', 'week', 'month']);

/** The stored unit, or null for none (and for any value the chart does not know). */
export function durationUnit(value: unknown): DurationUnit | null {
  return DURATION_UNITS.has(value) ? value as DurationUnit : null;
}

/** What the rule needs of a prescription; calendar dates as YYYY-MM-DD. */
export interface PrescribedCourse {
  status: string;
  startsOn: string | null;
  endsOn: string | null;
  durationValue: number | null;
  durationUnit: DurationUnit | null;
  refillsAllowed: number;
  createdAt: Date | string;
  /** The last change of the row: it was held, resumed or edited then. */
  updatedAt: Date | string;
}

/**
 * Whether the time a medicine was prescribed for has passed: true or false, or null when nobody can tell.
 * `countedFrom` says what the count knows: 'dispensed' (this facility's pharmacy, or the one it was sent to, handed it
 * over, and the count starts no earlier than that day) or 'prescribed' (only the prescription is known, the patient may
 * have started later or not at all); null whenever prescribedTimePassed is null.
 */
export interface PrescribedTime {
  prescribedTimePassed: boolean | null;
  countedFrom: 'dispensed' | 'prescribed' | null;
}
const NOT_KNOWN: PrescribedTime = Object.freeze({ prescribedTimePassed: null, countedFrom: null });

/** An active prescription whose length can be counted at all, whatever the pharmacies say. */
export function countableCourse<Course extends PrescribedCourse>(course: Course):
  course is Course & { durationValue: number; durationUnit: DurationUnit } {
  return course.status === 'active' && course.endsOn === null && course.durationValue !== null
    && course.durationUnit !== null && course.refillsAllowed <= 0;
}

/**
 * The rule of `prescribedTimePassed` for the Lagos calendar day `today`. It answers only for an active prescription
 * with a recorded length, no end date of its own and no refills (each refill starts a new count), that this facility's
 * pharmacy dispensed or never received. Received, accepted, reversed, withdrawn or not known: the patient may not have
 * it yet, so the answer is null. Sent elsewhere is the same, until the other pharmacy has dispensed it: while that
 * dispensing stands the count is from there, as for one never received here.
 *
 * `route` is the latest route to another facility's pharmacy: null for none, undefined when it could not be read. While
 * that pharmacy has the prescription and has not dispensed it, the answer is null. Never received here is not enough
 * either when the route ended without a dispensing or is not known. `returned` says whether that pharmacy's dispensing
 * still stands (undefined when it could not be read): one it reversed is no dispensing, and there is no second fill.
 *
 * The count starts on the latest of the start date (else the day it was written), the day of its last change and the
 * day it was dispensed: a doubt makes the course look longer, never shorter. The length is never read from the free
 * text, and nothing leaves the list because of this answer.
 */
export function prescribedTime(course: PrescribedCourse, progress: PharmacyOwnProgress,
  route: OrderRouteSummary | null | undefined, today: string, returned?: RouteReturn): PrescribedTime {
  if (!countableCourse(course)) return NOT_KNOWN;
  if (route && (route.effectiveState === 'sent' || route.effectiveState === 'accepted')) return NOT_KNOWN;
  const here = progress.status === 'dispensed';
  const completed = completedElsewhere(route);
  const there = completed && returned?.stands === true;
  if (!here && progress.status !== 'not_received' && !(there && progress.status === 'sent_elsewhere')) return NOT_KNOWN;
  if (!here && !there && route !== null) return NOT_KNOWN;
  const days = [course.startsOn ?? lagosDay(course.createdAt), lagosDay(course.updatedAt),
    ...(here ? [lagosDay(progress.dispensedAt)] : []), ...(completed ? [lagosDay(route?.completedAt)] : []),
    ...(there ? [lagosDay(returned.at)] : [])];
  if (days.some((day) => day === null)) return NOT_KNOWN;
  // YYYY-MM-DD sorts as the days do.
  const start = (days as string[]).sort().at(-1)!;
  return { prescribedTimePassed: addLength(start, course.durationValue, course.durationUnit) <= today,
    countedFrom: here || there ? 'dispensed' : 'prescribed' };
}

/** The Lagos calendar day of an instant, or null when there is none. */
function lagosDay(instant: Date | string | null | undefined): string | null {
  const date = instant instanceof Date ? instant : new Date(instant ?? '');
  return Number.isNaN(date.getTime()) ? null : lagosCalendarDate(date);
}

/**
 * The first day after a course of this length that starts on `day`: 7 days from the 1st is the 8th. A month ends on
 * the last day of a month that lacks the day (31 January plus 1 month is 28 or 29 February), as PostgreSQL adds one.
 */
export function addLength(day: string, value: number, unit: DurationUnit): string {
  const [year, month, date] = day.split('-').map(Number) as [number, number, number];
  if (unit !== 'month') return isoDay(new Date(Date.UTC(year, month - 1, date + value * (unit === 'week' ? 7 : 1))));
  // Day 0 of the month after is the last day of the month reached.
  const lastDay = new Date(Date.UTC(year, month + value, 0)).getUTCDate();
  return isoDay(new Date(Date.UTC(year, month - 1 + value, Math.min(date, lastDay))));
}

function isoDay(date: Date): string {
  return date.toISOString().slice(0, 10);
}
