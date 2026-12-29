import { PHARMACY_PROGRESS_NOT_RECEIVED, PHARMACY_PROGRESS_UNKNOWN,
  type PharmacyOwnProgress } from '../../integrations/work-item-progress.service';
import { orderRouteSummary, type OrderRouteSummary, type RouteReturn } from '../order-routes/order-route.mapping';
import { addLength, durationUnit, type PrescribedCourse, prescribedTime } from './prescribed-time';

// Fictional courses only.
const course = (extra: Partial<PrescribedCourse> = {}): PrescribedCourse => ({ status: 'active', startsOn: '2026-11-01',
  endsOn: null, durationValue: 7, durationUnit: 'day', refillsAllowed: 0, createdAt: new Date('2026-11-01T09:00:00Z'),
  updatedAt: new Date('2026-11-01T09:00:00Z'), ...extra });
const dispensed = (at: string | null): PharmacyOwnProgress => ({ status: 'dispensed', receivedAt: '2026-11-01T09:00:00Z',
  acceptedAt: null, dispensedAt: at, reversedAt: null });
const here = dispensed('2026-11-01T10:00:00Z');
/** The latest route to another facility's pharmacy, as the summary command answers it. */
const route = (effectiveState: string, extra: Record<string, unknown> = {}): OrderRouteSummary => orderRouteSummary({
  id: '123e4567-e89b-42d3-a456-426614174000', effectiveState, ...extra }, 'prescription');
/** Its dispensing there, which was not reversed. */
const given = { stands: true, at: '2026-11-10T10:00:00Z' };
const today = '2026-12-01';
const notKnown = { prescribedTimePassed: null, countedFrom: null };

