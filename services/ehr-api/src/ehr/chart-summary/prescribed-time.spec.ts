import { PHARMACY_PROGRESS_NOT_RECEIVED, PHARMACY_PROGRESS_UNKNOWN,
  type PharmacyOwnProgress } from '../../integrations/work-item-progress.service';
import { addLength, durationUnit, type PrescribedCourse, prescribedTime } from './prescribed-time';

// Fictional courses only.
const course = (extra: Partial<PrescribedCourse> = {}): PrescribedCourse => ({ status: 'active', startsOn: '2026-11-01',
  endsOn: null, durationValue: 7, durationUnit: 'day', refillsAllowed: 0, createdAt: new Date('2026-11-01T09:00:00Z'),
  updatedAt: new Date('2026-11-01T09:00:00Z'), ...extra });
const dispensed = (at: string | null): PharmacyOwnProgress => ({ status: 'dispensed', receivedAt: '2026-11-01T09:00:00Z',
  acceptedAt: null, dispensedAt: at, reversedAt: null });
const here = dispensed('2026-11-01T10:00:00Z');
const today = '2026-12-01';
const notKnown = { prescribedTimePassed: null, countedFrom: null };

describe('Chart summary: whether the time a medicine was prescribed for has passed', () => {
  it('passes on the first day after the course, counted in whole Lagos days', () => {
    // Seven days from 1 November are the 1st to the 7th.
    expect(prescribedTime(course(), here, '2026-11-07')).toEqual({ prescribedTimePassed: false, countedFrom: 'dispensed' });
    expect(prescribedTime(course(), here, '2026-11-08')).toEqual({ prescribedTimePassed: true, countedFrom: 'dispensed' });
    expect(prescribedTime(course(), PHARMACY_PROGRESS_NOT_RECEIVED, '2026-11-08'))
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
      expect(prescribedTime(prescription, progress, '2030-01-01')).toEqual(notKnown);
    }
  });

  it.each(['received', 'accepted', 'dispensing_reversed', 'withdrawn', 'sent_elsewhere'] as const)(
    'is not known when the pharmacy says %s: the patient may not have it', (status) => {
      expect(prescribedTime(course(), { ...here, status }, '2030-01-01')).toEqual(notKnown);
    });

  it('is not known when the pharmacy could not be asked, or gives no time for the dispensing', () => {
    expect(prescribedTime(course(), PHARMACY_PROGRESS_UNKNOWN, '2030-01-01')).toEqual(notKnown);
    expect(prescribedTime(course(), dispensed(null), '2030-01-01')).toEqual(notKnown);
  });

  it('counts from the latest of the start, the last change and the dispensing', () => {
    const passed = (prescription: PrescribedCourse, progress: PharmacyOwnProgress, day: string) =>
      prescribedTime(prescription, progress, day).prescribedTimePassed;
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

  it('has not passed for a course that starts in the future', () => {
    expect(prescribedTime(course({ startsOn: '2027-01-03' }), PHARMACY_PROGRESS_NOT_RECEIVED, today))
      .toEqual({ prescribedTimePassed: false, countedFrom: 'prescribed' });
  });

  it('reads each time as its Lagos day, one hour ahead of UTC', () => {
    // 23:30 UTC on 1 November is 2 November in Lagos.
    const late = course({ startsOn: null, createdAt: '2026-11-01T23:30:00Z', updatedAt: '2026-11-01T23:30:00Z' });
    expect(prescribedTime(late, PHARMACY_PROGRESS_NOT_RECEIVED, '2026-11-08').prescribedTimePassed).toBe(false);
    expect(prescribedTime(late, PHARMACY_PROGRESS_NOT_RECEIVED, '2026-11-09').prescribedTimePassed).toBe(true);
    expect(prescribedTime(course(), dispensed('2026-11-01T23:30:00Z'), '2026-11-08').prescribedTimePassed).toBe(false);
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