describe('Chart summary: whether the time a medicine was prescribed for has passed', () => {
  it('passes on the first day after the course, counted in whole Lagos days', () => {
    // Seven days from 1 November are the 1st to the 7th.
    expect(prescribedTime(course(), here, null, '2026-11-07')).toEqual({ prescribedTimePassed: false, countedFrom: 'dispensed' });
    expect(prescribedTime(course(), here, null, '2026-11-08')).toEqual({ prescribedTimePassed: true, countedFrom: 'dispensed' });
    expect(prescribedTime(course(), PHARMACY_PROGRESS_NOT_RECEIVED, null, '2026-11-08'))
      .toEqual({ prescribedTimePassed: true, countedFrom: 'prescribed' });
  });

  it.each([
    ['on hold', course({ status: 'on_hold' })],
    ['with an end date of its own', course({ endsOn: '2026-12-24' })],
    ['without a recorded length', course({ durationValue: null, durationUnit: null })],
    ['with a length in a unit the chart does not know', course({ durationUnit: durationUnit('year') })],
    ['with refills', course({ refillsAllowed: 1 })],
    ['with a time of change that cannot be read', course({ updatedAt: 'not a time' })],
  ])('is not known for a medicine %s, however long ago it was', (_name, prescription) => {
    for (const progress of [here, PHARMACY_PROGRESS_NOT_RECEIVED]) {
      expect(prescribedTime(prescription, progress, null, '2030-01-01')).toEqual(notKnown);
    }
  });

  it.each(['received', 'accepted', 'dispensing_reversed', 'withdrawn', 'sent_elsewhere'] as const)(
    'is not known when the pharmacy says %s: the patient may not have it', (status) => {
      expect(prescribedTime(course(), { ...here, status }, null, '2030-01-01')).toEqual(notKnown);
    });

  it('is not known when the pharmacy could not be asked, or gives no time for the dispensing', () => {
    expect(prescribedTime(course(), PHARMACY_PROGRESS_UNKNOWN, null, '2030-01-01')).toEqual(notKnown);
    expect(prescribedTime(course(), dispensed(null), null, '2030-01-01')).toEqual(notKnown);
  });

  it('counts from the latest of the start, the last change and the dispensing', () => {
    const passed = (prescription: PrescribedCourse, progress: PharmacyOwnProgress, day: string) =>
      prescribedTime(prescription, progress, null, day).prescribedTimePassed;
    // Dispensed late: 20 November plus 7 days.
    expect(passed(course(), dispensed('2026-11-20T10:00:00Z'), '2026-11-26')).toBe(false);
    expect(passed(course(), dispensed('2026-11-20T10:00:00Z'), '2026-11-27')).toBe(true);
    // Held and resumed, or edited, on 24 November.
    const changed = course({ updatedAt: new Date('2026-11-24T10:00:00Z') });
    expect([passed(changed, here, '2026-11-30'), passed(changed, here, '2026-12-01')]).toEqual([false, true]);
    // Without a start date, the day it was written; a start date before that day does not make the course older.
    const written = { startsOn: null, createdAt: new Date('2026-11-10T09:00:00Z'), updatedAt: new Date('2026-11-10T09:00:00Z') };
    expect([passed(course(written), here, '2026-11-16'), passed(course(written), here, '2026-11-17')]).toEqual([false, true]);
    expect(passed(course({ ...written, startsOn: '2026-10-01' }), here, '2026-11-16')).toBe(false);
  });

  describe('sent to another facility\'s pharmacy', () => {
    const far = '2030-01-01';
    const completed = (extra: Record<string, unknown> = {}) => route('completed', { completedAt: '2026-11-10T10:00:00Z', ...extra });

    it.each(['sent', 'accepted'])('is not known while that pharmacy has it and has not dispensed it (%s)', (state) => {
      for (const progress of [here, PHARMACY_PROGRESS_NOT_RECEIVED]) {
        expect(prescribedTime(course(), progress, route(state), far)).toEqual(notKnown);
      }
    });

    it.each(['declined', 'withdrawn', 'expired', 'cancelled'])(
      'is not known after a route that ended without a dispensing (%s), unless it was dispensed here', (state) => {
        expect(prescribedTime(course(), PHARMACY_PROGRESS_NOT_RECEIVED, route(state), far)).toEqual(notKnown);
        expect(prescribedTime(course(), here, route(state), far)).toEqual({ prescribedTimePassed: true, countedFrom: 'dispensed' });
      });

    it('is not known when the route could not be read, unless it was dispensed here', () => {
      expect(prescribedTime(course(), PHARMACY_PROGRESS_NOT_RECEIVED, undefined, far)).toEqual(notKnown);
      expect(prescribedTime(course(), here, undefined, far)).toEqual({ prescribedTimePassed: true, countedFrom: 'dispensed' });
    });

    it('counts from the dispensing there', () => {
      const day = (on: string) => prescribedTime(course(), PHARMACY_PROGRESS_NOT_RECEIVED, completed(), on, given);
      expect(day('2026-11-16')).toEqual({ prescribedTimePassed: false, countedFrom: 'dispensed' });
      expect(day('2026-11-17')).toEqual({ prescribedTimePassed: true, countedFrom: 'dispensed' });
      expect(prescribedTime(course(), PHARMACY_PROGRESS_NOT_RECEIVED, completed({ completedAt: null }), far, given))
        .toEqual(notKnown);
    });

    it('does not count a dispensing that was reversed there, or that could not be checked', () => {
      const read = (returned?: typeof given | { stands: boolean; at: null }) =>
        prescribedTime(course(), PHARMACY_PROGRESS_NOT_RECEIVED, completed(), far, returned);
      expect(read({ stands: false, at: null })).toEqual(notKnown);
      expect(read({ stands: true, at: null })).toEqual(notKnown);
      expect(read()).toEqual(notKnown);
      // Dispensed again after the reversal, on 20 November: 7 days from then.
      const again = (on: string) => prescribedTime(course(), PHARMACY_PROGRESS_NOT_RECEIVED, completed(), on,
        { stands: true, at: '2026-11-20T10:00:00Z' }).prescribedTimePassed;
      expect([again('2026-11-26'), again('2026-11-27')]).toEqual([false, true]);
      // Dispensed here: known by this facility's own pharmacy, whatever the other one did.
      for (const returned of [undefined, { stands: false, at: null }]) {
        expect(prescribedTime(course(), here, completed(), far, returned))
          .toEqual({ prescribedTimePassed: true, countedFrom: 'dispensed' });
      }
    });

    it('counts from a dispensing there that stands when this pharmacy says sent elsewhere, and from nothing else', () => {
      const sentElsewhere: PharmacyOwnProgress = { ...PHARMACY_PROGRESS_NOT_RECEIVED, status: 'sent_elsewhere',
        receivedAt: '2026-11-01T09:00:00Z' };
      const read = (own: PharmacyOwnProgress, to: OrderRouteSummary | null | undefined, returned: RouteReturn | undefined,
        on = far) => prescribedTime(course(), own, to, on, returned);
      // Dispensed there on 10 November: the 10th to the 16th.
      expect([read(sentElsewhere, completed(), given, '2026-11-16'), read(sentElsewhere, completed(), given, '2026-11-17')])
        .toEqual([{ prescribedTimePassed: false, countedFrom: 'dispensed' }, { prescribedTimePassed: true, countedFrom: 'dispensed' }]);
      for (const returned of [{ stands: false, at: null }, { stands: true, at: null }, undefined]) {
        expect(read(sentElsewhere, completed(), returned)).toEqual(notKnown);
      }
      // Whatever is said to stand, the route has to be completed, and for this patient.
      for (const to of [null, undefined, route('sent'), route('accepted'), route('withdrawn'), route('declined'), route('expired'),
        completed({ endedKind: 'wrong_patient' })]) {
        expect(read(sentElsewhere, to, given)).toEqual(notKnown);
      }
      // What this pharmacy itself has, took back or cannot say decides as before.
      for (const status of ['received', 'accepted', 'dispensing_reversed', 'withdrawn', 'unknown'] as const) {
        expect(read({ ...sentElsewhere, status }, completed(), given)).toEqual(notKnown);
      }
    });

    it('never counts a dispensing to the wrong person', () => {
      for (const extra of [{ endedKind: 'wrong_patient' }, { wrongPatient: { reportedAt: '2026-11-12T08:00:00Z', late: true } }]) {
        expect(prescribedTime(course(), PHARMACY_PROGRESS_NOT_RECEIVED, completed(extra), far, given)).toEqual(notKnown);
      }
    });
  });

  it('has not passed for a course that starts in the future', () => {
    expect(prescribedTime(course({ startsOn: '2027-01-03' }), PHARMACY_PROGRESS_NOT_RECEIVED, null, today))
      .toEqual({ prescribedTimePassed: false, countedFrom: 'prescribed' });
  });

  it('reads each time as its Lagos day, one hour ahead of UTC', () => {
    // 23:30 UTC on 1 November is 2 November in Lagos.
    const late = course({ startsOn: null, createdAt: '2026-11-01T23:30:00Z', updatedAt: '2026-11-01T23:30:00Z' });
    expect(prescribedTime(late, PHARMACY_PROGRESS_NOT_RECEIVED, null, '2026-11-08').prescribedTimePassed).toBe(false);
    expect(prescribedTime(late, PHARMACY_PROGRESS_NOT_RECEIVED, null, '2026-11-09').prescribedTimePassed).toBe(true);
    expect(prescribedTime(course(), dispensed('2026-11-01T23:30:00Z'), null, '2026-11-08').prescribedTimePassed).toBe(false);
  });

  it.each([
    ['2026-11-01', 7, 'day', '2026-11-08'],
    ['2026-12-28', 1, 'week', '2027-01-04'],
    ['2026-01-31', 1, 'month', '2026-02-28'],
    ['2028-01-31', 1, 'month', '2028-02-29'],
    ['2026-02-28', 1, 'month', '2026-03-28'],
    ['2026-10-31', 1, 'month', '2026-11-30'],
    ['2026-11-30', 3, 'month', '2027-02-28'],
    ['2026-12-31', 12, 'month', '2027-12-31'],
    ['2028-02-29', 1, 'day', '2028-03-01'],
  ] as const)('adds a length as PostgreSQL does: %s plus %i %s is %s', (day, value, unit, end) => {
    expect(addLength(day, value, unit)).toBe(end);
  });
});
